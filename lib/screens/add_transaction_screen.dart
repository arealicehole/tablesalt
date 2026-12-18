import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/services_provider.dart';
import '../services/ai_parse_service.dart';
import '../theme/app_theme.dart';
import '../widgets/ts_chrome.dart';

/// Native clone of the web app's trade form (static/app.js).
///
/// The web app supports five transaction modes — Buy, Sell, Swap, Spend and
/// Deposit/Airdrop/Receive — each with its own field layout, plus AI Parse.
/// This screen mirrors those semantics exactly against the shared USD-swap
/// ledger schema:
///   transactions(timestamp, txn_type, from_asset, from_amount, to_asset, to_amount, fee_usd, notes)
///
/// When [embedded] is true (Trade tab body), AppBar is omitted and save does
/// not pop a route.
class AddTransactionScreen extends ConsumerStatefulWidget {
  /// Preselects a mode when opened from an asset-specific action.
  final String? initialMode;

  /// Prefills from/to asset from an asset sheet quick-trade action.
  final String? initialSymbol;

  /// When true, render as a tab body (no Scaffold AppBar; no Navigator.pop).
  final bool embedded;

  const AddTransactionScreen({
    super.key,
    this.initialMode,
    this.initialSymbol,
    this.embedded = false,
  });

  @override
  ConsumerState<AddTransactionScreen> createState() => _AddTransactionScreenState();
}

class _AddTransactionScreenState extends ConsumerState<AddTransactionScreen> {
  late String _mode = widget.initialMode ?? 'Buy';

  final TextEditingController _fromAssetController = TextEditingController(text: 'USD');
  final TextEditingController _toAssetController = TextEditingController();
  final TextEditingController _fromAmountController = TextEditingController();
  final TextEditingController _toAmountController = TextEditingController();
  final TextEditingController _feeController = TextEditingController(text: '0');
  final TextEditingController _notesController = TextEditingController();
  final TextEditingController _aiTextController = TextEditingController();

  List<String> _knownSymbols = const <String>[];
  bool _loadingSymbols = true;
  bool _saving = false;
  String? _validationError;

  bool _parsing = false;
  bool _recordingParsed = false;
  List<Map<String, dynamic>>? _aiParsed;
  List<AiParseImage> _aiImages = <AiParseImage>[];

  static const List<(String, String)> _modeItems = <(String, String)>[
    ('AI Parse', 'AI Parse'),
    ('Buy', 'Buy'),
    ('Swap', 'Swap'),
    ('Sell', 'Sell'),
    ('Spend', 'Spend'),
    ('Deposit / Airdrop / Receive', 'Deposit'),
  ];

  @override
  void initState() {
    super.initState();
    _loadSymbols();
    if (_mode == 'Sell' || _mode == 'Spend') {
      _fromAssetController.clear();
    }
    final sym = widget.initialSymbol?.trim().toUpperCase();
    if (sym != null && sym.isNotEmpty) {
      if (_mode == 'Buy' || _mode == 'Deposit / Airdrop / Receive') {
        _toAssetController.text = sym;
      } else if (_mode == 'Sell' || _mode == 'Spend' || _mode == 'Swap') {
        _fromAssetController.text = sym;
      }
    }
  }

