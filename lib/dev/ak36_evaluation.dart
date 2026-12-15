import 'dart:convert';
import 'dart:io';

import '../features/venues/data/local_search_draft.dart';
import 'ak36_cases.dart';
import 'ak36_cases_v2.dart';

typedef Fields = Map<String, dynamic>;
const _modelVersion = {
  'modelId': 'gemini-3.5-flash-lite',
  'promptVersion': 'extract-tr-v1',
  'schemaVersion': 'ai-extraction-v1',
};
const akVersion = {..._modelVersion, 'set': 'AK36-v1'};
const akVersionV2 = {
  ..._modelVersion,
  'set': 'AK36-v2',
  'validatorVersion': 'tr-v2',
};
DateTime akReference(Map data, {bool v2 = false}) {
  if (v2 && data['validatorVersion'] != akVersionV2['validatorVersion']) {
    throw const FormatException();
  }
  for (final k in ['modelId', 'promptVersion', 'schemaVersion']) {
    if (data[k] != akVersion[k]) throw const FormatException();
  }
  final ref = data['referenceDateTime'];
  if (data['timeZone'] != 'Europe/Istanbul' ||
      ref is! String ||
      !RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\+03:00$').hasMatch(ref)) {
    throw const FormatException();
  }
  return DateTime.parse(ref);
}

Fields akFields(VenueSearchDraft d, List<String> flags, String state) => {
  'date': d.date?.toIso8601String().substring(0, 10),
  'hour': d.startHour,
  'hours': d.durationHours,
  'people': d.peopleCount,
  'min': d.minBudgetKurus,
  'max': d.maxBudgetKurus,
  'services': d.wantedServices.map((s) => s.name).toList()..sort(),
  'flags': flags.toList()..sort(),
  'extras': d.unfilteredRequests.map((x) => x.name).toList()..sort(),
  'state': state,
  'timeReview': d.timeNeedsReview,
  'budgetReview': d.budgetNeedsReview,
  'outside': d.outsideIzmit,
};
List<String> akDiff(Fields expected, Fields actual) {
  Object? normalize(Object? v) =>
      v is List ? jsonEncode(v.toList()..sort()) : v;
  return [
    for (final k in {...expected.keys, ...actual.keys})
      if (!expected.containsKey(k) ||
          !actual.containsKey(k) ||
          normalize(expected[k]) != normalize(actual[k]))
        k,
  ];
}

// Dedicated, device-local research file for the 20 immutable fictional cases.
// Append attempts and explicit corrections separately. Never save auth or free text.
class AkLog {
  AkLog._(this.file, this.events, this.v2);
  final bool v2;
  List<AkCase> get cases => v2 ? akCasesV2 : akCases;
  final File file;
  final List<Fields> events;

  static Future<AkLog> open(File file, {bool v2 = false}) async {
    if (!await file.exists()) return AkLog._(file, [], v2);
    final data = jsonDecode(await file.readAsString()) as Fields;
    if ((v2 ? akVersionV2 : akVersion).entries.any(
      (e) => data[e.key] != e.value,
    )) {
      throw const FormatException();
    }
    return AkLog._(file, (data['events'] as List).cast<Fields>().toList(), v2);
  }

  Fields? first(AkCase c) =>
      events.where((e) => e['id'] == c.id && e['kind'] == 'first').firstOrNull;
  Fields? correction(AkCase c) => events
      .where((e) => e['id'] == c.id && e['kind'] == 'correction')
      .firstOrNull?['corrected'];
  int get completed => cases.where((c) => first(c) != null).length;
  int get correct =>
      cases.where((c) => first(c)?['diff']?.isEmpty == true).length;

  Future<void> _save(AkCase c, Fields entry) async {
    if (!cases.contains(c)) throw ArgumentError('Örnek bu ölçüme ait değil.');
    final event = {
      'id': c.id,
      'at': DateTime.now().toUtc().toIso8601String(),
      ...entry,
    };
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        ...(v2 ? akVersionV2 : akVersion),
        'events': [...events, event],
      }),
      flush: true,
    );
    await temp.rename(file.path);
    events.add(event);
  }

  Future<void> add(
    AkCase c,
    int ms, {
    Fields? actual,
    DateTime? reference,
    String? failure,
  }) async {
    if (first(c) != null) throw StateError('İlk sonuç zaten kayıtlı.');
    if (failure != null) {
      return _save(c, {'kind': 'error', 'ms': ms, 'reason': failure});
    }
    if (actual == null || reference == null) throw const FormatException();
    final expected = c.expected(
      reference.toUtc().add(const Duration(hours: 3)),
    );
    return _save(c, {
      'kind': 'first',
      'ms': ms,
      'referenceUtc': reference.toUtc().toIso8601String(),
      'expected': expected,
      'actual': actual,
      'diff': akDiff(expected, actual),
    });
  }

  Future<void> correctToLabel(AkCase c) async {
    final record = first(c);
    if (record == null || record['diff'].isEmpty || correction(c) != null) {
      throw StateError('Düzeltme kullanılamıyor.');
    }
    await _save(c, {'kind': 'correction', 'corrected': record['expected']});
  }
}
