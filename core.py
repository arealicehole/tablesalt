#!/usr/bin/env python3
"""
Table Salt — Core backend logic (SQLite, average cost basis, CoinGecko market quotes).
Framework-agnostic so it works cleanly with Starlette/Uvicorn, CLI, or tests.
"""

from collections import defaultdict
import csv
from datetime import datetime
import io
import json
import os
import sqlite3
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
DEFAULT_DB_PATH = os.path.join(BASE_DIR, "cost_basis_tracker.db")

COINGECKO_IDS = {
    "ADA": "cardano",
    "IAG": "iagon",
    "DASH": "dash",
    "AKT": "akash-network",
    "BTC": "bitcoin",
    "ETH": "ethereum",
    "USDC": "usd-coin",
    "GOLD": "gold",
    "SILVER": "silver",
    "ZEC": "zcash",
    "XMR": "monero",
    "SOL": "solana",
    "LINK": "chainlink",
    "LTC": "litecoin",
    "DOGE": "dogecoin",
    "USDT": "tether",
}

_MARKET_CACHE_LOCK = threading.Lock()
_MARKET_CACHE = {
    "ts": 0.0,
    "symbols": (),
    "prices": {},
    "changes": {},
}
MARKET_CACHE_TTL = 90.0


def get_connection(db_path=None):
    path = db_path or DEFAULT_DB_PATH
    conn = sqlite3.connect(path, check_same_thread=False)
    conn.row_factory = sqlite3.Row
    return conn


def init_db(db_path=None):
    conn = get_connection(db_path)
    cur = conn.cursor()

    cur.execute("""
        CREATE TABLE IF NOT EXISTS transactions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            timestamp TEXT NOT NULL,
            txn_type TEXT NOT NULL,
            from_asset TEXT,
            from_amount REAL,
            to_asset TEXT,
            to_amount REAL,
            fee_usd REAL DEFAULT 0,
            notes TEXT,
            created_at TEXT DEFAULT CURRENT_TIMESTAMP
        )
    """)

    cur.execute("""
        CREATE TABLE IF NOT EXISTS prices (
            symbol TEXT PRIMARY KEY,
            current_price_usd REAL DEFAULT 0,
            updated_at TEXT
        )
    """)

    cur.execute("""
        CREATE TABLE IF NOT EXISTS assets (
            symbol TEXT PRIMARY KEY,
            name TEXT,
            asset_type TEXT DEFAULT 'crypto',
            unit TEXT DEFAULT 'units',
            notes TEXT
        )
    """)

    defaults = [
        ("USD", "US Dollar (Fiat)", "fiat", "USD", "Special fiat asset - cost basis always par value"),
        ("ADA", "Cardano", "crypto", "ADA", "Native token for Cardano network"),
        ("IAG", "Iagon", "crypto", "IAG", "Decentralized storage on Cardano"),
        ("GOLD", "Physical Gold", "metal", "oz", "Precious metals - track in troy ounces"),
        ("SILVER", "Physical Silver", "metal", "oz", "Precious metals"),
        ("BTC", "Bitcoin", "crypto", "BTC", ""),
        ("ETH", "Ethereum", "crypto", "ETH", ""),
        ("USDC", "USD Coin", "crypto", "USDC", "Stablecoin - often ~$1"),
        ("DASH", "Dash", "crypto", "DASH", ""),
        ("AKT", "Akash Network", "crypto", "AKT", ""),
    ]

    now = datetime.now().isoformat()
    for sym, name, atype, unit, notes in defaults:
        cur.execute(
            """
            INSERT OR IGNORE INTO assets (symbol, name, asset_type, unit, notes)
            VALUES (?, ?, ?, ?, ?)
            """,
            (sym, name, atype, unit, notes),
        )
        if sym != "USD":
            cur.execute(
                """
                INSERT OR IGNORE INTO prices (symbol, current_price_usd, updated_at)
                VALUES (?, 0, ?)
                """,
                (sym, now),
            )

    conn.commit()
    conn.close()


def get_asset_metadata(db_path=None):
    conn = get_connection(db_path)
    rows = conn.execute("SELECT symbol, name, asset_type, unit, notes FROM assets ORDER BY symbol").fetchall()
    conn.close()
    return {r["symbol"]: dict(r) for r in rows}