  Future<void> _loadSymbols() async {
    try {
      final symbols = await ref.read(databaseServiceProvider).getAssetSymbols();
      if (!mounted) return;
      setState(() {
        _knownSymbols = symbols.where((s) => s != 'USD').toList();
        _loadingSymbols = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingSymbols = false);
    }
  }

  String? _validate() {
    final fromAsset = _fromAssetController.text.trim().toUpperCase();
    final toAsset = _toAssetController.text.trim().toUpperCase();
    final fromAmt = double.tryParse(_fromAmountController.text.trim());

    switch (_mode) {
      case 'Buy':
        if (fromAmt == null || fromAmt <= 0) return 'Enter a positive USD amount spent.';
        if (toAsset.isEmpty) return 'Enter the asset symbol to receive.';
        break;
      case 'Sell':
        if (fromAsset.isEmpty) return 'Select or type the asset being sold.';
        final toAmt = double.tryParse(_toAmountController.text.trim());
        if (fromAmt == null || fromAmt <= 0) return 'Enter a positive amount sent.';
        if (toAmt == null || toAmt < 0) return 'Enter the USD proceeds received.';
        break;
      case 'Swap':
        if (fromAsset.isEmpty) return 'Select or type the source asset.';
        if (toAsset.isEmpty) return 'Select or type the destination asset.';
        if (fromAmt == null || fromAmt <= 0) return 'Enter a positive amount sent.';
        final toAmt = double.tryParse(_toAmountController.text.trim());
        if (toAmt == null || toAmt <= 0) return 'Enter a positive quantity received.';
        break;
      case 'Spend':
        if (fromAsset.isEmpty) return 'Select or type the asset being spent.';
        if (fromAmt == null || fromAmt <= 0) return 'Enter a positive amount to spend.';
        break;
      case 'Deposit / Airdrop / Receive':
        final symbol = toAsset.isNotEmpty ? toAsset : fromAsset;
        if (symbol.isEmpty) return 'Enter the deposited asset symbol.';
        final qty = double.tryParse(_fromAmountController.text.trim());
        if (qty == null || qty <= 0) return 'Enter a positive quantity received.';
        break;
    }
    return null;
  }

  Future<void> _save() async {
    final error = _validate();
    if (error != null) {
      setState(() => _validationError = error);
      return;
    }

    final db = ref.read(databaseServiceProvider);
    double? parseAmt(String s) => double.tryParse(s.trim());

    final fromAsset = _fromAssetController.text.trim().toUpperCase();
    final toAsset = _toAssetController.text.trim().toUpperCase();
    final fee = parseAmt(_feeController.text) ?? 0.0;
    final notes = _notesController.text.trim();

    try {
      setState(() {
        _saving = true;
        _validationError = null;
      });

      switch (_mode) {
        case 'Buy':
          await db.insertTransaction(
            timestamp: DateTime.now().toIso8601String(),
            txnType: 'Buy',
            fromAsset: 'USD',
            fromAmount: parseAmt(_fromAmountController.text) ?? 0,
            toAsset: toAsset,
            toAmount: parseAmt(_toAmountController.text) ?? 0,
            feeUsd: fee,
            notes: notes,
          );
          break;
        case 'Sell':
          await db.insertTransaction(
            timestamp: DateTime.now().toIso8601String(),
            txnType: 'Sell',
            fromAsset: fromAsset,
            fromAmount: parseAmt(_fromAmountController.text) ?? 0,
            toAsset: 'USD',
            toAmount: parseAmt(_toAmountController.text) ?? 0,
            feeUsd: fee,
            notes: notes,
          );
          break;
        case 'Swap':
          await db.insertTransaction(
            timestamp: DateTime.now().toIso8601String(),
            txnType: 'Swap',
            fromAsset: fromAsset,
            fromAmount: parseAmt(_fromAmountController.text) ?? 0,
            toAsset: toAsset,
            toAmount: parseAmt(_toAmountController.text) ?? 0,
            feeUsd: fee,
            notes: notes,
          );
          break;
        case 'Spend':
          await db.insertTransaction(
            timestamp: DateTime.now().toIso8601String(),
            txnType: 'Spend',
            fromAsset: fromAsset,
            fromAmount: parseAmt(_fromAmountController.text) ?? 0.0,
            toAsset: null,
            toAmount: 0.0,
            feeUsd: fee,
            notes: notes,
          );
          break;
        case 'Deposit / Airdrop / Receive':
          final symbol = toAsset.isNotEmpty ? toAsset : fromAsset;
          final qty = parseAmt(_fromAmountController.text) ??
              parseAmt(_toAmountController.text) ??
              0;
          await db.insertTransaction(
            timestamp: DateTime.now().toIso8601String(),
            txnType: 'Deposit / Airdrop / Receive',
            fromAsset: null,
            fromAmount: 0,
            toAsset: symbol,
            toAmount: qty,
            feeUsd: fee,
            notes: notes,
          );
          break;
      }

      ref.read(assetListReloadProvider.notifier).state++;

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$_mode recorded')),
      );
      if (widget.embedded) {
        _fromAmountController.clear();
        _toAmountController.clear();
        _feeController.text = '0';
        _notesController.clear();
        if (_mode == 'Buy') {
          _fromAssetController.text = 'USD';
          _toAssetController.clear();
        } else if (_mode == 'Sell' || _mode == 'Spend') {
          _fromAssetController.clear();
        } else if (_mode == 'Swap') {
          _fromAssetController.clear();
          _toAssetController.clear();
        } else {
          _toAssetController.clear();
        }
        await _loadSymbols();
      } else {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not record transaction: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  static const int _maxAiImages = 8;
  static const int _maxAiImageBytes = 8 * 1024 * 1024;

  String _mimeFromName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    return 'image/png';
  }

  Future<void> _attachScreenshot() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.image,
      allowMultiple: true,
      dialogTitle: 'Attach trade screenshots',
    );
    if (picked.isEmpty) return;

    final messenger = ScaffoldMessenger.of(context);
    final next = List<AiParseImage>.from(_aiImages);
    var skippedOversize = 0;
    for (final file in picked) {
      if (next.length >= _maxAiImages) {
        messenger.showSnackBar(
          SnackBar(content: Text('Max $_maxAiImages screenshots — extra files ignored')),
        );
        break;
      }
      late final List<int> bytes;
      try {
        bytes = await file.readAsBytes();
      } catch (e) {
        messenger.showSnackBar(SnackBar(content: Text('Could not read ${file.name}: $e')));
        continue;
      }
      if (bytes.isEmpty) {
        messenger.showSnackBar(SnackBar(content: Text('Could not read ${file.name}')));
        continue;
      }
      if (bytes.length > _maxAiImageBytes) {
        skippedOversize++;
        continue;
      }
      next.add(AiParseImage(bytes: bytes, mime: _mimeFromName(file.name), name: file.name));
    }
    if (skippedOversize > 0) {
      messenger.showSnackBar(
        SnackBar(content: Text('Skipped $skippedOversize file(s) over 8MB')),
      );
    }
    if (!mounted) return;
    setState(() => _aiImages = next);
  }

