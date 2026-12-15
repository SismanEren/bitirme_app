import 'package:flutter/material.dart';

String formatVenuePrice(BuildContext context, int kurus) {
  final lira = MaterialLocalizations.of(context).formatDecimal(kurus ~/ 100);
  final cents = (kurus % 100).toString().padLeft(2, '0');
  return '$lira,$cents TL';
}

String formatVenueReviewSummary(
  BuildContext context,
  double? average,
  int count,
) {
  if (average == null) return 'Henüz değerlendirme yok.';
  final score = average.toStringAsFixed(1).replaceFirst('.', ',');
  final localizedCount = MaterialLocalizations.of(context).formatDecimal(count);
  return '$score/5 · $localizedCount değerlendirme';
}

String formatVenueDateTime(BuildContext context, DateTime value) {
  final locale = MaterialLocalizations.of(context);
  final date = locale.formatCompactDate(value);
  final time = locale.formatTimeOfDay(
    TimeOfDay.fromDateTime(value),
    alwaysUse24HourFormat: true,
  );
  return '$date $time';
}

/// Uses calendar fields from the Istanbul search, independent of the device zone.
String? formatOvernightEnd(
  BuildContext context,
  DateTime? date,
  int? startHour,
  int? durationHours,
) {
  if (startHour == null ||
      durationHours == null ||
      durationHours < 1 ||
      durationHours > 24) {
    return null;
  }
  final end = startHour + durationHours;
  if (end < 24) return null;
  final day = date == null
      ? 'Ertesi gün'
      : MaterialLocalizations.of(context)
            .formatFullDate(DateTime.utc(date.year, date.month, date.day + 1));
  final time = (end % 24).toString().padLeft(2, '0');
  return 'Bitiş · $day, $time:00';
}
