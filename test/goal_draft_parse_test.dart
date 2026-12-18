import 'package:flutter_test/flutter_test.dart';
import 'package:tablesalt/models/goal.dart';
import 'package:tablesalt/services/goal_draft_service.dart';

void main() {
  final service = GoalDraftService();

  test('parseDraftJson accepts text-only soft goal', () {
    final goal = service.parseDraftJson('''
{
  "goal_text": "get more DASH this year"
}
''');
    expect(goal, isNotNull);
    expect(goal!.goalText, 'get more DASH this year');
    expect(goal.targetAssetSymbol, '');
    expect(goal.targetValueUsd, 0);
    expect(goal.deadlineDate, isNull);
    expect(goal.riskTolerance, RiskTolerance.moderate);
  });

  test('parseDraftJson maps full goal including optional fields', () {
    final goal = service.parseDraftJson('''
Here is a draft:
```json
{
  "goal_text": "Reach \$5k in DASH",
  "target_asset_symbol": "dash",
  "target_value_usd": 5000,
  "deadline_date": "2027-06-01",
  "risk_tolerance": "aggressive"
}
```
''');
    expect(goal, isNotNull);
    expect(goal!.goalText, 'Reach \$5k in DASH');
    expect(goal.targetAssetSymbol, 'DASH');
    expect(goal.targetValueUsd, 5000);
    expect(goal.deadlineDate, DateTime.utc(2027, 6, 1));
    expect(goal.riskTolerance, RiskTolerance.aggressive);
  });

  test('parseDraftJson rejects empty goal_text', () {
    expect(service.parseDraftJson('{"goal_text":"  "}'), isNull);
    expect(service.parseDraftJson('{"target_asset_symbol":"BTC"}'), isNull);
    expect(service.parseDraftJson('not json at all'), isNull);
  });
}
