import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Brand hexagon mark matching web HUD SVG.
class TsBrandMark extends StatelessWidget {
  const TsBrandMark({super.key, this.size = 20});

  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(size, size),
      painter: _HexBrandPainter(),
    );
  }
}

class _HexBrandPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = kTsGold
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()
      ..color = kTsGold.withValues(alpha: 0.12)
      ..style = PaintingStyle.fill;
    final inner = Paint()
      ..color = kTsGold.withValues(alpha: 0.75)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;

    final w = size.width;
    final h = size.height;
    final path = Path()
      ..moveTo(w * 0.5, h * 0.104)
      ..lineTo(w * 0.833, h * 0.3)
      ..lineTo(w * 0.833, h * 0.7)
      ..lineTo(w * 0.5, h * 0.896)
      ..lineTo(w * 0.167, h * 0.7)
      ..lineTo(w * 0.167, h * 0.3)
      ..close();
    canvas.drawPath(path, fill);
    canvas.drawPath(path, stroke);

    canvas.drawLine(Offset(w * 0.5, h * 0.104), Offset(w * 0.5, h * 0.896), inner);
    canvas.drawLine(Offset(w * 0.167, h * 0.3), Offset(w * 0.5, h * 0.5), inner);
    canvas.drawLine(Offset(w * 0.833, h * 0.3), Offset(w * 0.5, h * 0.5), inner);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Thin sticky HUD header (web `.hud-header`).
class TsHudHeader extends StatelessWidget {
  const TsHudHeader({
    super.key,
    required this.trailing,
  });

  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          height: 52 + top,
          padding: EdgeInsets.fromLTRB(14, top, 14, 0),
          decoration: BoxDecoration(
            color: const Color(0xDB090C12), // rgba(9,12,18,0.86)
            border: const Border(bottom: BorderSide(color: kTsBorder)),
          ),
          child: Row(
            children: <Widget>[
              const TsBrandMark(size: 20),
              const SizedBox(width: 8),
              const Text(
                'Table Salt',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.02,
                  color: kTsText,
                ),
              ),
              const Spacer(),
              trailing,
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact icon button (web `.icon-btn`).
class TsIconBtn extends StatelessWidget {
  const TsIconBtn({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.liveDot = false,
    this.liveStale = false,
    this.spinning = false,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;
  final bool liveDot;
  final bool liveStale;
  final bool spinning;

  @override
  Widget build(BuildContext context) {
    Widget child = SizedBox(
      width: 34,
      height: 34,
      child: Material(
        color: kTsSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: kTsBorder),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              spinning
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: kTsText),
                    )
                  : Icon(icon, size: 16, color: kTsText),
              if (liveDot)
                Positioned(
                  top: 5,
                  right: 5,
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: liveStale ? kTsDim : kTsGreen,
                      boxShadow: liveStale
                          ? null
                          : <BoxShadow>[
                              BoxShadow(color: kTsGreen.withValues(alpha: 0.85), blurRadius: 6),
                            ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (tooltip != null) {
      child = Tooltip(message: tooltip!, child: child);
    }
    return child;
  }
}

/// Bottom nav matching web `.bottom-nav` (4 items, h 62).
class TsBottomNav extends StatelessWidget {
  const TsBottomNav({
    super.key,
    required this.selectedIndex,
    required this.onSelect,
    this.clearSelection = false,
  });

  /// 0 Overview, 1 Trade, 2 Ledger, 3 Prices. Ignored when [clearSelection].
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final bool clearSelection;

  static const List<(IconData, String)> _items = <(IconData, String)>[
    (Icons.bar_chart_rounded, 'Overview'),
    (Icons.add_circle_outline, 'Trade'),
    (Icons.view_list_outlined, 'Ledger'),
    (Icons.show_chart, 'Prices'),
  ];

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          height: 62 + bottom,
          padding: EdgeInsets.only(left: 8, right: 8, bottom: bottom),
          decoration: const BoxDecoration(
            color: Color(0xEB090C12), // rgba(9,12,18,0.92)
            border: Border(top: BorderSide(color: kTsBorder)),
          ),
          child: Row(
            children: <Widget>[
              for (var i = 0; i < _items.length; i++)
                Expanded(
                  child: _NavItem(
                    icon: _items[i].$1,
                    label: _items[i].$2,
                    active: !clearSelection && selectedIndex == i,
                    onTap: () => onSelect(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = active ? kTsGold : kTsDim;
    return InkWell(
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(icon, size: 20, color: color),
          const SizedBox(height: 3),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Surface card (web `.card`). Optional hero gradient wash.
class TsCard extends StatelessWidget {
  const TsCard({
    super.key,
    required this.child,
    this.hero = false,
    this.padding = const EdgeInsets.all(16),
    this.margin,
  });

  final Widget child;
  final bool hero;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(18);
    Widget body = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(
          color: hero ? kTsGold.withValues(alpha: 0.18) : kTsBorder,
        ),
        color: hero ? null : kTsSurface,
        gradient: hero
            ? const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[Color(0xFF131926), kTsSurface],
              )
            : null,
      ),
      child: Stack(
        children: <Widget>[
          if (hero)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  gradient: RadialGradient(
                    center: const Alignment(1.0, -1.0),
                    radius: 1.2,
                    colors: <Color>[
                      kTsGold.withValues(alpha: 0.09),
                      Colors.transparent,
                    ],
                    stops: const <double>[0.0, 0.55],
                  ),
                ),
              ),
            ),
          Padding(padding: padding, child: child),
        ],
      ),
    );
    if (margin != null) {
      body = Padding(padding: margin!, child: body);
    }
    return body;
  }
}

/// Card header row: title (+ optional badge) left, trailing right.
class TsCardHeader extends StatelessWidget {
  const TsCardHeader({
    super.key,
    required this.title,
    this.count,
    this.trailing,
  });

  final String title;
  final int? count;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Row(
              children: <Widget>[
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.01,
                    color: kTsText,
                  ),
                ),
                if (count != null) ...[
                  const SizedBox(width: 6),
                  TsCountBadge(count: count!),
                ],
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Mini Fiat/Cypher seg (web `.seg-mini`).
class TsSegMini extends StatelessWidget {
  const TsSegMini({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final String selected; // 'fiat' | 'stack'
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: kTsSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: kTsBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _mini('fiat', 'Fiat'),
            _mini('stack', 'Cypher'),
          ],
        ),
      ),
    );
  }

  Widget _mini(String value, String label) {
    final active = selected == value;
    return Material(
      color: active ? kTsSurface2 : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: () => onChanged(value),
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: active ? kTsGold : kTsMuted,
            ),
          ),
        ),
      ),
    );
  }
}

