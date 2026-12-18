#!/usr/bin/env python3
"""AI parser for the Cost Basis Tracker.

Takes a free-text description (or a screenshot of a trade receipt / exchange
confirmation) and returns structured transactions ready to insert into the
existing transactions table.

The LLM is called via any OpenAI-compatible chat completions endpoint
(defaults to Nous Research). Set NOUS_API_KEY in the environment or in a
.env file next to app.py.
"""

import json
import os
import re
import urllib.error
import urllib.request
from datetime import datetime, date

API_BASE = os.environ.get("NOUS_BASE_URL", "https://inference-api.nousresearch.com/v1").rstrip("/")
# Default TEXT_PARSER_MODEL left unset in APK; web may still override via env.
# Dead on Nous (404): inclusionai/ling-3.0-flash-vl
# Verified 2026-12-18: text upstage/solar-mini-4-5; vision openai/gpt-4o-mini, meta-llama/llama-4-scout
MODEL = os.environ.get("TEXT_PARSER_MODEL", "upstage/solar-mini-4-5")

VALID_TYPES = {"buy", "sell", "swap", "spend"}
VALID_TYPES_OUT = {"buy": "Buy", "sell": "Sell", "swap": "Swap", "spend": "Spend"}


def load_dotenv(path=None):
    """Minimal .env loader (KEY=VALUE lines, no shell expansion).

    Falls back to the su-v2 profile .env for NOUS_API_KEY only (never logged).
    """
    if path is None:
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), ".env")
    if os.path.exists(path):
        for line in open(path, "r", encoding="utf-8"):
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, _, v = line.partition("=")
            k = k.strip()
            v = v.strip().strip('"').strip("'")
            if k and k not in os.environ:
                os.environ[k] = v
    if not os.environ.get("NOUS_API_KEY"):
        profile_env = os.path.join(os.path.expanduser("~"), ".hermes", "profiles", "su-v2", ".env")
        if os.path.exists(profile_env):
            try:
                for line in open(profile_env, "r", encoding="utf-8"):
                    line = line.strip()
                    if line.startswith("NOUS_API_KEY="):
                        os.environ["NOUS_API_KEY"] = line.split("=", 1)[1].strip().strip('"').strip("'")
                        break
            except OSError:
                pass


def _normalize_symbol(sym):
    if sym is None:
        return ""
    return str(sym).strip().upper().replace(" ", "_")[:20]


def _normalize_amount(val):
    try:
        n = float(val)
        return n if n >= 0 else 0.0
    except (TypeError, ValueError):
        return 0.0


def _normalize_date(val):
    if not val:
        return None
    s = str(val).strip()
    # Try a few common formats
    for fmt in ("%Y-%m-%d", "%m/%d/%Y", "%Y/%m/%d", "%Y.%m.%d", "%d-%b-%Y", "%b %d %Y"):
        try:
            return datetime.strptime(s, fmt).strftime("%Y-%m-%d")
        except ValueError:
            continue
    # Last resort: leave as-is (caller validates)
    return s if re.match(r"^\d{4}-\d{2}-\d{2}$", s) else None


def normalize_txn(obj):
    """Normalize a raw model transaction. Returns None if unusable."""
    t = obj.get("txn_type") or obj.get("type") or obj.get("action") or ""
    t = str(t).strip().lower()
    if t not in VALID_TYPES:
        return None
    out: dict = {"txn_type": VALID_TYPES_OUT[t], "notes": str(obj.get("notes") or "").strip()[:500]}
    date_str = _normalize_date(obj.get("date") or obj.get("timestamp") or obj.get("time"))
    if date_str:
        out["date"] = date_str

    if out["txn_type"] == "Buy":
        out["from_asset"] = "USD"
        out["from_amount"] = _normalize_amount(obj.get("from_amount") if obj.get("from_amount") is not None else obj.get("usd") or obj.get("usd_spent") or obj.get("usd_amount"))
        out["to_asset"] = _normalize_symbol(obj.get("to_asset") or obj.get("asset") or obj.get("token") or obj.get("symbol"))
        out["to_amount"] = _normalize_amount(obj.get("to_amount") if obj.get("to_amount") is not None else obj.get("amount") or obj.get("received"))
        out["fee_usd"] = _normalize_amount(obj.get("fee_usd") or obj.get("fee") or obj.get("fees") or 0.0)
        if not out["to_asset"] or out["to_amount"] <= 0 or out["from_amount"] <= 0:
            return None
    elif out["txn_type"] == "Sell":
        out["from_asset"] = _normalize_symbol(obj.get("from_asset") or obj.get("asset") or obj.get("token") or obj.get("symbol"))
        out["from_amount"] = _normalize_amount(obj.get("from_amount") if obj.get("from_amount") is not None else obj.get("amount") or obj.get("sold"))
        out["to_asset"] = "USD"
        out["to_amount"] = _normalize_amount(obj.get("to_amount") if obj.get("to_amount") is not None else obj.get("usd") or obj.get("usd_received") or obj.get("usd_amount"))
        out["fee_usd"] = _normalize_amount(obj.get("fee_usd") or obj.get("fee") or obj.get("fees") or 0.0)
        if not out["from_asset"] or out["from_amount"] <= 0:
            return None
    elif out["txn_type"] == "Swap":
        out["from_asset"] = _normalize_symbol(obj.get("from_asset") or obj.get("from_token") or obj.get("token") or obj.get("symbol"))
        out["from_amount"] = _normalize_amount(obj.get("from_amount") if obj.get("from_amount") is not None else obj.get("sent") or obj.get("amount"))
        out["to_asset"] = _normalize_symbol(obj.get("to_asset") or obj.get("to_token") or obj.get("receive"))
        out["to_amount"] = _normalize_amount(obj.get("to_amount") if obj.get("to_amount") is not None else obj.get("received"))
        out["fee_usd"] = _normalize_amount(obj.get("fee_usd") or obj.get("fee") or obj.get("fees") or 0.0)
        if not out["from_asset"] or not out["to_asset"] or out["from_amount"] <= 0 or out["to_amount"] <= 0:
            return None
    else:  # Spend
        out["from_asset"] = _normalize_symbol(obj.get("from_asset") or obj.get("asset") or obj.get("token") or obj.get("symbol"))
        out["from_amount"] = _normalize_amount(obj.get("from_amount") if obj.get("from_amount") is not None else obj.get("amount"))
        out["to_asset"] = None
        out["to_amount"] = 0.0
        out["fee_usd"] = _normalize_amount(obj.get("fee_usd") or obj.get("fee") or obj.get("fees") or 0.0)
        if not out["from_asset"] or out["from_amount"] <= 0:
            return None
    return out


