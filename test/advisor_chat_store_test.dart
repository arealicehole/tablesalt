import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tablesalt/services/advisor_chat_store.dart';
import 'package:tablesalt/services/database_service.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<(DatabaseService db, AdvisorChatStore store, Database raw)> openStore() async {
    final raw = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 1),
    );
    final db = await DatabaseService.forTesting(raw);
    return (db, AdvisorChatStore(db), raw);
  }

  test('createSession + appendMessage + getMessages round-trip', () async {
    final (_, store, raw) = await openStore();

    final session = await store.createSession();
    expect(session.id, isNotEmpty);
    expect(session.title, isEmpty);

    await store.appendMessage(
      sessionId: session.id,
      role: 'user',
      text: 'What is my BTC cost basis?',
    );
    await store.appendMessage(
      sessionId: session.id,
      role: 'assistant',
      text: 'Your BTC cost basis is \$42k.',
    );
    await store.appendMessage(
      sessionId: session.id,
      role: 'assistant',
      text: 'HTTP 0: fail',
      isError: true,
    );

    final messages = await store.getMessages(session.id);
    expect(messages, hasLength(3));
    expect(messages[0].role, 'user');
    expect(messages[0].text, 'What is my BTC cost basis?');
    expect(messages[0].isError, isFalse);
    expect(messages[1].role, 'assistant');
    expect(messages[1].isError, isFalse);
    expect(messages[2].isError, isTrue);
    expect(messages[0].sortIndex, 0);
    expect(messages[1].sortIndex, 1);
    expect(messages[2].sortIndex, 2);

    await raw.close();
  });

  test('listSessions orders by updated_at desc and titles from first user msg', () async {
    final (_, store, raw) = await openStore();

    final a = await store.createSession();
    await store.appendMessage(sessionId: a.id, role: 'user', text: 'First chat about ETH');
    await Future<void>.delayed(const Duration(milliseconds: 5));

    final b = await store.createSession();
    await store.appendMessage(
      sessionId: b.id,
      role: 'user',
      text: 'Second chat that should sort first because it is newer',
    );

    final sessions = await store.listSessions();
    expect(sessions, hasLength(2));
    expect(sessions.first.id, b.id);
    expect(sessions.first.title, startsWith('Second chat'));
    expect(sessions.last.id, a.id);
    expect(sessions.last.title, 'First chat about ETH');

    await raw.close();
  });

  test('active session set/get + deleteSession clears messages and active if needed', () async {
    final (_, store, raw) = await openStore();

    expect(await store.getActiveSessionId(), isNull);

    final a = await store.createSession();
    await store.setActiveSessionId(a.id);
    expect(await store.getActiveSessionId(), a.id);

    await store.appendMessage(sessionId: a.id, role: 'user', text: 'keep me');

    final b = await store.createSession();
    await store.setActiveSessionId(b.id);
    expect(await store.getActiveSessionId(), b.id);

    await store.deleteSession(b.id);
    expect(await store.getActiveSessionId(), isNull);
    expect(await store.listSessions(), hasLength(1));
    expect((await store.getMessages(a.id)).single.text, 'keep me');
    expect(await store.getMessages(b.id), isEmpty);

    await store.deleteSession(a.id);
    expect(await store.listSessions(), isEmpty);

    await raw.close();
  });

  test('title truncates first user message to ~40 chars', () async {
    final (_, store, raw) = await openStore();
    final session = await store.createSession();
    const long =
        'This is a very long first user message that should be truncated for the session title';
    await store.appendMessage(sessionId: session.id, role: 'user', text: long);
    final listed = await store.listSessions();
    expect(listed.single.title.length, lessThanOrEqualTo(40));
    expect(long, startsWith(listed.single.title));
    await raw.close();
  });
}
