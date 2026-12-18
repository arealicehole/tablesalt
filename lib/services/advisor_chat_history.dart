/// One chat turn for advisor prior-history filtering (UI may wrap this).
class AdvisorChatTurn {
  const AdvisorChatTurn({
    required this.role,
    required this.text,
    this.isError = false,
  });

  final String role;
  final String text;
  final bool isError;
}

/// Builds API priorTurns from chat history: skips [isError], keeps last [maxTurns].
List<Map<String, String>> buildAdvisorPriorTurns(
  List<AdvisorChatTurn> turns, {
  int maxTurns = 20,
}) {
  final usable = <Map<String, String>>[
    for (final m in turns)
      if (!m.isError) <String, String>{'role': m.role, 'content': m.text},
  ];
  if (usable.length <= maxTurns) return usable;
  return usable.sublist(usable.length - maxTurns);
}
