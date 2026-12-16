import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateProvider;

import '../providers/services_provider.dart';
import '../services/ai_service.dart';

/// A single chat message in the advisor conversation.
class _ChatMessage {
  const _ChatMessage({required this.role, required this.text});

  /// Either 'user' or 'assistant'.
  final String role;
  final String text;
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

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final question = _input.text.trim();
    if (question.isEmpty) return;
    _input.clear();

    final history = List<_ChatMessage>.from(ref.read(_chatHistoryProvider));
    history.add(_ChatMessage(role: 'user', text: question));
    ref.read(_chatHistoryProvider.notifier).state = history;
    ref.read(_chatBusyProvider.notifier).state = true;
    _scrollToEnd();

    try {
      final service = await ref.read(aiServiceProvider.future);
      // Convert prior turns into the API's message format (exclude the
      // question we just appended, since ask() adds it).
      final priorTurns = <Map<String, String>>[
        for (final m in history.sublist(0, history.length - 1))
          {'role': m.role, 'content': m.text},
      ];
      final answer = await service.ask(question, priorTurns);
      history.add(_ChatMessage(role: 'assistant', text: answer));
    } on AiServiceException catch (e) {
      history.add(_ChatMessage(role: 'assistant', text: e.message));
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

  @override
  Widget build(BuildContext context) {
    final messages = ref.watch(_chatHistoryProvider);
    final busy = ref.watch(_chatBusyProvider);

    return Column(
      children: <Widget>[
        Expanded(
          child: messages.isEmpty
              ? const _EmptyState()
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
                    enabled: !busy,
                    decoration: InputDecoration(
                      hintText: 'Ask about your portfolio...',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    ),
                    onSubmitted: (_) => _send(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: busy ? null : _send,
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
  const _EmptyState();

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
              'Ask the advisor about your holdings,\ncost basis, or market trends.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.outline,
                  ),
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
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
        decoration: BoxDecoration(
          color: isUser ? scheme.primaryContainer : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isUser ? 16 : 4),
            bottomRight: Radius.circular(isUser ? 4 : 16),
          ),
        ),
        child: SelectableText(message.text),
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
