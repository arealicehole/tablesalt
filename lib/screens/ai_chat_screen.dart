import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateProvider;

import '../providers/services_provider.dart';
import '../services/advisor_chat_history.dart';
import '../services/advisor_chat_store.dart';
import '../services/advisor_context_builder.dart';
import '../services/ai_service.dart';
import '../services/live_price_fetcher.dart';
import '../theme/app_theme.dart';
import 'goals_screen.dart';

/// A single chat message in the advisor conversation.
class _ChatMessage {
  const _ChatMessage({
    required this.role,
    required this.text,
    this.isError = false,
  });

  /// Either 'user' or 'assistant'.
  final String role;
  final String text;
  final bool isError;

  factory _ChatMessage.fromStored(AdvisorChatMessage m) {
    return _ChatMessage(role: m.role, text: m.text, isError: m.isError);
  }
}

/// Provider holding the current conversation for this screen instance.
final _chatHistoryProvider = StateProvider<List<_ChatMessage>>((Ref ref) => const <_ChatMessage>[]);

/// In-flight request flag so the UI can show a loading indicator.
final _chatBusyProvider = StateProvider<bool>((Ref ref) => false);

/// Simple chat interface for the AI advisor. Calls the configured
/// OpenAI-compatible endpoint (Nous API or a custom server) set in Settings.
class AiChatScreen extends ConsumerStatefulWidget {
  const AiChatScreen({super.key});

  @override
  ConsumerState<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends ConsumerState<AiChatScreen> {
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();

  /// Cached system prompt from AdvisorContextBuilder (60s TTL).
  String? _cachedSystemPrompt;
  DateTime? _cacheAt;

  String? _sessionId;
  String _sessionTitle = '';
  bool _hydrating = true;

  static const Duration _cacheTtl = Duration(seconds: 60);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _hydrate());
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _hydrate() async {
    final store = ref.read(advisorChatStoreProvider);
    try {
      var activeId = await store.getActiveSessionId();
      if (activeId == null) {
        final session = await store.createSession();
        activeId = session.id;
        await store.setActiveSessionId(activeId);
      }
      final messages = await store.getMessages(activeId);
      final sessions = await store.listSessions();
      final match = sessions.where((s) => s.id == activeId);
      if (!mounted) return;
      setState(() {
        _sessionId = activeId;
        _sessionTitle = match.isEmpty ? '' : match.first.title;
        _hydrating = false;
      });
      ref.read(_chatHistoryProvider.notifier).state =
          messages.map(_ChatMessage.fromStored).toList();
      if (messages.isNotEmpty) _scrollToEnd();
    } catch (_) {
      if (!mounted) return;
      setState(() => _hydrating = false);
    }
  }

  Future<String> _ensureSession() async {
    final existing = _sessionId;
    if (existing != null && existing.isNotEmpty) return existing;
    final store = ref.read(advisorChatStoreProvider);
    final session = await store.createSession();
    await store.setActiveSessionId(session.id);
    if (mounted) {
      setState(() {
        _sessionId = session.id;
        _sessionTitle = session.title;
      });
    }
    return session.id;
  }

  Future<void> _newChat() async {
    final store = ref.read(advisorChatStoreProvider);
    final session = await store.createSession();
    await store.setActiveSessionId(session.id);
    if (!mounted) return;
    setState(() {
      _sessionId = session.id;
      _sessionTitle = '';
    });
    ref.read(_chatHistoryProvider.notifier).state = const <_ChatMessage>[];
  }

  Future<void> _openSession(AdvisorChatSession session) async {
    final store = ref.read(advisorChatStoreProvider);
    await store.setActiveSessionId(session.id);
    final messages = await store.getMessages(session.id);
    if (!mounted) return;
    setState(() {
      _sessionId = session.id;
      _sessionTitle = session.title;
    });
    ref.read(_chatHistoryProvider.notifier).state =
        messages.map(_ChatMessage.fromStored).toList();
    _scrollToEnd();
  }

  Future<void> _deleteSession(AdvisorChatSession session) async {
    final store = ref.read(advisorChatStoreProvider);
    final wasActive = _sessionId == session.id;
    await store.deleteSession(session.id);
    if (!mounted) return;
    if (wasActive) {
      await _newChat();
    }
  }