def get_known_assets(include_usd=False, db_path=None):
    conn = get_connection(db_path)
    cur = conn.cursor()
    cur.execute("SELECT symbol FROM assets ORDER BY symbol")
    assets = [row[0] for row in cur.fetchall()]
    cur.execute(
        """
        SELECT DISTINCT from_asset FROM transactions
        UNION
        SELECT DISTINCT to_asset FROM transactions
        """
    )
    tx_assets = [row[0] for row in cur.fetchall() if row[0]]
    conn.close()
    all_assets = sorted(set(assets + tx_assets))
    if not include_usd:
        all_assets = [a for a in all_assets if a != "USD"]
    return all_assets


def add_new_asset_if_needed(symbol, db_path=None):
    if not symbol or symbol == "USD":
        return
    sym = str(symbol).strip().upper()
    conn = get_connection(db_path)
    cur = conn.cursor()
    cur.execute(
        "INSERT OR IGNORE INTO assets (symbol, name, asset_type, unit) VALUES (?, ?, 'crypto', 'units')",
        (sym, sym),
    )
    cur.execute("INSERT OR IGNORE INTO prices (symbol, current_price_usd) VALUES (?, 0)", (sym,))
    conn.commit()
    conn.close()


def _fetch_transactions_asc(db_path=None):
    conn = get_connection(db_path)
    rows = conn.execute("SELECT * FROM transactions ORDER BY timestamp ASC, id ASC").fetchall()
    conn.close()
    return [dict(r) for r in rows]


def compute_portfolio(db_path=None):
    """
    Process all transactions chronologically:
    - Current holdings with average cost basis (cost follows swaps)
    - Total realized P/L from sells
    Returns: (holdings dict, realized_pnl float, total_txns_count int)
    """
    rows = _fetch_transactions_asc(db_path)
    if not rows:
        return {}, 0.0, 0

    holdings = defaultdict(lambda: {"qty": 0.0, "cost_basis": 0.0})
    realized_pnl = 0.0

    for row in rows:
        txn_type = row["txn_type"]
        from_asset = row["from_asset"] or None
        to_asset = row["to_asset"] or None
        from_amt = float(row["from_amount"] or 0)
        to_amt = float(row["to_amount"] or 0)
        fee_usd = float(row["fee_usd"] or 0)

        if txn_type in ("Buy", "Buy with USD"):
            if to_asset not in holdings:
                holdings[to_asset] = {"qty": 0.0, "cost_basis": 0.0}
            holdings[to_asset]["qty"] += to_amt
            holdings[to_asset]["cost_basis"] += from_amt + fee_usd

        elif txn_type in ("Sell", "Sell for USD"):
            if from_asset in holdings and holdings[from_asset]["qty"] > 1e-12:
                cb_per_unit = holdings[from_asset]["cost_basis"] / holdings[from_asset]["qty"]
                cost_removed = cb_per_unit * from_amt
                holdings[from_asset]["qty"] -= from_amt
                holdings[from_asset]["cost_basis"] -= cost_removed
                realized_pnl += (to_amt - cost_removed) - fee_usd

        elif txn_type in ("Swap", "Swap between assets"):
            cost_transferred = 0.0
            if from_asset in holdings and holdings[from_asset]["qty"] > 1e-12:
                cb_per_unit = holdings[from_asset]["cost_basis"] / holdings[from_asset]["qty"]
                cost_transferred = cb_per_unit * from_amt
                holdings[from_asset]["qty"] -= from_amt
                holdings[from_asset]["cost_basis"] -= cost_transferred

            if to_asset not in holdings:
                holdings[to_asset] = {"qty": 0.0, "cost_basis": 0.0}
            holdings[to_asset]["qty"] += to_amt
            holdings[to_asset]["cost_basis"] += cost_transferred + fee_usd

        elif txn_type in ("Spend", "Deposit / Airdrop / Receive"):
            if from_asset and from_amt > 0:
                if from_asset in holdings and holdings[from_asset]["qty"] > 1e-12:
                    cb_per_unit = holdings[from_asset]["cost_basis"] / holdings[from_asset]["qty"]
                    cost_removed = cb_per_unit * from_amt
                    holdings[from_asset]["qty"] -= from_amt
                    holdings[from_asset]["cost_basis"] -= cost_removed
            elif from_asset is None and to_asset:
                if to_asset not in holdings:
                    holdings[to_asset] = {"qty": 0.0, "cost_basis": 0.0}
                holdings[to_asset]["qty"] += to_amt
                holdings[to_asset]["cost_basis"] += fee_usd

    holdings = {k: v for k, v in holdings.items() if v["qty"] > 1e-9}
    return dict(holdings), realized_pnl, len(rows)


