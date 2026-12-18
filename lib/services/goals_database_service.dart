import 'package:sqflite/sqflite.dart';

import '../models/goal.dart';
import 'database_service.dart';

/// CRUD for user-defined advisor goals on the shared TableSalt sqflite DB.
class GoalsDatabaseService {
  GoalsDatabaseService(this._dbService);

  final DatabaseService _dbService;

  Future<Database> _db() async {
    await _dbService.ensureSchema();
    return _dbService.sqfliteDb;
  }

  /// Insert or update by [Goal.id]. Returns the row id.
  Future<int> saveGoal(Goal goal) async {
    final db = await _db();
    final map = goal.toMap();
    if (goal.id == null) {
      map.remove('id');
      return db.insert('goals', map);
    }
    await db.update('goals', map, where: 'id = ?', whereArgs: <Object>[goal.id!]);
    return goal.id!;
  }

  /// Active (non-archived) goals, oldest first.
  Future<List<Goal>> getAllGoals() async {
    final db = await _db();
    final rows = await db.query(
      'goals',
      where: 'archived = 0',
      orderBy: 'id ASC',
    );
    return rows.map(Goal.fromMap).toList();
  }

  /// Soft-delete: sets archived=1 so advisor context omits the goal.
  Future<void> archiveGoal(int id) async {
    final db = await _db();
    await db.update(
      'goals',
      <String, Object?>{'archived': 1},
      where: 'id = ?',
      whereArgs: <Object>[id],
    );
  }
}
