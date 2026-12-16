import asyncio
import json
import os
import shutil
import tempfile
import unittest
from pathlib import Path

REAL_DB = Path("/home/ice/tablesalt/cost_basis_tracker.db")


async def asgi_request(app, method="GET", path="/", body=None, headers=None):
    """Minimal dependency-free ASGI caller for Starlette apps."""
    raw_headers = []
    if headers:
        for k, v in headers.items():
            raw_headers.append((k.lower().encode(), v.encode()))
    body_bytes = b""
    if body is not None:
        if isinstance(body, (dict, list)):
            body_bytes = json.dumps(body).encode("utf-8")
            raw_headers.append((b"content-type", b"application/json"))
        elif isinstance(body, str):
            body_bytes = body.encode("utf-8")
        else:
            body_bytes = body

    query_string = b""
    if "?" in path:
        path, qs = path.split("?", 1)
        query_string = qs.encode("utf-8")

    scope = {
        "type": "http",
        "asgi": {"version": "3.0"},
        "http_version": "1.1",
        "method": method.upper(),
        "scheme": "http",
        "path": path,
        "raw_path": path.encode("utf-8"),
        "query_string": query_string,
        "headers": raw_headers,
        "client": ("127.0.0.1", 12345),
        "server": ("127.0.0.1", 8501),
    }

    sent_body = False
    status = None
    resp_headers = {}
    chunks = []

    async def receive():
        nonlocal sent_body
        if not sent_body:
            sent_body = True
            return {"type": "http.request", "body": body_bytes, "more_body": False}
        return {"type": "http.disconnect"}

    async def send(message):
        nonlocal status
        if message["type"] == "http.response.start":
            status = message["status"]
            for k, v in message.get("headers", []):
                resp_headers[k.decode().lower()] = v.decode()
        elif message["type"] == "http.response.body":
            chunks.append(message.get("body", b""))

    await app(scope, receive, send)
    raw = b"".join(chunks)
    return status, resp_headers, raw


