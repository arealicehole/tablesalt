import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/goal.dart';
import '../providers/services_provider.dart';
import '../services/ai_service.dart';
import '../services/goal_draft_service.dart';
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

  Future<void> _openAiDraft() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => const _GoalAiDraftDialog(),
    );
    if (saved == true) await _reload();
  }

  Future<void> _archive(Goal g) async {
    if (g.id == null) return;
    await ref.read(goalsDatabaseServiceProvider).archiveGoal(g.id!);
    await _reload();
  }

  String _subtitle(Goal g) {
    final hasSymbol = g.targetAssetSymbol.trim().isNotEmpty;
    final hasTarget = g.targetValueUsd > 0;
    final deadline = g.deadlineDate;
    final deadlineBit =
        deadline != null ? 'by ${deadline.toUtc().toIso8601String().split('T').first}' : null;

    if (!hasSymbol && !hasTarget) {
      final bits = <String>['open goal', g.riskTolerance.name];
      if (deadlineBit != null) bits.add(deadlineBit);
      return bits.join(' · ');
    }

    final bits = <String>[];
    if (hasSymbol) bits.add(g.targetAssetSymbol);
    if (hasTarget) bits.add('\$${g.targetValueUsd.toStringAsFixed(0)}');
    bits.add(g.riskTolerance.name);
    if (deadlineBit != null) bits.add(deadlineBit);
    return bits.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kTsBg,
      appBar: AppBar(
        title: const Text('Goals'),
        backgroundColor: kTsBg,
        actions: <Widget>[
          TextButton.icon(
            onPressed: _openAiDraft,
            icon: const Icon(Icons.auto_awesome, size: 18),
            label: const Text('Define with AI'),
          ),
        ],
      ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          FloatingActionButton.extended(
            heroTag: 'goals-ai',
            onPressed: _openAiDraft,
            tooltip: 'Define with AI',
            icon: const Icon(Icons.auto_awesome),
            label: const Text('Define with AI'),
          ),
          const SizedBox(height: 12),
          FloatingActionButton(
            heroTag: 'goals-add',
            onPressed: () => _openEditor(),
            tooltip: 'Add goal',
            child: const Icon(Icons.add),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _goals.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No goals yet.\n'
                      'Add one manually, or tap Define with AI to describe a goal in plain language.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: kTsMuted),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                  itemCount: _goals.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final g = _goals[i];
                    return Card(
                      color: kTsSurface,
                      child: ListTile(
                        title: Text(g.goalText, style: const TextStyle(color: kSaltWhite)),
                        subtitle: Text(
                          _subtitle(g),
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
      text: e == null || e.targetValueUsd <= 0
          ? ''
          : e.targetValueUsd.toStringAsFixed(e.targetValueUsd.truncateToDouble() == e.targetValueUsd ? 0 : 2),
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
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Goal text is required')),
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
              decoration: const InputDecoration(
                labelText: 'Target asset (optional)',
                hintText: 'DASH',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _target,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Target USD (optional)'),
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

class _GoalAiDraftDialog extends ConsumerStatefulWidget {
  const _GoalAiDraftDialog();

  @override
  ConsumerState<_GoalAiDraftDialog> createState() => _GoalAiDraftDialogState();
}

class _GoalAiDraftDialogState extends ConsumerState<_GoalAiDraftDialog> {
  final TextEditingController _describe = TextEditingController();
  final GoalDraftService _drafts = GoalDraftService();
  Goal? _draft;
  bool _loading = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _describe.dispose();
    super.dispose();
  }

  Future<void> _propose() async {
    final msg = _describe.text.trim();
    if (msg.isEmpty) {
      setState(() => _error = 'Describe your goal first');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _draft = null;
    });
    try {
      final chat = await ref.read(aiServiceProvider.future);
      final goal = await _drafts.draftFromChat(
        userMessage: msg,
        history: const <Map<String, String>>[],
        chat: chat,
      );
      if (!mounted) return;
      setState(() {
        _draft = goal;
        _loading = false;
      });
    } on AiServiceException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _confirm() async {
    final draft = _draft;
    if (draft == null) return;
    setState(() => _saving = true);
    try {
      await ref.read(goalsDatabaseServiceProvider).saveGoal(draft);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Save failed: $e')));
    }
  }

  Future<void> _edit() async {
    final draft = _draft;
    if (draft == null) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => _GoalEditDialog(existing: draft),
    );
    if (saved == true && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final draft = _draft;
    return AlertDialog(
      title: const Text('Define with AI'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TextField(
                controller: _describe,
                minLines: 3,
                maxLines: 6,
                enabled: !_loading && !_saving,
                decoration: const InputDecoration(
                  labelText: 'Describe your goal…',
                  hintText: 'e.g. get more DASH this year without taking crazy risk',
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 12),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(_error!, style: const TextStyle(color: kTsRed)),
                ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (draft != null) ...<Widget>[
                Card(
                  color: kTsSurface,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('Draft', style: Theme.of(context).textTheme.labelLarge?.copyWith(color: kTsGold)),
                        const SizedBox(height: 8),
                        Text(draft.goalText, style: const TextStyle(color: kSaltWhite)),
                        const SizedBox(height: 8),
                        Text(
                          'Asset: ${draft.targetAssetSymbol.isEmpty ? '—' : draft.targetAssetSymbol}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        Text(
                          'Target USD: ${draft.targetValueUsd > 0 ? draft.targetValueUsd.toStringAsFixed(0) : '—'}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        Text(
                          'Risk: ${draft.riskTolerance.name}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        Text(
                          'Deadline: ${draft.deadlineDate == null ? '—' : draft.deadlineDate!.toUtc().toIso8601String().split('T').first}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    FilledButton(
                      onPressed: _saving ? null : _confirm,
                      child: Text(_saving ? 'Saving…' : 'Confirm'),
                    ),
                    OutlinedButton(
                      onPressed: _saving ? null : _edit,
                      child: const Text('Edit'),
                    ),
                    TextButton(
                      onPressed: _saving
                          ? null
                          : () => setState(() {
                                _draft = null;
                                _error = null;
                              }),
                      child: const Text('Try again'),
                    ),
                    TextButton(
                      onPressed: _saving ? null : () => Navigator.pop(context, false),
                      child: const Text('Discard'),
                    ),
                  ],
                ),
              ] else if (!_loading)
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    onPressed: _propose,
                    child: const Text('Propose'),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: draft != null
          ? null
          : <Widget>[
              TextButton(
                onPressed: _loading ? null : () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
            ],
    );
  }
}
