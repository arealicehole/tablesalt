import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/services_provider.dart';
import '../services/price_service.dart';
import '../theme/app_theme.dart';
import '../widgets/ts_chrome.dart';

/// Market & Manual Prices tab — web Market tab parity for APK.
class PricesScreen extends ConsumerStatefulWidget {
  const PricesScreen({super.key});

  @override
  ConsumerState<PricesScreen> createState() => _PricesScreenState();
}

class _PricesScreenState extends ConsumerState<PricesScreen> {
  final Map<String, TextEditingController> _controllers = <String, TextEditingController>{};
  final Map<String, double> _baseline = <String, double>{};
  bool _dirty = false;
  bool _saving = false;
  List<Map<String, Object?>> _rows = const <Map<String, Object?>>[];
  bool _loading = true;
  int _seenReload = -1;

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctrl(String sym, double value) {
    return _controllers.putIfAbsent(sym, () {
      final c = TextEditingController(text: value == 0 ? '' : '$value');
      c.addListener(_onEdit);
      return c;
    });
  }

  void _onEdit() {
    var dirty = false;
    for (final e in _controllers.entries) {
      final parsed = double.tryParse(e.value.text.trim());
      final base = _baseline[e.key] ?? 0.0;
      if (parsed == null) {
        if (e.value.text.trim().isNotEmpty) dirty = true;
      } else if ((parsed - base).abs() > 1e-12) {
        dirty = true;
      }
    }
    if (dirty != _dirty) setState(() => _dirty = dirty);
  }

  bool _hasLiveFeed(String sym) {
    final t = sym.toLowerCase();
    return kTickerToCoinId.containsKey(t) ||
        t == 'gold' ||
        t == 'silver' ||
        t == 'xau' ||
        t == 'xag';
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    final db = ref.read(databaseServiceProvider);
    final rows = await db.getPriceRows();
    if (!mounted) return;
    for (final r in rows) {
      final sym = '${r['symbol']}';
      final px = (r['current_price_usd'] as num?)?.toDouble() ?? 0.0;
      _baseline[sym] = px;
      final c = _ctrl(sym, px);
      final text = px == 0 ? '' : '$px';
      if (c.text != text) c.text = text;
    }
    setState(() {
      _rows = rows;
      _loading = false;
      _dirty = false;
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final map = <String, double>{};
      for (final e in _controllers.entries) {
        final parsed = double.tryParse(e.value.text.trim());
        if (parsed == null) continue;
        map[e.key] = parsed;
      }
      await ref.read(databaseServiceProvider).persistPrices(map);
      ref.read(assetListReloadProvider.notifier).state++;
      await _reload();
      if (!mounted) return;
      messenger.showSnackBar(const SnackBar(content: Text('Prices saved')));
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Could not save prices: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reload = ref.watch(assetListReloadProvider);
    if (reload != _seenReload) {
      _seenReload = reload;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reload();
      });
    }

    if (_loading && _rows.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: <Widget>[
        TsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TsCardHeader(
                title: 'Market & Manual Prices',
                trailing: TsPrimaryBtn(
                  label: 'Save Changes',
                  small: true,
                  enabled: _dirty && !_saving,
                  busy: _saving,
                  onTap: _save,
                ),
              ),
              const Text(
                'Live CoinGecko quotes refresh automatically. Override any asset below (ideal for Gold, Silver, or illiquid tokens).',
                style: TextStyle(fontSize: 12.5, color: kTsMuted, height: 1.4),
              ),
              const SizedBox(height: 12),
              if (_rows.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text(
                      'No holdings yet — add a trade first.',
                      style: TextStyle(color: kTsMuted, fontSize: 13.5),
                    ),
                  ),
                )
              else
                ..._rows.map((r) {
                  final sym = '${r['symbol']}';
                  final live = _hasLiveFeed(sym);
                  final rawUpd = r['updated_at'];
                  final upd = rawUpd == null
                      ? 'never'
                      : '${rawUpd}'.replaceFirst('T', ' ').padRight(16).substring(0, 16).trim();
                  return Container(
                    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
                    decoration: const BoxDecoration(
                      border: Border(bottom: BorderSide(color: kTsBorder)),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Text(
                                    sym,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: kTsText,
                                    ),
                                  ),
                                  const SizedBox(width: 7),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: live
                                          ? const Color(0x2934D9A5)
                                          : const Color(0x12FFFFFF),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      live ? 'LIVE' : 'MANUAL',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: live ? kTsGreen : kTsMuted,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                'updated $upd',
                                style: const TextStyle(fontSize: 11, color: kTsDim),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: 125,
                          child: TsFieldInput(
                            controller: _ctrl(
                              sym,
                              (r['current_price_usd'] as num?)?.toDouble() ?? 0,
                            ),
                            dense: true,
                            hint: '0.00',
                            textAlign: TextAlign.right,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            prefix: const Padding(
                              padding: EdgeInsets.only(left: 8),
                              child: Text('\$ ', style: TextStyle(color: kTsMuted, fontSize: 14)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _loading ? null : _reload,
                  icon: const Icon(Icons.refresh, size: 18, color: kTsMuted),
                  label: const Text('Reload', style: TextStyle(color: kTsMuted)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        TsCard(
          padding: EdgeInsets.zero,
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              title: const Text(
                'How Cost Basis Works',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: kTsText),
              ),
              iconColor: kTsMuted,
              collapsedIconColor: kTsMuted,
              children: <Widget>[
                Text(
                  'Average cost basis with swap transfer. Cost enters only on fiat buys '
                  '(or acquisition with known USD cost). When you swap Asset A → Asset B, '
                  'the proportional cost basis follows into Asset B automatically — no realized P/L on swaps.',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: kTsMuted,
                        fontSize: 13,
                        height: 1.55,
                      ),
                ),
                const SizedBox(height: 12),
                const Text('• Buy: Spend \$500 → 400 ADA (\$1.25/ADA basis).',
                    style: TextStyle(fontSize: 13, color: kTsMuted, height: 1.55)),
                const Text('• Swap: 200 ADA → 150 IAG transfers \$250 basis + fee to IAG.',
                    style: TextStyle(fontSize: 13, color: kTsMuted, height: 1.55)),
                const Text('• Sell: Converts back to USD and books realized P/L against average cost.',
                    style: TextStyle(fontSize: 13, color: kTsMuted, height: 1.55)),
                const Text('• Spend: Removes cost basis proportionally without booking realized P/L.',
                    style: TextStyle(fontSize: 13, color: kTsMuted, height: 1.55)),
                const SizedBox(height: 12),
                const Text(
                  'Local-first SQLite ledger. History is strictly append-only.',
                  style: TextStyle(fontSize: 12.5, color: kTsMuted),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
