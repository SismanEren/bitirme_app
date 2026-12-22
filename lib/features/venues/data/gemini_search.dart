import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'local_search_draft.dart';
import 'venue_search_service.dart';

typedef DraftExtractor = Future<VenueSearchDraft> Function(
  String text,
  int version,
);

class PilotQuota {
  const PilotQuota(this.remainingToday, this.waitSeconds, this.daily);
  final int remainingToday, waitSeconds;
  final bool daily;

  static PilotQuota? read(Object? value) {
    if (value is! Map) return null;
    final remaining = value['remainingToday'];
    if (remaining is! int || remaining < 0) return null;
    final day = value['scope'] == 'day';
    final delay = value['retryAfterSeconds'];
    final valid =
        delay is int &&
        delay > 0 &&
        (day ? delay <= 86400 : value['scope'] == 'minute' && delay <= 60);
    return PilotQuota(remaining, valid ? delay : 0, day);
  }
}

class SearchIssue implements Exception {
  const SearchIssue(
    this.message, {
    this.quota,
    this.overloaded = false,
    this.invalidDraft = false,
  });
  const SearchIssue.capacity(this.quota)
    : invalidDraft = false,
      overloaded = true,
      message =
          'Gemini şu an yoğun. Biraz bekleyip tekrar dene veya cihazda devam et.';
  final bool overloaded, invalidDraft;
  final String message;
  final PilotQuota? quota;

  factory SearchIssue.limit(Object? value) {
    final q = PilotQuota.read(value);
    if (q == null || q.waitSeconds == 0) {
      return const SearchIssue(
        'Arama sınırına ulaşıldı. Daha sonra tekrar dene.',
      );
    }
    return SearchIssue(
      q.daily
          ? 'Günlük sınır doldu. Haklar Türkiye saatiyle 00.00’da yenilenir.'
          : 'Dakikalık sınır doldu. ${q.waitSeconds} saniye sonra tekrar dene.',
      quota: q,
    );
  }
}

String newExtractionId() {
  final random = Random.secure();
  final time = DateTime.now().millisecondsSinceEpoch
      .toRadixString(16)
      .padLeft(12, '0');
  String hex(int n) =>
      List.generate(n, (_) => random.nextInt(16).toRadixString(16)).join();
  return '${time.substring(0, 8)}-${time.substring(8)}-7${hex(3)}-${'89ab'[random.nextInt(4)]}${hex(3)}-${hex(12)}';
}

class GeminiSearch {
  GeminiSearch(this.client);
  final SupabaseClient client;

  Future<VenueSearchDraft> extract(String text, int version) async =>
      (await extractWithMetadata(text, version)).draft;

  Future<({VenueSearchDraft draft, Map data})> extractWithMetadata(
    String text,
    int version,
  ) async {
    final session = client.auth.currentSession;
    if (session == null || session.user.isAnonymous) {
      throw const SearchIssue(
        'Gemini için Hesabım’dan giriş yap veya cihazda devam et.',
      );
    }
    if (RegExp(r'@|(?:\+?\d[\s().-]*){10,}').hasMatch(
      text.replaceAll(RegExp(r'\b\d{1,2}[./-]\d{1,2}[./-]\d{4}\b'), ' '),
    )) {
      throw const SearchIssue(
        'Telefon ve e-posta gibi kişisel bilgileri kaldır.',
      );
    }
    final id = newExtractionId();
    try {
      final response = await client.functions.invoke(
        'venue-search-draft',
        body: {
          'extractionRequestId': id,
          'formVersion': version,
          'userInput': text,
          'pilotConfirmed': true,
        },
      );
      if (client.auth.currentSession?.user.id != session.user.id) {
        throw const SearchIssue('Oturum değişti. Taslak kullanılmadı.');
      }
      final draft = readGeminiDraft(response.data, id, version, input: text);
      return (draft: draft, data: response.data as Map);
    } on FunctionException catch (e) {
      final details = e.details;
      final error = details is Map ? details['error'] : null;
      if (details is Map && error == 'limit') {
        throw SearchIssue.limit(details['quota']);
      }
      if (details is Map && error == 'provider_overloaded') {
        throw SearchIssue.capacity(PilotQuota.read(details['quota']));
      }
      if (error == 'invalid') {
        throw const SearchIssue(
          'Güvenilir bir taslak çıkarılamadı. Planını daha açık yazabilirsin.',
          invalidDraft: true,
        );
      }
      throw SearchIssue(switch (error) {
        'not_configured' ||
        'provider_config' => 'Gemini bağlantı ayarları henüz hazır değil.',
        'busy' => 'Devam eden bir istek var. Tamamlandıktan sonra tekrar dene.',
        'provider_limit' =>
          'Gemini istek sınırına ulaştı. Bir süre sonra tekrar dene.',
        'paused' =>
          'Gemini geçici olarak kullanılamıyor. Cihazda devam edebilirsin.',
        'personal' => 'Telefon ve e-posta gibi kişisel bilgileri kaldır.',
        'clock' => 'Cihazın tarih ve saatini kontrol et.',

        _ =>
          e.status == 401
              ? 'Gemini için yeniden giriş yap.'
              : 'Gemini’ye şu an ulaşılamıyor.',
      });
    }
  }
}

