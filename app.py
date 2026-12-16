#!/usr/bin/env python3
"""
Cost Basis Tracker - Simple personal tracker for crypto, tokens, precious metals & more.
Tracks buys, swaps, sells with automatic cost basis transfer across trades.
Evolves with you: start simple, add features as needed.

Run with: streamlit run app.py
"""

import streamlit as st
import sqlite3
import pandas as pd
from datetime import datetime, date, time
from collections import defaultdict
import base64
import json
import os
import urllib.error
import urllib.parse
import urllib.request
import altair as alt

try:
    import ai_parser
except ImportError:
    ai_parser = None

DB_PATH = "cost_basis_tracker.db"

# CoinGecko simple/price ids (https://api.coingecko.com/api/v3/coins/list)
COINGECKO_IDS = {
    "ADA": "cardano",
    "IAG": "iagon",
    "DASH": "dash",
    "AKT": "akash-network",
    "BTC": "bitcoin",
    "ETH": "ethereum",
    "USDC": "usd-coin",
    "GOLD": "gold",  # may fail on free tier; manual override still works
    "SILVER": "silver",
    "ZEC": "zcash",
    "XMR": "monero",
}

def get_connection():
    """Get SQLite connection. Safe for Streamlit reruns."""
    conn = sqlite3.connect(DB_PATH, check_same_thread=False)
    conn.row_factory = sqlite3.Row
    return conn

def init_db():
    """Initialize database tables and default assets."""
    conn = get_connection()
    cur = conn.cursor()
    
    # Transactions log - immutable history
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
    
    # Current prices for valuation (manual update for now)
    cur.execute("""
        CREATE TABLE IF NOT EXISTS prices (
            symbol TEXT PRIMARY KEY,
            current_price_usd REAL DEFAULT 0,
            updated_at TEXT
        )
    """)
    
    # Asset metadata
    cur.execute("""
        CREATE TABLE IF NOT EXISTS assets (
            symbol TEXT PRIMARY KEY,
            name TEXT,
            asset_type TEXT DEFAULT 'crypto',
            unit TEXT DEFAULT 'units',
            notes TEXT
        )
    """)
    
    # Default assets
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
    
    for sym, name, atype, unit, notes in defaults:
        cur.execute("""
            INSERT OR IGNORE INTO assets (symbol, name, asset_type, unit, notes)
            VALUES (?, ?, ?, ?, ?)
        """, (sym, name, atype, unit, notes))
        if sym != "USD":
            cur.execute("""
                INSERT OR IGNORE INTO prices (symbol, current_price_usd, updated_at)
                VALUES (?, 0, ?)
            """, (sym, datetime.now().isoformat()))
    
    conn.commit()
    conn.close()

def get_known_assets(include_usd=False):
    """Get list of known asset symbols from assets table + any used in txns."""
    conn = get_connection()
    cur = conn.cursor()
    
    cur.execute("SELECT symbol FROM assets ORDER BY symbol")
    assets = [row[0] for row in cur.fetchall()]
    
    # Also pull any assets that appear in transactions but not yet in assets table
    cur.execute("""
        SELECT DISTINCT from_asset FROM transactions 
        UNION 
        SELECT DISTINCT to_asset FROM transactions
    """)
    tx_assets = [row[0] for row in cur.fetchall() if row[0]]
    
    all_assets = sorted(set(assets + tx_assets))
    
    if not include_usd:
        all_assets = [a for a in all_assets if a != "USD"]
    
    conn.close()
    return all_assets

def add_new_asset_if_needed(symbol):
    """Auto-register new asset symbols when used in transactions."""
    if not symbol or symbol == "USD":
        return
    conn = get_connection()
    cur = conn.cursor()
    cur.execute("INSERT OR IGNORE INTO assets (symbol, name, asset_type, unit) VALUES (?, ?, 'crypto', 'units')", 
                (symbol, symbol))
    cur.execute("INSERT OR IGNORE INTO prices (symbol, current_price_usd) VALUES (?, 0)", (symbol,))
    conn.commit()
    conn.close()

