import 'package:flutter_test/flutter_test.dart';
import 'package:tablesalt/services/advisor_chat_history.dart';

void main() {
  test('buildAdvisorPriorTurns skips isError messages', () {
    final turns = <AdvisorChatTurn>[
      const AdvisorChatTurn(role: 'user', text: 'hi'),
      const AdvisorChatTurn(role: 'assistant', text: 'hello'),
      const AdvisorChatTurn(role: 'assistant', text: 'HTTP 0: fail', isError: true),
      const AdvisorChatTurn(role: 'user', text: 'again'),
    ];
    final prior = buildAdvisorPriorTurns(turns);
    expect(prior, [
      {'role': 'user', 'content': 'hi'},
      {'role': 'assistant', 'content': 'hello'},
      {'role': 'user', 'content': 'again'},
    ]);
  });

  test('buildAdvisorPriorTurns caps at last 20 non-error turns', () {
    final turns = <AdvisorChatTurn>[
      for (var i = 0; i < 25; i++)
        AdvisorChatTurn(role: i.isEven ? 'user' : 'assistant', text: 'm$i'),
      const AdvisorChatTurn(role: 'assistant', text: 'boom', isError: true),
    ];
    final prior = buildAdvisorPriorTurns(turns, maxTurns: 20);
    expect(prior, hasLength(20));
    expect(prior.first['content'], 'm5');
    expect(prior.last['content'], 'm24');
    expect(prior.any((m) => m['content'] == 'boom'), isFalse);
  });

  test('buildAdvisorPriorTurns empty when only errors', () {
    expect(
      buildAdvisorPriorTurns(const [
        AdvisorChatTurn(role: 'assistant', text: 'err', isError: true),
      ]),
      isEmpty,
    );
  });
}
