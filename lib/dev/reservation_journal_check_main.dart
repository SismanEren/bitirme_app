import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../features/reservations/data/reservation_journal.dart';

const _testOwner = 'b1000000-0000-4000-8000-000000000001';
const _otherOwner = 'b1000000-0000-4000-8000-000000000002';
const _testQuote = 'b1000000-0000-4000-8000-000000000003';

void main() {
  if (!kDebugMode) throw UnsupportedError('Debug journal check only');
  WidgetsFlutterBinding.ensureInitialized();
  final result = _checkJournal();
  runApp(
    MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: const Text('Rezervasyon işlem kaydı denemesi')),
        body: Center(
          child: FutureBuilder<(String, String)>(
            future: result,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Text('SQLite denemesi başarısız.');
              }
              final data = snapshot.data;
              if (data == null) return const CircularProgressIndicator();
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [Text(data.$1), Text(data.$2)],
              );
            },
          ),
        ),
      ),
    ),
  );
}

Future<(String, String)> _checkJournal() async {
  final journal = SqliteReservationJournal('reservation_journal_check.db');
  try {
    final restored = await journal.list(_testOwner);
    final initial = await journal.record(
      _testOwner,
      _testQuote,
      acknowledgeNoCustomerCancellation: true,
    );
    final duplicate = await journal.record(
      _testOwner,
      _testQuote,
      acknowledgeNoCustomerCancellation: false,
    );
    final otherEntries = await journal.list(_otherOwner);
    if (duplicate.created ||
        !duplicate.entry.acknowledgeNoCustomerCancellation ||
        duplicate.entry.requestId != initial.entry.requestId ||
        otherEntries.isNotEmpty ||
        initial.created != restored.isEmpty) {
      throw StateError('Failed local reservation journal check');
    }
    final status = initial.created
        ? 'SQLite ilk kayıt başarılı.'
        : 'SQLite kayıt süreçten sonra bulundu.';
    return (status, initial.entry.requestId);
  } finally {
    await journal.close();
  }
}