def extract_json_object(raw):
    """Pull the first JSON object/array out of model output."""
    s = raw.strip()
    s = re.sub(r"^```(?:json)?\s*", "", s, flags=re.IGNORECASE)
    s = re.sub(r"\s*```$", "", s)
    # Find outermost balanced braces — simple heuristic
    start = s.find("{")
    if start == -1:
        start = s.find("[")
    if start == -1:
        raise ValueError("no JSON in model output")
    open_ch = s[start]
    close_ch = "}" if open_ch == "{" else "]"
    depth = 0
    end = -1
    for i in range(start, len(s)):
        if s[i] == open_ch:
            depth += 1
        elif s[i] == close_ch:
            depth -= 1
            if depth == 0:
                end = i
                break
    if end == -1:
        raise ValueError("unbalanced JSON in model output")
    return json.loads(s[start:end + 1])


def _system_prompt():
    return (
        "You turn a free-text description (or a screenshot of a trade confirmation, exchange receipt, or notes) "
        "into structured transactions for a cost-basis tracker.\n"
        "txn_types allowed: Buy, Sell, Swap, Spend.\n"
        "- Buy: you spent USD to receive an asset -> from_asset='USD', from_amount=USD spent, to_asset=received token, to_amount=received qty\n"
        "- Sell: you sold an asset for USD -> from_asset=sold token, from_amount=qty sold, to_asset='USD', to_amount=USD received\n"
        "- Swap: you traded one asset for another -> from_asset=sent token, from_amount=qty sent, to_asset=received token, to_amount=qty received\n"
        "- Spend: you spent an asset with no re-ceipt -> from_asset=token, from_amount=qty spent, to_asset=null\n"
        "Return ONLY valid JSON: {\"transactions\":[{txn_type, from_asset, from_amount, to_asset, to_amount, fee_usd, notes, date}]}\n"
        "date format YYYY-MM-DD if determinable, else omit. Notes: short string. No markdown, no prose. Do not invent amounts or assets not in the text."
    )


def parse_transactions(text, image_b64=None, image_mime=None, model=None, api_key=None, verbose=False):
    """Call the model and return normalized transactions. Raises RuntimeError on failure."""
    load_dotenv()
    key = api_key or os.environ.get("NOUS_API_KEY")
    if not key:
        raise RuntimeError("NOUS_API_KEY not configured (set in .env or environment)")
    model = model or os.environ.get("TEXT_PARSER_MODEL", MODEL)

    user_content: list = [{"type": "text", "text": f"Parse this into transactions:\n\n{text}"}]
    if image_b64:
        mime = image_mime or "image/png"
        user_content.insert(0, {"type": "image_url", "image_url": {"url": f"data:{mime};base64,{image_b64}"}})
        user_content.append({"type": "text", "text": "Also parse this screenshot into the same transactions."})

    payload = {
        "model": model,
        "temperature": 0.2,
        "max_tokens": 4096,
        "messages": [{"role": "system", "content": _system_prompt()}, {"role": "user", "content": user_content}],
    }
    body = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        f"{API_BASE}/chat/completions",
        data=body,
        headers={"Content-Type": "application/json", "Authorization": f"Bearer {key}"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=120) as resp:
            result = json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        detail = e.read().decode("utf-8", errors="replace")[:500]
        raise RuntimeError(f"Nous API {e.code}: {detail}") from e
    except urllib.error.URLError as e:
        raise RuntimeError(f"Network error calling Nous API: {e.reason}") from e

    raw = result.get("choices", [{}])[0].get("message", {}).get("content", "")
    if verbose:
        print("RAW MODEL OUTPUT:\n", raw)
    try:
        parsed = extract_json_object(raw)
    except Exception as e:
        raise RuntimeError(f"Could not parse model output as JSON: {e}") from e

    tx_list = parsed.get("transactions") if isinstance(parsed, dict) else parsed
    if not isinstance(tx_list, list):
        raise RuntimeError("Model did not return a transactions array")

    out = []
    for item in tx_list:
        if not isinstance(item, dict):
            continue
        t = normalize_txn(item)
        if t:
            out.append(t)
    return out
