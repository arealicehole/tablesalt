# TableSalt

A personal wealth tracker for crypto, stocks, and metals. Manual buy/sell transaction input, live price fetch via CoinGecko (free tier), portfolio P&L display, AI chat advisor, JSON+CSV backup export. API keys stored in secure storage and never included in backups.

## Architecture

- **Models** (`lib/models/`): Plain Dart classes for `Asset`, `TransactionRecord`, and enums (`AssetType`, `TxType`) with `toMap()`/`fromMap()` serialization.
- **Services** (`lib/services/`):
  - `DatabaseService`: SQLite via sqflite on the app's documents directory; manages assets + transactions tables.
  - `PriceService`: abstract interface + CoinGecko implementation (free tier, no API key required).
  - `AiChatService`: OpenAI-compatible chat client for the advisor screen.
  - `SettingsService`: wraps `flutter_secure_storage` for API keys and AI config; secrets never appear in backups.
  - `BackupService`: writes JSON/CSV to temp dir then hands them to the OS share sheet via share_plus.
- **Providers** (`lib/providers/services_provider.dart`): Riverpod 3.x providers using plain `Provider(...)` / `FutureProvider` function API (no codegen, no riverpod_generator).
- **Screens** (`lib/screens/`):
  - `HomeScreen`: thin AppBar + bottom navigation (Portfolio / AI Advisor / Settings tabs via IndexedStack).
  - `PortfolioTab`: asset list from DB, placeholder total-value card, pull-to-refresh for live prices.
  - `AddTransactionScreen`: full-screen form with validation; saves to SQLite and pops with success snackbar.
  - `AiChatScreen`: chat UI backed by the configured endpoint; shows error bubble when not configured.
  - `SettingsScreen`: AI advisor config (base URL + model), backup export buttons, About one-liner.
- **Theme** (`lib/theme/app_theme.dart`): Material 3 dark theme with salt-white seed accent.

## Dependencies

All listed in `pubspec.yaml`:
- `flutter_riverpod ^3.5.0` — state management (hand-written providers, no codegen)
- `sqflite ^2.4.7` + `path_provider ^2.1.6` — local database and file paths
- `dio ^5.11.1` — HTTP client for CoinGecko prices and AI chat
- `flutter_secure_storage ^11.2.0` — secure API key storage
- `share_plus ^13.3.1` — backup export via OS share sheet
- `intl ^0.20.3` — date/number formatting (available for future use)

No new packages required beyond those already listed in pubspec.yaml.

## How to Build

```bash
# Get dependencies
flutter pub get

# Run on a connected device or emulator
flutter run

# Build release APK
flutter build apk --release
```

The output APK is at `build/app/outputs/flutter-apk/app-release.apk`. Copy it to your Android device and sideload (enable "Install from unknown sources" in settings if prompted).

## Key Storage

API keys and AI config live in secure storage (`flutter_secure_storage`), never in the database or backups. Configure them via the Settings screen:
- **AI Advisor**: base URL + model for any OpenAI-compatible endpoint (e.g., `https://inference-api.nousresearch.com/v1`).
- Optional API keys for CoinGecko/Alpha Vantage are supported by the service layer but not yet exposed in UI.

## Backup

Settings → Export JSON or Export CSV writes a file to the temp directory and opens the OS share sheet (SharePlus). Backups contain assets + transactions only — API keys never leave the device. Import is manual for now; future versions may add restore-from-backup.

## Notes

- Dark theme by default (Material 3 with salt-white accents).
- Mobile-first UI: thin AppBar, bottom navigation, full-screen content canvas. No desktop sidebars.
- All providers are hand-written using Riverpod 3.x plain function API (`Provider(...)`, `FutureProvider(...)`); no riverpod_generator or codegen.
