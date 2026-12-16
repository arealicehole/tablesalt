#!/usr/bin/env python3
"""Export TableSalt web DB -> v1.4.0 native app JSON import format.

The new schema is USD-swap ledger (same as the web app):
  transactions(id, timestamp, txn_type, from_asset, from_amount, to_asset, to_amount, fee_usd, notes)

This matches DatabaseService.insertTransaction() exactly — no derived holdings table.
Holdings are replayed in Dart via computeHoldings(), mirroring app.py's compute_portfolio().
"""
import sqlite3
import json
from datetime import datetime

SRC = "/home/ice/tablesalt/cost_basis_tracker.db"
DST = "/srv/apps/tablesalt-apk/TableSalt-v1.4-export.json"


def normalize_ts(ts):
    """Convert 'YYYY-MM-DD HH:MM[:SS]' to ISO-8601 UTC for consistent TEXT ordering."""
    s = str(ts).strip()
    # Already has timezone marker — leave as-is.
    if "T" in s and ("Z" in s or "+" in s):
        return s.replace("T", " ").rstrip("Z")
    
    # Naive local timestamp without seconds ('2026-12-07 21:53') -> pad to full format.
    try:
        from datetime import datetime

        for fmt in ("%Y-%m-%d %H:%M:%S.%f", "%Y-%m-%d %H:%M:%S", "%Y-%m-%d %H:%M"):
            try:
                dt = datetime.strptime(s, fmt)
                # Keep it naive (no TZ conversion) to match Dart _fmtLocal output.
                return dt.strftime("%Y-%m-%d %H:%M:%S")
            except ValueError:
                continue
    except Exception:
        pass
    
    # Fallback: already correct format? Just return stripped.
    return s


conn = sqlite3.connect(SRC)
cur = conn.execute("SELECT * FROM transactions ORDER BY id ASC")
cols = [d[0] for d in cur.description]
txns = []

for row in cur.fetchall():
    d = dict(zip(cols, row))
    txns.append({
        "timestamp": normalize_ts(d["timestamp"]),
        "txn_type": d["txn_type"],
        "from_asset": d.get("from_asset"),
        "from_amount": float(d.get("from_amount") or 0),
        "to_asset": d.get("to_asset"),
        "to_amount": float(d.get("to_amount") or 0),
        "fee_usd": float(d.get("fee_usd") or 0),
        "notes": str(d.get("notes") or "").strip(),
    })

payload = {
    "app": "TableSalt",
    "exported_at_utc": datetime.now().isoformat() + "Z",
    "transactions": txns,
}

with open(DST, "w") as f:
    json.dump(payload, f, indent=2)

print(f"Wrote {DST}")
print(f"  transactions: {len(txns)}")
for t in txns[:5]:
    print(f"    [{t['txn_type']:24}] from={t['from_asset'] or 'NULL':6} {t['from_amount']:.4f}, to={t['to_asset'] or 'NULL':6} {t['to_amount']:.8f}")
