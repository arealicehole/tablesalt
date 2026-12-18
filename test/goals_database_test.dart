import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tablesalt/models/goal.dart';
import 'package:tablesalt/services/database_service.dart';
import 'package:tablesalt/services/goals_database_service.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('goals CRUD persists risk + target + optional deadline', () async {
    final raw = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 1),
    );
    final db = await DatabaseService.forTesting(raw);
    final goals = GoalsDatabaseService(db);

    final id = await goals.saveGoal(
      Goal(
        goalText: 'Reach \$5k in DASH',
        targetAssetSymbol: 'DASH',
        targetValueUsd: 5000,
        deadlineDate: DateTime.utc(2027, 6, 1),
        riskTolerance: RiskTolerance.moderate,
      ),
    );
    expect(id, greaterThan(0));

    var all = await goals.getAllGoals();
    expect(all, hasLength(1));
    expect(all.first.goalText, 'Reach \$5k in DASH');
    expect(all.first.targetAssetSymbol, 'DASH');
    expect(all.first.targetValueUsd, 5000);
    expect(all.first.riskTolerance, RiskTolerance.moderate);
    expect(all.first.deadlineDate, DateTime.utc(2027, 6, 1));

    await goals.saveGoal(
      Goal(
        id: id,
        goalText: 'Reach \$6k in DASH',
        targetAssetSymbol: 'DASH',
        targetValueUsd: 6000,
        riskTolerance: RiskTolerance.aggressive,
      ),
    );
    all = await goals.getAllGoals();
    expect(all.single.goalText, 'Reach \$6k in DASH');
    expect(all.single.targetValueUsd, 6000);
    expect(all.single.riskTolerance, RiskTolerance.aggressive);
    expect(all.single.deadlineDate, isNull);

    await goals.archiveGoal(id);
    expect(await goals.getAllGoals(), isEmpty);

    await raw.close();
  });
}
