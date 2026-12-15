import 'package:bitirme_app/features/venues/data/local_search_draft.dart';
import 'package:bitirme_app/features/venues/data/venue_search_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 13, 11);
  VenueSearchDraft parse(String text) => parseLocalSearch(text, now: now);
  test('weekday advances in Istanbul across midnight and year boundaries', () {
    expect(parse('Cumartesi').date, DateTime(2026, 12, 19));
    expect(
      parseLocalSearch('Cumartesi', now: DateTime.utc(2026, 12, 18, 21)).date,
      DateTime(2026, 12, 26),
    );
    expect(
      parseLocalSearch('Cumartesi', now: DateTime.utc(2026, 12, 31)).date,
      DateTime(2027, 1, 2),
    );
    expect(parse('YARIN').date, DateTime(2026, 12, 14));
    expect(parse('3 gün sonra').date, DateTime(2026, 12, 16));
    expect(parse('15 Ocak').date, DateTime(2027, 1, 15));
    expect(parse('31 Şubat 2027').date, isNull);
  });
  test('time ranges, dates, headcounts and budgets do not interfere', () {
    final draft = parse(
      '22.12.2026 İzmit’te 14.00–17.00 arası 25 kişilik yemekli kutlama, 4.500,50 TL',
    );
    expect(draft.date, DateTime(2026, 12, 22));
    expect(draft.peopleCount, 25);
    expect(draft.startHour, 14);
    expect(draft.durationHours, 3);
    expect(draft.maxBudgetKurus, 450050);
    expect(draft.wantedServices, {VenueSearchService.food});
    expect(
      parse('20 Aralık 2026 saat 16 için iki saatlik toplantı').startHour,
      16,
    );
    expect(
      parse('20 Aralık 2026 saat 16 için iki saatlik toplantı').durationHours,
      2,
    );
    expect(parse('yemek servisi istemiyorum, süsleme olsun').wantedServices, {
      VenueSearchService.decoration,
    });
    expect(parse('Bütçem 5 bin TL').maxBudgetKurus, 500000);
  });
  test('a named overnight start and finish keep date, people and negated photography', () {
    const example =
        '20 Mart 2027 akşamı İzmit’te doğum günü için 15 kişi saat 23.00’te başlayıp ertesi gün 02.00’de bitireceğiz. Fotoğraf çekimi olmasın.';
    final d = parse(example);
    expect(d.startHour, 23);
    expect(d.durationHours, 3);
    expect(d.timeNeedsReview, isFalse);
    expect(d.date, DateTime(2027, 3, 20));
    expect(d.peopleCount, 15);
    expect(d.wantedServices, isEmpty);
    final night = parse(
      "31 Aralık 2026 21:00'de başlayıp ertesi gün saat 01:00'de bitecek",
    );
    expect(night.durationHours, 4);
    for (final text in [
      example.replaceFirst('ertesi gün ', ''),
      example.replaceFirst('02.00', '02.30'),
      example.replaceFirst('02.00', '24.00'),
      example.replaceFirst('02.00', '23.30'),
      example.replaceFirst('bitireceğiz', 'bitirmeyeceğiz'),
      '$example Toplam dört saat.',
      '$example Alternatif 04.00.',
    ]) {
      expect(parse(text).durationHours, isNull, reason: text);
      expect(parse(text).timeNeedsReview, isTrue, reason: text);
    }
  });
  test('only explicit next-day ranges or stated durations cross midnight', () {
    for (final text in [
      'Yarın 22.00’den ertesi gün 02.00’ye',
      "Yarın saat 22'den ertesi gün 02'ye",
      'Yarın 22:00 - ertesi gün 02:00',
      'Yarın saat 22.00, dört saat',
    ]) {
      final d = parse(text);
      expect(d.startHour, 22, reason: text);
      expect(d.durationHours, 4, reason: text);
      expect(d.timeNeedsReview, isFalse, reason: text);
    }
    for (final text in [
      'Yarın 22.00–02.00',
      '22.00’den ertesi gün 02.30’a',
      '22.00’den ertesi gün 02.00’ye üç saat',
      '22.00’den ertesi gün 23.00’e',
      '22.00’den ertesi gün 24.00’e',
    ]) {
      final d = parse(text);
      expect(d.durationHours, isNull, reason: text);
      expect(d.timeNeedsReview, isTrue, reason: text);
    }
  });
  test('unsupported extras are separate from selectable services', () {
    final d = parse(
      'Süsleme, doğum günü pastası ve SES SİSTEMİ istiyorum. Pasta da var mı?',
    );
    expect(d.unfilteredRequests, {
      UnfilteredRequest.cake,
      UnfilteredRequest.sound,
    });
    expect(d.wantedServices, {VenueSearchService.decoration});
    expect(parse('Pastane yanında yemek servisi').unfilteredRequests, isEmpty);
    expect(
      parse('Pasta, ses sistemi ve fotoğraf istemiyorum').wantedServices,
      isEmpty,
    );
  });
  test('no guesses for missing details or unsupported times', () {
    expect(parse('bir yer arıyorum').hasDetails, isFalse);
    expect(parse('30 kişi').date, isNull);
    expect(parse('14:30-16:00').timeNeedsReview, isTrue);
    expect(parse('14:30-16:00').startHour, isNull);
    expect(parse('Gebze’de 15 kişi').outsideIzmit, isTrue);
    expect(parse('İzmit’te bir toplantı').outsideIzmit, isFalse);
  });
}
