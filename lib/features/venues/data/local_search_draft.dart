import 'venue_search_service.dart';

/// These are informational only. They are never sent to the venue search.
enum UnfilteredRequest { cake, sound, other }

Set<UnfilteredRequest> unfilteredRequestsIn(
  String input, {
  bool flagged = false,
}) {
  final text = _normalize(input);
  final found = <UnfilteredRequest>{
    if (RegExp(r'\bpasta(?:si|yi|sini|lar|lari)?\b').hasMatch(text))
      UnfilteredRequest.cake,
    if (RegExp(r'\bses sistem(?:i|ini|inin|li|leri)?\b').hasMatch(text))
      UnfilteredRequest.sound,
  };
  // The pilot returns a single "extra" flag, without the model's raw output.
  if (flagged && found.isEmpty) found.add(UnfilteredRequest.other);
  return found;
}

/// Incomplete suggestions are reviewed in the form before any search.
class VenueSearchDraft {
  const VenueSearchDraft({
    this.date,
    this.durationHours,
    this.startHour,
    this.peopleCount,
    this.minBudgetKurus,
    this.notes = const [],
    this.maxBudgetKurus,
    this.wantedServices = const {},
    this.unfilteredRequests = const {},
    this.outsideIzmit = false,
    this.timeNeedsReview = false,
    this.budgetNeedsReview = false,
  });

  final DateTime? date;
  final int? durationHours;
  final int? startHour;
  final int? peopleCount;
  final int? minBudgetKurus;
  final List<String> notes;
  final int? maxBudgetKurus;
  final Set<VenueSearchService> wantedServices;
  final Set<UnfilteredRequest> unfilteredRequests;
  final bool outsideIzmit;
  final bool timeNeedsReview;
  final bool budgetNeedsReview;

  bool get hasDetails =>
      date != null ||
      durationHours != null ||
      startHour != null ||
      peopleCount != null ||
      minBudgetKurus != null ||
      maxBudgetKurus != null ||
      wantedServices.isNotEmpty;
}

const _weekdays = [
  'pazartesi',
  'sali',
  'carsamba',
  'persembe',
  'cuma',
  'cumartesi',
  'pazar',
];
const _months = [
  'ocak',
  'subat',
  'mart',
  'nisan',
  'mayis',
  'haziran',
  'temmuz',
  'agustos',
  'eylul',
  'ekim',
  'kasim',
  'aralik',
];
final _numericDate = RegExp(r'\b(\d{1,2})[./-](\d{1,2})[./-](\d{4})\b');

String _normalize(String raw) => raw
    .replaceAll('İ', 'i')
    .toLowerCase()
    .replaceAll('ı', 'i')
    .replaceAll('ğ', 'g')
    .replaceAll('ş', 's')
    .replaceAll('ç', 'c')
    .replaceAll('ö', 'o')
    .replaceAll('ü', 'u')
    .replaceAll('’', "'")
    .replaceAll(RegExp('[–—]'), '-')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

DateTime? _eventDate(String text, DateTime now) {
  final tr = now.toUtc().add(const Duration(hours: 3));
  DateTime offset(int n) => DateTime(tr.year, tr.month, tr.day + n);
  final today = offset(0);
  final numeric = _numericDate.firstMatch(text);
  final named = RegExp(
    r'\b(\d{1,2}) (' + _months.join('|') + r")\b(?: (\d{4})\b)?",
  ).firstMatch(text);
  final match = numeric ?? named;
  if (match != null) {
    final day = int.parse(match[1]!);
    final month = numeric == null
        ? _months.indexOf(match[2]!) + 1
        : int.parse(match[2]!);
    final year = match[3] == null ? tr.year : int.parse(match[3]!);
    var date = DateTime(year, month, day);
    if (match[3] == null && date.isBefore(today)) {
      date = DateTime(year + 1, month, day);
    }
    if (date.day != day || date.month != month || date.isBefore(today)) {
      return null;
    }
    return date;
  }
  if (RegExp(r'\bobur gun\b').hasMatch(text)) return offset(2);
  if (RegExp(r'\byarin\b').hasMatch(text)) return offset(1);
  if (RegExp(r'\bbugun\b').hasMatch(text)) return today;
  final days = RegExp(r'\b(\d{1,3}) gun sonra\b').firstMatch(text);
  if (days != null) return offset(int.parse(days[1]!));
  final weekday = RegExp(r'\b(' + _weekdays.join('|') + r')\b')
      .firstMatch(text);
  if (weekday == null) return null;
  final target = _weekdays.indexOf(weekday[1]!) + 1;
  return offset((target - tr.weekday + 6) % 7 + 1);
}

typedef _Timing = ({int? start, int? hours, bool review});