def compute_portfolio():
    """
    Process all transactions in chronological order and compute:
    - Current holdings with average cost basis (cost follows swaps)
    - Total realized P/L from sells
    Returns: holdings dict, realized_pnl, total_txns_count
    """
    conn = get_connection()
    df = pd.read_sql_query(
        "SELECT * FROM transactions ORDER BY timestamp ASC, id ASC", 
        conn
    )
    conn.close()
    
    if df.empty:
        return {}, 0.0, 0
    
    holdings = defaultdict(lambda: {"qty": 0.0, "cost_basis": 0.0})
    realized_pnl = 0.0
    
    for _, row in df.iterrows():
        txn_type = row["txn_type"]
        from_asset = row["from_asset"] if pd.notna(row["from_asset"]) else None
        to_asset = row["to_asset"] if pd.notna(row["to_asset"]) else None
        from_amt = float(row["from_amount"] or 0)
        to_amt = float(row["to_amount"] or 0)
        fee_usd = float(row["fee_usd"] or 0)
        
        # Branch strictly on the chosen transaction type (no asset-based inference)
        if txn_type in ("Buy", "Buy with USD"):
            # Buy: fiat (or cost) in -> receive asset. Add full cost basis to received.
            if to_asset not in holdings:
                holdings[to_asset] = {"qty": 0.0, "cost_basis": 0.0}
            holdings[to_asset]["qty"] += to_amt
            holdings[to_asset]["cost_basis"] += from_amt + fee_usd

        elif txn_type in ("Sell", "Sell for USD"):
            # Sell: asset -> fiat. Reduce holdings and realize P/L.
            if from_asset in holdings and holdings[from_asset]["qty"] > 1e-12:
                cb_per_unit = holdings[from_asset]["cost_basis"] / holdings[from_asset]["qty"]
                cost_removed = cb_per_unit * from_amt
                holdings[from_asset]["qty"] -= from_amt
                holdings[from_asset]["cost_basis"] -= cost_removed
                realized_pnl += (to_amt - cost_removed) - fee_usd

        elif txn_type in ("Swap", "Swap between assets"):
            # Swap: asset -> asset. Always transfer cost basis (even if partial/zero).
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
            # Spend: use asset for something (no fiat received). Reduce holdings + cost.
            # Different from Sell: no realized P/L booked (it's consumption/expense).
            if from_asset and from_amt > 0:
                if from_asset in holdings and holdings[from_asset]["qty"] > 1e-12:
                    cb_per_unit = holdings[from_asset]["cost_basis"] / holdings[from_asset]["qty"]
                    cost_removed = cb_per_unit * from_amt
                    holdings[from_asset]["qty"] -= from_amt
                    holdings[from_asset]["cost_basis"] -= cost_removed
            # Keep old deposit behavior for any legacy "Deposit" rows (add with 0 cost)
            elif from_asset is None and to_asset:
                if to_asset not in holdings:
                    holdings[to_asset] = {"qty": 0.0, "cost_basis": 0.0}
                holdings[to_asset]["qty"] += to_amt
                holdings[to_asset]["cost_basis"] += fee_usd
    
    # Remove dust / zero holdings
    holdings = {k: v for k, v in holdings.items() if v["qty"] > 1e-9}
    
    return dict(holdings), realized_pnl, len(df)

def get_manual_prices():
    """Prices last saved in SQLite (manual overrides + last CoinGecko sync)."""
    conn = get_connection()
    df = pd.read_sql_query("SELECT symbol, current_price_usd FROM prices", conn)
    conn.close()
    return dict(zip(df["symbol"], df["current_price_usd"]))

