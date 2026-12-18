import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/goal.dart';
import '../providers/services_provider.dart';
import '../theme/app_theme.dart';

/// List + add/edit dialog for advisor goals.
class GoalsScreen extends ConsumerStatefulWidget {
  const GoalsScreen({super.key});

  @override
  ConsumerState<GoalsScreen> createState() => _GoalsScreenState();
}

class _GoalsScreenState extends ConsumerState<GoalsScreen> {
  List<Goal> _goals = const <Goal>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    try {
      final goals = await ref.read(goalsDatabaseServiceProvider).getAllGoals();
      if (!mounted) return;
      setState(() {
        _goals = goals;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _openEditor({Goal? existing}) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => _GoalEditDialog(existing: existing),
    );
    if (saved == true) await _reload();
  }

  Future<void> _archive(Goal g) async {
    if (g.id == null) return;
    await ref.read(goalsDatabaseServiceProvider).archiveGoal(g.id!);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kTsBg,
      appBar: AppBar(
        title: const Text('Goals'),
        backgroundColor: kTsBg,
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _openEditor(),
        tooltip: 'Add goal',
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _goals.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No goals yet.\nAdd a target (e.g. “Reach \$5k in DASH”) so the advisor can consult against it.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: kTsMuted),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _goals.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final g = _goals[i];
                    final deadline = g.deadlineDate;
                    return Card(
                      color: kTsSurface,
                      child: ListTile(
                        title: Text(g.goalText, style: const TextStyle(color: kSaltWhite)),
                        subtitle: Text(
                          '${g.targetAssetSymbol} · \$${g.targetValueUsd.toStringAsFixed(0)} · ${g.riskTolerance.name}'
                          '${deadline != null ? ' · by ${deadline.toUtc().toIso8601String().split('T').first}' : ''}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        onTap: () => _openEditor(existing: g),
                        trailing: IconButton(
                          icon: const Icon(Icons.archive_outlined),
                          tooltip: 'Archive',
                          onPressed: () => _archive(g),
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}

class _GoalEditDialog extends ConsumerStatefulWidget {
  const _GoalEditDialog({this.existing});

  final Goal? existing;

  @override
  ConsumerState<_GoalEditDialog> createState() => _GoalEditDialogState();
}

class _GoalEditDialogState extends ConsumerState<_GoalEditDialog> {
  late final TextEditingController _text;
  late final TextEditingController _symbol;
  late final TextEditingController _target;
  late final TextEditingController _deadline;
  late RiskTolerance _risk;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _text = TextEditingController(text: e?.goalText ?? '');
    _symbol = TextEditingController(text: e?.targetAssetSymbol ?? '');
    _target = TextEditingController(
      text: e == null ? '' : e.targetValueUsd.toStringAsFixed(e.targetValueUsd.truncateToDouble() == e.targetValueUsd ? 0 : 2),
    );
    _deadline = TextEditingController(
      text: e?.deadlineDate == null ? '' : e!.deadlineDate!.toUtc().toIso8601String().split('T').first,
    );
    _risk = e?.riskTolerance ?? RiskTolerance.moderate;
  }

  @override
  void dispose() {
    _text.dispose();
    _symbol.dispose();
    _target.dispose();
    _deadline.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final text = _text.text.trim();
    final sym = _symbol.text.trim().toUpperCase();
    final target = double.tryParse(_target.text.trim()) ?? 0;
    if (text.isEmpty || sym.isEmpty || target <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Goal text, symbol, and target USD are required')),
      );
      return;
    }
    DateTime? deadline;
    final rawDeadline = _deadline.text.trim();
    if (rawDeadline.isNotEmpty) {
      deadline = DateTime.tryParse(rawDeadline)?.toUtc();
    }
    setState(() => _saving = true);
    try {
      await ref.read(goalsDatabaseServiceProvider).saveGoal(
            Goal(
              id: widget.existing?.id,
              goalText: text,
              targetAssetSymbol: sym,
              targetValueUsd: target,
              deadlineDate: deadline,
              riskTolerance: _risk,
            ),
          );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Save failed: $e')));
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'Add goal' : 'Edit goal'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: _text,
              decoration: const InputDecoration(labelText: 'Goal text'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _symbol,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Target asset symbol', hintText: 'DASH'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _target,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Target value (USD)'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _deadline,
              decoration: const InputDecoration(
                labelText: 'Deadline (optional)',
                hintText: 'YYYY-MM-DD',
              ),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<RiskTolerance>(
              value: _risk,
              decoration: const InputDecoration(labelText: 'Risk tolerance'),
              items: RiskTolerance.values
                  .map(
                    (r) => DropdownMenuItem<RiskTolerance>(
                      value: r,
                      child: Text(r.name),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _risk = v);
              },
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving…' : 'Save')),
      ],
    );
  }
}