  Future<void> _parseWithAi() async {
    final text = _aiTextController.text.trim();
    if (text.isEmpty && _aiImages.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Describe a trade or attach screenshots first')),
      );
      return;
    }

    setState(() {
      _parsing = true;
      _aiParsed = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      final settings = ref.read(settingsServiceProvider);
      final baseUrl = (await settings.getAiBaseUrl())?.trim() ?? '';
      final apiKey = (await settings.getAiAdvisorApiKey())?.trim() ?? '';
      final parseModel = (await settings.getAiParseModel())?.trim() ?? '';
      if (parseModel.isEmpty) {
        throw const AiParseException(
          'Parse / Vision model is not set. Open Settings → set Parse / Vision model '
          '(text: upstage/solar-mini-4-5; screenshots: openai/gpt-4o-mini).',
        );
      }

      final parsed = await AiParseService().parseTransactions(
        text: text,
        images: _aiImages,
        baseUrl: baseUrl,
        apiKey: apiKey,
        model: parseModel,
      );
      if (!mounted) return;
      if (parsed.isEmpty) {
        messenger.showSnackBar(
          const SnackBar(content: Text('No transactions extracted — try being more explicit')),
        );
        setState(() => _aiParsed = null);
      } else {
        setState(() => _aiParsed = parsed);
      }
    } catch (e) {
      if (!mounted) return;
      final msg = e is AiParseException ? e.message : '$e';
      messenger.showSnackBar(SnackBar(content: Text(msg)));
    } finally {
      if (mounted) setState(() => _parsing = false);
    }
  }

  Future<void> _recordAllParsed() async {
    final list = _aiParsed;
    if (list == null || list.isEmpty) return;
    setState(() => _recordingParsed = true);
    final messenger = ScaffoldMessenger.of(context);
    final db = ref.read(databaseServiceProvider);
    var recorded = 0;
    try {
      for (final t in list) {
        final type = '${t['txn_type']}';
        if (type != 'Buy' && type != 'Sell' && type != 'Swap' && type != 'Spend') {
          continue;
        }
        final date = t['date']?.toString();
        final timestamp = (date != null && date.isNotEmpty)
            ? date
            : DateTime.now().toIso8601String();
        final notesRaw = t['notes']?.toString().trim() ?? '';
        final notes = notesRaw.isEmpty ? 'AI parsed' : notesRaw;
        await db.insertTransaction(
          timestamp: timestamp,
          txnType: type,
          fromAsset: t['from_asset']?.toString(),
          fromAmount: (t['from_amount'] as num?)?.toDouble() ?? 0,
          toAsset: t['to_asset']?.toString(),
          toAmount: (t['to_amount'] as num?)?.toDouble() ?? 0,
          feeUsd: (t['fee_usd'] as num?)?.toDouble() ?? 0,
          notes: notes,
        );
        recorded++;
      }
      ref.read(assetListReloadProvider.notifier).state++;
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Recorded $recorded transaction(s)')));
      setState(() {
        _aiParsed = null;
        _aiImages = <AiParseImage>[];
        _aiTextController.clear();
      });
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Failed to record: $e')));
    } finally {
      if (mounted) setState(() => _recordingParsed = false);
    }
  }

