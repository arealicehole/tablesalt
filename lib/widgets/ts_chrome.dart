import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Web-parity segmented tabs (gold-soft active state).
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
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: active ? kTsGold.withValues(alpha: 0.45) : Colors.transparent),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: active ? kTsGold : kTsMuted,
            ),
          ),
        ),
      ),
    );
  }
}

/// Hero card with gold radial wash + gold-tinted border (web `.hero-card`).
class TsHeroCard extends StatelessWidget {
  const TsHeroCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: kTsGold.withValues(alpha: 0.18)),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0xFF131926),
            kTsSurface,
          ],
        ),
      ),
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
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
          Padding(
            padding: const EdgeInsets.all(20),
            child: child,
          ),
        ],
      ),
    );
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
        final wide = constraints.maxWidth >= 420;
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