def compute_timeline(db_path=None):
    """
    Build daily capital-flow timeline from real immutable transactions:
    - date (YYYY-MM-DD)
    - net_fiat_out (cumulative USD buys minus USD sells)
    - carried_cost_basis (total active cost basis after that day's txns)
    - realized_pnl (cumulative realized P/L)
    - events (short list of what happened on that date)
    """
    rows = _fetch_transactions_asc(db_path)
    if not rows:
        return []

    holdings = defaultdict(lambda: {"qty": 0.0, "cost_basis": 0.0})
    realized_pnl = 0.0
    net_fiat_out = 0.0
    by_day = {}

    for row in rows:
        ts = str(row["timestamp"] or "")
        day = ts[:10] if len(ts) >= 10 else "unknown"
        txn_type = row["txn_type"]
        from_asset = row["from_asset"] or None
        to_asset = row["to_asset"] or None
        from_amt = float(row["from_amount"] or 0)
        to_amt = float(row["to_amount"] or 0)
        fee_usd = float(row["fee_usd"] or 0)

        label = txn_type
        if txn_type in ("Buy", "Buy with USD"):
            holdings[to_asset]["qty"] += to_amt
            holdings[to_asset]["cost_basis"] += from_amt + fee_usd
            if from_asset == "USD":
                net_fiat_out += from_amt
            label = f"Buy {to_asset} (${from_amt:,.0f})"

        elif txn_type in ("Sell", "Sell for USD"):
            if from_asset in holdings and holdings[from_asset]["qty"] > 1e-12:
                cb_per_unit = holdings[from_asset]["cost_basis"] / holdings[from_asset]["qty"]
                cost_removed = cb_per_unit * from_amt
                holdings[from_asset]["qty"] -= from_amt
                holdings[from_asset]["cost_basis"] -= cost_removed
                realized_pnl += (to_amt - cost_removed) - fee_usd
            if to_asset == "USD":
                net_fiat_out -= to_amt
            label = f"Sell {from_asset} (${to_amt:,.0f})"

        elif txn_type in ("Swap", "Swap between assets"):
            cost_transferred = 0.0
            if from_asset in holdings and holdings[from_asset]["qty"] > 1e-12:
                cb_per_unit = holdings[from_asset]["cost_basis"] / holdings[from_asset]["qty"]
                cost_transferred = cb_per_unit * from_amt
                holdings[from_asset]["qty"] -= from_amt
                holdings[from_asset]["cost_basis"] -= cost_transferred
            holdings[to_asset]["qty"] += to_amt
            holdings[to_asset]["cost_basis"] += cost_transferred + fee_usd
            label = f"Swap {from_asset}→{to_asset}"

        elif txn_type in ("Spend", "Deposit / Airdrop / Receive"):
            if from_asset and from_amt > 0:
                if from_asset in holdings and holdings[from_asset]["qty"] > 1e-12:
                    cb_per_unit = holdings[from_asset]["cost_basis"] / holdings[from_asset]["qty"]
                    cost_removed = cb_per_unit * from_amt
                    holdings[from_asset]["qty"] -= from_amt
                    holdings[from_asset]["cost_basis"] -= cost_removed
                label = f"Spend {from_asset}"
            elif from_asset is None and to_asset:
                holdings[to_asset]["qty"] += to_amt
                holdings[to_asset]["cost_basis"] += fee_usd
                label = f"Deposit {to_asset}"

        active_cost = sum(v["cost_basis"] for v in holdings.values() if v["qty"] > 1e-9)
        entry = by_day.get(day)
        if entry is None:
            entry = {
                "date": day,
                "net_fiat_out": net_fiat_out,
                "carried_cost_basis": active_cost,
                "realized_pnl": realized_pnl,
                "events": [label],
                "txn_count": 1,
            }
            by_day[day] = entry
        else:
            entry["net_fiat_out"] = net_fiat_out
            entry["carried_cost_basis"] = active_cost
            entry["realized_pnl"] = realized_pnl
            entry["events"].append(label)
            entry["txn_count"] += 1

    return [by_day[d] for d in sorted(by_day.keys())]


