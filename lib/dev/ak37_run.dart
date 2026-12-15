import 'dart:convert';
import 'dart:io';

import 'package:sqflite/sqflite.dart' show getDatabasesPath;

import '../features/venues/data/venue_catalog_repository.dart';
import '../features/venues/venue_catalog_view_model.dart';

class SpeedCase {
  const SpeedCase(
    this.people, {
    this.date,
    this.hour,
    this.hours = 2,
    this.limitTL,
    this.services = const {},
    this.sort = VenueCatalogSort.recommended,
  });
  final int people;
  final String? date;
  final int? hour;
  final int hours;
  final int? limitTL;
  final Set<VenueSearchService> services;
  final VenueCatalogSort sort;

  VenueCatalogFilter get filter => (
    peopleCount: people,
    eventTime: date == null
        ? null
        : (date: date!, startHour: hour, durationHours: hours),
    budget: limitTL == null ? null : (minKurus: null, maxKurus: limitTL! * 100),
  );

  String get label => [
    '$people kişi',
    if (date != null) ...[
      date!.split('-').reversed.take(2).join('.'),
      hour == null ? 'Esnek' : "${hour.toString().padLeft(2, '0')}:00",
      '$hours saat',
    ],
    if (limitTL != null) 'En çok $limitTL TL',
    for (final item in services) item.label,
    if (sort != VenueCatalogSort.recommended) sort.label,
  ].join(' · ');
}

// Keep the same weekday pair throughout a run. Use calendar dates in Istanbul.
List<SpeedCase> speedCases(DateTime now) {
  final local = now.toUtc().add(const Duration(hours: 3));
  final day = DateTime.utc(local.year, local.month, local.day);
  final friday = day.add(
    Duration(days: 1 + (DateTime.friday - day.weekday - 1) % 7),
  );
  final f = friday.toIso8601String().substring(0, 10);
  final s = friday
      .add(const Duration(days: 1))
      .toIso8601String()
      .substring(0, 10);
  const food = VenueSearchService.food,
      decor = VenueSearchService.decoration,
      photo = VenueSearchService.photography;
  return [
    const SpeedCase(10),
    SpeedCase(20, date: s, hour: 14),
    SpeedCase(12, date: f, hour: 10, hours: 1),
    SpeedCase(15, date: s, services: const {decor}),
    const SpeedCase(30, sort: VenueCatalogSort.rating),
    SpeedCase(20, date: f, hour: 14, limitTL: 3500),
    SpeedCase(12, date: s, hour: 15, hours: 1, services: const {photo}),
    SpeedCase(18, date: f, hours: 3, sort: VenueCatalogSort.priceAscending),
    SpeedCase(
      25,
      date: s,
      hour: 14,
      services: const {food, decor},
      limitTL: 6000,
    ),
    const SpeedCase(50, sort: VenueCatalogSort.reviewCount),
    SpeedCase(10, date: f, hour: 11, hours: 1, services: const {food}),
    SpeedCase(
      20,
      date: s,
      limitTL: 2400,
      sort: VenueCatalogSort.priceDescending,
    ),
    SpeedCase(15, date: s, hour: 23, hours: 3),
    SpeedCase(8, date: f, hour: 16, hours: 1),
    const SpeedCase(80),
    SpeedCase(
      16,
      date: s,
      hour: 14,
      limitTL: 3500,
      services: const {decor, photo},
    ),
    SpeedCase(10, date: f, limitTL: 1500),
    SpeedCase(24, date: s, hour: 16, services: const {food, decor, photo}),
    SpeedCase(12, date: f, hour: 13, hours: 3, sort: VenueCatalogSort.rating),
    SpeedCase(20, date: s, hour: 14, limitTL: 100),
  ];
}

class SpeedSample {
  const SpeedSample(this.plan, this.elapsed, this.status, this.count);
  final SpeedCase plan;
  final Duration elapsed;
  final VenueCatalogStatus status;
  final int? count;
  bool get timely =>
      status == VenueCatalogStatus.ready &&
      elapsed <= const Duration(seconds: 3);
  String get time =>
      '${(elapsed.inMicroseconds / 1000000).toStringAsFixed(3).replaceAll('.', ',')} sn';
  String get outcome => count == null
      ? 'Hata'
      : count == 0
      ? 'Boş sonuç'
      : '$count mekân';
  Map<String, Object?> toJson() => {
    'people': plan.people,
    'date': plan.date,
    'start': plan.hour,
    'hours': plan.filter.eventTime?.durationHours,
    'maxTL': plan.limitTL,
    'services': [for (final s in plan.services) s.apiValue],
    'sort': plan.sort.apiValue,
    'us': elapsed.inMicroseconds,
    'status': status.name,
    'count': count,
    'timely': timely,
  };
}

Future<void> saveSpeedRun(
  DateTime started,
  String network,
  List<SpeedSample> samples,
) async {
  if (samples.length != 20) throw StateError('Eksik ölçüm');
  final dir = await getDatabasesPath();
  final name = 'ak37-${started.microsecondsSinceEpoch}.json';
  final file = File('$dir/$name');
  final temp = File('${file.path}.tmp');
  await temp.writeAsString(
    jsonEncode({
      'set': 'AK37-v1',
      'startedUtc': started.toUtc().toIso8601String(),
      'environment': const String.fromEnvironment(
        'AK37_DEVICE',
        defaultValue: 'Android debug',
      ),
      'connection': network,
      'venues': 10,
      'samples': samples,
      'timely': samples.where((s) => s.timely).length,
    }),
    flush: true,
  );
  await temp.rename(file.path);
}