_Timing _timing(String text) {
  const unknown = (start: null, hours: null, review: true);
  // Reuse the range checks for explicit start and finish verbs.
  final clocks = RegExp(r'\b\d{1,2}[:.]\d{2}\b').allMatches(text);
  if (RegExp(r'\bbasla(?:yip|yacak|yacagiz|yan|yacaklar)\b').hasMatch(text) &&
      clocks.length >= 2) {
    final interval = RegExp(
      r"\b(\d{1,2}[:.]\d{2})'?[dt][ae] basla(?:yip|yacak|yacagiz|yan|yacaklar),? (ertesi gun )?(?:saat )?(\d{1,2}[:.]\d{2})'?[dt][ae] (?:bitirecegiz|bitirecegim|bitecek|bitiyor|bitiriyoruz|bitirelim|bitmesini|sona erecek)\b",
    ).firstMatch(text);
    if (interval == null ||
        clocks.length != 2 ||
        RegExp(
          r'\b(?:veya|ya da|yaklasik|belki|degil|yerine|dakika\w*|civari\w*)\b',
        ).hasMatch(text)) {
      return unknown;
    }
    text = text.replaceRange(
      interval.start,
      interval.end,
      [interval[1], ' - ', interval[2] ?? '', interval[3]].join(),
    );
  }
  final range = RegExp(
    r"\b(\d{1,2})(?:[:.](\d{2}))?\s*(?:-|ile|'?dan |'?den |'?tan |'?ten )\s*(?:(ertesi gun) )?(\d{1,2})(?:[:.](\d{2}))?\b(?! *kisi)",
  ).firstMatch(text);
  final duration = RegExp(
    r'\b(\d{1,2}|bir|iki|uc|dort|bes|alti|yedi|sekiz|dokuz|on) ?saat(?:lik)?\b',
  ).firstMatch(text)?[1];
  const words = [
    'sifir',
    'bir',
    'iki',
    'uc',
    'dort',
    'bes',
    'alti',
    'yedi',
    'sekiz',
    'dokuz',
    'on',
  ];
  final hours = duration == null
      ? null
      : int.tryParse(duration) ?? words.indexOf(duration);
  if (text.contains('bucuk saat') || RegExp(r'\d[.,]\d saat').hasMatch(text)) {
    return unknown;
  }
  if (range != null) {
    final from = int.parse(range[1]!);
    final nextDay = range[3] != null;
    final endHour = int.parse(range[4]!);
    final to = endHour + (nextDay ? 24 : 0);
    if (from >= 24 ||
        endHour > (nextDay ? 23 : 24) ||
        to - from > 24 ||
        to <= from ||
        (range[2] ?? '00') != '00' ||
        (range[5] ?? '00') != '00' ||
        (hours != null && hours != to - from)) {
      return unknown;
    }
    return (start: from, hours: to - from, review: false);
  }
  final time = RegExp(r'\b(\d{1,2})[:.](\d{2})\b').firstMatch(text);
  final hour =
      time?[1] ??
      RegExp(r'\bsaat (\d{1,2})\b(?! kisi| tl| saat)').firstMatch(text)?[1] ??
      RegExp(r"\b(\d{1,2})'(?:te|ta|de|da)\b").firstMatch(text)?[1];
  final start = hour == null ? null : int.parse(hour);
  if ((time?[2] ?? '00') != '00' ||
      (start ?? 0) >= 24 ||
      (hours != null && (hours < 1 || hours > 24))) {
    return unknown;
  }
  return (start: start, hours: hours, review: false);
}

int? _budget(String text) {
  const amount = r'(\d{1,3}(?:\.\d{3})+|\d{1,9})(?:,(\d{1,2}))? *(bin)?';
  final match =
      RegExp(r'(?:^|[^\d.,])' + amount + r' *(?:tl|₺|lira)(?![a-z])')
          .firstMatch(text) ??
      RegExp(
        r'(?:butce(?:m|miz)?|en fazla|en cok|maksimum|₺) *[:=]? *' +
            amount +
            r'(?!\d|[.,]\d| *kisi| *saat)',
      ).firstMatch(text);
  if (match == null) return null;
  final whole = int.tryParse(match[1]!.replaceAll('.', ''));
  if (whole == null || whole > 999999999) return null;
  final cents = int.parse((match[2] ?? '').padRight(2, '0'));
  return (whole * 100 + cents) * (match[3] == null ? 1 : 1000);
}

/// Local preview only. The text is never logged, persisted or sent to a model.
VenueSearchDraft parseLocalSearch(String input, {required DateTime now}) {
  final text = _normalize(input);
  if (RegExp(
    r'\b(gebze|istanbul|ankara|izmir|sakarya|bursa|antalya|darica|kartepe|basiskele|golcuk|izmit disi)\b',
  ).hasMatch(text)) {
    return const VenueSearchDraft(outsideIzmit: true);
  }
  final people = RegExp(r'\b(\d{1,7}) *(?:kisi|misafir|katilimci|konuk)')
      .firstMatch(text);
  final count = int.tryParse(people?[1] ?? '');
  final clockText = text
      .replaceAll(_numericDate, ' ')
      .replaceAll(RegExp(r'\b[\d.,]+ *(?:tl|₺|lira)'), ' ');
  final time = _timing(clockText);
  bool wants(String keyword) => RegExp(
    r'\b(?:' +
        keyword +
        r')\b(?! (?:istemiyorum|istemiyoruz|olmasin|haric|gerekmiyor|yok))',
  ).hasMatch(text);
  return VenueSearchDraft(
    date: _eventDate(text, now),
    durationHours: time.hours,
    startHour: time.start,
    timeNeedsReview: time.review,
    peopleCount: count == 0 ? null : count,
    maxBudgetKurus: _budget(text),
    unfilteredRequests: unfilteredRequestsIn(input),
    wantedServices: {
      if (wants('yemek servisi|yemek(?! servisi)|yemekli|catering|ikram'))
        VenueSearchService.food,
      if (wants('susleme|suslemeli|dekorasyon')) VenueSearchService.decoration,
      if (wants('fotograf(?! cekimi)|fotografci|fotograf cekimi'))
        VenueSearchService.photography,
    },
  );
}