class TestCoreAndAPI(unittest.TestCase):
    def setUp(self):
        self.tmpdir = tempfile.mkdtemp(prefix="tablesalt_test_")
        self.db_copy = Path(self.tmpdir) / "test.db"

    def tearDown(self):
        shutil.rmtree(self.tmpdir, ignore_errors=True)

    def test_parity_with_real_db_snapshot(self):
        """Core math must match legacy app.py exactly on a temp copy of Frank's DB."""
        import core

        shutil.copy2(REAL_DB, self.db_copy)
        holdings, realized, count = core.compute_portfolio(db_path=str(self.db_copy))
        self.assertEqual(count, 22)
        self.assertAlmostEqual(realized, -37.28561532186288, places=6)
        self.assertEqual(sorted(holdings.keys()), ["ADA", "AKT", "DASH", "IAG", "XMR", "ZEC"])
        self.assertAlmostEqual(holdings["ADA"]["qty"], 139.0, places=6)
        self.assertAlmostEqual(holdings["ADA"]["cost_basis"], 61.16, places=6)
        self.assertAlmostEqual(holdings["IAG"]["qty"], 10853.0, places=6)
        self.assertAlmostEqual(holdings["IAG"]["cost_basis"], 426.84, places=6)
        self.assertAlmostEqual(holdings["XMR"]["cost_basis"], 259.072779156856, places=6)
        self.assertAlmostEqual(holdings["ZEC"]["cost_basis"], 168.14341455464802, places=6)

        timeline = core.compute_timeline(db_path=str(self.db_copy))
        self.assertGreaterEqual(len(timeline), 5)
        self.assertAlmostEqual(timeline[-1]["net_fiat_out"], 1427.0798, places=3)
        self.assertAlmostEqual(
            timeline[-1]["carried_cost_basis"],
            sum(h["cost_basis"] for h in holdings.values()),
            places=4,
        )

    def test_buy_swap_sell_spend_math(self):
        """Test average cost basis, swap transfer, sell realized P/L, and spend."""
        import core

        db = str(self.db_copy)
        core.init_db(db_path=db)

        # Buy 100 ADA for $100 + $2 fee -> basis $102 ($1.02/ADA)
        core.insert_transaction("Buy", "USD", 100.0, "ADA", 100.0, fee_usd=2.0, notes="buy1", ts="2026-01-01 10:00:00", db_path=db)
        # Swap 50 ADA -> 25 IAG + $1 fee -> $51 transferred + $1 fee = $52 basis for 25 IAG ($2.08/IAG)
        core.insert_transaction("Swap", "ADA", 50.0, "IAG", 25.0, fee_usd=1.0, notes="swap1", ts="2026-01-02 10:00:00", db_path=db)
        # Sell 25 ADA for $40, fee $1 -> cost removed $25.50, realized = 40 - 25.50 - 1 = $13.50
        core.insert_transaction("Sell", "ADA", 25.0, "USD", 40.0, fee_usd=1.0, notes="sell1", ts="2026-01-03 10:00:00", db_path=db)
        # Spend 5 IAG -> removes 5 * $2.08 = $10.40 cost basis, NO realized P/L change
        core.insert_transaction("Spend", "IAG", 5.0, None, 0.0, fee_usd=0.0, notes="spend1", ts="2026-01-04 10:00:00", db_path=db)

        holdings, realized, count = core.compute_portfolio(db_path=db)
        self.assertEqual(count, 4)
        self.assertAlmostEqual(holdings["ADA"]["qty"], 25.0, places=6)
        self.assertAlmostEqual(holdings["ADA"]["cost_basis"], 25.50, places=6)
        self.assertAlmostEqual(holdings["IAG"]["qty"], 20.0, places=6)
        self.assertAlmostEqual(holdings["IAG"]["cost_basis"], 41.60, places=6)
        self.assertAlmostEqual(realized, 13.50, places=6)

    def test_api_endpoints(self):
        """Starlette server serves UI and JSON API cleanly."""
        import core
        import server

        shutil.copy2(REAL_DB, self.db_copy)
        app = server.create_app(db_path=str(self.db_copy), fetch_live_default=False)

        status, headers, raw = asyncio.run(asgi_request(app, "GET", "/"))
        self.assertEqual(status, 200)
        self.assertIn("text/html", headers.get("content-type", ""))
        self.assertIn(b"Table Salt", raw)

        status, _, raw = asyncio.run(asgi_request(app, "GET", "/api/portfolio?live=0"))
        self.assertEqual(status, 200)
        data = json.loads(raw)
        self.assertEqual(data["summary"]["txn_count"], 22)
        self.assertEqual(len(data["holdings"]), 6)
        self.assertGreater(len(data["timeline"]), 3)
        self.assertIn("net_fiat_out", data["summary"])

        # Add a Buy transaction via API
        status, _, raw = asyncio.run(
            asgi_request(
                app,
                "POST",
                "/api/transactions",
                body={
                    "txn_type": "Buy",
                    "from_asset": "USD",
                    "from_amount": 50.0,
                    "to_asset": "BTC",
                    "to_amount": 0.0005,
                    "fee_usd": 1.0,
                    "notes": "API test buy",
                },
            )
        )
        self.assertEqual(status, 201)

        # Reject overselling via API
        status, _, raw = asyncio.run(
            asgi_request(
                app,
                "POST",
                "/api/transactions",
                body={
                    "txn_type": "Sell",
                    "from_asset": "ADA",
                    "from_amount": 999999,
                    "to_asset": "USD",
                    "to_amount": 100.0,
                },
            )
        )
        self.assertEqual(status, 400)

        # Update manual price via API
        status, _, raw = asyncio.run(
            asgi_request(app, "POST", "/api/prices", body={"prices": {"GOLD": 2725.5}})
        )
        self.assertEqual(status, 200)
        prices = core.get_manual_prices(db_path=str(self.db_copy))
        self.assertAlmostEqual(prices["GOLD"], 2725.5, places=4)

        # CSV export
        status, headers, raw = asyncio.run(asgi_request(app, "GET", "/api/export/transactions.csv"))
        self.assertEqual(status, 200)
        self.assertIn("text/csv", headers.get("content-type", ""))
        self.assertIn(b"API test buy", raw)


if __name__ == "__main__":
    unittest.main()