  Future<void> _showSessionsSheet() async {
    final store = ref.read(advisorChatStoreProvider);
    final sessions = await store.listSessions();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: kTsSurface,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Row(
                  children: <Widget>[
                    const Expanded(
                      child: Text(
                        'Sessions',
                        style: TextStyle(
                          color: kTsText,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _newChat();
                      },
                      icon: const Icon(Icons.add, size: 18, color: kTsGold),
                      label: const Text('New chat', style: TextStyle(color: kTsGold)),
                    ),
                  ],
                ),
              ),
              if (sessions.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('No past chats yet.', style: TextStyle(color: kTsMuted)),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: sessions.length,
                    itemBuilder: (_, i) {
                      final s = sessions[i];
                      final active = s.id == _sessionId;
                      final title = s.title.trim().isEmpty
                          ? 'Chat · ${_shortDate(s.createdAt)}'
                          : s.title;
                      return ListTile(
                        selected: active,
                        selectedTileColor: kTsGoldSoft,
                        title: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: kTsText, fontSize: 14),
                        ),
                        subtitle: Text(
                          _shortDate(s.updatedAt),
                          style: const TextStyle(color: kTsDim, fontSize: 11),
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline, color: kTsDim),
                          tooltip: 'Delete',
                          onPressed: () async {
                            Navigator.of(ctx).pop();
                            await _deleteSession(s);
                          },
                        ),
                        onTap: () {
                          Navigator.of(ctx).pop();
                          _openSession(s);
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  static String _shortDate(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '';
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d';
  }

  Future<String?> _systemPromptIfEnabled() async {
    final settings = ref.read(settingsServiceProvider);
    final enabled = await settings.getEnableAdvisor();
    if (!enabled) return null;

    final now = DateTime.now();
    if (_cachedSystemPrompt != null &&
        _cacheAt != null &&
        now.difference(_cacheAt!) < _cacheTtl) {
      return _cachedSystemPrompt;
    }

    final db = ref.read(databaseServiceProvider);
    final goals = ref.read(goalsDatabaseServiceProvider);
    Map<String, double> prices = const <String, double>{};
    Map<String, int> ages = const <String, int>{};
    try {
      final fetched = await fetchPortfolioQuotes(db: db, settings: settings);
      final updatedAt = await db.getPriceUpdatedAt();
      final mapped = quotesToAdvisorPrices(
        fetched.quotes,
        fetchedAt: fetched.fetchedAt,
        updatedAt: updatedAt,
      );
      prices = mapped.prices;
      ages = mapped.ages;
    } catch (_) {
      try {
        prices = await db.getManualPrices();
        final updatedAt = await db.getPriceUpdatedAt();
        final nowUtc = DateTime.now().toUtc();
        ages = <String, int>{
          for (final e in prices.entries)
            e.key: updatedAt[e.key] != null
                ? nowUtc.difference(updatedAt[e.key]!).inSeconds.clamp(0, 365 * 86400)
                : 86400,
        };
      } catch (_) {
        prices = const <String, double>{};
        ages = const <String, int>{};
      }
    }

    final builder = AdvisorContextBuilder(
      db: db,
      goals: goals,
      prices: prices,
      priceAgeSeconds: ages,
    );
    final ctx = await builder.build();
    final prompt = builder.toSystemPrompt(ctx);
    _cachedSystemPrompt = prompt;
    _cacheAt = now;
    return prompt;
  }

  Future<void> _send() async {
    final question = _input.text.trim();
    if (question.isEmpty) return;
    _input.clear();

    final store = ref.read(advisorChatStoreProvider);
    final sessionId = await _ensureSession();

    final history = List<_ChatMessage>.from(ref.read(_chatHistoryProvider));
    history.add(_ChatMessage(role: 'user', text: question));
    ref.read(_chatHistoryProvider.notifier).state = history;
    ref.read(_chatBusyProvider.notifier).state = true;
    _scrollToEnd();

    await store.appendMessage(sessionId: sessionId, role: 'user', text: question);
    if (_sessionTitle.trim().isEmpty && mounted) {
      setState(() {
        _sessionTitle = question.length <= AdvisorChatStore.titleMaxChars
            ? question
            : question.substring(0, AdvisorChatStore.titleMaxChars);
      });
    }

    try {
      final service = await ref.read(aiServiceProvider.future);
      // Convert prior turns into the API's message format (exclude the
      // question we just appended, since ask() adds it). Skip errors; cap at 20.
      final priorTurns = buildAdvisorPriorTurns([
        for (final m in history.sublist(0, history.length - 1))
          AdvisorChatTurn(role: m.role, text: m.text, isError: m.isError),
      ]);
      final systemPrompt = await _systemPromptIfEnabled();
      final answer = await service.ask(question, priorTurns, systemPrompt: systemPrompt);
      history.add(_ChatMessage(role: 'assistant', text: answer));
      await store.appendMessage(sessionId: sessionId, role: 'assistant', text: answer);
    } on AiServiceException catch (e) {
      history.add(_ChatMessage(role: 'assistant', text: e.message, isError: true));
      await store.appendMessage(
        sessionId: sessionId,
        role: 'assistant',
        text: e.message,
        isError: true,
      );
    } finally {
      ref.read(_chatBusyProvider.notifier).state = false;
      ref.read(_chatHistoryProvider.notifier).state = List<_ChatMessage>.from(history);
      _scrollToEnd();
    }
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _openGoals() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const GoalsScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final messages = ref.watch(_chatHistoryProvider);
    final busy = ref.watch(_chatBusyProvider);
    final chromeTitle = _sessionTitle.trim().isEmpty ? 'Advisor' : _sessionTitle;

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  chromeTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: kTsText,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton(
                onPressed: _hydrating ? null : _showSessionsSheet,
                child: const Text('Sessions', style: TextStyle(color: kTsGold)),
              ),
              IconButton(
                tooltip: 'New chat',
                onPressed: _hydrating || busy ? null : _newChat,
                icon: const Icon(Icons.edit_square, color: kTsMuted, size: 20),
              ),
            ],
          ),
        ),
        Expanded(
          child: _hydrating
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2, color: kTsGold))
              : messages.isEmpty
                  ? _EmptyState(onManageGoals: _openGoals)
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.all(12),
                      itemCount: messages.length + (busy ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (index == messages.length) {
                          return const _TypingBubble();
                        }
                        final m = messages[index];
                        return _MessageBubble(message: m);
                      },
                    ),
        ),
        const Divider(height: 1),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _input,
                    enabled: !busy && !_hydrating,
                    style: const TextStyle(color: kTsText),
                    cursorColor: kTsGold,
                    decoration: InputDecoration(
                      hintText: 'Ask about your portfolio...',
                      hintStyle: const TextStyle(color: kTsMuted),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    ),
                    onSubmitted: (_) => _send(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: busy || _hydrating ? null : _send,
                  icon: const Icon(Icons.send),
                  tooltip: 'Send',
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onManageGoals});

  final VoidCallback onManageGoals;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.forum_outlined, size: 48, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 12),
            Text(
              'Ask the advisor about your holdings,\ncost basis, goals, or market trends.\nPortfolio context is injected when advisor mode is on.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.outline,
                  ),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: onManageGoals,
              icon: const Icon(Icons.flag_outlined),
              label: const Text('Manage goals'),
            ),
          ],
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message});

  final _ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == 'user';
    final scheme = Theme.of(context).colorScheme;
    final Color bubbleColor;
    final BorderSide? borderSide;
    if (isUser) {
      bubbleColor = kTsGoldSoft;
      borderSide = const BorderSide(color: kTsBorder);
    } else if (message.isError) {
      bubbleColor = scheme.errorContainer;
      borderSide = null;
    } else {
      bubbleColor = scheme.surfaceContainerHigh;
      borderSide = null;
    }
    final Color textColor = message.isError ? scheme.onErrorContainer : kTsText;
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
        decoration: BoxDecoration(
          color: bubbleColor,
          border: borderSide == null ? null : Border.fromBorderSide(borderSide),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isUser ? 16 : 4),
            bottomRight: Radius.circular(isUser ? 4 : 16),
          ),
        ),
        child: isUser
            ? SelectableText(
                message.text,
                style: const TextStyle(color: kTsText),
              )
            : MarkdownBody(
                data: message.text,
                selectable: true,
                styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
                  p: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: textColor,
                      ),
                  pPadding: EdgeInsets.zero,
                  blockSpacing: 8,
                  listBullet: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: textColor,
                      ),
                  code: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        backgroundColor: scheme.surfaceContainerHighest,
                      ),
                  codeblockDecoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
      ),
    );
  }
}

class _TypingBubble extends StatelessWidget {
  const _TypingBubble();

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
        ),
        child: const SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
    );
  }
}
