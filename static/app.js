(() => {
  "use strict";

  const PALETTE = [
    "#F2B83B", // Warm Gold
    "#4E89FF", // Cobalt Blue
    "#2DD4A0", // Emerald
    "#A78BFA", // Soft Violet
    "#F97316", // Amber Orange
    "#38BDF8", // Sky Cyan
    "#F472B6", // Rose
    "#94A3B8", // Cool Slate
  ];

  const state = {
    data: null,
    transactions: [],
    lens: localStorage.getItem("ts_lens") || "fiat",
    activeTab: "overview",
    chartMode: "allocation",
    selectedSlice: null,
    selectedTimelineIdx: null,
    sortBy: "value",
    tradeMode: "ai",
    tradePrefill: null,
    aiParsed: null,
    aiFile: null,
    activityType: "All",
    activityAsset: "",
    activityQuery: "",
    dirtyPrices: {},
    sheetSymbol: null,
  };

  // ---------------- Formatters ----------------
  const fmtUsd = (n, decimals = 2) => {
    const num = Number(n || 0);
    const abs = Math.abs(num);
    const str = abs.toLocaleString("en-US", {
      minimumFractionDigits: decimals,
      maximumFractionDigits: decimals,
    });
    return num < 0 ? `-$${str}` : `$${str}`;
  };

  const fmtSignedUsd = (n) => {
    const num = Number(n || 0);
    const abs = Math.abs(num).toLocaleString("en-US", {
      minimumFractionDigits: 2,
      maximumFractionDigits: 2,
    });
    if (Math.abs(num) < 0.005) return "$0.00";
    return num > 0 ? `+$${abs}` : `-$${abs}`;
  };

  const fmtSignedPct = (n) => {
    if (n === null || n === undefined || Number.isNaN(Number(n))) return "";
    const num = Number(n);
    const sign = num > 0 ? "+" : "";
    return `${sign}${num.toFixed(1)}%`;
  };

  const fmtPrice = (p) => {
    const n = Number(p || 0);
    if (n === 0) return "$0.00";
    if (n >= 100) return `$${n.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
    if (n >= 1) return `$${n.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 4 })}`;
    if (n >= 0.01) return `$${n.toFixed(4)}`;
    return `$${n.toFixed(6)}`;
  };

  const fmtQty = (q) => {
    const n = Number(q || 0);
    if (Math.abs(n) >= 100) {
      return n.toLocaleString("en-US", { maximumFractionDigits: 2 });
    }
    if (Math.abs(n) >= 1) {
      return n.toLocaleString("en-US", { maximumFractionDigits: 4 });
    }
    return n.toLocaleString("en-US", { maximumFractionDigits: 6 });
  };

  const esc = (s) =>
    String(s ?? "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");

  const colorForSymbol = (sym) => {
    if (!state.data) return PALETTE[0];
    const idx = state.data.holdings.findIndex((h) => h.symbol === sym);
    if (idx >= 0) return PALETTE[idx % PALETTE.length];
    let hash = 0;
    for (let i = 0; i < sym.length; i++) hash = (hash * 31 + sym.charCodeAt(i)) % PALETTE.length;
    return PALETTE[Math.abs(hash)];
  };

  const logoUri = (sym) => {
    return `/static/logos/${encodeURIComponent(sym)}.png`;
  };

  const KNOWN_LOGO_SYMBOLS = new Set(["ADA", "AKT", "BTC", "LINK", "XMR", "IAG", "DASH", "ZEC"]);

  const avatarHtml = (symbol, sizeClass = "avatar") => {
    const hasLogo = KNOWN_LOGO_SYMBOLS.has(symbol);
    const color = colorForSymbol(symbol);
    const sym = esc(symbol);
    const iconSize = sizeClass === "avatar" ? 38 : sizeClass === "lg" ? 42 : 52;
    if (hasLogo) {
      return `<div class="asset-avatar ${sizeClass}" style="background:${color}1a" aria-hidden="true"><img class="asset-avatar-img" src="${logoUri(symbol)}" alt="${sym} logo" loading="lazy" width="${iconSize}" height="${iconSize}" onerror="this.remove();this.closest('.asset-avatar').classList.add('no-logo');" /><span class="asset-avatar-fallback" style="color:${color}">${esc(symbol.slice(0, 4))}</span></div>`;
    }
    return `<div class="asset-avatar ${sizeClass} no-logo" style="background:${color}1a;color:${color}" aria-hidden="true"><span class="asset-avatar-fallback" style="color:${color}">${esc(symbol.slice(0, 4))}</span></div>`;
  };

  let toastTimer = null;
  const showToast = (msg, isError = false) => {
    const el = document.getElementById("toast");
    el.textContent = msg;
    el.classList.toggle("error", isError);
    el.classList.remove("hidden");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => el.classList.add("hidden"), 3200);
  };

  // ---------------- Data Fetching ----------------
  async function loadAll({ live = true, force = false, symbol = null } = {}) {
    const params = new URLSearchParams();
    params.set("live", live ? "1" : "0");
    if (force) params.set("force", "1");
    if (symbol) params.set("symbol", symbol);

    const refreshBtn = document.getElementById("btn-refresh-all");
    refreshBtn.classList.add("spinning");
    try {
      const [pRes, tRes] = await Promise.all([
        fetch(`/api/portfolio?${params.toString()}`),
        fetch("/api/transactions?limit=500"),
      ]);
      if (!pRes.ok) throw new Error("Failed to load portfolio");
      state.data = await pRes.json();
      if (tRes.ok) {
        const tj = await tRes.json();
        state.transactions = tj.transactions || [];
      }
      renderAll();
      if (state.sheetSymbol) {
        renderAssetSheet(state.sheetSymbol);
      }
    } catch (err) {
      showToast(err.message || "Error loading data", true);
    } finally {
      refreshBtn.classList.remove("spinning");
    }
  }

  // ---------------- Rendering: Master ----------------
  function renderAll() {
    if (!state.data) return;
    renderHeader();
    renderHero();
    renderChart();
    renderHoldings();
    renderTrade();
    renderActivity();
    renderPrices();
  }

  function renderHeader() {
    const s = state.data.summary;
    const dot = document.getElementById("live-dot");
    dot.classList.toggle("stale", !s.live_symbols || s.live_symbols.length === 0);
    document.querySelectorAll(".seg-mini-btn").forEach((b) => {
      const active = b.dataset.lens === state.lens;
      b.classList.toggle("active", active);
      b.setAttribute("aria-selected", active ? "true" : "false");
    });
  }

  function renderHero() {
    const s = state.data.summary;
    const isFiat = state.lens === "fiat";

    document.getElementById("hero-eyebrow").textContent = isFiat
      ? "Total Portfolio"
      : "Real Asset Stack";

    const liveTxt =
      s.live_symbols && s.live_symbols.length > 0
        ? `Live · ${s.last_updated || "now"}`
        : `Saved · ${s.last_updated || "manual"}`;
    document.getElementById("price-status").textContent = liveTxt;

    document.getElementById("hero-value").textContent = fmtUsd(s.portfolio_value);

    const deltaEl = document.getElementById("hero-delta");
    const dayCls = s.day_pnl >= 0 ? "pos" : "neg";
    deltaEl.className = `hero-delta tabular ${dayCls}`;
    deltaEl.textContent = `${fmtSignedUsd(s.day_pnl)} (${fmtSignedPct(s.day_pct)}) today`;

    const kpis = document.getElementById("hero-kpis");
    if (isFiat) {
      const unCls = s.unrealized_pnl >= 0 ? "pos" : "neg";
      const rlCls = s.realized_pnl >= 0 ? "pos" : "neg";
      kpis.innerHTML = `
        <div class="kpi-cell">
          <div class="kpi-label">Unrealized P/L</div>
          <div class="kpi-val tabular ${unCls}">${fmtSignedUsd(s.unrealized_pnl)}</div>
          <div class="kpi-sub tabular ${unCls}">${fmtSignedPct(s.unrealized_pct)} vs basis</div>
        </div>
        <div class="kpi-cell">
          <div class="kpi-label">Carried Cost Basis</div>
          <div class="kpi-val tabular">${fmtUsd(s.total_cost_basis)}</div>
          <div class="kpi-sub tabular">${s.asset_count} active positions</div>
        </div>
        <div class="kpi-cell">
          <div class="kpi-label">Realized P/L</div>
          <div class="kpi-val tabular ${rlCls}">${fmtSignedUsd(s.realized_pnl)}</div>
          <div class="kpi-sub">Closed sells</div>
        </div>
        <div class="kpi-cell">
          <div class="kpi-label">Net Fiat Out</div>
          <div class="kpi-val tabular">${fmtUsd(s.net_fiat_out)}</div>
          <div class="kpi-sub tabular">${s.txn_count} ledger txns</div>
        </div>
      `;
      document.getElementById("lens-note").textContent =
        "Uncle Sam Buu lens — cost basis transfers across swaps; P/L realizes only on USD sells.";
    } else {
      const top = state.data.holdings[0];
      const mult = s.stack_multiple || 0;
      kpis.innerHTML = `
        <div class="kpi-cell">
          <div class="kpi-label">Active Bags</div>
          <div class="kpi-val tabular">${s.asset_count} assets</div>
          <div class="kpi-sub tabular">${s.txn_count} ledger txns</div>
        </div>
        <div class="kpi-cell">
          <div class="kpi-label">Fiat Converted</div>
          <div class="kpi-val tabular">${fmtUsd(s.net_fiat_out)}</div>
          <div class="kpi-sub">Exited USD</div>
        </div>
        <div class="kpi-cell">
          <div class="kpi-label">Stack Multiple</div>
          <div class="kpi-val tabular ${mult >= 1 ? "pos" : "neg"}">${mult.toFixed(2)}×</div>
          <div class="kpi-sub">Value / net fiat</div>
        </div>
        <div class="kpi-cell">
          <div class="kpi-label">Largest Bag</div>
          <div class="kpi-val tabular">${top ? esc(top.symbol) : "—"}</div>
          <div class="kpi-sub tabular">${top ? `${top.share_pct.toFixed(1)}% · ${fmtQty(top.qty)}` : "None"}</div>
        </div>
      `;
      document.getElementById("lens-note").textContent =
        "Cypherpunk lens — USD is the melting ice cube. Swaps rebalance the hard-asset stack.";
    }
  }

  // ---------------- Rendering: Interactive SVG Charts ----------------
  function renderChart() {
    const stage = document.getElementById("chart-stage");
    const holdings = state.data.holdings || [];

    document.querySelectorAll(".seg-tab").forEach((b) => {
      b.classList.toggle("active", b.dataset.chart === state.chartMode);
    });

    if (holdings.length === 0) {
      stage.innerHTML = `<div class="empty-state">No holdings yet. Tap Trade to record your first buy.</div>`;
      return;
    }

    if (state.chartMode === "allocation") {
      renderDonutChart(stage, holdings);
    } else if (state.chartMode === "comparison") {
      renderValueVsCostChart(stage, holdings);
    } else {
      renderTimelineChart(stage, state.data.timeline || []);
    }
  }

  function donutArcPath(cx, cy, rOuter, rInner, startDeg, endDeg) {
    const toRad = (deg) => ((deg - 90) * Math.PI) / 180;
    const largeArc = endDeg - startDeg > 180 ? 1 : 0;
    const sx = cx + rOuter * Math.cos(toRad(startDeg));
    const sy = cy + rOuter * Math.sin(toRad(startDeg));
    const ex = cx + rOuter * Math.cos(toRad(endDeg));
    const ey = cy + rOuter * Math.sin(toRad(endDeg));
    const ix = cx + rInner * Math.cos(toRad(endDeg));
    const iy = cy + rInner * Math.sin(toRad(endDeg));
    const jx = cx + rInner * Math.cos(toRad(startDeg));
    const jy = cy + rInner * Math.sin(toRad(startDeg));
    return `M ${sx.toFixed(2)} ${sy.toFixed(2)} A ${rOuter} ${rOuter} 0 ${largeArc} 1 ${ex.toFixed(2)} ${ey.toFixed(2)} L ${ix.toFixed(2)} ${iy.toFixed(2)} A ${rInner} ${rInner} 0 ${largeArc} 0 ${jx.toFixed(2)} ${jy.toFixed(2)} Z`;
  }

  function renderDonutChart(stage, holdings) {
    const valued = holdings.filter((h) => h.value > 0);
    if (!valued.length) {
      stage.innerHTML = `<div class="empty-state">Set market prices to view allocation breakdown.</div>`;
      return;
    }

    const total = valued.reduce((acc, h) => acc + h.value, 0);
    const cx = 92;
    const cy = 92;
    const rOuter = 84;
    const rInner = 60;
    const padDeg = valued.length > 1 ? 2.2 : 0;

    let cursor = 0;
    const slices = valued.map((h, i) => {
      const sweep = (h.value / total) * 360;
      const startDeg = cursor + padDeg / 2;
      const endDeg = Math.max(startDeg + 1.5, cursor + sweep - padDeg / 2);
      cursor += sweep;
      const color = PALETTE[i % PALETTE.length];
      const path =
        valued.length === 1
          ? donutArcPath(cx, cy, rOuter, rInner, 0, 359.5)
          : donutArcPath(cx, cy, rOuter, rInner, startDeg, endDeg);
      return { ...h, color, path };
    });

    const activeItem = state.selectedSlice
      ? slices.find((s) => s.symbol === state.selectedSlice) || null
      : null;

    const centerLbl = activeItem ? activeItem.symbol : "Total Value";
    const centerVal = activeItem ? fmtUsd(activeItem.value) : fmtUsd(total);
    const centerSub = activeItem
      ? `${activeItem.share_pct.toFixed(1)}% · ${fmtSignedPct(activeItem.unrealized_pct)}`
      : `${slices.length} assets`;
    const centerSubCls = activeItem
      ? activeItem.unrealized_pnl >= 0
        ? "pos"
        : "neg"
      : "muted";

    const pathsSvg = slices
      .map((s) => {
        const cls = activeItem
          ? s.symbol === activeItem.symbol
            ? "donut-slice active"
            : "donut-slice dimmed"
          : "donut-slice";
        return `<path class="${cls}" data-sym="${esc(s.symbol)}" d="${s.path}" fill="${s.color}" />`;
      })
      .join("");

    const legendHtml = slices
      .map((s) => {
        const isAct = activeItem && activeItem.symbol === s.symbol;
        return `
          <div class="legend-item ${isAct ? "active" : ""}" data-legend-sym="${esc(s.symbol)}">
            <div class="legend-left">
              ${miniAvatarHtml(s.symbol, 22)}
              <span class="legend-sym">${esc(s.symbol)}</span>
            </div>
            <div class="legend-right tabular">
              <div class="legend-share">${s.share_pct.toFixed(1)}%</div>
              <div class="legend-usd">${fmtUsd(s.value)}</div>
            </div>
          </div>
        `;
      })
      .join("");

    stage.innerHTML = `
      <div class="donut-wrap">
        <div class="donut-svg-box">
          <svg class="donut-svg" viewBox="0 0 184 184" role="img" aria-label="Portfolio Allocation">
            <circle cx="${cx}" cy="${cy}" r="${(rOuter + rInner) / 2}" fill="none" stroke="rgba(255,255,255,0.06)" stroke-width="${rOuter - rInner}" />
            ${pathsSvg}
          </svg>
          <div class="donut-center">
            <div class="donut-center-lbl">${esc(centerLbl)}</div>
            <div class="donut-center-val tabular">${esc(centerVal)}</div>
            <div class="donut-center-sub tabular ${centerSubCls}">${esc(centerSub)}</div>
          </div>
        </div>
        <div class="donut-legend">${legendHtml}</div>
      </div>
    `;

    stage.querySelectorAll("[data-sym]").forEach((el) => {
      el.addEventListener("click", () => {
        const sym = el.dataset.sym;
        state.selectedSlice = state.selectedSlice === sym ? null : sym;
        renderChart();
      });
    });

    stage.querySelectorAll("[data-legend-sym]").forEach((el) => {
      el.addEventListener("click", () => {
        const sym = el.dataset.legendSym;
        if (state.selectedSlice === sym) {
          openAssetSheet(sym);
        } else {
          state.selectedSlice = sym;
          renderChart();
        }
      });
    });
  }

  function renderValueVsCostChart(stage, holdings) {
    const sorted = [...holdings].sort(
      (a, b) => Math.max(b.value, b.cost_basis) - Math.max(a.value, a.cost_basis)
    );

    const rowsHtml = sorted
      .map((h) => {
        // Normalize per position so every holding's Value vs Basis ratio is visually clear
        const localMax = Math.max(0.01, h.value, h.cost_basis);
        const costW = Math.max(4, Math.min(100, (h.cost_basis / localMax) * 100));
        const valW = Math.max(4, Math.min(100, (h.value / localMax) * 100));
        const isPos = h.unrealized_pnl >= 0;
        return `
          <div class="vvc-row" data-vvc-sym="${esc(h.symbol)}">
            <div class="vvc-row-top">
              <span class="vvc-sym">
                <span>${esc(h.symbol)}</span>
                <span class="muted tabular" style="font-size:11.5px;font-weight:500;">${h.share_pct.toFixed(1)}% of bag</span>
              </span>
              <span class="vvc-pnl-pill tabular ${isPos ? "pos" : "neg"}">
                ${fmtSignedUsd(h.unrealized_pnl)} · ${fmtSignedPct(h.unrealized_pct)}
              </span>
            </div>
            <div class="vvc-bars">
              <div class="vvc-bar-line">
                <span class="vvc-bar-lbl">Value</span>
                <div class="vvc-track"><div class="vvc-fill ${isPos ? "val-pos" : "val-neg"}" style="width:${valW.toFixed(1)}%"></div></div>
                <span class="vvc-bar-num tabular">${fmtUsd(h.value)}</span>
              </div>
              <div class="vvc-bar-line">
                <span class="vvc-bar-lbl">Basis</span>
                <div class="vvc-track"><div class="vvc-fill cost" style="width:${costW.toFixed(1)}%"></div></div>
                <span class="vvc-bar-num tabular muted">${fmtUsd(h.cost_basis)}</span>
              </div>
            </div>
          </div>
        `;
      })
      .join("");

    stage.innerHTML = `
      <div class="vvc-header-legend">
        <span class="vvc-key"><span class="vvc-swatch" style="background:var(--green)"></span>Profit</span>
        <span class="vvc-key"><span class="vvc-swatch" style="background:var(--red)"></span>Underwater</span>
        <span class="vvc-key"><span class="vvc-swatch" style="background:var(--blue)"></span>Cost Basis</span>
      </div>
      <div class="vvc-list">${rowsHtml}</div>
    `;

    stage.querySelectorAll("[data-vvc-sym]").forEach((el) => {
      el.addEventListener("click", () => openAssetSheet(el.dataset.vvcSym));
    });
  }

  function niceAxisMax(rawMax) {
    if (rawMax <= 100) return 100;
    const mag = Math.pow(10, Math.floor(Math.log10(rawMax)));
    const norm = rawMax / mag;
    const step = norm <= 2 ? 0.5 * mag : norm <= 5 ? mag : 2 * mag;
    return Math.ceil((rawMax * 1.12) / step) * step;
  }

  function fmtShortDate(iso) {
    const parts = String(iso || "").split("-");
    if (parts.length !== 3) return iso;
    const months = ["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"];
    const m = months[parseInt(parts[1], 10) - 1] || parts[1];
    return `${m} ${parseInt(parts[2], 10)}`;
  }

  function renderTimelineChart(stage, timeline) {
    if (!timeline.length) {
      stage.innerHTML = `<div class="empty-state">No transaction timeline yet.</div>`;
      return;
    }

    const idx =
      state.selectedTimelineIdx !== null && state.selectedTimelineIdx < timeline.length
        ? state.selectedTimelineIdx
        : timeline.length - 1;
    const pt = timeline[idx];

    const W = 520;
    const H = 198;
    const pad = { top: 20, right: 18, bottom: 28, left: 52 };
    const innerW = W - pad.left - pad.right;
    const innerH = H - pad.top - pad.bottom;

    const rawMax = Math.max(
      100,
      ...timeline.map((t) => Math.max(t.net_fiat_out, t.carried_cost_basis))
    );
    const maxY = niceAxisMax(rawMax);
    const minY = 0;
    const spanY = Math.max(1, maxY - minY);

    // Time-proportional X mapping
    const times = timeline.map((t) => Date.parse(t.date) || 0);
    const tMin = times[0];
    const tMax = times[times.length - 1];
    const tSpan = tMax - tMin;

    const xAt = (i) => {
      if (timeline.length === 1) return pad.left + innerW / 2;
      if (tSpan <= 0) return pad.left + (i / (timeline.length - 1)) * innerW;
      return pad.left + ((times[i] - tMin) / tSpan) * innerW;
    };
    const yAt = (v) => pad.top + innerH - ((Math.max(0, v) - minY) / spanY) * innerH;

    const basisPts = timeline.map((t, i) => `${xAt(i).toFixed(1)},${yAt(t.carried_cost_basis).toFixed(1)}`);
    const fiatPts = timeline.map((t, i) => `${xAt(i).toFixed(1)},${yAt(t.net_fiat_out).toFixed(1)}`);

    const areaPath =
      `M ${xAt(0).toFixed(1)},${(pad.top + innerH).toFixed(1)} ` +
      basisPts.map((p) => `L ${p}`).join(" ") +
      ` L ${xAt(timeline.length - 1).toFixed(1)},${(pad.top + innerH).toFixed(1)} Z`;

    const gridTicks = [0, 0.25, 0.5, 0.75, 1].map((f) => {
      const val = minY + spanY * f;
      const y = yAt(val);
      return `
        <line x1="${pad.left}" y1="${y.toFixed(1)}" x2="${W - pad.right}" y2="${y.toFixed(1)}" stroke="rgba(255,255,255,0.08)" />
        <text x="${pad.left - 8}" y="${(y + 4).toFixed(1)}" text-anchor="end" fill="#A4B1C6" font-size="10.5">$${Math.round(val).toLocaleString()}</text>
      `;
    });

    const xTickIndices =
      timeline.length <= 2
        ? timeline.map((_, i) => i)
        : [0, Math.floor(timeline.length / 2), timeline.length - 1];
    const seenX = new Set();
    const xLabels = xTickIndices
      .filter((i) => {
        const px = Math.round(xAt(i) / 48);
        if (seenX.has(px)) return false;
        seenX.add(px);
        return true;
      })
      .map((i) => {
        const anchor = i === 0 ? "start" : i === timeline.length - 1 ? "end" : "middle";
        return `<text x="${xAt(i).toFixed(1)}" y="${H - 7}" text-anchor="${anchor}" fill="#A4B1C6" font-size="10.5">${fmtShortDate(timeline[i].date)}</text>`;
      })
      .join("");

    const dots = timeline
      .map((t, i) => {
        const x = xAt(i);
        const yB = yAt(t.carried_cost_basis);
        const yF = yAt(t.net_fiat_out);
        const isSel = i === idx;
        return `
          ${isSel ? `<line x1="${x.toFixed(1)}" y1="${pad.top}" x2="${x.toFixed(1)}" y2="${pad.top + innerH}" stroke="rgba(242,184,59,0.45)" stroke-dasharray="3 3" />` : ""}
          <circle cx="${x.toFixed(1)}" cy="${yB.toFixed(1)}" r="${isSel ? 5 : 3}" fill="#6EA0FF" stroke="#090C12" stroke-width="1.5" />
          <circle cx="${x.toFixed(1)}" cy="${yF.toFixed(1)}" r="${isSel ? 5 : 3}" fill="#F2B83B" stroke="#090C12" stroke-width="1.5" />
          <rect class="tl-point-hit" data-tl-idx="${i}" x="${(x - 16).toFixed(1)}" y="${pad.top}" width="32" height="${innerH}" fill="transparent" />
        `;
      })
      .join("");

    const evText = pt.events.slice(0, 3).join(" · ") + (pt.events.length > 3 ? ` +${pt.events.length - 3} more` : "");

    stage.innerHTML = `
      <div class="tl-wrap">
        <div class="vvc-header-legend" style="margin-bottom:2px;">
          <span class="vvc-key"><span class="vvc-swatch" style="background:var(--gold)"></span>Cumulative Net Fiat Out</span>
          <span class="vvc-key"><span class="vvc-swatch" style="background:var(--blue)"></span>Carried Cost Basis</span>
        </div>
        <div class="tl-readout">
          <div>
            <div class="tl-date">Cumulative as of ${esc(fmtShortDate(pt.date))} (${pt.txn_count} txn${pt.txn_count > 1 ? "s" : ""})</div>
            <div class="tl-events">${esc(evText)}</div>
          </div>
          <div class="tl-nums tabular">
            <span style="color:var(--gold)">Fiat Out ${fmtUsd(pt.net_fiat_out)}</span>
            <span style="color:var(--blue)">Basis ${fmtUsd(pt.carried_cost_basis)}</span>
          </div>
        </div>
        <svg class="tl-svg" viewBox="0 0 ${W} ${H}" preserveAspectRatio="xMidYMid meet" role="img" aria-label="Capital Deployed Timeline">
          <defs>
            <linearGradient id="basisGrad" x1="0" y1="0" x2="0" y2="1">
              <stop offset="0%" stop-color="#6EA0FF" stop-opacity="0.30"/>
              <stop offset="100%" stop-color="#6EA0FF" stop-opacity="0.02"/>
            </linearGradient>
          </defs>
          ${gridTicks.join("")}
          <path d="${areaPath}" fill="url(#basisGrad)" />
          <polyline fill="none" stroke="#6EA0FF" stroke-width="2.4" stroke-linejoin="round" points="${basisPts.join(" ")}" />
          <polyline fill="none" stroke="#F2B83B" stroke-width="2.2" stroke-dasharray="6 3" stroke-linejoin="round" points="${fiatPts.join(" ")}" />
          ${xLabels}
          ${dots}
        </svg>
        <div class="muted-note" style="margin:0;font-size:11.5px;">Tap any date marker to inspect cumulative capital flow.</div>
      </div>
    `;

    stage.querySelectorAll("[data-tl-idx]").forEach((el) => {
      el.addEventListener("click", () => {
        state.selectedTimelineIdx = Number(el.dataset.tlIdx);
        renderChart();
      });
    });
  }

  // ---------------- Rendering: Holdings List ----------------
  function renderHoldings() {
    const list = document.getElementById("holdings-list");
    const holdings = [...(state.data.holdings || [])];
    document.getElementById("holdings-count").textContent = holdings.length;

    document.querySelectorAll(".sort-btn").forEach((b) => {
      b.classList.toggle("active", b.dataset.sort === state.sortBy);
    });

    if (!holdings.length) {
      list.innerHTML = `<div class="empty-state">No open positions yet.</div>`;
      return;
    }

    if (state.sortBy === "value") {
      holdings.sort((a, b) => b.value - a.value);
    } else if (state.sortBy === "pnl") {
      holdings.sort((a, b) => b.unrealized_pct - a.unrealized_pct);
    } else {
      holdings.sort((a, b) => a.symbol.localeCompare(b.symbol));
    }

    list.innerHTML = holdings
      .map((h) => {
        const color = colorForSymbol(h.symbol);
        const pnlCls = h.unrealized_pnl >= 0 ? "pos" : "neg";
        const ch = h.change_24h;
        const chHtml =
          ch !== null && ch !== undefined
            ? ` · <span class="${ch >= 0 ? "pos" : "neg"}">${fmtSignedPct(ch)}</span>`
            : "";
        return `
          <div class="holding-row" data-hold-sym="${esc(h.symbol)}" role="button" tabindex="0">
            <div class="holding-left">
              ${avatarHtml(h.symbol, "avatar")}
              <div class="holding-info">
                <div class="holding-title-line">
                  <span class="holding-sym">${esc(h.symbol)}</span>
                  <span class="holding-name">${esc(h.name !== h.symbol ? h.name : "")}</span>
                </div>
                <div class="holding-sub tabular">${fmtQty(h.qty)} · avg ${fmtPrice(h.avg_cost)}</div>
              </div>
            </div>
            <div class="holding-right tabular">
              <div class="holding-val">${fmtUsd(h.value)}</div>
              <div class="holding-pnl ${pnlCls}">${fmtSignedUsd(h.unrealized_pnl)} (${fmtSignedPct(h.unrealized_pct)})</div>
              <div class="holding-px">${fmtPrice(h.price)}${chHtml}</div>
            </div>
          </div>
        `;
      })
      .join("");

    list.querySelectorAll("[data-hold-sym]").forEach((row) => {
      row.addEventListener("click", () => openAssetSheet(row.dataset.holdSym));
    });
  }

  // ---------------- Slide-Up Asset Detail Sheet ----------------
  function openAssetSheet(symbol) {
    state.sheetSymbol = symbol;
    renderAssetSheet(symbol);
    const bd = document.getElementById("asset-sheet-backdrop");
    bd.classList.remove("hidden");
    bd.setAttribute("aria-hidden", "false");
  }

  function closeAssetSheet() {
    state.sheetSymbol = null;
    const bd = document.getElementById("asset-sheet-backdrop");
    bd.classList.add("hidden");
    bd.setAttribute("aria-hidden", "true");
  }

  function renderAssetSheet(symbol) {
    const container = document.getElementById("asset-sheet-content");
    const h = (state.data.holdings || []).find((x) => x.symbol === symbol);
    if (!h) {
      closeAssetSheet();
      return;
    }

    const color = colorForSymbol(symbol);
    const pnlCls = h.unrealized_pnl >= 0 ? "pos" : "neg";
    const ch = h.change_24h;
    const chHtml =
      ch !== null && ch !== undefined
        ? `<span class="${ch >= 0 ? "pos" : "neg"}">${fmtSignedPct(ch)} (24h)</span>`
        : `<span class="muted">manual quote</span>`;

    const maxBar = Math.max(1, h.value, h.cost_basis);
    const valPct = Math.min(100, (h.value / maxBar) * 100);
    const costPct = Math.min(100, (h.cost_basis / maxBar) * 100);

    const relTx = state.transactions
      .filter((t) => t.from_asset === symbol || t.to_asset === symbol)
      .slice(0, 10);

    const txHtml = relTx.length
      ? relTx.map(renderTxRowHtml).join("")
      : `<div class="muted-note">No transactions found.</div>`;

    container.innerHTML = `
      <div class="sheet-head">
        <div class="holding-left">
          ${avatarHtml(h.symbol, "lg")}
          <div>
            <div id="sheet-title" style="font-size:18px;font-weight:800;">${esc(h.symbol)} <span style="font-size:13px;font-weight:500;color:var(--text-muted)">${esc(h.name !== h.symbol ? h.name : "")}</span></div>
            <div class="tabular" style="font-size:13px;color:var(--text-muted)">${fmtPrice(h.price)} · ${chHtml}</div>
          </div>
        </div>
        <div style="display:flex;gap:6px;align-items:center;">
          ${h.has_live_feed ? `<button id="sheet-refresh-sym" class="ghost-btn">Refresh</button>` : ""}
          <button id="sheet-close" class="icon-btn" style="width:40px;height:40px;" aria-label="Close">✕</button>
        </div>
      </div>

      <div class="kpi-grid" style="margin-top:14px;">
        <div class="kpi-cell">
          <div class="kpi-label">Market Value</div>
          <div class="kpi-val tabular">${fmtUsd(h.value)}</div>
          <div class="kpi-sub tabular">${h.share_pct.toFixed(1)}% of portfolio</div>
        </div>
        <div class="kpi-cell">
          <div class="kpi-label">Unrealized P/L</div>
          <div class="kpi-val tabular ${pnlCls}">${fmtSignedUsd(h.unrealized_pnl)}</div>
          <div class="kpi-sub tabular ${pnlCls}">${fmtSignedPct(h.unrealized_pct)}</div>
        </div>
        <div class="kpi-cell">
          <div class="kpi-label">Quantity Held</div>
          <div class="kpi-val tabular">${fmtQty(h.qty)}</div>
          <div class="kpi-sub tabular">Avg cost ${fmtPrice(h.avg_cost)}</div>
        </div>
        <div class="kpi-cell">
          <div class="kpi-label">Carried Cost Basis</div>
          <div class="kpi-val tabular">${fmtUsd(h.cost_basis)}</div>
          <div class="kpi-sub">${esc(h.asset_type === "metal" ? "Precious metal" : "Average basis")}</div>
        </div>
      </div>

      <div style="margin-top:14px;">
        <div class="vvc-bars">
          <div class="vvc-bar-line">
            <span class="vvc-bar-lbl">Value</span>
            <div class="vvc-track"><div class="vvc-fill ${h.unrealized_pnl >= 0 ? "val-pos" : "val-neg"}" style="width:${valPct.toFixed(1)}%"></div></div>
            <span class="vvc-bar-num tabular">${fmtUsd(h.value)}</span>
          </div>
          <div class="vvc-bar-line">
            <span class="vvc-bar-lbl">Basis</span>
            <div class="vvc-track"><div class="vvc-fill cost" style="width:${costPct.toFixed(1)}%"></div></div>
            <span class="vvc-bar-num tabular muted">${fmtUsd(h.cost_basis)}</span>
          </div>
        </div>
      </div>

      <div class="sheet-actions-grid">
        <button class="primary-btn sm" style="width:100%;padding:10px 8px;" data-quick-trade="Buy" data-sym="${esc(symbol)}">Buy ${esc(symbol)}</button>
        <button class="ghost-btn" data-quick-trade="Swap" data-sym="${esc(symbol)}">Swap</button>
        <button class="ghost-btn" data-quick-trade="Sell" data-sym="${esc(symbol)}">Sell</button>
      </div>

      <div style="margin-top:14px;padding-top:12px;border-top:1px solid var(--border);">
        <div class="eyebrow" style="margin-bottom:8px;">Recent ${esc(symbol)} Activity</div>
        <div class="activity-list">${txHtml}</div>
      </div>

      <details style="margin-top:14px;padding-top:12px;border-top:1px solid var(--border);">
        <summary class="guide-summary" style="font-size:12.5px;color:var(--text-muted);">Manual Price Override (USD)</summary>
        <div class="inline-override">
          <input id="sheet-override-input" class="field-input tabular" type="number" step="any" min="0" value="${h.price}" inputmode="decimal" />
          <button id="sheet-override-save" class="primary-btn sm">Save</button>
        </div>
      </details>
    `;

    document.getElementById("sheet-close").addEventListener("click", closeAssetSheet);
    const refBtn = document.getElementById("sheet-refresh-sym");
    if (refBtn) {
      refBtn.addEventListener("click", async () => {
        refBtn.disabled = true;
        refBtn.textContent = "…";
        await loadAll({ live: true, symbol });
        showToast(`Refreshed ${symbol}`);
      });
    }

    document.getElementById("sheet-override-save").addEventListener("click", async () => {
      const val = parseFloat(document.getElementById("sheet-override-input").value);
      if (Number.isNaN(val) || val < 0) {
        showToast("Enter a valid price", true);
        return;
      }
      const res = await fetch("/api/prices", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ prices: { [symbol]: val } }),
      });
      if (res.ok) {
        showToast(`Saved ${symbol} at ${fmtPrice(val)}`);
        await loadAll({ live: false });
      } else {
        showToast("Failed to save price", true);
      }
    });

    container.querySelectorAll("[data-quick-trade]").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.tradeMode = btn.dataset.quickTrade;
        state.tradePrefill = btn.dataset.sym;
        closeAssetSheet();
        switchTab("trade");
        renderTrade();
      });
    });
  }

  // ---------------- Rendering: Trade & AI Parse ----------------
  function renderTrade() {
    document.querySelectorAll(".trade-mode-btn").forEach((b) => {
      b.classList.toggle("active", b.dataset.mode === state.tradeMode);
    });

    const body = document.getElementById("trade-body");
    const holdings = state.data.holdings || [];
    const heldMap = Object.fromEntries(holdings.map((h) => [h.symbol, h]));
    const heldSyms = holdings.map((h) => h.symbol).sort();
    const known = state.data.known_assets || [];
    const allSyms = Array.from(new Set([...known, ...heldSyms])).sort();

    if (state.tradeMode === "ai") {
      const parsedHtml =
        state.aiParsed && state.aiParsed.length
          ? `
            <div class="ai-parsed-list">
              <div class="eyebrow">Parsed ${state.aiParsed.length} Transaction(s) — Review</div>
              ${state.aiParsed
                .map(
                  (t, i) => `
                <div class="ai-parsed-item">
                  <div class="tx-top">
                    <span class="tx-badge ${t.txn_type.toLowerCase()}">${esc(t.txn_type)}</span>
                    <span class="tx-date">${esc(t.date || "Today")}</span>
                  </div>
                  <div class="tx-flow tabular" style="margin-top:4px;">
                    ${esc(t.from_asset || "—")} ${fmtQty(t.from_amount)} → ${esc(t.to_asset || "—")} ${fmtQty(t.to_amount)}
                  </div>
                  ${t.fee_usd ? `<div class="tx-notes">Fee: ${fmtUsd(t.fee_usd)}</div>` : ""}
                  ${t.notes ? `<div class="tx-notes">${esc(t.notes)}</div>` : ""}
                </div>`
                )
                .join("")}
              <div class="field-row-2" style="margin-top:6px;">
                <button id="ai-record-all" class="primary-btn">Record All</button>
                <button id="ai-discard" class="ghost-btn">Discard</button>
              </div>
            </div>
          `
          : "";

      body.innerHTML = `
        <div class="form-grid">
          <div class="field-group">
            <label class="field-label-row" for="ai-text">Describe your trade(s) in plain English</label>
            <textarea id="ai-text" class="field-input" placeholder="e.g. Bought 200 ADA for $85, then swapped 100 ADA for 450 IAG with $0.50 fee"></textarea>
          </div>
          <div class="field-group">
            <div class="field-label-row">Receipt / Exchange Screenshot (optional)</div>
            <div class="upload-row">
              <label class="ghost-btn" for="ai-image-input">Attach Screenshot</label>
              <input id="ai-image-input" type="file" accept="image/*" class="hidden" />
              <span id="ai-file-name" class="muted" style="font-size:12px;">${state.aiFile ? esc(state.aiFile.name) : "No file selected"}</span>
            </div>
          </div>
          <button id="ai-parse-submit" class="primary-btn">Parse with AI</button>
          ${parsedHtml}
        </div>
      `;

      document.getElementById("ai-image-input").addEventListener("change", (e) => {
        state.aiFile = e.target.files[0] || null;
        document.getElementById("ai-file-name").textContent = state.aiFile
          ? state.aiFile.name
          : "No file selected";
      });

      document.getElementById("ai-parse-submit").addEventListener("click", async () => {
        const text = document.getElementById("ai-text").value.trim();
        if (!text && !state.aiFile) {
          showToast("Describe a trade or attach a screenshot first", true);
          return;
        }
        const btn = document.getElementById("ai-parse-submit");
        btn.disabled = true;
        btn.textContent = "Parsing…";
        try {
          const fd = new FormData();
          fd.append("text", text);
          if (state.aiFile) fd.append("image", state.aiFile);
          const res = await fetch("/api/ai-parse", { method: "POST", body: fd });
          const j = await res.json();
          if (!res.ok) throw new Error(j.error || "AI parse failed");
          if (!j.transactions || !j.transactions.length) {
            showToast("No transactions extracted — try being more explicit", true);
          } else {
            state.aiParsed = j.transactions;
            renderTrade();
          }
        } catch (err) {
          showToast(err.message, true);
        } finally {
          btn.disabled = false;
          btn.textContent = "Parse with AI";
        }
      });

      const recBtn = document.getElementById("ai-record-all");
      if (recBtn) {
        recBtn.addEventListener("click", async () => {
          recBtn.disabled = true;
          const res = await fetch("/api/transactions/batch", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ transactions: state.aiParsed }),
          });
          const j = await res.json();
          if (res.ok) {
            showToast(`Recorded ${j.recorded} transaction(s)`);
            state.aiParsed = null;
            state.aiFile = null;
            await loadAll({ live: false });
            switchTab("overview");
          } else {
            showToast(j.error || "Failed to record", true);
            recBtn.disabled = false;
          }
        });
      }
      const discBtn = document.getElementById("ai-discard");
      if (discBtn) {
        discBtn.addEventListener("click", () => {
          state.aiParsed = null;
          renderTrade();
        });
      }
      return;
    }

    const mode = state.tradeMode;
    const prefill = state.tradePrefill || (heldSyms[0] || allSyms[0] || "BTC");
    state.tradePrefill = null;

    const opts = (list, selected, allowNew = false) =>
      list.map((s) => `<option value="${esc(s)}" ${s === selected ? "selected" : ""}>${esc(s)}</option>`).join("") +
      (allowNew ? `<option value="__NEW__">+ New symbol…</option>` : "");

    const dateDefault = new Date().toISOString().slice(0, 16);

    if (mode === "Buy") {
      body.innerHTML = `
        <form id="trade-form" class="form-grid">
          <div class="field-group">
            <label class="field-label-row">Asset Received</label>
            <select id="f-to-asset" class="field-input">${opts(allSyms, prefill, true)}</select>
            <input id="f-new-sym" class="field-input hidden" placeholder="Enter ticker (e.g. SOL)" />
          </div>
          <div class="field-row-2">
            <div class="field-group">
              <label class="field-label-row">USD Spent</label>
              <input id="f-from-amt" class="field-input tabular" type="number" step="any" min="0" inputmode="decimal" placeholder="100.00" required />
            </div>
            <div class="field-group">
              <label class="field-label-row">Qty Received</label>
              <input id="f-to-amt" class="field-input tabular" type="number" step="any" min="0" inputmode="decimal" placeholder="0.00" required />
            </div>
          </div>
          <div id="live-preview" class="preview-box hidden"></div>
          <details>
            <summary class="muted" style="font-size:12.5px;cursor:pointer;">Fee, Backdate &amp; Notes (optional)</summary>
            <div class="form-grid" style="margin-top:10px;">
              <div class="field-row-2">
                <div class="field-group">
                  <label class="field-label-row">Extra Fee (USD)</label>
                  <input id="f-fee" class="field-input tabular" type="number" step="any" min="0" value="0" inputmode="decimal" />
                </div>
                <div class="field-group">
                  <label class="field-label-row">Date / Time</label>
                  <input id="f-ts" class="field-input" type="datetime-local" value="${dateDefault}" />
                </div>
              </div>
              <div class="field-group">
                <label class="field-label-row">Notes</label>
                <input id="f-notes" class="field-input" placeholder="Exchange, wallet, tx ref…" />
              </div>
            </div>
          </details>
          <button type="submit" class="primary-btn">Record Buy</button>
        </form>
      `;

      const sel = document.getElementById("f-to-asset");
      const newSym = document.getElementById("f-new-sym");
      sel.addEventListener("change", () => newSym.classList.toggle("hidden", sel.value !== "__NEW__"));

      const updatePrev = () => {
        const usd = parseFloat(document.getElementById("f-from-amt").value) || 0;
        const qty = parseFloat(document.getElementById("f-to-amt").value) || 0;
        const fee = parseFloat(document.getElementById("f-fee").value) || 0;
        const sym = sel.value === "__NEW__" ? newSym.value.trim().toUpperCase() || "TOKEN" : sel.value;
        const box = document.getElementById("live-preview");
        if (usd > 0 && qty > 0) {
          box.classList.remove("hidden");
          box.innerHTML = `Total basis: <strong>${fmtUsd(usd + fee)}</strong> · Effective unit cost: <strong>${fmtPrice((usd + fee) / qty)} / ${esc(sym)}</strong>`;
        } else {
          box.classList.add("hidden");
        }
      };
      ["f-from-amt", "f-to-amt", "f-fee", "f-to-asset", "f-new-sym"].forEach((id) =>
        document.getElementById(id).addEventListener("input", updatePrev)
      );

      document.getElementById("trade-form").addEventListener("submit", async (e) => {
        e.preventDefault();
        const toAsset = sel.value === "__NEW__" ? newSym.value.trim().toUpperCase() : sel.value;
        await submitTrade({
          txn_type: "Buy",
          from_asset: "USD",
          from_amount: parseFloat(document.getElementById("f-from-amt").value) || 0,
          to_asset: toAsset,
          to_amount: parseFloat(document.getElementById("f-to-amt").value) || 0,
          fee_usd: parseFloat(document.getElementById("f-fee").value) || 0,
          notes: document.getElementById("f-notes").value,
          timestamp: document.getElementById("f-ts").value.replace("T", " "),
        });
      });
    } else if (mode === "Swap") {
      const fromDefault = heldSyms.includes(prefill) ? prefill : heldSyms[0] || allSyms[0];
      const toDefault = allSyms.find((s) => s !== fromDefault) || "BTC";
      body.innerHTML = `
        <form id="trade-form" class="form-grid">
          <div class="field-row-2">
            <div class="field-group">
              <div class="field-label-row">
                <span>Send Asset</span>
                <button type="button" id="btn-max" class="max-btn">Max</button>
              </div>
              <select id="f-from-asset" class="field-input">${opts(heldSyms.length ? heldSyms : allSyms, fromDefault)}</select>
            </div>
            <div class="field-group">
              <label class="field-label-row">Amount Sent</label>
              <input id="f-from-amt" class="field-input tabular" type="number" step="any" min="0" inputmode="decimal" required />
            </div>
          </div>
          <div id="held-hint" class="muted" style="font-size:12px;margin-top:-6px;"></div>
          <div class="field-row-2">
            <div class="field-group">
              <label class="field-label-row">Receive Asset</label>
              <select id="f-to-asset" class="field-input">${opts(allSyms, toDefault, true)}</select>
              <input id="f-new-sym" class="field-input hidden" placeholder="New ticker" />
            </div>
            <div class="field-group">
              <label class="field-label-row">Amount Received</label>
              <input id="f-to-amt" class="field-input tabular" type="number" step="any" min="0" inputmode="decimal" required />
            </div>
          </div>
          <div id="live-preview" class="preview-box hidden"></div>
          <details>
            <summary class="muted" style="font-size:12.5px;cursor:pointer;">Fee, Backdate &amp; Notes (optional)</summary>
            <div class="form-grid" style="margin-top:10px;">
              <div class="field-row-2">
                <div class="field-group">
                  <label class="field-label-row">Fee (USD)</label>
                  <input id="f-fee" class="field-input tabular" type="number" step="any" min="0" value="0" inputmode="decimal" />
                </div>
                <div class="field-group">
                  <label class="field-label-row">Date / Time</label>
                  <input id="f-ts" class="field-input" type="datetime-local" value="${dateDefault}" />
                </div>
              </div>
              <div class="field-group">
                <label class="field-label-row">Notes</label>
                <input id="f-notes" class="field-input" placeholder="DEX, wallet, reason…" />
              </div>
            </div>
          </details>
          <button type="submit" class="primary-btn">Record Swap</button>
        </form>
      `;

      const fSel = document.getElementById("f-from-asset");
      const tSel = document.getElementById("f-to-asset");
      const newSym = document.getElementById("f-new-sym");
      tSel.addEventListener("change", () => newSym.classList.toggle("hidden", tSel.value !== "__NEW__"));

      const updateSwapHint = () => {
        const h = heldMap[fSel.value];
        document.getElementById("held-hint").textContent = h
          ? `Available: ${fmtQty(h.qty)} ${h.symbol} (avg basis ${fmtPrice(h.avg_cost)})`
          : "No current balance";

        const fAmt = parseFloat(document.getElementById("f-from-amt").value) || 0;
        const tAmt = parseFloat(document.getElementById("f-to-amt").value) || 0;
        const fee = parseFloat(document.getElementById("f-fee").value) || 0;
        const toSym = tSel.value === "__NEW__" ? newSym.value.trim().toUpperCase() || "TOKEN" : tSel.value;
        const box = document.getElementById("live-preview");
        if (h && fAmt > 0 && tAmt > 0) {
          const carried = h.avg_cost * fAmt + fee;
          box.classList.remove("hidden");
          box.innerHTML = `Basis transferring to ${esc(toSym)}: <strong>${fmtUsd(carried)}</strong> (${fmtPrice(carried / tAmt)}/${esc(toSym)}). No realized P/L on swap.`;
        } else {
          box.classList.add("hidden");
        }
      };

      document.getElementById("btn-max").addEventListener("click", () => {
        const h = heldMap[fSel.value];
        if (h) {
          document.getElementById("f-from-amt").value = h.qty;
          updateSwapHint();
        }
      });

      ["f-from-asset", "f-from-amt", "f-to-asset", "f-to-amt", "f-fee", "f-new-sym"].forEach((id) =>
        document.getElementById(id).addEventListener("input", updateSwapHint)
      );
      updateSwapHint();

      document.getElementById("trade-form").addEventListener("submit", async (e) => {
        e.preventDefault();
        const toAsset = tSel.value === "__NEW__" ? newSym.value.trim().toUpperCase() : tSel.value;
        await submitTrade({
          txn_type: "Swap",
          from_asset: fSel.value,
          from_amount: parseFloat(document.getElementById("f-from-amt").value) || 0,
          to_asset: toAsset,
          to_amount: parseFloat(document.getElementById("f-to-amt").value) || 0,
          fee_usd: parseFloat(document.getElementById("f-fee").value) || 0,
          notes: document.getElementById("f-notes").value,
          timestamp: document.getElementById("f-ts").value.replace("T", " "),
        });
      });
    } else if (mode === "Sell") {
      const fromDefault = heldSyms.includes(prefill) ? prefill : heldSyms[0] || allSyms[0];
      body.innerHTML = `
        <form id="trade-form" class="form-grid">
          <div class="field-group">
            <div class="field-label-row">
              <span>Asset Sold</span>
              <button type="button" id="btn-max" class="max-btn">Max</button>
            </div>
            <select id="f-from-asset" class="field-input">${opts(heldSyms.length ? heldSyms : allSyms, fromDefault)}</select>
          </div>
          <div id="held-hint" class="muted" style="font-size:12px;margin-top:-6px;"></div>
          <div class="field-row-2">
            <div class="field-group">
              <label class="field-label-row">Amount Sold</label>
              <input id="f-from-amt" class="field-input tabular" type="number" step="any" min="0" inputmode="decimal" required />
            </div>
            <div class="field-group">
              <label class="field-label-row">USD Received</label>
              <input id="f-to-amt" class="field-input tabular" type="number" step="any" min="0" inputmode="decimal" required />
            </div>
          </div>
          <div id="live-preview" class="preview-box hidden"></div>
          <details>
            <summary class="muted" style="font-size:12.5px;cursor:pointer;">Fee, Backdate &amp; Notes (optional)</summary>
            <div class="form-grid" style="margin-top:10px;">
              <div class="field-row-2">
                <div class="field-group">
                  <label class="field-label-row">Fee (USD)</label>
                  <input id="f-fee" class="field-input tabular" type="number" step="any" min="0" value="0" inputmode="decimal" />
                </div>
                <div class="field-group">
                  <label class="field-label-row">Date / Time</label>
                  <input id="f-ts" class="field-input" type="datetime-local" value="${dateDefault}" />
                </div>
              </div>
              <div class="field-group">
                <label class="field-label-row">Notes</label>
                <input id="f-notes" class="field-input" placeholder="Exchange, cashout notes…" />
              </div>
            </div>
          </details>
          <button type="submit" class="primary-btn">Record Sell</button>
        </form>
      `;

      const fSel = document.getElementById("f-from-asset");
      const updateSellHint = () => {
        const h = heldMap[fSel.value];
        document.getElementById("held-hint").textContent = h
          ? `Available: ${fmtQty(h.qty)} ${h.symbol} (avg basis ${fmtPrice(h.avg_cost)})`
          : "No current balance";

        const qty = parseFloat(document.getElementById("f-from-amt").value) || 0;
        const usd = parseFloat(document.getElementById("f-to-amt").value) || 0;
        const fee = parseFloat(document.getElementById("f-fee").value) || 0;
        const box = document.getElementById("live-preview");
        if (h && qty > 0) {
          const slice = h.avg_cost * qty;
          const realized = usd - slice - fee;
          const cls = realized >= 0 ? "pos" : "neg";
          box.classList.remove("hidden");
          box.innerHTML = `Carried basis removed: <strong>${fmtUsd(slice)}</strong> · Est. Realized P/L: <strong class="${cls}">${fmtSignedUsd(realized)}</strong>`;
        } else {
          box.classList.add("hidden");
        }
      };

      document.getElementById("btn-max").addEventListener("click", () => {
        const h = heldMap[fSel.value];
        if (h) {
          document.getElementById("f-from-amt").value = h.qty;
          updateSellHint();
        }
      });

      ["f-from-asset", "f-from-amt", "f-to-amt", "f-fee"].forEach((id) =>
        document.getElementById(id).addEventListener("input", updateSellHint)
      );
      updateSellHint();

      document.getElementById("trade-form").addEventListener("submit", async (e) => {
        e.preventDefault();
        await submitTrade({
          txn_type: "Sell",
          from_asset: fSel.value,
          from_amount: parseFloat(document.getElementById("f-from-amt").value) || 0,
          to_asset: "USD",
          to_amount: parseFloat(document.getElementById("f-to-amt").value) || 0,
          fee_usd: parseFloat(document.getElementById("f-fee").value) || 0,
          notes: document.getElementById("f-notes").value,
          timestamp: document.getElementById("f-ts").value.replace("T", " "),
        });
      });
    } else if (mode === "Spend") {
      const fromDefault = heldSyms.includes(prefill) ? prefill : heldSyms[0] || allSyms[0];
      body.innerHTML = `
        <form id="trade-form" class="form-grid">
          <div class="field-group">
            <div class="field-label-row">
              <span>Asset Spent</span>
              <button type="button" id="btn-max" class="max-btn">Max</button>
            </div>
            <select id="f-from-asset" class="field-input">${opts(heldSyms.length ? heldSyms : allSyms, fromDefault)}</select>
          </div>
          <div id="held-hint" class="muted" style="font-size:12px;margin-top:-6px;"></div>
          <div class="field-group">
            <label class="field-label-row">Amount Spent</label>
            <input id="f-from-amt" class="field-input tabular" type="number" step="any" min="0" inputmode="decimal" required />
          </div>
          <div id="live-preview" class="preview-box hidden"></div>
          <div class="field-group">
            <label class="field-label-row">What was it spent on?</label>
            <input id="f-notes" class="field-input" placeholder="VPN, gift, merchant, server…" />
          </div>
          <details>
            <summary class="muted" style="font-size:12.5px;cursor:pointer;">Fee &amp; Backdate (optional)</summary>
            <div class="field-row-2" style="margin-top:10px;">
              <div class="field-group">
                <label class="field-label-row">Fee (USD)</label>
                <input id="f-fee" class="field-input tabular" type="number" step="any" min="0" value="0" inputmode="decimal" />
              </div>
              <div class="field-group">
                <label class="field-label-row">Date / Time</label>
                <input id="f-ts" class="field-input" type="datetime-local" value="${dateDefault}" />
              </div>
            </div>
          </details>
          <button type="submit" class="primary-btn">Record Spend</button>
        </form>
      `;

      const fSel = document.getElementById("f-from-asset");
      const updateSpendHint = () => {
        const h = heldMap[fSel.value];
        document.getElementById("held-hint").textContent = h
          ? `Available: ${fmtQty(h.qty)} ${h.symbol} (avg basis ${fmtPrice(h.avg_cost)})`
          : "No current balance";
        const qty = parseFloat(document.getElementById("f-from-amt").value) || 0;
        const box = document.getElementById("live-preview");
        if (h && qty > 0) {
          box.classList.remove("hidden");
          box.innerHTML = `Basis removed: <strong>${fmtUsd(h.avg_cost * qty)}</strong> · Recorded as consumption (no realized P/L).`;
        } else {
          box.classList.add("hidden");
        }
      };

      document.getElementById("btn-max").addEventListener("click", () => {
        const h = heldMap[fSel.value];
        if (h) {
          document.getElementById("f-from-amt").value = h.qty;
          updateSpendHint();
        }
      });

      ["f-from-asset", "f-from-amt"].forEach((id) =>
        document.getElementById(id).addEventListener("input", updateSpendHint)
      );
      updateSpendHint();

      document.getElementById("trade-form").addEventListener("submit", async (e) => {
        e.preventDefault();
        await submitTrade({
          txn_type: "Spend",
          from_asset: fSel.value,
          from_amount: parseFloat(document.getElementById("f-from-amt").value) || 0,
          to_asset: null,
          to_amount: 0,
          fee_usd: parseFloat(document.getElementById("f-fee").value) || 0,
          notes: document.getElementById("f-notes").value,
          timestamp: document.getElementById("f-ts").value.replace("T", " "),
        });
      });
    }
  }

  async function submitTrade(payload) {
    const res = await fetch("/api/transactions", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
    });
    const j = await res.json();
    if (!res.ok) {
      showToast(j.error || "Could not record transaction", true);
      return;
    }
    showToast(`${payload.txn_type} recorded`);
    await loadAll({ live: false });
    switchTab("overview");
  }

  // ---------------- Rendering: Activity Ledger ----------------
  function txKindClass(txnType) {
    const t = String(txnType || "").toLowerCase();
    if (t.startsWith("buy")) return "buy";
    if (t.startsWith("sell")) return "sell";
    if (t.startsWith("swap")) return "swap";
    if (t.startsWith("spend")) return "spend";
    return "deposit";
  }

  function miniAvatarHtml(symbol, size = 18) {
    const color = colorForSymbol(symbol);
    const sym = esc(symbol);
    if (!KNOWN_LOGO_SYMBOLS.has(symbol)) {
      return `<span class="legend-dot-wrap" style="width:${size}px;height:${size}px;background:${color}22"><span class="legend-dot-fallback" style="background:${color};width:${Math.max(8, size - 8)}px;height:${Math.max(8, size - 8)}px;border-radius:50%;display:inline-block"></span></span>`;
    }
    return `<span class="legend-dot-wrap" style="width:${size}px;height:${size}px;background:${color}22"><span class="legend-dot-fallback" style="background:${color};width:${Math.max(8, size - 8)}px;height:${Math.max(8, size - 8)}px;border-radius:50%;display:inline-block"></span><img class="legend-dot-img" src="${logoUri(symbol)}" alt="${sym} logo" loading="lazy" onerror="this.remove();" /></span>`;
  }

  function renderTxRowHtml(t) {
    const cls = txKindClass(t.txn_type);
    const label = cls === "deposit" ? "Deposit" : t.txn_type;
    const assetImg = (sym, size = 18) =>
      sym
        ? `<span class="tx-asset"><span class="tx-asset-logo" style="width:${size}px;height:${size}px;border-radius:${size * 0.35}px;"><img src="${logoUri(sym)}" alt="${esc(sym)}" loading="lazy" onerror="this.remove();" /></span><span class="tx-asset-sym">${esc(sym)}</span></span>`
        : "";
    const fromPart = t.from_asset
      ? t.from_asset === "USD"
        ? `<span class="tx-asset"><span class="tx-asset-logo usd" style="width:18px;height:18px;border-radius:50%;">$</span><span class="tx-asset-sym">USD</span></span><span class="tx-amt">${fmtUsd(t.from_amount)}</span>`
        : `${assetImg(t.from_asset)}<span class="tx-amt tabular">${fmtQty(t.from_amount)}</span>`
      : "";
    const toPart = t.to_asset
      ? t.to_asset === "USD"
        ? `<span class="tx-asset"><span class="tx-asset-logo usd" style="width:18px;height:18px;border-radius:50%;">$</span><span class="tx-asset-sym">USD</span></span><span class="tx-amt">${fmtUsd(t.to_amount)}</span>`
        : `${assetImg(t.to_asset)}<span class="tx-amt tabular">${fmtQty(t.to_amount)}</span>`
      : "";
    const flow =
      fromPart && toPart
        ? `<span class="tx-flow-row">${fromPart}<span class="tx-arrow">→</span>${toPart}</span>`
        : fromPart || toPart || "—";
    const feeTxt = t.fee_usd && Number(t.fee_usd) > 0 ? ` · fee ${fmtUsd(t.fee_usd)}` : "";
    const dateStr = String(t.timestamp || "").slice(0, 16);

    return `
      <div class="tx-row">
        <div class="tx-top">
          <span class="tx-badge ${cls}">${esc(label)}</span>
          <span class="tx-date tabular">${esc(dateStr)}${feeTxt}</span>
        </div>
        <div class="tx-flow">${flow}</div>
        ${t.notes ? `<div class="tx-notes">${esc(t.notes)}</div>` : ""}
      </div>
    `;
  }

  function renderActivity() {
    const assetSelect = document.getElementById("activity-asset-filter");
    const known = state.data.known_assets || [];
    const currentSel = state.activityAsset;
    assetSelect.innerHTML =
      `<option value="">All Assets</option>` +
      known
        .map(
          (s) =>
            `<option value="${esc(s)}" ${s === currentSel ? "selected" : ""}>${esc(s)}</option>`
        )
        .join("");

    const q = state.activityQuery.trim().toLowerCase();
    const filtered = state.transactions.filter((t) => {
      if (state.activityType !== "All") {
        const k = txKindClass(t.txn_type);
        if (k !== state.activityType.toLowerCase()) return false;
      }
      if (state.activityAsset) {
        if (t.from_asset !== state.activityAsset && t.to_asset !== state.activityAsset) return false;
      }
      if (q) {
        const hay = `${t.txn_type} ${t.from_asset || ""} ${t.to_asset || ""} ${t.notes || ""} ${t.timestamp || ""}`.toLowerCase();
        if (!hay.includes(q)) return false;
      }
      return true;
    });

    document.getElementById("activity-count").textContent = filtered.length;
    const list = document.getElementById("activity-list");
    list.innerHTML = filtered.length
      ? filtered.map(renderTxRowHtml).join("")
      : `<div class="empty-state">No matching transactions.</div>`;
  }

  // ---------------- Rendering: Market / Prices ----------------
  function renderPrices() {
    const list = document.getElementById("prices-list");
    const rows = state.data.prices || [];
    const saveBtn = document.getElementById("btn-save-prices");
    saveBtn.disabled = Object.keys(state.dirtyPrices).length === 0;

    list.innerHTML = rows
      .map((r) => {
        const val =
          state.dirtyPrices[r.symbol] !== undefined
            ? state.dirtyPrices[r.symbol]
            : r.current_price_usd;
        const upd = r.updated_at ? String(r.updated_at).slice(0, 16).replace("T", " ") : "never";
        return `
          <div class="price-row">
            <div>
              <div class="price-sym-line">
                <span>${esc(r.symbol)}</span>
                <span class="feed-tag ${r.has_live_feed ? "live" : "manual"}">${r.has_live_feed ? "live" : "manual"}</span>
              </div>
              <div class="muted" style="font-size:11.5px;">${esc(r.name)} · ${esc(upd)}</div>
            </div>
            <input
              class="field-input price-input tabular"
              type="number"
              step="any"
              min="0"
              inputmode="decimal"
              data-price-sym="${esc(r.symbol)}"
              value="${val}"
            />
          </div>
        `;
      })
      .join("");

    list.querySelectorAll("[data-price-sym]").forEach((inp) => {
      inp.addEventListener("input", () => {
        const sym = inp.dataset.priceSym;
        state.dirtyPrices[sym] = inp.value;
        saveBtn.disabled = false;
      });
    });
  }

  // ---------------- Navigation & Global Events ----------------
  function switchTab(tab) {
    state.activeTab = tab;
    document.querySelectorAll(".tab-view").forEach((s) => {
      s.classList.toggle("active", s.dataset.tab === tab);
    });
    document.querySelectorAll(".nav-item").forEach((b) => {
      b.classList.toggle("active", b.dataset.nav === tab);
    });
    window.scrollTo({ top: 0, behavior: "instant" });
  }

  function wireEvents() {
    document.querySelectorAll(".nav-item").forEach((btn) => {
      btn.addEventListener("click", () => switchTab(btn.dataset.nav));
    });

    document.querySelectorAll(".seg-mini-btn").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.lens = btn.dataset.lens;
        localStorage.setItem("ts_lens", state.lens);
        renderHeader();
        renderHero();
      });
    });

    document.getElementById("btn-refresh-all").addEventListener("click", async () => {
      await loadAll({ live: true, force: true });
      showToast("Prices synced from CoinGecko");
    });

    document.querySelectorAll(".seg-tab").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.chartMode = btn.dataset.chart;
        renderChart();
      });
    });

    document.querySelectorAll(".sort-btn").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.sortBy = btn.dataset.sort;
        renderHoldings();
      });
    });

    document.querySelectorAll(".trade-mode-btn").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.tradeMode = btn.dataset.mode;
        renderTrade();
      });
    });

    document.getElementById("activity-search").addEventListener("input", (e) => {
      state.activityQuery = e.target.value;
      renderActivity();
    });

    document.getElementById("activity-asset-filter").addEventListener("change", (e) => {
      state.activityAsset = e.target.value;
      renderActivity();
    });

    document.querySelectorAll("#activity-type-chips .chip").forEach((chip) => {
      chip.addEventListener("click", () => {
        state.activityType = chip.dataset.type;
        document.querySelectorAll("#activity-type-chips .chip").forEach((c) =>
          c.classList.toggle("active", c === chip)
        );
        renderActivity();
      });
    });

    document.getElementById("btn-save-prices").addEventListener("click", async () => {
      const payload = {};
      for (const [k, v] of Object.entries(state.dirtyPrices)) {
        const num = parseFloat(v);
        if (Number.isNaN(num) || num < 0) {
          showToast(`Invalid price for ${k}`, true);
          return;
        }
        payload[k] = num;
      }
      const res = await fetch("/api/prices", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ prices: payload }),
      });
      if (res.ok) {
        state.dirtyPrices = {};
        showToast("Prices saved");
        await loadAll({ live: false });
      } else {
        showToast("Failed to save prices", true);
      }
    });

    document.getElementById("asset-sheet-backdrop").addEventListener("click", (e) => {
      if (e.target.id === "asset-sheet-backdrop") closeAssetSheet();
    });

    document.addEventListener("keydown", (e) => {
      if (e.key === "Escape" && state.sheetSymbol) closeAssetSheet();
    });
  }

  wireEvents();
  loadAll({ live: true });
})();
