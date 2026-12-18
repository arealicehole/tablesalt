import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'ai_chat_screen.dart';
import 'history_tab.dart';
import 'portfolio_tab.dart';
import 'prices_screen.dart';
import 'settings_screen.dart';

/// Root shell: thin AppBar + bottom navigation across the five tabs.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;

  static const List<String> _titles = <String>[
    'TableSalt',
    'History',
    'Prices',
    'AI Advisor',
    'Settings',
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _titles[_index],
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: IndexedStack(
        index: _index,
        children: const <Widget>[
          PortfolioTab(),
          HistoryTab(),
          PricesScreen(),
          AiChatScreen(),
          SettingsScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const <NavigationDestination>[
          NavigationDestination(icon: Icon(Icons.pie_chart_outline), label: 'Portfolio'),
          NavigationDestination(icon: Icon(Icons.history_outlined), label: 'History'),
          NavigationDestination(icon: Icon(Icons.show_chart), label: 'Prices'),
          NavigationDestination(icon: Icon(Icons.forum_outlined), label: 'AI Advisor'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Settings'),
        ],
      ),
    );
  }
}


/// Salt-white accent re-exported for convenience.
const Color kAccent = kSaltWhite;
