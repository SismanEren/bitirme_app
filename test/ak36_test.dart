import 'dart:io';

import 'package:bitirme_app/features/venues/data/gemini_search.dart';

import 'package:bitirme_app/dev/ak36_cases.dart';
import 'package:bitirme_app/dev/ak36_evaluation.dart';
import 'package:bitirme_app/features/venues/data/local_search_draft.dart';
import 'package:bitirme_app/features/venues/data/venue_search_service.dart';
import 'package:bitirme_app/dev/ak36_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final day = DateTime.utc(2026, 12, 31);
  final one = akCases.first;
  testWidgets('a missed case opens for manual replay without rescoring', (
    tester,
  ) async {
    final log = await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('ak36replay');
      addTearDown(() => dir.delete(recursive: true));
      final log = await AkLog.open(File('${dir.path}/v2.json'), v2: true);
      for (final c in log.cases) {
        await log.add(
          c,
          100,
          reference: day,
          actual: {...c.expected(day), if (c.id == 'A18') 'hour': null},
        );
      }
      return log;
    });
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<String>(
                  MaterialPageRoute<String>(
                    builder: (_) => AkScreen(
                      log: log!,
                      send: (_, _) async => throw StateError('unexpected'),
                    ),
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A18 metnini aramada aç'));
    await tester.pumpAndSettle();
    expect(result, log!.cases.firstWhere((c) => c.id == 'A18').text);
    expect(log.correct, 19);
    expect(log.events, hasLength(20));
  });
  testWidgets(
    'capacity delay survives navigation, backs off and never submits on its own',
    (tester) async {
      final log = await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('ak36delay');
        addTearDown(() => dir.delete(recursive: true));
        return AkLog.open(File('${dir.path}/v2.json'), v2: true);
      });
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: AkScreen(
            log: log!,
            send: (text, version) async {
              calls++;
              throw SearchIssue.capacity(
                calls == 4
                    ? const PilotQuota(0, 100, true)
                    : const PilotQuota(20, 0, false),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final action = find.text('A13 örneğini ölç');
      for (final delay in [15, 30, 60, 100]) {
        await tester.ensureVisible(action);
        await tester.pumpAndSettle();
        await tester.tap(action);
        await tester.pumpAndSettle();
        await tester.tap(find.text('18 yaşını doldurdum, gönder'));
        await tester.pump(const Duration(milliseconds: 500));
        for (var i = 0; i < 100 && log.events.length < calls; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(log.completed, 0);
        expect(log.events, hasLength(calls));
        final sent = calls;
        if (delay == 15) {
          await tester.tap(find.byTooltip('Sonraki örnek'));
          await tester.pumpAndSettle();
          expect(find.textContaining('Gemini yoğun.'), findsOneWidget);
          await tester.tap(find.byTooltip('Önceki örnek'));
          await tester.pumpAndSettle();
        }
        expect(
          find.textContaining(
            delay == 100 ? 'Günlük sınır doldu' : 'Gemini yoğun.',
          ),
          findsOneWidget,
        );
        final button = find.ancestor(
          of: action,
          matching: find.byWidgetPredicate((w) => w is FilledButton),
        );
        expect(tester.widget<FilledButton>(button).onPressed, isNull);
        await tester.pump(Duration(seconds: delay));
        await tester.pumpAndSettle();
        expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
        expect(calls, sent);
      }
      expect(calls, 4);
    },
  );
  test(
    'v2 isolates the baseline and pins 20 fresh inputs to the new validator',
    () async {
      final dir = await Directory.systemTemp.createTemp('ak36v2');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/v2.json');
      final log = await AkLog.open(file, v2: true);
      expect(
        {...akCases, ...log.cases}.map((c) => c.text).toSet(),
        hasLength(40),
      );
      expect(
        {...akCases, ...log.cases}.map((c) => c.id).toSet(),
        hasLength(40),
      );
      for (final e in {'A': 12, 'B': 4, 'K': 4}.entries) {
        expect(
          log.cases.where((c) => c.id.startsWith(e.key)),
          hasLength(e.value),
        );
      }
      final reply = {
        ...akVersion,
        'timeZone': 'Europe/Istanbul',
        'referenceDateTime': '2026-12-31T09:00:00+03:00',
      };
      expect(() => akReference(reply, v2: true), throwsFormatException);
      final ref = akReference({...reply, ...akVersionV2}, v2: true);
      await expectLater(
        log.add(one, 100, failure: 'error'),
        throwsArgumentError,
      );
      for (final c in log.cases) {
        expect(c.text.length, lessThanOrEqualTo(400));
        expect(
          c.text.replaceAll(RegExp(r'\b\d{1,2}[./-]\d{1,2}[./-]\d{4}\b'), ' '),
          isNot(matches(RegExp(r'@|(?:\+?\d[\s().-]*){10,}'))),
        );
        await log.add(c, 100, actual: c.expected(day), reference: ref);
      }
      await expectLater(AkLog.open(file), throwsFormatException);
      final reopened = await AkLog.open(file, v2: true);
      expect(reopened.correct, 20);
      expect(reopened.completed, 20);
      expect(reopened.first(one), isNull);
    },
  );
  testWidgets(
    'compact evaluation requires consent for one fixed prompt and keeps the original score',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final storage = await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('ak36widget');
        addTearDown(() => dir.delete(recursive: true));
        final log = await AkLog.open(File('${dir.path}/v1.json'));
        await log.add(
          one,
          1250,
          actual: {...one.expected(day), 'hour': 17},
          reference: day,
        );
        return log;
      });
      final inputs = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: AkScreen(
            log: storage!,
            send: (text, version) async {
              inputs.add(text);
              return (
                draft: VenueSearchDraft(
                  date: DateTime(2027, 1, 1),
                  peopleCount: 8,
                  startHour: 13,
                  durationHours: 2,
                  wantedServices: {VenueSearchService.food},
                ),
                data: {
                  ...akVersion,
                  'quota': {
                    'remainingToday': 35,
                    'scope': 'minute',
                    'retryAfterSeconds': 24,
                  },
                  'timeZone': 'Europe/Istanbul',
                  'referenceDateTime': '2026-12-31T00:05:00+03:00',
                  'validation': {
                    'notes': <String>[],
                    'state': 'REVIEW_REQUIRED',
                  },
                },
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('A02 örneğini ölç'), findsOneWidget);
      await tester.tap(find.byTooltip('Önceki örnek'));
      await tester.pumpAndSettle();
      expect(find.text('Örnek 1 / 20'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.textContaining('1 fark'),
        140,
        maxScrolls: 10,
      );
      expect(find.textContaining('1 fark'), findsOneWidget);
      expect(find.text('17:00'), findsOneWidget);
      expect(find.text('15:00'), findsOneWidget);
      expect(find.text('A01 örneğini ölç'), findsNothing);
      await tester.tap(find.byTooltip('Sonraki örnek'));
      await tester.pumpAndSettle();
      Future<void> confirm() async {
        await tester.ensureVisible(find.text('A02 örneğini ölç'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('A02 örneğini ölç'));
        await tester.pumpAndSettle();
      }

      await confirm();
      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();
      expect(inputs, isEmpty);
      await confirm();
      await tester.tap(find.text('18 yaşını doldurdum, gönder'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(inputs, [akCases[1].text]);
      // File flush and rename use the OS clock while the widget clock is virtual.
      // Wait for the persisted event before settling the progress animation.
      final wait = Stopwatch()..start();
      while (storage.completed < 2 &&
          wait.elapsed < const Duration(seconds: 10)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(storage.completed, 2);
      await tester.pumpAndSettle();
      expect(storage.correct, 1);
      await tester.scrollUntilVisible(
        find.textContaining('Tam doğru ·'),
        140,
        maxScrolls: 10,
      );
      expect(find.textContaining('Tam doğru ·'), findsOneWidget);
      await tester.tap(find.byTooltip('Sonraki örnek'));
      await tester.pumpAndSettle();
      expect(find.textContaining('35 istek'), findsOneWidget);
      expect(find.textContaining('saniye sonra'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('A03 örneğini ölç'),
        120,
        maxScrolls: 10,
      );
      final button = find.ancestor(
        of: find.text('A03 örneğini ölç'),
        matching: find.byWidgetPredicate((w) => w is FilledButton),
      );
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      await tester.pump(const Duration(seconds: 25));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
      expect(inputs, [akCases[1].text]);
      expect(tester.takeException(), isNull);
    },
  );

  test('20 distinct plans, frozen distribution and Istanbul day rollover', () {
    expect(akCases.map((c) => c.text).toSet(), hasLength(20));
    expect(akCases.map((c) => c.id).toSet(), hasLength(20));
    for (final e in {'A': 12, 'B': 4, 'K': 4}.entries) {
      expect(akCases.where((c) => c.id.startsWith(e.key)), hasLength(e.value));
    }
    expect(akCases[1].expected(day)['date'], '2027-01-01');
    expect(akCases[5].expected(day)['hours'], 3);
    for (final c in akCases) {
      expect(c.text.length, lessThan(401));
      expect(
        c.text.replaceAll(RegExp(r'\b\d{1,2}[./-]\d{1,2}[./-]\d{4}\b'), ' '),
        isNot(matches(RegExp(r'@|(?:\+?\d[\s().-]*){10,}'))),
      );
    }
  });

  test(
    'first usable wrong result stays wrong after correction and restart',
    () async {
      final temp = await Directory.systemTemp.createTemp('ak36');
      addTearDown(() => temp.delete(recursive: true));
      final file = File('${temp.path}/v1.json');
      final log = await AkLog.open(file);
      final values = one.expected(day);
      await log.add(one, 5500, failure: 'timeout');
      expect(log.completed, 0);
      await log.add(
        one,
        1710,
        actual: {...values, 'people': 19},
        reference: day,
      );
      expect(log.correct, 0);
      expect(log.completed, 1);
      await log.correctToLabel(one);
      final again = await AkLog.open(file);
      expect(again.events, hasLength(3));
      expect(again.first(one)!['ms'], 1710);
      expect(again.first(one)!['diff'], ['people']);
      expect(again.first(one)!['actual']['people'], 19);
      expect(again.correction(one)!['people'], 14);
      expect(again.correct, 0);
      await expectLater(
        again.add(one, 100, actual: values, reference: day),
        throwsStateError,
      );
      expect(again.completed, 1);
    },
  );

  test(
    'server day is used across midnight and other prompt versions are rejected',
    () async {
      final meta = {
        'modelId': 'gemini-3.5-flash-lite',
        'promptVersion': 'extract-tr-v1',
        'schemaVersion': 'ai-extraction-v1',
        'timeZone': 'Europe/Istanbul',
        'referenceDateTime': '2026-12-31T00:05:00+03:00',
      };
      expect(
        () => akReference({...meta, 'promptVersion': 'next'}),
        throwsFormatException,
      );
      final temp = await Directory.systemTemp.createTemp('ak36');
      addTearDown(() => temp.delete(recursive: true));
      final log = await AkLog.open(File('${temp.path}/v1.json'));
      final c = akCases[1];
      await log.add(
        c,
        2310,
        actual: c.expected(day),
        reference: akReference(meta),
      );
      expect(log.first(c)!['expected']['date'], '2027-01-01');
      expect(log.correct, 1);
      expect(log.completed, 1);
      await expectLater(log.correctToLabel(c), throwsStateError);
    },
  );

  test(
    'a single incorrect field, added filter or missing warning fails the case',
    () {
      final target = one.expected(day);
      final actual = akFields(
        VenueSearchDraft(
          date: DateTime(2027, 1, 9),
          startHour: 15,
          durationHours: 3,
          peopleCount: 14,
          maxBudgetKurus: 420000,
          wantedServices: {VenueSearchService.photography},
        ),
        [],
        'REVIEW_REQUIRED',
      );
      expect(akDiff(target, actual), isEmpty);
      for (final k in target.keys) {
        expect(akDiff(target, {...actual, k: 'wrong'}), [k]);
      }
      expect(
        akDiff(akCases[14].expected(day), {
          ...akCases[14].expected(day),
          'flags': <String>[],
        }),
        ['flags'],
      );
      expect(
        akDiff(target, {
          ...actual,
          'services': ['food', 'photography'],
        }),
        ['services'],
      );
      expect(
        akDiff(akCases[2].expected(day), {
          ...akCases[2].expected(day),
          'services': ['food', 'decoration'],
        }),
        isEmpty,
      );
    },
  );
}