const _notes = {
  'people': 'Kesin kişi sayısını filtrelerde belirt.',
  'time': 'Saat veya süre net değil. Filtrelerde tamamlayabilirsin.',
  'budget': 'Toplam bütçe net değil. Filtrelerde TL tutarı girebilir veya sınırı kaldırabilirsin.',
  'event': 'Katalog şu anda doğum günleri için hazırlandı. Etkinlik türü filtrelenmedi.',
  'date': 'Tarih netleşmedi. Filtrelerden bir gün seç.',
  'unclear': 'Netleşmeyen bilgiler aktarılmadı.',
};

VenueSearchDraft readGeminiDraft(
  Object? data,
  String id,
  int version, {
  String input = '',
}) {
  if (data is! Map ||
      data['extractionRequestId'] != id ||
      data['formVersion'] != version ||
      data['schemaVersion'] != 'ai-extraction-v1' ||
      data['draft'] is! Map ||
      data['validation'] is! Map ||
      data['timeZone'] != 'Europe/Istanbul') {
    throw const FormatException();
  }
  final d = data['draft'] as Map;
  int? number(String key, int lower, int upper) {
    final n = d[key];
    if (!d.containsKey(key) ||
        (n != null && (n is! int || n < lower || n > upper))) {
      throw const FormatException();
    }
    return n as int?;
  }

  final raw = d['date'] as String?;
  final date = raw == null ? null : DateTime.tryParse(raw);
  if (raw != null &&
      (date == null || date.toIso8601String().split('T').first != raw)) {
    throw const FormatException();
  }
  final min = number('minBudgetKurus', 1, 99999999999);
  final max = number('maxBudgetKurus', 1, 99999999999);
  if (min != null && max != null && min > max) throw const FormatException();
  final codes = (data['validation']['notes'] as List).cast<String>();
  return VenueSearchDraft(
    date: date,
    startHour: number('startHour', 0, 23),
    durationHours: number('durationHours', 1, 24),
    peopleCount: number('peopleCount', 1, 2147483647),
    minBudgetKurus: min,
    maxBudgetKurus: max,
    wantedServices: (d['wantedServices'] as List)
        .map((n) => VenueSearchService.values.byName(n as String))
        .toSet(),
    outsideIzmit: d['outsideIzmit'] as bool,
    timeNeedsReview: d['timeNeedsReview'] as bool,
    budgetNeedsReview: codes.contains('budget'),
    unfilteredRequests: unfilteredRequestsIn(
      input,
      flagged: codes.contains('extra'),
    ),
    notes: codes
        .where((code) => code != 'extra')
        .map((code) => _notes[code] ?? (throw const FormatException()))
        .toList(),
  );
}