def get_fiat_totals(db_path=None):
    conn = get_connection(db_path)
    buys = conn.execute(
        "SELECT COALESCE(SUM(from_amount), 0) FROM transactions WHERE (txn_type LIKE 'Buy%' OR txn_type='Buy') AND from_asset='USD'"
    ).fetchone()[0]
    sells = conn.execute(
        "SELECT COALESCE(SUM(to_amount), 0) FROM transactions WHERE (txn_type LIKE 'Sell%' OR txn_type='Sell') AND to_asset='USD'"
    ).fetchone()[0]
    conn.close()
    return float(buys or 0.0), float(sells or 0.0), float((buys or 0.0) - (sells or 0.0))


def get_manual_prices(db_path=None):
    conn = get_connection(db_path)
    rows = conn.execute("SELECT symbol, current_price_usd FROM prices").fetchall()
    conn.close()
    return {r["symbol"]: float(r["current_price_usd"] or 0.0) for r in rows}


def get_all_price_rows(db_path=None):
    conn = get_connection(db_path)
    rows = conn.execute(
        """
        SELECT p.symbol, p.current_price_usd, p.updated_at,
               COALESCE(a.name, p.symbol) AS name,
               COALESCE(a.asset_type, 'crypto') AS asset_type,
               COALESCE(a.unit, 'units') AS unit
        FROM prices p
        LEFT JOIN assets a ON a.symbol = p.symbol
        ORDER BY p.symbol
        """
    ).fetchall()
    conn.close()
    out = []
    for r in rows:
        d = dict(r)
        d["has_live_feed"] = d["symbol"] in COINGECKO_IDS
        out.append(d)
    return out


def persist_prices_to_db(price_map, db_path=None):
    if not price_map:
        return
    conn = get_connection(db_path)
    cur = conn.cursor()
    now = datetime.now().isoformat()
    for sym, px in price_map.items():
        s = str(sym).strip().upper()
        val = float(px)
        cur.execute(
            "INSERT OR IGNORE INTO prices (symbol, current_price_usd, updated_at) VALUES (?, ?, ?)",
            (s, val, now),
        )
        cur.execute(
            "UPDATE prices SET current_price_usd = ?, updated_at = ? WHERE symbol = ?",
            (val, now, s),
        )
    conn.commit()
    conn.close()


def prices_last_updated(symbols, db_path=None):
    if not symbols:
        return None
    conn = get_connection(db_path)
    placeholders = ",".join("?" * len(symbols))
    row = conn.execute(
        f"SELECT MAX(updated_at) FROM prices WHERE symbol IN ({placeholders})",
        list(symbols),
    ).fetchone()
    conn.close()
    if not row or not row[0]:
        return None
    try:
        dt = datetime.fromisoformat(str(row[0]).replace("Z", "+00:00"))
        return dt.strftime("%I:%M %p").lstrip("0")
    except ValueError:
        return str(row[0])[:19]


def fetch_coingecko_market(symbols, bypass_cache=False):
    symbols_key = tuple(sorted(set(symbols)))
    now = time.time()
    if not bypass_cache:
        with _MARKET_CACHE_LOCK:
            if (
                _MARKET_CACHE["symbols"] == symbols_key
                and (now - _MARKET_CACHE["ts"]) < MARKET_CACHE_TTL
                and _MARKET_CACHE["prices"]
            ):
                return dict(_MARKET_CACHE["prices"]), dict(_MARKET_CACHE["changes"])

    id_by_symbol = {s: COINGECKO_IDS[s] for s in symbols_key if s in COINGECKO_IDS}
    if not id_by_symbol:
        return {}, {}

    ids = ",".join(sorted(set(id_by_symbol.values())))
    qs = urllib.parse.urlencode({"ids": ids, "vs_currencies": "usd", "include_24hr_change": "true"})
    url = f"https://api.coingecko.com/api/v3/simple/price?{qs}"
    req = urllib.request.Request(url, headers={"Accept": "application/json", "User-Agent": "tablesalt/2.0"})
    try:
        with urllib.request.urlopen(req, timeout=12) as resp:
            payload = json.loads(resp.read().decode("utf-8"))
    except (urllib.error.URLError, urllib.error.HTTPError, json.JSONDecodeError, TimeoutError, OSError):
        return {}, {}

    id_to_symbol = {cid: sym for sym, cid in id_by_symbol.items()}
    prices = {}
    changes = {}
    for cid, row in payload.items():
        sym = id_to_symbol.get(cid)
        if not sym or not isinstance(row, dict):
            continue
        if row.get("usd") is not None:
            prices[sym] = float(row["usd"])
        if row.get("usd_24h_change") is not None:
            changes[sym] = float(row["usd_24h_change"])

    if prices:
        with _MARKET_CACHE_LOCK:
            _MARKET_CACHE["ts"] = now
            _MARKET_CACHE["symbols"] = symbols_key
            _MARKET_CACHE["prices"] = dict(prices)
            _MARKET_CACHE["changes"] = dict(changes)

    return prices, changes