  void _discardParsed() {
    setState(() => _aiParsed = null);
  }

  @override
  void dispose() {
    _fromAssetController.dispose();
    _toAssetController.dispose();
    _fromAmountController.dispose();
    _toAmountController.dispose();
    _feeController.dispose();
    _notesController.dispose();
    _aiTextController.dispose();
    super.dispose();
  }

  Widget _assetDropdown({required String label, required TextEditingController controller}) {
    return Autocomplete<String>(
      textEditingController: controller,
      optionsBuilder: (TextEditingValue textEditingValue) {
        if (_knownSymbols.isEmpty) return const Iterable<String>.empty();
        final query = textEditingValue.text.trim().toUpperCase();
        if (query.isEmpty) return _knownSymbols;
        return _knownSymbols.where((s) => s.contains(query));
      },
      fieldViewBuilder: (context, ctrl, focusNode, onSubmitted) {
        return TextFormField(
          controller: ctrl,
          focusNode: focusNode,
          decoration: InputDecoration(labelText: label),
          textCapitalization: TextCapitalization.characters,
        );
      },
    );
  }

  Widget _aiParseBody() {
    final parsed = _aiParsed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TsTradeModeRow(
          modes: _modeItems,
          selected: _mode,
          onChanged: (m) => setState(() => _mode = m),
        ),
        const SizedBox(height: 16),
        TextFormField(
          controller: _aiTextController,
          decoration: const InputDecoration(
            labelText: 'Describe your trade(s) in plain English',
            hintText: 'e.g. Bought 200 ADA for \$85, then swapped 100 ADA for 450 IAG',
            alignLabelWithHint: true,
          ),
          minLines: 4,
          maxLines: 8,
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            TsGhostBtn(
              label: 'Attach Screenshots',
              onTap: _parsing ? null : _attachScreenshot,
              enabled: !_parsing,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _aiImages.isEmpty
                    ? 'No files selected'
                    : '${_aiImages.length} screenshot${_aiImages.length == 1 ? '' : 's'}',
                style: const TextStyle(fontSize: 12, color: kTsMuted),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (_aiImages.isNotEmpty)
              TextButton(
                onPressed: _parsing ? null : () => setState(() => _aiImages = <AiParseImage>[]),
                child: const Text('Clear all', style: TextStyle(fontSize: 12, color: kTsDim)),
              ),
          ],
        ),
        if (_aiImages.isNotEmpty) ...[
          const SizedBox(height: 8),
          ...List<Widget>.generate(_aiImages.length, (i) {
            final img = _aiImages[i];
            final label = img.name.trim().isEmpty ? 'Screenshot ${i + 1}' : img.name;
            return Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.image_outlined, size: 16, color: kTsMuted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label,
                      style: const TextStyle(fontSize: 12, color: kTsMuted),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove',
                    visualDensity: VisualDensity.compact,
                    onPressed: _parsing
                        ? null
                        : () => setState(() {
                              final next = List<AiParseImage>.from(_aiImages)..removeAt(i);
                              _aiImages = next;
                            }),
                    icon: const Icon(Icons.close, size: 16, color: kTsDim),
                  ),
                ],
              ),
            );
          }),
        ],
        const SizedBox(height: 16),
        TsPrimaryBtn(
          label: 'Parse with AI',
          onTap: _parsing ? null : _parseWithAi,
          enabled: !_parsing,
          busy: _parsing,
        ),
        if (parsed != null && parsed.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text(
            'Parsed ${parsed.length} Transaction(s) — Review',
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.12 * 11,
              color: kTsGold,
            ),
          ),
          const SizedBox(height: 8),
          ...parsed.map((t) {
            final type = '${t['txn_type']}';
            final from = t['from_asset']?.toString() ?? '—';
            final to = t['to_asset']?.toString() ?? '—';
            final fromAmt = (t['from_amount'] as num?)?.toDouble() ?? 0;
            final toAmt = (t['to_amount'] as num?)?.toDouble() ?? 0;
            final fee = (t['fee_usd'] as num?)?.toDouble() ?? 0;
            final notes = t['notes']?.toString() ?? '';
            final date = t['date']?.toString() ?? 'Today';
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: kTsSurface2,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: kTsBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Text(
                        type,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: kTsGold,
                        ),
                      ),
                      const Spacer(),
                      Text(date, style: const TextStyle(fontSize: 12, color: kTsMuted)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$from $fromAmt → $to $toAmt',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: kTsText,
                    ),
                  ),
                  if (fee > 0)
                    Text('Fee: \$${fee.toStringAsFixed(2)}',
                        style: const TextStyle(fontSize: 12, color: kTsMuted)),
                  if (notes.isNotEmpty)
                    Text(notes, style: const TextStyle(fontSize: 12, color: kTsMuted)),
                ],
              ),
            );
          }),
          Row(
            children: <Widget>[
              Expanded(
                child: TsPrimaryBtn(
                  label: 'Record All',
                  onTap: _recordingParsed ? null : _recordAllParsed,
                  enabled: !_recordingParsed,
                  busy: _recordingParsed,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TsGhostBtn(
                  label: 'Discard',
                  onTap: _recordingParsed ? null : _discardParsed,
                  enabled: !_recordingParsed,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _manualFormBody() {
    final isDeposit = _mode == 'Deposit / Airdrop / Receive';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TsTradeModeRow(
          modes: _modeItems,
          selected: _mode,
          onChanged: (m) => setState(() => _mode = m),
        ),
        const SizedBox(height: 16),
        if (_loadingSymbols)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: LinearProgressIndicator(minHeight: 2),
          ),
        if (_validationError != null) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              _validationError!,
              style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (_mode == 'Buy') ...[
          TextFormField(
            controller: _fromAssetController,
            decoration: const InputDecoration(labelText: 'From asset (USD)', enabled: false),
          ),
          const SizedBox(height: 12),
        ] else
          _assetDropdown(
            label: _mode == 'Sell' || _mode == 'Spend' ? 'Asset sent' : 'Send asset',
            controller: _fromAssetController,
          ),
        if (_mode != 'Buy') ...[
          const SizedBox(height: 12),
          TextFormField(
            controller: _fromAmountController,
            decoration: InputDecoration(labelText: isDeposit ? 'Quantity received' : 'Amount sent'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
          ),
        ] else ...[
          TextFormField(
            controller: _fromAmountController,
            decoration: const InputDecoration(labelText: 'USD spent'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
          ),
        ],
        if (_mode == 'Sell') ...[
          const SizedBox(height: 12),
          TextFormField(
            controller: _toAmountController,
            decoration: const InputDecoration(labelText: 'USD proceeds'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
          ),
        ] else if (_mode != 'Spend') ...[
          const SizedBox(height: 12),
          _assetDropdown(label: 'Receive asset', controller: _toAssetController),
          const SizedBox(height: 12),
          TextFormField(
            controller: _toAmountController,
            decoration: InputDecoration(
              labelText: isDeposit ? 'Quantity (same as above)' : 'Quantity received',
              enabled: !isDeposit,
            ),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
          ),
        ],
        if (_mode != 'Spend') ...[
          const SizedBox(height: 12),
          TextFormField(
            controller: _feeController,
            decoration: const InputDecoration(labelText: 'Fee (USD)'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
          ),
        ],
        const SizedBox(height: 12),
        TextFormField(
          controller: _notesController,
          decoration: const InputDecoration(labelText: 'Notes'),
          maxLines: 2,
        ),
        const SizedBox(height: 24),
        TsPrimaryBtn(
          label: 'Record $_mode',
          onTap: _saving ? null : _save,
          enabled: !_saving,
          busy: _saving,
        ),
      ],
    );
  }

  Widget _formBody() {
    if (_mode == 'AI Parse') return _aiParseBody();
    return _manualFormBody();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: <Widget>[
          TsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const TsCardHeader(title: 'Record Transaction'),
                _formBody(),
              ],
            ),
          ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Record Transaction')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: _formBody(),
        ),
      ),
    );
  }
}