@st.cache_data(ttl=90, show_spinner=False)
def fetch_coingecko_market(symbols_key: tuple):
    """Return (usd_prices, pct_24h_changes) for known symbols. symbols_key must be sorted tuple for cache."""
    symbols = list(symbols_key)
    id_by_symbol = {s: COINGECKO_IDS[s] for s in symbols if s in COINGECKO_IDS}
    if not id_by_symbol:
        return {}, {}

    ids = ",".join(sorted(set(id_by_symbol.values())))
    qs = urllib.parse.urlencode(
        {
            "ids": ids,
            "vs_currencies": "usd",
            "include_24hr_change": "true",
        }
    )
    url = f"https://api.coingecko.com/api/v3/simple/price?{qs}"
    req = urllib.request.Request(url, headers={"Accept": "application/json", "User-Agent": "tablesalt/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            payload = json.loads(resp.read().decode())
    except (urllib.error.URLError, urllib.error.HTTPError, json.JSONDecodeError, TimeoutError):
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
    return prices, changes

def persist_prices_to_db(price_map: dict):
    if not price_map:
        return
    conn = get_connection()
    cur = conn.cursor()
    now = datetime.now().isoformat()
    for sym, px in price_map.items():
        cur.execute(
            "INSERT OR IGNORE INTO prices (symbol, current_price_usd, updated_at) VALUES (?, ?, ?)",
            (sym, px, now),
        )
        cur.execute(
            "UPDATE prices SET current_price_usd = ?, updated_at = ? WHERE symbol = ?",
            (float(px), now, sym),
        )
    conn.commit()
    conn.close()

def prices_last_updated(symbols):
    """Human-readable time of last saved price row for held assets."""
    if not symbols:
        return None
    conn = get_connection()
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

def fetch_one_price(symbol):
    """Direct, uncached live fetch for a single symbol. Returns (usd, change_24h) or None."""
    cid = COINGECKO_IDS.get(symbol)
    if not cid:
        return None
    qs = urllib.parse.urlencode({
        "ids": cid, "vs_currencies": "usd", "include_24hr_change": "true",
    })
    url = f"https://api.coingecko.com/api/v3/simple/price?{qs}"
    req = urllib.request.Request(url, headers={"Accept": "application/json", "User-Agent": "tablesalt/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            payload = json.loads(resp.read().decode())
        row = payload.get(cid)
        if isinstance(row, dict):
            usd = row.get("usd")
            if usd is None:
                return None
            ch = row.get("usd_24h_change")
            return float(usd), (float(ch) if ch is not None else None)
    except (urllib.error.URLError, urllib.error.HTTPError, json.JSONDecodeError, TimeoutError, ValueError):
        return None
    return None


def resolve_market_prices(symbols, force_symbols=None):
    """
    Live CoinGecko USD for mapped symbols; DB/manual fallback for the rest.
    force_symbols (set) bypasses the cache and refreshes just those symbols.
    Returns prices dict, 24h % change dict, set of symbols priced live this run.
    """
    manual = get_manual_prices()
    live, changes = {}, {}
    if force_symbols:
        for sym in sorted(force_symbols):
            res = fetch_one_price(sym)
            if res:
                px, ch = res
                live[sym] = px
                if ch is not None:
                    changes[sym] = ch
    else:
        live, changes = fetch_coingecko_market(tuple(sorted(set(symbols))))
    if live:
        persist_prices_to_db(live)

    prices = dict(manual)
    for sym, px in live.items():
        prices[sym] = px
    for sym in symbols:
        if sym not in prices:
            prices[sym] = float(manual.get(sym, 0.0) or 0.0)
    return prices, changes, set(live.keys())

def portfolio_day_pnl(holdings, prices, changes_24h):
    """Approximate USD P/L vs ~24h ago using CoinGecko token 24h % moves."""
    total_now = 0.0
    total_then = 0.0
    for sym, h in holdings.items():
        p = prices.get(sym, 0.0) or 0.0
        q = h["qty"]
        total_now += q * p
        ch = changes_24h.get(sym)
        if p > 0 and ch is not None:
            total_then += q * p / (1.0 + ch / 100.0)
        else:
            total_then += q * p
    return total_now - total_then

def get_prices():
    """Backward-compatible: manual/DB prices only."""
    return get_manual_prices()

def format_currency(val):
    if pd.isna(val) or val is None:
        return "$0.00"
    return f"${val:,.2f}"

def insert_transaction(txn_type, from_asset, from_amt, to_asset, to_amt, fee_usd=0.0, notes="", ts=None):
    """Persist one transaction and register any new assets."""
    if ts is None:
        ts = datetime.now().isoformat(sep=" ")
    conn = get_connection()
    cur = conn.cursor()
    cur.execute(
        """
        INSERT INTO transactions
        (timestamp, txn_type, from_asset, from_amount, to_asset, to_amount, fee_usd, notes)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        """,
        (ts, txn_type, from_asset, from_amt, to_asset, to_amt, fee_usd, (notes or "").strip()),
    )
    conn.commit()
    conn.close()
    add_new_asset_if_needed(from_asset)
    add_new_asset_if_needed(to_asset)

def asset_picker_options(holdings):
    known = get_known_assets(include_usd=False)
    held = sorted(holdings.keys()) if holdings else []
    return sorted(set(known + held))


# ---------------- UI ----------------

def inject_css():
    st.markdown("""
    <style>
    @import url('https://fonts.googleapis.com/css2?family=Sora:wght@400;600;700;800&family=JetBrains+Mono:wght@400;600&display=swap');
    html, body { background-color: #0d1117 !important; color: #f4f6fb !important; }
    html, body, [class*="st-"] { font-family: 'Sora', ui-sans-serif, system-ui, sans-serif; }
    .stApp { background-color: #0d1117 !important; color: #f4f6fb !important; }
    [data-testid="stAppViewContainer"] { background-color: #0d1117 !important; }
    [data-testid="stHeader"], [data-testid="stHeaderActionElements"], #MainMenu, [data-testid="stToolbar"] { visibility: hidden; height: 0; max-height: 0; overflow: hidden; }
    footer { visibility: hidden; }
    .block-container {
        padding: 1rem 0.85rem 2.5rem 0.85rem !important;
        max-width: 860px !important;
    }
    .block-container > div { gap: 0.55rem; }
    h1, h2, h3, h4 { font-weight: 700; letter-spacing: -0.02em; color: #f4f6fb; }
    .brand-kicker {
        font-size: 0.68rem; font-weight: 700; letter-spacing: 0.28em;
        color: #f0b429; text-transform: uppercase; margin-top: 0.4rem;
    }
    .brand-title {
        font-size: 1.9rem; font-weight: 800; letter-spacing: -0.03em; color: #ffffff;
        line-height: 1.05; margin: 0.1rem 0 0.1rem 0;
    }
    .brand-sub { color: #8b93a8; font-size: 0.85rem; margin-bottom: 0.9rem; }
    .metric-card {
        background: linear-gradient(160deg, rgba(240,180,41,0.10), rgba(255,255,255,0.04) 55%);
        border: 1px solid rgba(240,180,41,0.25);
        border-radius: 16px; padding: 0.85rem 0.9rem 0.75rem 0.9rem;
        min-height: 96px;
    }
    .metric-card .lbl { font-size: 0.62rem; text-transform: uppercase; letter-spacing: 0.14em; color: #8b93a8; font-weight: 700; }
    .metric-card .val { font-size: 1.35rem; font-weight: 800; letter-spacing: -0.02em; color: #ffffff; margin-top: 0.35rem; font-variant-numeric: tabular-nums; }
    .metric-card .sub { font-size: 0.72rem; margin-top: 0.3rem; font-variant-numeric: tabular-nums; }
    .pos { color: #34d399; } .neg { color: #f87171; }
    .asset-card {
        background: rgba(255,255,255,0.045); border: 1px solid #232c40;
        border-radius: 16px; padding: 0.75rem 0.85rem; margin-bottom: 0.6rem;
    }
    .asset-top { display:flex; align-items:center; justify-content:space-between; }
    .asset-sym { font-size: 1.12rem; font-weight: 800; letter-spacing: -0.01em; color: #ffffff; }
    .asset-px { font-size: 0.78rem; color: #8b93a8; font-family: 'JetBrains Mono', monospace; }
    .asset-val { font-size: 1.3rem; font-weight: 800; color: #ffffff; font-variant-numeric: tabular-nums; }
    .asset-cost { font-size: 0.72rem; color: #8b93a8; font-variant-numeric: tabular-nums; }
    .sect-title { font-size: 0.68rem; text-transform: uppercase; letter-spacing: 0.18em; color: #f0b429; font-weight: 700; margin: 0.9rem 0 0.25rem 0; }
    .note { color: #8b93a8; font-size: 0.8rem; }
    div[data-testid="stMetric"] { background: transparent; border: none; padding: 0; }
    div[data-testid="stMetricLabel"] p { color: #8b93a8 !important; font-size: 0.6rem !important; text-transform: uppercase; letter-spacing: 0.12em; font-weight: 700;}
    div[data-testid="stMetricValue"] { color: #ffffff !important; font-weight: 800; font-size: 1.35rem !important; letter-spacing: -0.02em;}
    div[data-testid="stMetricDelta"] { font-weight: 600 !important; }
    .stButton > button { border-radius: 12px; font-weight: 700; border: 1px solid #2a3450; background: rgba(255,255,255,0.05); color: #f4f6fb; padding: 0.55rem 0.5rem; }
    .stButton > button:hover { border-color: #f0b429; color: #f0b429; }
    .stButton > button[kind="primary"] { background: #f0b429; color: #14110a; border: none; }
    .stButton > button[kind="primary"]:hover { background: #ffcf5e; color: #14110a; }
    .stRadio > div { gap: 0.35rem; }
    .stRadio label { background: rgba(255,255,255,0.04); border: 1px solid #232c40; border-radius: 10px; padding: 0.35rem 0.6rem; font-size: 0.78rem; font-weight: 600; color: #c9d0e2; }
    .stExpander { background: rgba(255,255,255,0.03); border: 1px solid #232c40; border-radius: 14px; }
    .stExpander summary { font-weight: 700; color: #f4f6fb; }
    </style>
    """, unsafe_allow_html=True)

def metric_card(label, value, sub="", sub_class=""):
    st.markdown(f"""
    <div class="metric-card">
        <div class="lbl">{label}</div>
        <div class="val">{value}</div>
        <div class="sub {sub_class}">{sub}</div>
    </div>""", unsafe_allow_html=True)

def fmt_m(v, pos=True):
    sign = "+" if v >= 0 else "-"
    return f"{sign}${abs(v):,.2f}"

def main():
    st.set_page_config(
        page_title="Table Salt — Cost Basis",
        page_icon="🧂",
        layout="centered",
        initial_sidebar_state="collapsed",
    )
    inject_css()
    init_db()

    st.markdown("""
    <div class="brand-kicker">Table Salt</div>
    <div class="brand-title">Cost Basis Tracker</div>
    <div class="brand-sub">Buys · swaps · sells — cost basis travels with your bags.</div>
    """, unsafe_allow_html=True)

    holdings, realized_pnl, txn_count = compute_portfolio()
    held_symbols = sorted(holdings.keys())

    if st.session_state.pop("force_price_refresh", False):
        fetch_coingecko_market.clear()
    force_sym = st.session_state.pop("force_price_refresh_sym", None)
    force_symbols = {force_sym} if force_sym else None
    prices, changes_24h, live_symbols = resolve_market_prices(held_symbols, force_symbols=force_symbols)
    day_pnl = portfolio_day_pnl(holdings, prices, changes_24h) if holdings else 0.0
    last_px = prices_last_updated(held_symbols)

    conn = get_connection()
    fiat_buys = pd.read_sql(
        "SELECT SUM(from_amount) as s FROM transactions WHERE (txn_type LIKE 'Buy%' OR txn_type='Buy') AND from_asset='USD'",
        conn,
    ).iloc[0]["s"] or 0
    fiat_sells = pd.read_sql(
        "SELECT SUM(to_amount) as s FROM transactions WHERE (txn_type LIKE 'Sell%' OR txn_type='Sell') AND to_asset='USD'",
        conn,
    ).iloc[0]["s"] or 0
    conn.close()
    net_fiat_out = fiat_buys - fiat_sells

    # Header actions
    hdr = st.columns([1, 1])
    with hdr[1]:
        if st.button("🔄 Live prices", width='stretch', type="primary"):
            st.session_state.force_price_refresh = True
            st.rerun()

    if live_symbols:
        when = f" · saved {last_px}" if last_px else ""
        st.caption(f"Live via CoinGecko ({', '.join(sorted(live_symbols))}){when}")
    else:
        st.caption("Live prices unavailable — using last saved prices.")

    view_mode = st.radio(
        "View", ["Uncle Sam Buu (Fiat)", "Cypherpunk (Accumulation)"],
        horizontal=True, key="view_mode",
        help="Fiat: cost basis, net dollars out. Cypherpunk: USD as the debased token, focus on the bag.",
    )
    is_fiat = "Uncle Sam" in view_mode

    if not holdings:
        st.info("No holdings yet — record your first buy below.")
    else:
        total_cost = sum(h["cost_basis"] for h in holdings.values())
        portfolio_value = sum(h["qty"] * prices.get(sym, 0) for sym, h in holdings.items())
        unrealized = portfolio_value - total_cost

        # Hero cards
        st.markdown('<div class="sect-title">Portfolio</div>', unsafe_allow_html=True)
        r1c1, r1c2 = st.columns(2)
        with r1c1:
            metric_card("Portfolio value", f"${portfolio_value:,.2f}",
                        f"≈ ${day_pnl:+,.2f} today", "pos" if day_pnl >= 0 else "neg")
        with r1c2:
            metric_card("Unrealized P/L", f"${unrealized:+,.2f}",
                        f"cost basis ${total_cost:,.2f}", "pos" if unrealized >= 0 else "neg")
        r2c1, r2c2 = st.columns(2)
        with r2c1:
            metric_card("Realized P/L (sells)", f"${realized_pnl:+,.2f}")
        with r2c2:
            metric_card("Net fiat out", f"${net_fiat_out:,.2f}")

        # Allocation donut
        st.markdown('<div class="sect-title">Allocation</div>', unsafe_allow_html=True)
        alloc_rows = []
        for sym, h in holdings.items():
            val = h["qty"] * prices.get(sym, 0)
            if val > 0:
                alloc_rows.append({"asset": sym, "value": val})
        if alloc_rows:
            total_val = sum(r["value"] for r in alloc_rows)
            for r in alloc_rows:
                r["share"] = r["value"] / total_val
            donut = (
                alt.Chart(pd.DataFrame(alloc_rows))
                .mark_arc(innerRadius=55, outerRadius=100, cornerRadius=5)
                .encode(
                    theta=alt.Theta("share:Q", stack=True,
                                    title=""),
                    color=alt.Color("asset:N", scale=alt.Scale(scheme="set2"),
                                    legend=alt.Legend(orient="bottom", title="")),
                    tooltip=[alt.Tooltip("asset:N", title="Asset"),
                             alt.Tooltip("value:Q", title="Value", format="$,.2f"),
                             alt.Tooltip("share:Q", title="Share", format=".1%")],
                )
                .properties(height=230)
                .configure_view(stroke=None)
            )
            st.altair_chart(donut, width='stretch')

        # Value vs cost
        st.markdown('<div class="sect-title">Value vs cost</div>', unsafe_allow_html=True)
        vc_rows = []
        for sym, h in holdings.items():
            vc_rows.append({"asset": sym, "measure": "Value", "usd": h["qty"] * prices.get(sym, 0)})
            vc_rows.append({"asset": sym, "measure": "Cost basis", "usd": h["cost_basis"]})
        if vc_rows:
            vc_df = pd.DataFrame(vc_rows)
            bar = (
                alt.Chart(vc_df)
                .mark_bar(cornerRadius=4)
                .encode(
                    x=alt.X("asset:N", sort=None, title=""),
                    y=alt.Y("usd:Q", title="USD",
                            axis=alt.Axis(format="$,.0f", grid=True, gridColor="#232c40", labelColor="#8b93a8")),
                    color=alt.Color("measure:N", scale=alt.Scale(domain=["Value", "Cost basis"],
                                                                  range=["#f0b429", "#3b82f6"]),
                                    legend=alt.Legend(orient="bottom", title="")),
                    tooltip=[alt.Tooltip("asset:N"), alt.Tooltip("measure:N"),
                             alt.Tooltip("usd:Q", format="$,.2f")],
                )
                .properties(height=240)
                .configure_view(stroke=None)
                .configure_axis(labelColor="#8b93a8", domainColor="#232c40", tickColor="#232c40")
                .configure_legend(labelColor="#8b93a8", symbolLimit=0)
            )
            st.altair_chart(bar, width='stretch')

        # Asset cards
        st.markdown('<div class="sect-title">Holdings</div>', unsafe_allow_html=True)
        for sym in sorted(holdings.keys()):
            h = holdings[sym]
            p = prices.get(sym, 0.0)
            val = h["qty"] * p
            pnl = val - h["cost_basis"]
            ch = changes_24h.get(sym)
            avg_cost = h["cost_basis"] / h["qty"] if h["qty"] > 0 else 0
            pnl_cls = "pos" if pnl >= 0 else "neg"
            ch_txt = f"· 24h {ch:+.1f}%" if ch is not None else ""
            with st.container(border=True):
                col_l, col_r = st.columns([1.7, 1.3])
                with col_l:
                    st.markdown(f'<div class="asset-sym">{sym}</div>', unsafe_allow_html=True)
                    st.markdown(f'<div class="asset-px">${p:,.4f}/unit {ch_txt}</div>', unsafe_allow_html=True)
                    st.markdown(f'<div class="asset-cost">Qty {h["qty"]:.6f} · avg ${avg_cost:.4f}</div>', unsafe_allow_html=True)
                with col_r:
                    st.markdown(f'<div class="asset-val">${val:,.2f}</div>', unsafe_allow_html=True)
                    st.markdown(f'<div class="{pnl_cls}" style="font-size:0.78rem; font-weight:700;">{fmt_m(pnl)} vs cost</div>', unsafe_allow_html=True)
                if st.button(f"Refresh {sym}", key=f"refresh_{sym}", width='stretch'):
                    st.session_state.force_price_refresh_sym = sym
                    st.rerun()

    # Actions
    st.markdown('<div class="sect-title">Actions</div>', unsafe_allow_html=True)
    bc = st.columns(4)
    for idx, (label, action) in enumerate([("🛒 Buy", "Buy"), ("💰 Sell", "Sell"), ("🔄 Swap", "Swap"), ("🛍️ Spend", "Spend")]):
        with bc[idx]:
            if st.button(label, width='stretch', key=f"action_{action}"):
                st.session_state.action = action
                st.rerun()

    # Action drawer
    if st.session_state.get("action"):
        act = st.session_state.action
        st.markdown(f'<div class="sect-title">New {act}</div>', unsafe_allow_html=True)
        pick = asset_picker_options(holdings)
        held_with_qty = sorted([s for s, h in holdings.items() if h["qty"] > 1e-9], key=str) or pick

        with st.form(key=f"form_{act}"):
            notes = st.text_area("Notes (optional)", placeholder="Exchange, tx hash, what you spent on, etc.")
            txn_date = st.date_input("Date", value=date.today())
            txn_time = st.time_input("Time", value=datetime.now().time())

            if act == "Buy":
                to_a = st.selectbox("Asset received", options=pick + ["(new symbol)"])
                if to_a == "(new symbol)":
                    to_a = st.text_input("New symbol").upper().strip()
                to_amt = st.number_input("Amount received", min_value=0.0, step=0.000001, format="%.8f")
                usd = st.number_input("USD spent", min_value=0.0, step=0.01)
                fee = st.number_input("Extra fees (USD)", min_value=0.0, step=0.01, value=0.0)
                submitted = st.form_submit_button("Record Buy", type="primary")
                if submitted:
                    if not to_a or to_amt <= 0 or usd <= 0:
                        st.error("Need asset, amount received, and USD spent.")
                    else:
                        ts = datetime.combine(txn_date, txn_time).isoformat(sep=" ")
                        insert_transaction("Buy", "USD", usd, to_a, to_amt, fee, notes, ts)
                        st.session_state.action = None
                        st.rerun()

            elif act == "Sell":
                from_a = st.selectbox("Asset sold", options=held_with_qty)
                from_amt = st.number_input("Amount sold", min_value=0.0, step=0.000001, format="%.8f")
                usd = st.number_input("USD received (net)", min_value=0.0, step=0.01)
                fee = st.number_input("Fees (USD)", min_value=0.0, step=0.01, value=0.0)
                if from_a in holdings and from_amt > 0:
                    hh = holdings[from_a]
                    avg = hh["cost_basis"] / hh["qty"] if hh["qty"] > 0 else 0
                    est_cost = avg * from_amt
                    st.caption(f"Carried cost on this slice ≈ ${est_cost:,.2f} (avg ${avg:.4f}/{from_a})")
                submitted = st.form_submit_button("Record Sell", type="primary")
                if submitted:
                    if from_amt <= 0:
                        st.error("Enter amount sold.")
                    elif from_a in holdings and from_amt > holdings[from_a]["qty"] + 1e-6:
                        st.error(f"You only hold {holdings[from_a]['qty']:.6f} {from_a}.")
                    else:
                        ts = datetime.combine(txn_date, txn_time).isoformat(sep=" ")
                        insert_transaction("Sell", from_a, from_amt, "USD", usd, fee, notes, ts)
                        st.session_state.action = None
                        st.rerun()

            elif act == "Swap":
                from_a = st.selectbox("From (send)", options=held_with_qty)
                from_amt = st.number_input("Amount sent", min_value=0.0, step=0.000001, format="%.8f")
                to_a = st.selectbox("To (receive)", options=pick + ["(new symbol)"])
                if to_a == "(new symbol)":
                    to_a = st.text_input("New symbol", key="swap_new_sym").upper().strip()
                to_amt = st.number_input("Amount received", min_value=0.0, step=0.000001, format="%.8f")
                fee = st.number_input("Fees (USD)", min_value=0.0, step=0.01, value=0.0)
                if from_amt > 0 and to_amt > 0:
                    c_out = from_amt * prices.get(from_a, 0)
                    c_in = to_amt * prices.get(to_a, 0)
                    st.info(f"**Swap preview (market)** — out ${c_out:.2f} → in ${c_in:.2f} (Δ ${c_in-c_out:.2f}). Book cost moves with tokens; no realized P/L on swap.")
                submitted = st.form_submit_button("Record Swap", type="primary")
                if submitted:
                    if not to_a or from_amt <= 0 or to_amt <= 0:
                        st.error("Need both assets and both amounts.")
                    elif from_a in holdings and from_amt > holdings[from_a]["qty"] + 1e-6:
                        st.error(f"You only hold {holdings[from_a]['qty']:.6f} {from_a}.")
                    else:
                        ts = datetime.combine(txn_date, txn_time).isoformat(sep=" ")
                        insert_transaction("Swap", from_a, from_amt, to_a, to_amt, fee, notes, ts)
                        st.session_state.action = None
                        st.rerun()

            elif act == "Spend":
                from_a = st.selectbox("Asset spent", options=held_with_qty)
                from_amt = st.number_input("Amount spent", min_value=0.0, step=0.000001, format="%.8f")
                fee = st.number_input("Extra fees (USD)", min_value=0.0, step=0.01, value=0.0)
                submitted = st.form_submit_button("Record Spend", type="primary")
                if submitted:
                    if from_amt <= 0:
                        st.error("Enter amount spent.")
                    elif from_a in holdings and from_amt > holdings[from_a]["qty"] + 1e-6:
                        st.error(f"You only hold {holdings[from_a]['qty']:.6f} {from_a}.")
                    else:
                        ts = datetime.combine(txn_date, txn_time).isoformat(sep=" ")
                        insert_transaction("Spend", from_a, from_amt, None, 0.0, fee, notes, ts)
                        st.session_state.action = None
                        st.rerun()

        if st.button("Cancel", key="action_cancel"):
            st.session_state.action = None
            st.rerun()

    # AI parse
    if ai_parser is None:
        st.warning("🤖 AI Parse unavailable — ai_parser.py missing or import failed.")
    else:
        with st.expander("🤖 AI Parse — paste what you did", expanded=False):
            ai_desc = st.text_area(
                "Describe what you did",
                placeholder="e.g. 'Bought 100 ADA for $95'",
                key="ai_parse_desc", height=90,
            )
            ai_file = st.file_uploader("Screenshot (optional)", type=["png", "jpg", "jpeg", "webp", "gif"], key="ai_parse_file")
            if ai_file is not None:
                st.image(ai_file, caption="Selected screenshot", width=260)
            if st.button("✨ Parse with AI", key="ai_parse_go", type="primary", width='stretch'):
                if not ai_desc.strip() and ai_file is None:
                    st.warning("Paste a description or attach a screenshot first.")
                else:
                    try:
                        image_b64 = None
                        image_mime = None
                        if ai_file is not None:
                            image_b64 = base64.b64encode(ai_file.getvalue()).decode("ascii")
                            image_mime = ai_file.type or "image/png"
                        parsed = ai_parser.parse_transactions(
                            ai_desc.strip() or "Parse this screenshot into transactions.",
                            image_b64=image_b64, image_mime=image_mime,
                        )
                        if not parsed:
                            st.warning("No transactions extracted. Try a more explicit description.")
                            st.session_state.ai_parsed = None
                        else:
                            st.session_state.ai_parsed = parsed
                            st.rerun()
                    except Exception as e:
                        st.error(f"AI parse failed: {e}")
            ai_parsed = st.session_state.get("ai_parsed")
            if ai_parsed:
                st.markdown(f"**Parsed {len(ai_parsed)} transaction(s) — review:**")
                for i, t in enumerate(ai_parsed):
                    with st.container(border=True):
                        st.markdown(f"**{i+1}. {t['txn_type']}** — {t['from_asset'] or '—'} {t['from_amount']:.6g} → {t['to_asset'] or '—'} {t['to_amount']:.6g}")
                        if t.get("fee_usd"):
                            st.caption(f"Fee: ${t['fee_usd']:.2f}")
                        if t.get("date"):
                            st.caption(f"Date: {t['date']}")
                        if t.get("notes"):
                            st.caption(f"Notes: {t['notes']}")
                c1, c2 = st.columns(2)
                if c1.button("✅ Record all", type="primary", key="ai_record_all", width='stretch'):
                    errors = []
                    for idx, t in enumerate(ai_parsed):
                        try:
                            ts = f"{t['date']} 12:00:00" if t.get("date") else datetime.now().isoformat(sep=" ")
                            insert_transaction(t["txn_type"], t["from_asset"], t["from_amount"], t["to_asset"], t["to_amount"], t.get("fee_usd", 0.0), (t.get("notes") or "AI parsed"), ts)
                        except Exception as e:
                            errors.append(f"#{idx+1} ({t['txn_type']}): {e}")
                    if errors:
                        st.error("Some failed: " + "; ".join(errors))
                    else:
                        st.success(f"Recorded {len(ai_parsed)} transaction(s)!")
                        st.session_state.ai_parsed = None
                        st.rerun()
                if c2.button("🗑️ Discard", key="ai_discard", width='stretch'):
                    st.session_state.ai_parsed = None
                    st.rerun()

    with st.expander("💵 Manual price overrides"):
        conn = get_connection()
        price_df = pd.read_sql_query("SELECT symbol, current_price_usd, updated_at FROM prices ORDER BY symbol", conn)
        conn.close()
        if not price_df.empty:
            edited_prices = st.data_editor(
                price_df,
                column_config={
                    "symbol": st.column_config.TextColumn(disabled=True),
                    "current_price_usd": st.column_config.NumberColumn("Price (USD)", min_value=0.0, step=0.0001, format="%.4f"),
                    "updated_at": st.column_config.TextColumn(disabled=True),
                },
                width='stretch', hide_index=True, key="prices_editor",
            )
            if st.button("Save prices", type="primary"):
                conn = get_connection()
                cur = conn.cursor()
                now = datetime.now().isoformat()
                for _, row in edited_prices.iterrows():
                    cur.execute("UPDATE prices SET current_price_usd = ?, updated_at = ? WHERE symbol = ?",
                                (float(row["current_price_usd"]), now, row["symbol"]))
                conn.commit(); conn.close()
                st.success("Prices saved.")
                st.rerun()

    with st.expander("📜 Full transaction history"):
        conn = get_connection()
        hist_df = pd.read_sql_query(
            "SELECT id, timestamp, txn_type, from_asset, from_amount, to_asset, to_amount, fee_usd, notes FROM transactions ORDER BY timestamp DESC, id DESC",
            conn)
        conn.close()
        if hist_df.empty:
            st.info("No transactions yet.")
        else:
            st.dataframe(hist_df, width='stretch', hide_index=True)

    st.divider()
    st.caption("Local-first · data stays in cost_basis_tracker.db · Table Salt")

if __name__ == "__main__":
    main()