def fetch_one_price(symbol):
    cid = COINGECKO_IDS.get(symbol)
    if not cid:
        return None
    qs = urllib.parse.urlencode({"ids": cid, "vs_currencies": "usd", "include_24hr_change": "true"})
    url = f"https://api.coingecko.com/api/v3/simple/price?{qs}"
    req = urllib.request.Request(url, headers={"Accept": "application/json", "User-Agent": "tablesalt/2.0"})
    try:
        with urllib.request.urlopen(req, timeout=12) as resp:
            payload = json.loads(resp.read().decode("utf-8"))
        row = payload.get(cid)
        if isinstance(row, dict) and row.get("usd") is not None:
            ch = row.get("usd_24h_change")
            return float(row["usd"]), (float(ch) if ch is not None else None)
    except (urllib.error.URLError, urllib.error.HTTPError, json.JSONDecodeError, TimeoutError, ValueError, OSError):
        return None
    return None


def resolve_market_prices(symbols, fetch_live=True, bypass_cache=False, force_symbols=None, db_path=None):
    manual = get_manual_prices(db_path=db_path)
    live, changes = {}, {}
    if force_symbols:
        for sym in sorted(force_symbols):
            res = fetch_one_price(sym)
            if res:
                px, ch = res
                live[sym] = px
                if ch is not None:
                    changes[sym] = ch
        # Merge cached 24h changes for other symbols so UI keeps day-change context
        with _MARKET_CACHE_LOCK:
            for s, ch in _MARKET_CACHE["changes"].items():
                if s not in changes:
                    changes[s] = ch
            for s, px in live.items():
                _MARKET_CACHE["prices"][s] = px
                if s in changes:
                    _MARKET_CACHE["changes"][s] = changes[s]
    elif fetch_live:
        live, changes = fetch_coingecko_market(symbols, bypass_cache=bypass_cache)
    else:
        with _MARKET_CACHE_LOCK:
            changes = dict(_MARKET_CACHE["changes"])

    if live:
        persist_prices_to_db(live, db_path=db_path)

    prices = dict(manual)
    for sym, px in live.items():
        prices[sym] = px
    for sym in symbols:
        if sym not in prices:
            prices[sym] = float(manual.get(sym, 0.0) or 0.0)
    return prices, changes, sorted(live.keys())


def portfolio_day_pnl(holdings, prices, changes_24h):
    total_now = 0.0
    total_then = 0.0
    for sym, h in holdings.items():
        p = prices.get(sym, 0.0) or 0.0
        q = h["qty"]
        total_now += q * p
        ch = changes_24h.get(sym)
        if p > 0 and ch is not None and (1.0 + ch / 100.0) > 1e-6:
            total_then += q * p / (1.0 + ch / 100.0)
        else:
            total_then += q * p
    day_usd = total_now - total_then
    day_pct = (day_usd / total_then * 100.0) if total_then > 1e-9 else 0.0
    return day_usd, day_pct


def insert_transaction(txn_type, from_asset, from_amt, to_asset, to_amt, fee_usd=0.0, notes="", ts=None, db_path=None):
    if ts is None or not str(ts).strip():
        ts = datetime.now().isoformat(sep=" ")
    from_sym = str(from_asset).strip().upper() if from_asset else None
    to_sym = str(to_asset).strip().upper() if to_asset else None

    conn = get_connection(db_path)
    cur = conn.cursor()
    cur.execute(
        """
        INSERT INTO transactions
        (timestamp, txn_type, from_asset, from_amount, to_asset, to_amount, fee_usd, notes)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        """,
        (ts, txn_type, from_sym, float(from_amt or 0.0), to_sym, float(to_amt or 0.0), float(fee_usd or 0.0), (notes or "").strip()),
    )
    new_id = cur.lastrowid
    conn.commit()
    conn.close()
    add_new_asset_if_needed(from_sym, db_path=db_path)
    add_new_asset_if_needed(to_sym, db_path=db_path)
    return new_id


