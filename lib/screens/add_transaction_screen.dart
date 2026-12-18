import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/services_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/ts_chrome.dart';

/// Native clone of the web app's trade form (static/app.js).
///
/// The web app supports five transaction modes — Buy, Sell, Swap, Spend and
/// Deposit/Airdrop/Receive — each with its own field layout. This screen
/// mirrors those semantics exactly against the shared USD-swap ledger schema:
///   transactions(timestamp, txn_type, from_asset, from_amount, to_asset, to_amount, fee_usd, notes)
///
/// When [embedded] is true (Trade tab body), AppBar is omitted and save does
/// not pop a route. AI Parse stays TSALT-5 (not shown).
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

  List<String> _knownSymbols = const <String>[];
  bool _loadingSymbols = true;
  bool _saving = false;
  String? _validationError;

  static const List<(String, String)> _modeItems = <(String, String)>[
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

  @override
  void dispose() {
    _fromAssetController.dispose();
    _toAssetController.dispose();
    _fromAmountController.dispose();
    _toAmountController.dispose();
    _feeController.dispose();
    _notesController.dispose();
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

  Widget _formBody() {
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
        const SizedBox(height: 8),
        const Text(
          'AI Parse — coming in TSALT-5',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: kTsDim),
        ),
      ],
    );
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
