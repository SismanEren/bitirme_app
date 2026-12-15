import 'package:sqflite/sqflite.dart';

import '../../venues/data/venue_interval_operation.dart';
import 'reservation_operation.dart';

typedef RecordedReservationConfirmation = ({
  PendingReservationConfirmation entry,
  bool created,
});

abstract interface class ReservationJournal {
  Future<RecordedReservationConfirmation> record(
    String ownerId,
    String quoteId, {
    required bool acknowledgeNoCustomerCancellation,
  });

  Future<List<PendingReservationConfirmation>> list(String ownerId);

  Future<void> remove(PendingReservationConfirmation entry);
}

abstract interface class VenueIntervalJournal {
  Future<void> recordInterval(VenueIntervalRequest entry);

  Future<VenueIntervalRequest?> readInterval(String ownerId);

  Future<void> removeInterval(VenueIntervalRequest entry);
}

class SqliteReservationJournal
    implements ReservationJournal, VenueIntervalJournal {
  SqliteReservationJournal([this._databasePath = 'reservation_operations.db']);

  static const _table = 'pending_reservation_confirmations';
  static const _venueIntervals = 'pending_venue_intervals';
  static const _legacyOpenWindows = 'pending_venue_open_windows';
  final String _databasePath;
  Future<Database>? _connection;

  Future<Database> get _database => _connection ??= _open();

  Future<Database> _open() async {
    try {
      return await openDatabase(
        _databasePath,
        version: 4,
        onConfigure: (db) async {
          await db.rawQuery('PRAGMA main.journal_mode = WAL');
          await db.execute('PRAGMA main.synchronous = FULL');
          await _verifyWriter(db);
        },
        onCreate: (db, _) async {
          await db.execute('''
          CREATE TABLE pending_reservation_confirmations (
            owner_uid TEXT NOT NULL,
            request_id TEXT NOT NULL,
            quote_id TEXT NOT NULL,
            acknowledgement INTEGER NOT NULL CHECK (acknowledgement IN (0, 1)),
            record_version INTEGER NOT NULL CHECK (record_version = 1),
            created_at_ms INTEGER NOT NULL,
            PRIMARY KEY (owner_uid, request_id),
            UNIQUE (owner_uid, quote_id)
          )
          ''');
          await _createVenueIntervalTable(db);
        },
        onUpgrade: (db, oldVersion, _) async {
          if (oldVersion < 4) {
            await _createVenueIntervalTable(db);
            if (oldVersion >= 2) {
              final oldKind = oldVersion == 2 ? "'opening'" : 'operation_kind';
              await db.execute('''
                INSERT INTO $_venueIntervals
                  (owner_uid, request_id, section_id, starts_at, ends_at, operation_kind)
                SELECT owner_uid, request_id, section_id, starts_at, ends_at, $oldKind
                FROM $_legacyOpenWindows
              ''');
              await db.execute('DROP TABLE $_legacyOpenWindows');
            }
          }
        },
      );
    } catch (_) {
      _connection = null;
      rethrow;
    }
  }

  Future<void> _createVenueIntervalTable(DatabaseExecutor db) => db.execute('''
    CREATE TABLE $_venueIntervals (
      owner_uid TEXT NOT NULL PRIMARY KEY,
      request_id TEXT NOT NULL,
      section_id TEXT NOT NULL,
      starts_at TEXT NOT NULL,
      ends_at TEXT NOT NULL,
      operation_kind TEXT NOT NULL CHECK (
        operation_kind IN ('opening', 'manualBlock', 'externalReservation')
      ),
      people_count INTEGER CHECK (
        people_count IS NULL OR (operation_kind = 'externalReservation' AND people_count > 0)
      )
    )
  ''');

  @override
  Future<void> recordInterval(VenueIntervalRequest entry) async {
    await (await _database).transaction((txn) async {
      await _verifyWriter(txn);
      await txn.insert(_venueIntervals, {
        'owner_uid': entry.ownerId,
        'request_id': entry.requestId,
        'section_id': entry.sectionId,
        'starts_at': entry.startsAt.toIso8601String(),
        'ends_at': entry.endsAt.toIso8601String(),
        'operation_kind': entry.kind.name,
        'people_count': entry.peopleCount,
      });
    });
  }

  @override
  Future<VenueIntervalRequest?> readInterval(String ownerId) async {
    final rows = await (await _database).query(
      _venueIntervals,
      where: 'owner_uid = ?',
      whereArgs: [ownerId],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return VenueIntervalRequest(
      ownerId: ownerId,
      requestId: row['request_id'] as String,
      sectionId: row['section_id'] as String,
      startsAt: DateTime.parse(row['starts_at'] as String),
      endsAt: DateTime.parse(row['ends_at'] as String),
      kind: VenueIntervalKind.values.byName(row['operation_kind'] as String),
      peopleCount: row['people_count'] as int?,
    );
  }

  @override
  Future<void> removeInterval(VenueIntervalRequest entry) async {
    await (await _database).transaction((txn) async {
      await _verifyWriter(txn);
      await txn.delete(
        _venueIntervals,
        where: 'owner_uid = ? AND request_id = ?',
        whereArgs: [entry.ownerId, entry.requestId],
      );
    });
  }

  Future<void> _verifyWriter(DatabaseExecutor db) async {
    final mode = (await db.rawQuery('PRAGMA main.journal_mode'))
        .single
        .values
        .single;
    final sync = (await db.rawQuery('PRAGMA main.synchronous'))
        .single
        .values
        .single;
    if (mode != 'wal' || sync != 2) {
      throw StateError('The reservation journal requires WAL and FULL sync');
    }
  }

  @override
  Future<RecordedReservationConfirmation> record(
    String ownerId,
    String quoteId, {
    required bool acknowledgeNoCustomerCancellation,
  }) async {
    final requested = PendingReservationConfirmation(
      ownerId: ownerId,
      requestId: newReservationRequestId(),
      quoteId: quoteId,
      acknowledgeNoCustomerCancellation: acknowledgeNoCustomerCancellation,
    );
    final db = await _database;
    return db.transaction((txn) async {
      await _verifyWriter(txn);
      final rows = await txn.query(
        _table,
        where: 'owner_uid = ? AND quote_id = ?',
        whereArgs: [ownerId, quoteId],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        return (entry: _read(rows.single), created: false);
      }
      await txn.insert(_table, {
        'owner_uid': requested.ownerId,
        'request_id': requested.requestId,
        'quote_id': requested.quoteId,
        'acknowledgement': requested.acknowledgeNoCustomerCancellation ? 1 : 0,
        'record_version': 1,
        'created_at_ms': DateTime.now().millisecondsSinceEpoch,
      });
      return (entry: requested, created: true);
    });
  }

  @override
  Future<List<PendingReservationConfirmation>> list(String ownerId) async {
    final rows = await (await _database).query(
      _table,
      where: 'owner_uid = ?',
      whereArgs: [ownerId],
      orderBy: 'created_at_ms, request_id',
    );
    return rows.map(_read).toList(growable: false);
  }

  @override
  Future<void> remove(PendingReservationConfirmation entry) async {
    await (await _database).transaction((txn) async {
      await _verifyWriter(txn);
      await txn.delete(
        _table,
        where: 'owner_uid = ? AND request_id = ? AND quote_id = ?',
        whereArgs: [entry.ownerId, entry.requestId, entry.quoteId],
      );
    });
  }

  PendingReservationConfirmation _read(Map<String, Object?> row) {
    final acknowledgement = row['acknowledgement'];
    if (row['record_version'] != 1 ||
        (acknowledgement != 0 && acknowledgement != 1)) {
      throw const FormatException('Invalid reservation journal record');
    }
    return PendingReservationConfirmation(
      ownerId: row['owner_uid'] as String,
      requestId: row['request_id'] as String,
      quoteId: row['quote_id'] as String,
      acknowledgeNoCustomerCancellation: acknowledgement == 1,
    );
  }

  Future<void> close() async {
    final db = await _connection;
    await db?.close();
    _connection = null;
  }
}