def get_transactions(limit=500, asset=None, txn_type=None, db_path=None):
    conn = get_connection(db_path)
    clauses = []
    params = []
    if asset:
        a = asset.strip().upper()
        clauses.append("(from_asset = ? OR to_asset = ?)")
        params.extend([a, a])
    if txn_type and txn_type != "All":
        clauses.append("txn_type LIKE ?")
        params.append(f"{txn_type}%")
    where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
    sql = f"""
        SELECT id, timestamp, txn_type, from_asset, from_amount, to_asset, to_amount, fee_usd, notes
        FROM transactions
        {where}
        ORDER BY timestamp DESC, id DESC
        LIMIT ?
    """
    params.append(int(limit))
    rows = conn.execute(sql, params).fetchall()
    conn.close()
    return [dict(r) for r in rows]


def export_transactions_csv(db_path=None):
    rows = get_transactions(limit=100000, db_path=db_path)
    buf = io.StringIO()
    cols = ["id", "timestamp", "txn_type", "from_asset", "from_amount", "to_asset", "to_amount", "fee_usd", "notes"]
    writer = csv.DictWriter(buf, fieldnames=cols)
    writer.writeheader()
    for r in rows:
        writer.writerow({k: r.get(k, "") for k in cols})
    return buf.getvalue()


def build_portfolio_snapshot(fetch_live=True, bypass_cache=False, force_symbols=None, db_path=None):
    holdings, realized_pnl, txn_count = compute_portfolio(db_path=db_path)
    held_symbols = sorted(holdings.keys())
    prices, changes_24h, live_symbols = resolve_market_prices(
        held_symbols,
        fetch_live=fetch_live,
        bypass_cache=bypass_cache,
        force_symbols=force_symbols,
        db_path=db_path,
    )
    meta = get_asset_metadata(db_path=db_path)
    fiat_buys, fiat_sells, net_fiat_out = get_fiat_totals(db_path=db_path)
    last_updated = prices_last_updated(held_symbols, db_path=db_path)

    total_cost = sum(h["cost_basis"] for h in holdings.values())
    total_value = sum(h["qty"] * prices.get(sym, 0.0) for sym, h in holdings.items())
    unrealized_pnl = total_value - total_cost
    unrealized_pct = (unrealized_pnl / total_cost * 100.0) if total_cost > 1e-9 else 0.0
    day_pnl, day_pct = portfolio_day_pnl(holdings, prices, changes_24h) if holdings else (0.0, 0.0)

    items = []
    for sym, h in holdings.items():
        px = float(prices.get(sym, 0.0) or 0.0)
        qty = float(h["qty"])
        cost = float(h["cost_basis"])
        val = qty * px
        pnl = val - cost
        pnl_pct = (pnl / cost * 100.0) if cost > 1e-9 else 0.0
        avg_cost = (cost / qty) if qty > 1e-12 else 0.0
        share = (val / total_value * 100.0) if total_value > 1e-9 else 0.0
        m = meta.get(sym, {})
        items.append(
            {
                "symbol": sym,
                "name": m.get("name") or sym,
                "asset_type": m.get("asset_type") or "crypto",
                "unit": m.get("unit") or sym,
                "notes": m.get("notes") or "",
                "qty": qty,
                "price": px,
                "change_24h": changes_24h.get(sym),
                "avg_cost": avg_cost,
                "cost_basis": cost,
                "value": val,
                "unrealized_pnl": pnl,
                "unrealized_pct": pnl_pct,
                "share_pct": share,
                "is_live": sym in live_symbols,
                "has_live_feed": sym in COINGECKO_IDS,
            }
        )

    items.sort(key=lambda x: x["value"], reverse=True)

    return {
        "summary": {
            "portfolio_value": total_value,
            "total_cost_basis": total_cost,
            "unrealized_pnl": unrealized_pnl,
            "unrealized_pct": unrealized_pct,
            "realized_pnl": realized_pnl,
            "day_pnl": day_pnl,
            "day_pct": day_pct,
            "fiat_buys": fiat_buys,
            "fiat_sells": fiat_sells,
            "net_fiat_out": net_fiat_out,
            "txn_count": txn_count,
            "asset_count": len(items),
            "stack_multiple": (total_value / net_fiat_out) if net_fiat_out > 1e-9 else 0.0,
            "live_symbols": live_symbols,
            "last_updated": last_updated,
        },
        "holdings": items,
        "timeline": compute_timeline(db_path=db_path),
        "known_assets": get_known_assets(include_usd=False, db_path=db_path),
        "prices": get_all_price_rows(db_path=db_path),
    }
