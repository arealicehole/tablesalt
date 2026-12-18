import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:file_picker/file_picker.dart';

import '../providers/services_provider.dart';
import '../services/advisor_alert_background.dart';
import '../services/backup_service.dart';
import '../theme/app_theme.dart';
import 'goals_screen.dart';

/// Settings tab: AI advisor config, backup export, and About one-liner.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final TextEditingController _baseUrlController = TextEditingController();
  final TextEditingController _modelController = TextEditingController();
  final TextEditingController _parseModelController = TextEditingController();
  final TextEditingController _aiKeyController = TextEditingController();
  final TextEditingController _alphaVantageKeyController = TextEditingController();
  final TextEditingController _coinGeckoKeyController = TextEditingController();
  bool _savingAi = false;
  bool _disableThinking = false;
  bool _enableAdvisor = true;
  bool _enableAdvisorAlerts = true;
  double _priceMovePct = 5;
  double _driftPct = 10;
  final TextEditingController _priceMovePctController = TextEditingController(text: '5');
  final TextEditingController _driftPctController = TextEditingController(text: '10');
  bool _savingKeys = false;
  bool _exporting = false;
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  Future<void> _loadConfig() async {
    final settings = ref.read(settingsServiceProvider);
    final baseUrl = await settings.getAiBaseUrl();
    final model = await settings.getAiModel();
    final parseModel = await settings.getAiParseModel();
    final aiKey = await settings.getAiAdvisorApiKey();
    _disableThinking = await settings.getDisableThinking() ?? false;
    _enableAdvisor = await settings.getEnableAdvisor();
    _enableAdvisorAlerts = await settings.getEnableAdvisorAlerts();
    _priceMovePct = await settings.getPriceMovePct();
    _driftPct = await settings.getDriftPct();
    final avKey = await settings.getAlphaVantageApiKey();
    final cgKey = await settings.getCoinGeckoApiKey();
    if (!mounted) return;
    setState(() {
      if (baseUrl != null && baseUrl.isNotEmpty) _baseUrlController.text = baseUrl;
      if (model != null && model.isNotEmpty) _modelController.text = model;
      if (parseModel != null && parseModel.isNotEmpty) {
        _parseModelController.text = parseModel;
      }
      if (aiKey != null && aiKey.isNotEmpty) _aiKeyController.text = aiKey;
      if (avKey != null && avKey.isNotEmpty) _alphaVantageKeyController.text = avKey;
      if (cgKey != null && cgKey.isNotEmpty) _coinGeckoKeyController.text = cgKey;
      _priceMovePctController.text = _priceMovePct.toStringAsFixed(
        _priceMovePct == _priceMovePct.roundToDouble() ? 0 : 1,
      );
      _driftPctController.text = _driftPct.toStringAsFixed(
        _driftPct == _driftPct.roundToDouble() ? 0 : 1,
      );
    });
  }

  @override
  void dispose() {
    _baseUrlController.dispose();
    _modelController.dispose();
    _parseModelController.dispose();
    _aiKeyController.dispose();
    _alphaVantageKeyController.dispose();
    _coinGeckoKeyController.dispose();
    _priceMovePctController.dispose();
    _driftPctController.dispose();
    super.dispose();
  }

  Future<void> _persistAlertThresholds() async {
    final settings = ref.read(settingsServiceProvider);
    final price = double.tryParse(_priceMovePctController.text.trim()) ?? 5.0;
    final drift = double.tryParse(_driftPctController.text.trim()) ?? 10.0;
    _priceMovePct = price;
    _driftPct = drift;
    await settings.setPriceMovePct(price);
    await settings.setDriftPct(drift);
  }

  Future<void> _saveAiConfig() async {
    setState(() => _savingAi = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final settings = ref.read(settingsServiceProvider);
      await settings.setAiConfig(
        baseUrl: _baseUrlController.text.trim(),
        model: _modelController.text.trim(),
        apiKey: _aiKeyController.text.trim(),
      );
      await settings.setAiParseModel(_parseModelController.text.trim());
      await settings.setDisableThinking(_disableThinking);
      await _persistAlertThresholds();
      // Rebuild aiServiceProvider with the new values.
      ref.read(aiConfigEpochProvider.notifier).state++;
      if (!mounted) return;
      messenger.showSnackBar(const SnackBar(content: Text('AI advisor settings saved')));
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Could not save AI config: $e')));
    } finally {
      if (mounted) setState(() => _savingAi = false);
    }
  }

  Future<void> _saveApiKeys() async {
    setState(() => _savingKeys = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final settings = ref.read(settingsServiceProvider);
      await settings.setAlphaVantageApiKey(_alphaVantageKeyController.text.trim());
      await settings.setCoinGeckoApiKey(_coinGeckoKeyController.text.trim());
      if (!mounted) return;
      messenger.showSnackBar(const SnackBar(content: Text('API keys saved')));
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Could not save API keys: $e')));
    } finally {
      if (mounted) setState(() => _savingKeys = false);
    }
  }

  Future<void> _export({required bool json}) async {
    setState(() => _exporting = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final backup = BackupService(ref.read(databaseServiceProvider));
      final path = json ? await backup.exportJson() : await backup.exportCsv();
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Backup written to $path')));
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Export failed: $e')));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _importJson() async {
    setState(() => _importing = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      // Pick a .json backup file from device storage.
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: <String>['json'],
        dialogTitle: 'Select TableSalt JSON backup',
      );
      if (picked.isEmpty) {
        // User cancelled — no action needed.
        return;
      }

      final filePath = picked.first.path;
      if (filePath == null) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Import failed: could not resolve file path.')),
        );
        return;
      }

      // Import into the database.
      final importedCount = await ref.read(databaseServiceProvider).importFromJson(filePath);
      if (!mounted) return;
      // Bump reload token so portfolio/history tabs refresh after import (defect #8).
      ref.read(assetListReloadProvider.notifier).state++;
      messenger.showSnackBar(
        SnackBar(content: Text('Imported $importedCount record(s) from backup.')),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Import failed: $e')));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Text('API Keys', style: Theme.of(context).textTheme.titleMedium?.copyWith(color: kSaltWhite)),
        const SizedBox(height: 4),
        Text(
          'Keys are stored securely on this device only — never exported.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _alphaVantageKeyController,
          decoration: const InputDecoration(
            labelText: 'Alpha Vantage key (stocks)',
            hintText: 'Free at alphavantage.co/support/#api-key',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _coinGeckoKeyController,
          decoration: const InputDecoration(
            labelText: 'CoinGecko key (crypto, optional)',
            hintText: 'Leave blank for free tier',
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.tonal(
          onPressed: _savingKeys ? null : _saveApiKeys,
          child: Text(_savingKeys ? 'Saving…' : 'Save API keys'),
        ),
        const Divider(height: 32),
        Text('AI Advisor', style: Theme.of(context).textTheme.titleMedium?.copyWith(color: kSaltWhite)),
        SwitchListTile(
          title: Text('Enable portfolio advisor', style: TextStyle(color: kSaltWhite)),
          subtitle: Text(
            'Inject holdings + goals into the AI system prompt (consultation only)',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          value: _enableAdvisor,
          onChanged: (v) async {
            setState(() => _enableAdvisor = v);
            await ref.read(settingsServiceProvider).setEnableAdvisor(v);
          },
        ),
        SwitchListTile(
          title: Text('Enable advisor alerts', style: TextStyle(color: kSaltWhite)),
          subtitle: Text(
            'Local notifications on price moves, goal milestones, and drift. '
            'Background checks run about every 15–30 min when enabled (OS may defer).',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          value: _enableAdvisorAlerts,
          onChanged: (v) async {
            setState(() => _enableAdvisorAlerts = v);
            await ref.read(settingsServiceProvider).setEnableAdvisorAlerts(v);
            await syncAdvisorAlertBackgroundSchedule(enabled: v);
          },
        ),
        TextField(
          controller: _priceMovePctController,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Price move alert %',
            hintText: '5',
            helperText: 'Alert when a mark moves this many % vs last refresh',
          ),
          onEditingComplete: _persistAlertThresholds,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _driftPctController,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Position drift alert %',
            hintText: '10',
            helperText: 'Alert when a holding USD value drifts this many % vs last refresh',
          ),
          onEditingComplete: _persistAlertThresholds,
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const GoalsScreen()),
            );
          },
          icon: const Icon(Icons.flag_outlined),
          label: const Text('Manage goals'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _baseUrlController,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'Base URL',
            hintText: 'https://inference-api.nousresearch.com/v1',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _modelController,
          decoration: const InputDecoration(labelText: 'Model'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _parseModelController,
          decoration: const InputDecoration(
            labelText: 'Parse / Vision model (required for AI Parse)',
            hintText: 'e.g. upstage/solar-mini-4-5 or openai/gpt-4o-mini',
            helperText:
                'No default. Text OK: solar-mini-4-5. Screenshots: gpt-4o-mini / llama-4-scout. Dead: ling-3.0-flash-vl',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _aiKeyController,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'API key (optional)',
            hintText: 'Leave blank if endpoint needs no auth',
          ),
        ),
        SwitchListTile(
          title: Text('Disable thinking mode', style: TextStyle(color: kSaltWhite)),
          subtitle: Text(
            'Off = faster responses (recommended for Qwen-style models on ai-box)',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          value: _disableThinking,
          onChanged: (v) => setState(() => _disableThinking = v),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _savingAi ? null : _saveAiConfig,
          child: Text(_savingAi ? 'Saving…' : 'Save AI settings'),
        ),
        const Divider(height: 32),
        Text('Backup', style: Theme.of(context).textTheme.titleMedium?.copyWith(color: kSaltWhite)),
        const SizedBox(height: 4),
        Text(
          'Exports contain assets and transactions only — API keys never leave the device.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _exporting ? null : () => _export(json: true),
                icon: const Icon(Icons.data_object),
                label: const Text('Export JSON'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _exporting ? null : () => _export(json: false),
                icon: const Icon(Icons.table_chart_outlined),
                label: const Text('Export CSV'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _importing ? null : _importJson,
          icon: const Icon(Icons.file_upload_outlined),
          label: Text(_importing ? 'Importing…' : 'Import from JSON backup'),
        ),
        const Divider(height: 32),
        Text('About', style: Theme.of(context).textTheme.titleMedium?.copyWith(color: kSaltWhite)),
        const SizedBox(height: 4),
        Text(
          'TableSalt — a personal wealth tracker for crypto, stocks and metals. Manual transactions, live prices, local-only data.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}