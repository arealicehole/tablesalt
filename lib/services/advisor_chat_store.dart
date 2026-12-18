import 'package:sqflite/sqflite.dart';

import 'database_service.dart';

/// One persisted advisor chat session (thread).
class AdvisorChatSession {
  const AdvisorChatSession({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final String createdAt;
  final String updatedAt;

  factory AdvisorChatSession.fromMap(Map<String, Object?> map) {
    return AdvisorChatSession(
      id: '${map['id']}',
      title: '${map['title'] ?? ''}',
      createdAt: '${map['created_at'] ?? ''}',
      updatedAt: '${map['updated_at'] ?? ''}',
    );
  }
}

/// One persisted advisor chat message.
class AdvisorChatMessage {
  const AdvisorChatMessage({
    required this.id,
    required this.sessionId,
    required this.role,
    required this.text,
    required this.isError,
    required this.createdAt,
    required this.sortIndex,
  });

  final String id;
  final String sessionId;
  final String role;
  final String text;
  final bool isError;
  final String createdAt;
  final int sortIndex;

  factory AdvisorChatMessage.fromMap(Map<String, Object?> map) {
    final err = map['is_error'];
    final sort = map['sort_index'];
    return AdvisorChatMessage(
      id: '${map['id']}',
      sessionId: '${map['session_id']}',
      role: '${map['role']}',
      text: '${map['text'] ?? ''}',
      isError: err == 1 || err == true || err == '1',
      createdAt: '${map['created_at'] ?? ''}',
      sortIndex: sort is num ? sort.toInt() : int.tryParse('$sort') ?? 0,
    );
  }
}

/// Multi-session advisor chat persistence on the shared sqflite DB.
class AdvisorChatStore {
  AdvisorChatStore(this._dbService);

  final DatabaseService _dbService;

  static const String _activeKey = 'active_session_id';
  static const int titleMaxChars = 40;

  Future<Database> _db() async {
    await _dbService.ensureSchema();
    return _dbService.sqfliteDb;
  }

  String _newId() =>
      '${DateTime.now().toUtc().microsecondsSinceEpoch}_${identityHashCode(this)}';

  String _nowIso() => DateTime.now().toUtc().toIso8601String();

  /// Creates an empty session and returns it.
  Future<AdvisorChatSession> createSession({String title = ''}) async {
    final db = await _db();
    final now = _nowIso();
    final id = _newId();
    await db.insert('advisor_chat_sessions', <String, Object?>{
      'id': id,
      'title': title,
      'created_at': now,
      'updated_at': now,
    });
    return AdvisorChatSession(id: id, title: title, createdAt: now, updatedAt: now);
  }

  /// Sessions newest-first.
  Future<List<AdvisorChatSession>> listSessions() async {
    final db = await _db();
    final rows = await db.query(
      'advisor_chat_sessions',
      orderBy: 'updated_at DESC',
    );
    return rows.map(AdvisorChatSession.fromMap).toList();
  }

  Future<List<AdvisorChatMessage>> getMessages(String sessionId) async {
    final db = await _db();
    final rows = await db.query(
      'advisor_chat_messages',
      where: 'session_id = ?',
      whereArgs: <Object>[sessionId],
      orderBy: 'sort_index ASC',
    );
    return rows.map(AdvisorChatMessage.fromMap).toList();
  }

  /// Appends a message; sets session title from first user text (~40 chars).
  Future<AdvisorChatMessage> appendMessage({
    required String sessionId,
    required String role,
    required String text,
    bool isError = false,
  }) async {
    final db = await _db();
    final now = _nowIso();
    final countRows = await db.rawQuery(
      'SELECT COUNT(*) AS n FROM advisor_chat_messages WHERE session_id = ?',
      <Object>[sessionId],
    );
    final sortIndex = (countRows.first['n'] as num?)?.toInt() ?? 0;
    final id = _newId();
    await db.insert('advisor_chat_messages', <String, Object?>{
      'id': id,
      'session_id': sessionId,
      'role': role,
      'text': text,
      'is_error': isError ? 1 : 0,
      'created_at': now,
      'sort_index': sortIndex,
    });

    final updates = <String, Object?>{'updated_at': now};
    if (role == 'user' && sortIndex == 0) {
      updates['title'] = _titleFrom(text);
    } else if (role == 'user') {
      final sessionRows = await db.query(
        'advisor_chat_sessions',
        columns: <String>['title'],
        where: 'id = ?',
        whereArgs: <Object>[sessionId],
        limit: 1,
      );
      final existing = sessionRows.isEmpty ? '' : '${sessionRows.first['title'] ?? ''}';
      if (existing.trim().isEmpty) {
        updates['title'] = _titleFrom(text);
      }
    }
    await db.update(
      'advisor_chat_sessions',
      updates,
      where: 'id = ?',
      whereArgs: <Object>[sessionId],
    );

    return AdvisorChatMessage(
      id: id,
      sessionId: sessionId,
      role: role,
      text: text,
      isError: isError,
      createdAt: now,
      sortIndex: sortIndex,
    );
  }

  static String _titleFrom(String text) {
    final t = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.length <= titleMaxChars) return t;
    return t.substring(0, titleMaxChars);
  }

  Future<void> deleteSession(String sessionId) async {
    final db = await _db();
    await db.delete(
      'advisor_chat_messages',
      where: 'session_id = ?',
      whereArgs: <Object>[sessionId],
    );
    await db.delete(
      'advisor_chat_sessions',
      where: 'id = ?',
      whereArgs: <Object>[sessionId],
    );
    final active = await getActiveSessionId();
    if (active == sessionId) {
      await setActiveSessionId(null);
    }
  }

  Future<String?> getActiveSessionId() async {
    final db = await _db();
    final rows = await db.query(
      'advisor_chat_meta',
      where: 'key = ?',
      whereArgs: <Object>[_activeKey],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final v = '${rows.first['value'] ?? ''}'.trim();
    return v.isEmpty ? null : v;
  }

  Future<void> setActiveSessionId(String? sessionId) async {
    final db = await _db();
    if (sessionId == null || sessionId.trim().isEmpty) {
      await db.delete(
        'advisor_chat_meta',
        where: 'key = ?',
        whereArgs: <Object>[_activeKey],
      );
      return;
    }
    await db.insert(
      'advisor_chat_meta',
      <String, Object?>{'key': _activeKey, 'value': sessionId},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
