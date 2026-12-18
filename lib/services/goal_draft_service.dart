import '../models/goal.dart';
import 'ai_parse_service.dart';
import 'ai_service.dart';

/// Parses AI-proposed portfolio goals and asks the advisor model for a draft.
class GoalDraftService {
  GoalDraftService();

  static const String draftSystemPrompt =
      'You help the user define ONE portfolio goal for TableSalt. '
      'Return ONLY a JSON object (no prose, no markdown fences) with keys: '
      'goal_text (string, required), '
      'target_asset_symbol (string, optional), '
      'target_value_usd (number, optional), '
      'deadline_date (YYYY-MM-DD string or null, optional), '
      'risk_tolerance (conservative|moderate|aggressive, optional). '
      'Omit or null optional fields when the user did not specify them. '
      'Do not invent a symbol or USD target unless the user implied one.';

  /// Extract a [Goal] from model output. Returns null if `goal_text` is empty.
  Goal? parseDraftJson(String raw) {
    dynamic parsed;
    try {
      parsed = AiParseService.extractJsonObject(raw);
    } catch (_) {
      return null;
    }
    if (parsed is! Map) return null;
    final map = Map<String, Object?>.from(
      parsed.map((Object? k, Object? v) => MapEntry('$k', v)),
    );
    final text = '${map['goal_text'] ?? ''}'.trim();
    if (text.isEmpty) return null;

    final symbol = '${map['target_asset_symbol'] ?? ''}'.trim().toUpperCase();
    final rawTarget = map['target_value_usd'];
    final target = rawTarget is num
        ? rawTarget.toDouble()
        : double.tryParse('${rawTarget ?? ''}') ?? 0;

    DateTime? deadline;
    final rawDeadline = map['deadline_date'];
    if (rawDeadline != null && '$rawDeadline'.trim().isNotEmpty) {
      final s = '$rawDeadline'.trim();
      // Date-only → UTC midnight so local TZ does not shift the calendar day.
      if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s)) {
        deadline = DateTime.tryParse('${s}T00:00:00.000Z');
      } else {
        deadline = DateTime.tryParse(s)?.toUtc();
      }
    }

    final rawRisk = '${map['risk_tolerance'] ?? 'moderate'}'.trim().toLowerCase();
    final risk = RiskTolerance.values.firstWhere(
      (r) => r.name == rawRisk,
      orElse: () => RiskTolerance.moderate,
    );

    return Goal(
      goalText: text,
      targetAssetSymbol: symbol,
      targetValueUsd: target,
      deadlineDate: deadline,
      riskTolerance: risk,
    );
  }

  /// Ask [chat] for a single JSON goal draft from [userMessage] (+ optional [history]).
  Future<Goal> draftFromChat({
    required String userMessage,
    required List<Map<String, String>> history,
    required AiChatService chat,
  }) async {
    final reply = await chat.ask(
      userMessage,
      history,
      systemPrompt: draftSystemPrompt,
    );
    final goal = parseDraftJson(reply);
    if (goal == null) {
      throw const AiServiceException(
        'AI did not return a usable goal draft. Try again with a clearer description.',
      );
    }
    return goal;
  }
}
