import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Asset logo: bundled PNG → optional [imageUrl] → gold-soft letter avatar.
class AssetIcon extends StatelessWidget {
  const AssetIcon({
    super.key,
    required this.symbol,
    this.size = 34,
    this.imageUrl,
    this.coinGeckoId,
    this.borderRadius,
    this.circular = false,
  });

  final String symbol;
  final double size;

  /// Explicit remote image (preferred over CoinGecko id guessing).
  final String? imageUrl;

  /// Reserved for callers that know a CoinGecko id; unused for URL build
  /// (image ids are numeric and not derivable from the slug alone).
  final String? coinGeckoId;

  /// Override corner radius; ignored when [circular] is true.
  final double? borderRadius;

  /// When true, clip as a circle (asset sheet head).
  final bool circular;

  /// Tickers shipped under `assets/logos/*.png` (uppercase filenames).
  static const Set<String> bundledTickers = <String>{
    'ADA',
    'AKT',
    'BTC',
    'DASH',
    'IAG',
    'LINK',
    'XMR',
    'ZEC',
  };

  static String? bundledAssetPath(String symbol) {
    final sym = symbol.trim().toUpperCase();
    if (!bundledTickers.contains(sym)) return null;
    return 'assets/logos/$sym.png';
  }

  @override
  Widget build(BuildContext context) {
    final sym = symbol.trim().toUpperCase();
    final radius = circular ? size / 2 : (borderRadius ?? 12);
    final path = bundledAssetPath(sym);
    final remote = imageUrl?.trim();

    Widget child;
    if (path != null) {
      child = Image.asset(
        path,
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _letter(sym),
      );
    } else if (remote != null && remote.isNotEmpty) {
      child = Image.network(
        remote,
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _letter(sym),
      );
    } else {
      child = _letter(sym);
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(width: size, height: size, child: child),
    );
  }

  Widget _letter(String sym) {
    final letter = sym.isNotEmpty ? sym[0] : '?';
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: kTsGoldSoft,
        borderRadius: BorderRadius.circular(circular ? size / 2 : (borderRadius ?? 12)),
        border: Border.all(color: kTsGold.withValues(alpha: 0.45)),
      ),
      child: Text(
        letter,
        style: TextStyle(
          color: kTsGold,
          fontWeight: FontWeight.w800,
          fontSize: size * 0.38,
        ),
      ),
    );
  }
}
