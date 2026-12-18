import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/ts_chrome.dart';
import 'add_transaction_screen.dart';
import 'ai_chat_screen.dart';
import 'history_tab.dart';
import 'portfolio_tab.dart';
import 'prices_screen.dart';
import 'settings_screen.dart';

/// Root shell: TsHudHeader + IndexedStack + TsBottomNav (web chrome).
///
/// Bottom nav: Overview / Trade / Ledger / Prices.
/// AI + Settings live as HUD icon destinations (indices 4 / 5).
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// 0 Overview, 1 Trade, 2 Ledger, 3 Prices, 4 AI, 5 Settings.
  int _index = 0;

  /// Last primary tab (0–3) so bottom nav can restore when leaving AI/Settings.
  int _lastPrimary = 0;

  String _lens = 'fiat';
  int _refreshNonce = 0;
  bool _pricesLive = false;
  bool _pricesLoading = false;
  bool _pricesStale = true;

  void _selectPrimary(int i) {
    setState(() {
      _index = i;
      _lastPrimary = i;
    });
  }

  void _selectOverlay(int i) {
    setState(() => _index = i);
  }

  void _onLiveStatus({required bool live, required bool loading, required bool stale}) {
    if (!mounted) return;
    setState(() {
      _pricesLive = live;
      _pricesLoading = loading;
      _pricesStale = stale;
    });
  }

  @override
  Widget build(BuildContext context) {
    final onOverview = _index == 0;
    final overlayActive = _index >= 4;

    return Scaffold(
      backgroundColor: kTsBg,
      body: Column(
        children: <Widget>[
          TsHudHeader(
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (onOverview) ...[
                  TsSegMini(
                    selected: _lens,
                    onChanged: (v) => setState(() => _lens = v),
                  ),
                  const SizedBox(width: 8),
                  TsIconBtn(
                    icon: Icons.refresh,
                    tooltip: 'Refresh live prices',
                    liveDot: true,
                    liveStale: !_pricesLive || _pricesStale,
                    spinning: _pricesLoading,
                    onTap: () => setState(() => _refreshNonce++),
                  ),
                  const SizedBox(width: 8),
                ],
                TsIconBtn(
                  icon: Icons.forum_outlined,
                  tooltip: 'AI Advisor',
                  onTap: () => _selectOverlay(4),
                ),
                const SizedBox(width: 8),
                TsIconBtn(
                  icon: Icons.settings_outlined,
                  tooltip: 'Settings',
                  onTap: () => _selectOverlay(5),
                ),
              ],
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: _index,
              children: <Widget>[
                PortfolioTab(
                  lens: _lens,
                  onLensChanged: (v) => setState(() => _lens = v),
                  refreshNonce: _refreshNonce,
                  onLiveStatus: _onLiveStatus,
                ),
                const AddTransactionScreen(embedded: true),
                const HistoryTab(),
                const PricesScreen(),
                const AiChatScreen(),
                const SettingsScreen(),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: TsBottomNav(
        selectedIndex: overlayActive ? _lastPrimary : _index.clamp(0, 3),
        clearSelection: overlayActive,
        onSelect: _selectPrimary,
      ),
    );
  }
}

/// Salt-white accent re-exported for convenience.
const Color kAccent = kSaltWhite;