/// Web-parity segmented tabs (gold-soft active state) — chart modes.
class TsSegTabs extends StatelessWidget {
  const TsSegTabs({
    super.key,
    required this.items,
    required this.selected,
    required this.onChanged,
  });

  final List<(String value, String label)> items;
  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: kTsBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: kTsBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          children: <Widget>[
            for (final item in items)
              Expanded(
                child: _SegTab(
                  label: item.$2,
                  active: selected == item.$1,
                  onTap: () => onChanged(item.$1),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SegTab extends StatelessWidget {
  const _SegTab({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? kTsGoldSoft : Colors.transparent,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: active ? kTsGold.withValues(alpha: 0.42) : Colors.transparent,
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: active ? Colors.white : kTsMuted,
            ),
          ),
        ),
      ),
    );
  }
}

/// Sort button group (web `.sort-group` / `.sort-btn`).
class TsSortGroup extends StatelessWidget {
  const TsSortGroup({
    super.key,
    required this.items,
    required this.selected,
    required this.onChanged,
  });

  final List<(String value, String label)> items;
  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: kTsBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: kTsBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (final item in items)
              Material(
                color: selected == item.$1 ? kTsGoldSoft : Colors.transparent,
                borderRadius: BorderRadius.circular(6),
                child: InkWell(
                  onTap: () => onChanged(item.$1),
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Text(
                      item.$2,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: selected == item.$1 ? kTsGold : kTsMuted,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class TsCountBadge extends StatelessWidget {
  const TsCountBadge({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: kTsSurface2,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$count',
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: kTsMuted,
        ),
      ),
    );
  }
}

class TsGhostBtn extends StatelessWidget {
  const TsGhostBtn({
    super.key,
    required this.label,
    required this.onTap,
    this.enabled = true,
  });

  final String label;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: kTsSurface2,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: const Color(0x24FFFFFF)), // border-strong
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: enabled ? kTsText : kTsDim,
            ),
          ),
        ),
      ),
    );
  }
}

