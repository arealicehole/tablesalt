#!/usr/bin/env python3
"""
Table Salt — Starlette ASGI server serving the mobile-first SPA + REST JSON API on :8501.
"""

import base64
import os
from pathlib import Path

from starlette.applications import Starlette
from starlette.concurrency import run_in_threadpool
from starlette.responses import FileResponse, JSONResponse, PlainTextResponse, Response
from starlette.routing import Mount, Route
from starlette.staticfiles import StaticFiles

import core

try:
    import ai_parser
except ImportError:
    ai_parser = None

BASE_DIR = Path(__file__).resolve().parent
STATIC_DIR = BASE_DIR / "static"


def create_app(db_path=None, fetch_live_default=True):
    db = db_path or core.DEFAULT_DB_PATH
    core.init_db(db_path=db)

    async def index(_request):
        index_file = STATIC_DIR / "index.html"
        return FileResponse(str(index_file), media_type="text/html; charset=utf-8")

    async def api_health(_request):
        return JSONResponse({"ok": True, "service": "tablesalt", "ai_parser": ai_parser is not None})

    async def api_portfolio(request):
        q_live = request.query_params.get("live")
        q_force = request.query_params.get("force") == "1"
        q_sym = request.query_params.get("symbol")
        if q_live is None:
            fetch_live = fetch_live_default
        else:
            fetch_live = q_live not in ("0", "false", "no")
        force_syms = {q_sym.strip().upper()} if q_sym else None

        snap = await run_in_threadpool(
            core.build_portfolio_snapshot,
            fetch_live=fetch_live,
            bypass_cache=q_force,
            force_symbols=force_syms,
            db_path=db,
        )
        return JSONResponse(snap)

    async def api_transactions_list(request):
        asset = request.query_params.get("asset")
        txn_type = request.query_params.get("type")
        limit = int(request.query_params.get("limit", "500"))
        rows = await run_in_threadpool(
            core.get_transactions, limit=limit, asset=asset, txn_type=txn_type, db_path=db
        )
        return JSONResponse({"transactions": rows})

    async def api_transactions_create(request):
        try:
            body = await request.json()
        except Exception:
            return JSONResponse({"error": "Invalid JSON body"}, status_code=400)

        txn_type = str(body.get("txn_type") or "").strip()
        if txn_type not in ("Buy", "Sell", "Swap", "Spend"):
            return JSONResponse({"error": "txn_type must be Buy, Sell, Swap, or Spend"}, status_code=400)

        from_asset = (body.get("from_asset") or "").strip().upper() or None
        to_asset = (body.get("to_asset") or "").strip().upper() or None
        try:
            from_amt = float(body.get("from_amount") or 0)
            to_amt = float(body.get("to_amount") or 0)
            fee_usd = float(body.get("fee_usd") or 0)
        except (TypeError, ValueError):
            return JSONResponse({"error": "Amounts and fee must be numeric"}, status_code=400)

        notes = str(body.get("notes") or "").strip()
        ts = body.get("timestamp") or None

        holdings, _, _ = await run_in_threadpool(core.compute_portfolio, db_path=db)

        if txn_type == "Buy":
            from_asset = "USD"
            if not to_asset or to_amt <= 0 or from_amt <= 0:
                return JSONResponse({"error": "Buy requires asset, positive amount received, and positive USD spent"}, status_code=400)
        elif txn_type == "Sell":
            to_asset = "USD"
            if not from_asset or from_amt <= 0 or to_amt < 0:
                return JSONResponse({"error": "Sell requires asset and positive amount sold"}, status_code=400)
            held = holdings.get(from_asset, {}).get("qty", 0.0)
            if from_amt > held + 1e-6:
                return JSONResponse({"error": f"Insufficient {from_asset}: you hold {held:.6g}"}, status_code=400)
        elif txn_type == "Swap":
            if not from_asset or not to_asset or from_amt <= 0 or to_amt <= 0:
                return JSONResponse({"error": "Swap requires both assets and positive amounts"}, status_code=400)
            if from_asset == to_asset:
                return JSONResponse({"error": "Cannot swap an asset for itself"}, status_code=400)
            held = holdings.get(from_asset, {}).get("qty", 0.0)
            if from_amt > held + 1e-6:
                return JSONResponse({"error": f"Insufficient {from_asset}: you hold {held:.6g}"}, status_code=400)
        elif txn_type == "Spend":
            to_asset = None
            to_amt = 0.0
            if not from_asset or from_amt <= 0:
                return JSONResponse({"error": "Spend requires asset and positive amount"}, status_code=400)
            held = holdings.get(from_asset, {}).get("qty", 0.0)
            if from_amt > held + 1e-6:
                return JSONResponse({"error": f"Insufficient {from_asset}: you hold {held:.6g}"}, status_code=400)

        new_id = await run_in_threadpool(
            core.insert_transaction,
            txn_type,
            from_asset,
            from_amt,
            to_asset,
            to_amt,
            fee_usd,
            notes,
            ts,
            db_path=db,
        )
        return JSONResponse({"id": new_id, "ok": True}, status_code=201)

    async def api_transactions_batch(request):
        try:
            body = await request.json()
        except Exception:
            return JSONResponse({"error": "Invalid JSON body"}, status_code=400)
        items = body.get("transactions")
        if not isinstance(items, list) or not items:
            return JSONResponse({"error": "Provide a non-empty transactions array"}, status_code=400)

        recorded = []
        errors = []
        for idx, t in enumerate(items):
            try:
                ts = None
                if t.get("timestamp"):
                    ts = str(t["timestamp"])
                elif t.get("date"):
                    ts = f"{t['date']} 12:00:00"
                new_id = await run_in_threadpool(
                    core.insert_transaction,
                    t["txn_type"],
                    t.get("from_asset"),
                    float(t.get("from_amount") or 0),
                    t.get("to_asset"),
                    float(t.get("to_amount") or 0),
                    float(t.get("fee_usd") or 0),
                    (t.get("notes") or "AI parsed"),
                    ts,
                    db_path=db,
                )
                recorded.append(new_id)
            except Exception as e:
                errors.append(f"#{idx + 1}: {e}")
        if errors and not recorded:
            return JSONResponse({"error": "; ".join(errors)}, status_code=400)
        return JSONResponse({"recorded": len(recorded), "ids": recorded, "errors": errors}, status_code=201)

    async def api_prices_update(request):
        try:
            body = await request.json()
        except Exception:
            return JSONResponse({"error": "Invalid JSON body"}, status_code=400)
        price_map = body.get("prices")
        if not isinstance(price_map, dict) or not price_map:
            return JSONResponse({"error": "Provide prices object {SYMBOL: number}"}, status_code=400)
        cleaned = {}
        for k, v in price_map.items():
            try:
                num = float(v)
                if num < 0:
                    raise ValueError("negative")
                cleaned[str(k).strip().upper()] = num
            except (TypeError, ValueError):
                return JSONResponse({"error": f"Invalid price for {k}"}, status_code=400)
        await run_in_threadpool(core.persist_prices_to_db, cleaned, db_path=db)
        return JSONResponse({"ok": True, "updated": list(cleaned.keys())})

    async def api_ai_parse(request):
        if ai_parser is None:
            return JSONResponse({"error": "ai_parser.py not available"}, status_code=503)

        ctype = request.headers.get("content-type", "")
        text = ""
        image_b64 = None
        image_mime = None

        if "multipart/form-data" in ctype:
            form = await request.form()
            text = str(form.get("text") or "").strip()
            upload = form.get("image")
            if upload is not None and hasattr(upload, "read"):
                raw_bytes = await upload.read()
                if raw_bytes:
                    image_b64 = base64.b64encode(raw_bytes).decode("ascii")
                    image_mime = getattr(upload, "content_type", None) or "image/png"
        else:
            try:
                body = await request.json()
            except Exception:
                return JSONResponse({"error": "Invalid request body"}, status_code=400)
            text = str(body.get("text") or "").strip()
            image_b64 = body.get("image_b64") or None
            image_mime = body.get("image_mime") or None

        if not text and not image_b64:
            return JSONResponse({"error": "Provide a trade description or attach a screenshot"}, status_code=400)

        try:
            parsed = await run_in_threadpool(
                ai_parser.parse_transactions,
                text or "Parse this screenshot into transactions.",
                image_b64=image_b64,
                image_mime=image_mime,
            )
            return JSONResponse({"transactions": parsed})
        except Exception as e:
            return JSONResponse({"error": str(e)}, status_code=502)

    async def api_export_csv(_request):
        csv_text = await run_in_threadpool(core.export_transactions_csv, db_path=db)
        return Response(
            content=csv_text,
            media_type="text/csv; charset=utf-8",
            headers={"Content-Disposition": 'attachment; filename="tablesalt-transactions.csv"'},
        )

    routes = [
        Route("/", index),
        Route("/api/health", api_health),
        Route("/api/portfolio", api_portfolio),
        Route("/api/transactions", api_transactions_list, methods=["GET"]),
        Route("/api/transactions", api_transactions_create, methods=["POST"]),
        Route("/api/transactions/batch", api_transactions_batch, methods=["POST"]),
        Route("/api/prices", api_prices_update, methods=["POST"]),
        Route("/api/ai-parse", api_ai_parse, methods=["POST"]),
        Route("/api/export/transactions.csv", api_export_csv),
    ]
    if STATIC_DIR.exists():
        routes.append(Mount("/static", app=StaticFiles(directory=str(STATIC_DIR)), name="static"))

    return Starlette(routes=routes)


app = create_app()

if __name__ == "__main__":
    import uvicorn

    port = int(os.environ.get("PORT", "8501"))
    uvicorn.run("server:app", host="0.0.0.0", port=port, log_level="info")
