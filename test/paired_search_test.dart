import 'dart:io';

import 'package:bitirme_app/features/venues/data/local_search_draft.dart';

import 'package:flutter/material.dart';
import 'package:bitirme_app/dev/ak36_screen.dart';

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:bitirme_app/dev/ak36_evaluation.dart';
import 'package:bitirme_app/dev/paired_cases.dart';

void main() {
  testWidgets('toplu ölçüm onay bekler, tamamlananı atlar ve durdurulabilir', (
    tester,
  ) async {
    final log = (await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('queue-widget');
      addTearDown(() => dir.delete(recursive: true));
      final log = await AkLog.open(File('${dir.path}/log.json'), paired: true);
      final ref = DateTime.utc(2027, 1, 2);
      final c = log.cases.first;
      await log.add(c, 1, reference: ref, actual: c.expected(ref));
      return log;
    }))!;
    final sent = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: AkScreen(
          log: log,
          send: (text, version) async {
            sent.add(version);
            return (
              draft: const VenueSearchDraft(),
              data: {
                ...pairedVersion,
                'timeZone': 'Europe/Istanbul',
                'referenceDateTime': '2026-12-20T12:00:00+03:00',
                'validation': {'notes': <String>[], 'state': 'NEEDS_INPUT'},
                'quota': {'remainingToday': 69},
              },
            );
          },
        ),
      ),
    );
    final start = find.text('Kalan 99 örneği sırayla ölç');
    await tester.ensureVisible(start);
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    await tester.tap(find.text('18 yaşını doldurdum, başlat'));
    await tester.pump(const Duration(milliseconds: 500));
    for (var i = 0; i < 100 && log.completed < 2; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(sent, [2]);
    expect(log.completed, 2);
    await tester.tap(find.text('Sırayı durdur'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 20));
    expect(sent, [2]);
    expect(find.text('Kalan 98 örneği sırayla ölç'), findsOneWidget);
  });

  test('v3 kaydına eski istem veya doğrulayıcı sonuçları karışmaz', () {
    final data = {
      ...pairedVersion,
      'referenceDateTime': '2026-12-20T12:00:00+03:00',
      'timeZone': 'Europe/Istanbul',
    };
    expect(akReference(data, paired: true), DateTime.utc(2026, 12, 20, 9));
    for (final key in ['promptVersion', 'validatorVersion']) {
      expect(
        () => akReference({...data, key: akVersionV2[key]}, paired: true),
        throwsFormatException,
      );
    }
    expect(pairedManifest['localVersion'], 'rules-v1');
  });
  test('v3 kaynaklar, özgün metinler ve belirsizlikler', () {
    expect(pairedSetId, 'paired-100-mixed-v3');
    expect(pairedCases.where((c) => c.source == 'developer'), hasLength(30));
    expect(pairedCases.where((c) => c.source == 'ai-draft'), hasLength(70));
    expect(
      pairedCases.any((c) => ['A01', 'A02', 'A03'].contains(c.id)),
      isFalse,
    );
    for (var i = 0; i < 30; i++) {
      expect(pairedCases[i].id, 'U${(i + 1).toString().padLeft(2, '0')}');
    }
    expect(pairedCases[16].text, contains('bütçe  var'));
    Fields label(int n) =>
        pairedCases[n - 1].expected(DateTime.utc(2026, 12, 31));
    expect(label(1)['date'], '2027-01-03');
    expect(label(2)['outside'], true);
    expect(label(24)['outside'], true);
    expect(label(2)['date'], '2027-01-07');
    expect(label(9)['date'], '2027-01-07');
    expect(label(12)['date'], '2027-01-09');
    expect(label(28)['date'], '2027-01-10');
    expect(label(30)['date'], '2027-01-10');
    expect(label(15)['max'], 50000);
    for (final n in [8, 17, 20, 22, 26]) {
      expect(label(n)['budgetReview'], true);
      expect(label(n)['max'], isNull);
    }
    for (final n in [16, 26]) {
      expect(label(n)['people'], isNull);
    }
    expect(label(27)['date'], '2026-12-31');
    expect(label(27)['hour'], 23);
    expect(label(27)['hours'], 2);
  });
  testWidgets('iki ayrı puan ve sıradaki örnek, kendiliğinden istek yollamaz', (
    tester,
  ) async {
    final log = (await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('paired-widget');
      addTearDown(() => dir.delete(recursive: true));
      final log = await AkLog.open(File('${dir.path}/log.json'), paired: true);
      final ref = DateTime.utc(2027, 1, 2);
      final c = log.cases.first;
      await log.add(c, 110, reference: ref, actual: c.expected(ref));
      return log;
    }))!;
    await tester.pumpWidget(
      MaterialApp(
        home: AkScreen(
          log: log,
          send: (_, _) async => throw StateError('unexpected'),
        ),
      ),
    );
    expect(find.text('Örnek 2 / 100'), findsOneWidget);
    await tester.tap(find.byTooltip('Önceki örnek'));
    await tester.pumpAndSettle();
    expect(find.text('Gemini  1/1'), findsOneWidget);
    expect(find.text('Cihazda  0/1'), findsOneWidget);
    final next = find.text('Sıradaki ölçülmemiş örnek');
    await tester.ensureVisible(next);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(find.text('Örnek 2 / 100'), findsOneWidget);
    expect(log.events, hasLength(1));
  });
  test('çevrimdışı prova, 100 kaydın tamamını saklar', () async {
    final dir = await Directory.systemTemp.createTemp('paired-offline');
    addTearDown(() => dir.delete(recursive: true));
    final f = File('${dir.path}/pilot.json');
    final log = await AkLog.open(f, paired: true);
    final ref = DateTime.utc(2027, 1, 31);
    for (final c in log.cases) {
      await log.add(c, 1, reference: ref, actual: c.expected(ref));
    }
    final saved = await AkLog.open(f, paired: true);
    expect(saved.completed, 100);
    expect(saved.correct, 100);
    for (final e in saved.events) {
      expect(e['local']['actual'].keys, unorderedEquals(e['expected'].keys));
    }
  });
  test('100 ayrı cümle ve altı grup, tarih İstanbul gününe göre', () {
    expect(pairedCases.map((c) => c.id).toSet(), hasLength(100));
    expect(pairedCases.map((c) => c.text).toSet(), hasLength(100));
    for (final g in 'ABCDEF'.split('')) {
      expect(
        pairedCases.where((c) => c.groupCode == g),
        hasLength(g == 'A' ? 25 : 15),
      );
    }
    for (final c in pairedCases) {
      expect(c.text.length, inInclusiveRange(10, 400));
      expect(c.expected(DateTime.utc(2027, 1, 1)).keys, hasLength(11));
    }
  });
  test('hata, ilk eşleşme, tekrar açma ve set bütünlüğü', () async {
    final dir = await Directory.systemTemp.createTemp('pair');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/pair.json');
    final log = await AkLog.open(file, paired: true);
    final c = log.cases.firstWhere((c) => c.id == 'U03');
    await log.add(c, 12, failure: 'Kota');
    expect(log.completed, 0);
    final ref = DateTime.parse('2026-12-31T22:30:00Z');
    final label = c.expected(DateTime.utc(2027, 1, 1));
    expect(label['date'], '2027-01-02');
    await log.add(
      c,
      100,
      reference: ref,
      actual: {
        ...label,
        'flags': ['event'],
        'state': 'x',
      },
    );
    final saved = await AkLog.open(file, paired: true);
    expect(saved.events, hasLength(2));
    expect(saved.correct, 1);
    expect(saved.localCorrect, 1);
    expect(saved.first(c)!['local']['actual']['date'], '2027-01-02');
    expect(saved.first(c)!['validation']['flags'], ['event']);
    expect(saved.first(c)!['expected'], label);
    await expectLater(
      saved.add(c, 10, reference: ref, actual: label),
      throwsStateError,
    );
    final data = jsonDecode(await file.readAsString());
    data['cases'][0]['text'] = 'değişti';
    await file.writeAsString(jsonEncode(data));
    await expectLater(AkLog.open(file, paired: true), throwsFormatException);
  });
}