class TsPrimaryBtn extends StatelessWidget {
  const TsPrimaryBtn({
    super.key,
    required this.label,
    required this.onTap,
    this.small = false,
    this.enabled = true,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool small;
  final bool enabled;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled && !busy ? 1 : 0.4,
      child: Material(
        color: kTsGold,
        borderRadius: BorderRadius.circular(small ? 9 : 12),
        child: InkWell(
          onTap: enabled && !busy ? onTap : null,
          borderRadius: BorderRadius.circular(small ? 9 : 12),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: small ? 12 : 16,
              vertical: small ? 7 : 12,
            ),
            child: busy
                ? SizedBox(
                    width: small ? 14 : 18,
                    height: small ? 14 : 18,
                    child: const CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Color(0xFF130F06),
                    ),
                  )
                : Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: small ? 12 : 14,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF130F06),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// Horizontal chip row (web `.chip-row` / `.chip`).
class TsChipRow extends StatelessWidget {
  const TsChipRow({
    super.key,
    required this.items,
    required this.selected,
    required this.onChanged,
  });

  final List<(String? value, String label)> items;
  final String? selected;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: <Widget>[
          for (final item in items) ...[
            _Chip(
              label: item.$2,
              active: selected == item.$1,
              onTap: () => onChanged(item.$1),
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? kTsGoldSoft : kTsBg,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: active ? kTsGold.withValues(alpha: 0.45) : kTsBorder,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: active ? kTsGold : kTsMuted,
            ),
          ),
        ),
      ),
    );
  }
}

/// Field input look (web `.field-input`).
class TsFieldInput extends StatelessWidget {
  const TsFieldInput({
    super.key,
    this.controller,
    this.hint,
    this.onChanged,
    this.prefix,
    this.suffix,
    this.dense = false,
    this.keyboardType,
    this.textAlign = TextAlign.start,
  });

  final TextEditingController? controller;
  final String? hint;
  final ValueChanged<String>? onChanged;
  final Widget? prefix;
  final Widget? suffix;
  final bool dense;
  final TextInputType? keyboardType;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      keyboardType: keyboardType,
      textAlign: textAlign,
      style: TextStyle(
        fontSize: dense ? 13 : 15,
        color: kTsText,
      ),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: const TextStyle(color: kTsDim),
        prefixIcon: prefix,
        suffixIcon: suffix,
        filled: true,
        fillColor: kTsBg,
        contentPadding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: dense ? 9 : 11,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: const BorderSide(color: Color(0x24FFFFFF)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: const BorderSide(color: Color(0x24FFFFFF)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: const BorderSide(color: kTsGold),
        ),
      ),
    );
  }
}

/// Trade mode strip (web `.trade-modes` / `.trade-mode-btn`).
class TsTradeModeRow extends StatelessWidget {
  const TsTradeModeRow({
    super.key,
    required this.modes,
    required this.selected,
    required this.onChanged,
  });

  final List<(String value, String label)> modes;
  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: kTsBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kTsBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          children: <Widget>[
            for (final m in modes)
              Expanded(
                child: Material(
                  color: selected == m.$1 ? kTsGold : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                  child: InkWell(
                    onTap: () => onChanged(m.$1),
                    borderRadius: BorderRadius.circular(9),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                      child: Text(
                        m.$2,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: selected == m.$1
                              ? const Color(0xFF130F06)
                              : kTsMuted,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Eyebrow label (11/700 tracking uppercase muted).
class TsEyebrow extends StatelessWidget {
  const TsEyebrow(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.1, // ~0.1em
        color: kTsMuted,
      ),
    );
  }
}

/// Hero value (36/800 white).
class TsHeroValue extends StatelessWidget {
  const TsHeroValue(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 36,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.03 * 36 / 10, // approx -0.03em
        height: 1.08,
        color: Colors.white,
      ),
    );
  }
}

/// Hero card with gold radial wash + gold-tinted border (web `.hero-card`).
/// Prefer [TsCard] with `hero: true` for new layouts; kept for compatibility.
class TsHeroCard extends StatelessWidget {
  const TsHeroCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TsCard(hero: true, child: child);
  }
}

/// One KPI cell (web `.kpi-cell`).
class TsKpi {
  const TsKpi(this.label, this.value, this.sub, [this.color]);

  final String label;
  final String value;
  final String sub;
  final Color? color;
}

/// Bordered KPI grid matching web `.kpi-grid` / `.kpi-cell`.
class TsKpiGrid extends StatelessWidget {
  const TsKpiGrid({super.key, required this.cells});

  final List<TsKpi> cells;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 280;
        final cellW = wide ? (constraints.maxWidth - 10) / 2 : constraints.maxWidth;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: <Widget>[
            for (final k in cells)
              SizedBox(
                width: cellW,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0x06FFFFFF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: kTsBorder),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          k.label,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: kTsMuted,
                            letterSpacing: 0.01,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          k.value,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.02,
                            color: k.color ?? kTsText,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          k.sub,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: k.color ?? kTsMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
