import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(home: JournalProbePage()));
}

class JournalProbePage extends StatefulWidget {
  const JournalProbePage({super.key});

  @override
  State<JournalProbePage> createState() => _JournalProbePageState();
}

class _JournalProbePageState extends State<JournalProbePage> {
  static const _ownerA = '11111111-1111-4111-8111-111111111111';
  static const _ownerB = '22222222-2222-4222-8222-222222222222';
  static const _request = '33333333-3333-4333-8333-333333333333';
  static const _failedRequest = '44444444-4444-4444-8444-444444444444';
  static const _table = 'pending_operations';

  late final Future<Database> _database = openDatabase(
    'critical_journal_probe.db',
    version: 1,
    onConfigure: (db) async {
      await db.execute('PRAGMA journal_mode = WAL');
      await db.execute('PRAGMA synchronous = FULL');
    },
    onCreate: (db, _) async {
      await db.execute('''
        CREATE TABLE pending_operations (
          owner_uid TEXT NOT NULL,
          request_id TEXT NOT NULL,
          record_version INTEGER NOT NULL CHECK (record_version = 1),
          body TEXT NOT NULL,
          created_at_ms INTEGER NOT NULL,
          PRIMARY KEY (owner_uid, request_id)
        )
      ''');
    },
  );

  String _owner = _ownerA;
  int _simulatedSends = 0;
  bool _busy = false;
  String _status = 'Deney hazır.';

  Future<void> _verifyWriter(Transaction txn) async {
    final journal = await txn.rawQuery('PRAGMA main.journal_mode');
    final sync = await txn.rawQuery('PRAGMA main.synchronous');
    final journalMode = journal.single.values.single;
    final synchronous = sync.single.values.single;
    if (journalMode != 'wal' || synchronous != 2) {
      throw StateError(
        'Yazma ayarları doğrulanamadı. Mod: $journalMode, sync: $synchronous.',
      );
    }
  }

  Future<String?> _findBody(
    Transaction txn,
    String owner,
    String request,
  ) async {
    final rows = await txn.query(
      _table,
      columns: ['body'],
      where: 'owner_uid = ? AND request_id = ?',
      whereArgs: [owner, request],
    );
    return rows.isEmpty ? null : rows.single['body'] as String;
  }

  Future<bool> _recordAndSimulateSend(
    String owner,
    String request, {
    bool causeDuplicate = false,
  }) async {
    final body = jsonEncode({
      'clientRequestId': request,
      'operationType': 'CONFIRM_RESERVATION',
      'quoteId': '55555555-5555-4555-8555-555555555555',
      'acceptQuote': true,
      'acknowledgeNoCustomerCancellation': false,
    });
    final db = await _database;
    final created = await db.transaction((txn) async {
      // Check the connection held by this write transaction.
      await _verifyWriter(txn);
      final existing = await _findBody(txn, owner, request);
      if (existing != null) {
        if (causeDuplicate || existing != body) {
          throw StateError('İstek kimliği mevcut kayıtla çakışıyor.');
        }
        return false;
      }

      final row = {
        'owner_uid': owner,
        'request_id': request,
        'record_version': 1,
        'body': body,
        'created_at_ms': DateTime.now().millisecondsSinceEpoch,
      };
      await txn.insert(_table, row);
      if (causeDuplicate) {
        try {
          await txn.insert(_table, row);
        } on DatabaseException catch (error) {
          if (error.isUniqueConstraintError()) {
            throw const _ProbeDuplicate();
          }
          rethrow;
        }
        throw StateError('Beklenen SQLite çakışması oluşmadı.');
      }
      return true;
    });

    // The transaction future completes after commit.
    if (created) _simulatedSends++;
    return created;
  }

  Future<String> _save() async {
    final created = await _recordAndSimulateSend(_owner, _request);
    return created ? 'Commit tamamlandı.' : 'Aynı kayıt zaten var.';
  }

  Future<String> _read() async {
    final db = await _database;
    final body = await db.transaction((txn) async {
      await _verifyWriter(txn);
      return _findBody(txn, _owner, _request);
    });
    if (body == null) return 'WAL / FULL (2). Kayıt bulunamadı.';
    return 'WAL / FULL (2). Kayıt bulundu.\n$body';
  }

  Future<String> _testRollback() async {
    final owner = _owner;
    final sendCount = _simulatedSends;
    try {
      await _recordAndSimulateSend(owner, _failedRequest, causeDuplicate: true);
    } on _ProbeDuplicate {
      final db = await _database;
      final leftover = await db.transaction(
        (txn) => _findBody(txn, owner, _failedRequest),
      );
      if (leftover != null || _simulatedSends != sendCount) {
        throw StateError('Rollback veya gönderim engeli doğrulanamadı.');
      }
      return 'Rollback doğrulandı. Deneme kaydı yok. Gönderim engellendi.';
    }
    throw StateError('Beklenen SQLite çakışması oluşmadı.');
  }

  Future<String> _switchOwner() {
    _owner = _owner == _ownerA ? _ownerB : _ownerA;
    return _read();
  }

  Future<void> _run(Future<String> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    String result;
    try {
      result = await action();
    } on StateError catch (error) {
      result = error.message.toString();
    } on DatabaseException {
      result = 'SQLite işlemi başarısız. Sonuç doğrulanamadı.';
    } catch (_) {
      result = 'Deney başarısız. Sonuç doğrulanamadı.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('SQLite İşlem Kaydı Deneyi')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('Deneme hesabı ${_owner == _ownerA ? 'A' : 'B'}'),
            Text('Bu çalıştırmada gönderim taklidi: $_simulatedSends'),
            FilledButton(
              onPressed: _busy ? null : () => _run(_save),
              child: const Text('Kaydet'),
            ),
            OutlinedButton(
              onPressed: _busy ? null : () => _run(_read),
              child: const Text('Oku'),
            ),
            OutlinedButton(
              onPressed: _busy ? null : () => _run(_testRollback),
              child: const Text('Hata dene'),
            ),
            OutlinedButton(
              onPressed: _busy ? null : () => _run(_switchOwner),
              child: const Text('Hesap değiştir'),
            ),
            if (_busy) const LinearProgressIndicator(),
            Semantics(liveRegion: true, child: Text(_status)),
          ],
        ),
      ),
    );
  }
}

class _ProbeDuplicate implements Exception {
  const _ProbeDuplicate();
}
