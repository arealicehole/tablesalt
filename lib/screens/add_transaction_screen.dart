import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/services_provider.dart';

/// Native clone of the web app's trade form (static/app.js).
///
/// The web app supports five transaction modes — Buy, Sell, Swap, Spend and
/// Deposit/Airdrop/Receive — each with its own field layout. This screen
/// mirrors those semantics exactly against the shared USD-swap ledger schema:
///   transactions(timestamp, txn_type, from_asset, from_amount, to_asset, to_amount, fee_usd, notes)
class AddTransactionScreen extends ConsumerStatefulWidget {
  /// Preselects a mode when opened from an asset-specific action.
  final String? initialMode;

  /// Prefills from/to asset from an asset sheet quick-trade action.
  final String? initialSymbol;

  const AddTransactionScreen({super.key, this.initialMode, this.initialSymbol});

  @override
  ConsumerState<AddTransactionScreen> createState() => _AddTransactionScreenState();
}

class _AddTransactionScreenState extends ConsumerState<AddTransactionScreen> {
  late String _mode = widget.initialMode ?? 'Buy';

  // Each field has its own controller; Autocomplete binds to them directly so
  // typed text lands in the model (v1.4.1 fix: previously only onSelected
  // copied selection, silently dropping typed symbols).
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

  static const List<String> _modes = <String>[
    'Buy',
    'Sell',
    'Swap',
    'Spend',
    'Deposit / Airdrop / Receive',
  ];

  @override
  void initState() {
    super.initState();
    _loadSymbols();
    if (_mode == 'Sell' || _mode == 'Spend') {
      // Sell/Spend pull FROM a held asset; USD is not meaningful here.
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

  /// v1.4.1 fix: validate like the web app — reject empty symbols and
  /// non-positive amounts inline, don't default garbage to 0.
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

  /// Mirrors app.js: Buy sends USD and receives an asset; Sell sends an asset
  /// and receives USD proceeds; Swap moves between assets; Spend consumes an
  /// asset with no fiat received; Deposit adds quantity at zero cost basis.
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
            fromAmount: parseAmt(_fromAmountController.text) ?? 0.0,
            toAsset: toAsset,
            toAmount: parseAmt(_toAmountController.text) ?? 0.0,
            feeUsd: fee,
            notes: notes,
          );
        case 'Sell':
          await db.insertTransaction(
            timestamp: DateTime.now().toIso8601String(),
            txnType: 'Sell',
            fromAsset: fromAsset,
            fromAmount: parseAmt(_fromAmountController.text) ?? 0.0,
            toAsset: 'USD',
            toAmount: parseAmt(_toAmountController.text) ?? 0.0,
            feeUsd: fee,
            notes: notes,
          );
        case 'Swap':
          await db.insertTransaction(
            timestamp: DateTime.now().toIso8601String(),
            txnType: 'Swap',
            fromAsset: fromAsset,
            fromAmount: parseAmt(_fromAmountController.text) ?? 0.0,
            toAsset: toAsset,
            toAmount: parseAmt(_toAmountController.text) ?? 0.0,
            feeUsd: fee,
            notes: notes,
          );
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
        case 'Deposit / Airdrop / Receive':
          await db.insertTransaction(
            timestamp: DateTime.now().toIso8601String(),
            txnType: 'Deposit / Airdrop / Receive',
            fromAsset: null,
            fromAmount: 0.0,
            toAsset: toAsset.isNotEmpty ? toAsset : fromAsset,
            toAmount: parseAmt(_fromAmountController.text) ?? 0.0,
            feeUsd: fee,
            notes: notes,
          );
      }

      // Tell the portfolio tab to reload its derived holdings.
      ref.read(assetListReloadProvider.notifier).state++;

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$_mode recorded')),
      );
      Navigator.of(context).pop();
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

  /// Asset picker bound to [controller] so typed text lands in the model.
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
          decoration: InputDecoration(labelText: label),
          textCapitalization: TextCapitalization.characters,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDeposit = _mode == 'Deposit / Airdrop / Receive';

    return Scaffold(
      appBar: AppBar(title: const Text('Record Transaction')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // Mode selector — same five modes as the web app.
              Wrap(
                spacing: 8,
                children: _modes.map((m) {
                  final selected = m == _mode;
                  return ChoiceChip(
                    label: Text(m),
                    selected: selected,
                    onSelected: (_) => setState(() => _mode = m),
                  );
                }).toList(),
              ),
              const SizedBox(height: 20),

              if (_validationError != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(_validationError!, style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer)),
                ),
                const SizedBox(height: 12),
              ],

              // FROM field (asset sent) — hidden for Buy where it's always USD.
              if (_mode == 'Buy') ...[
                TextFormField(
                  controller: _fromAssetController,
                  decoration: const InputDecoration(labelText: 'From asset (USD)', enabled: false),
                ),
                const SizedBox(height: 12),
              ] else
                _assetDropdown(label: _mode == 'Sell' || _mode == 'Spend' ? 'Asset sent' : 'Send asset', controller: _fromAssetController),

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

              // TO field (asset received) — hidden for Sell/Spend.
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

              // Fee + notes.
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
              FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text('Record $_mode'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
