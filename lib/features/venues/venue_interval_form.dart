import 'package:flutter/material.dart';

import '../../design/celebration_theme.dart';
import '../reservations/data/reservation_operation.dart';
import 'data/venue_interval_operation.dart';

class VenueIntervalForm extends StatefulWidget {
  const VenueIntervalForm({
    super.key,
    required this.ownerId,
    required this.day,
    required this.sections,
    required this.kind,
    this.preview = false,
  });

  final bool preview;
  final String ownerId;
  final DateTime day;
  final Map<String, String> sections;
  final VenueIntervalKind kind;

  @override
  State<VenueIntervalForm> createState() => _VenueIntervalFormState();
}

class _VenueIntervalFormState extends State<VenueIntervalForm> {
  late String _sectionId = widget.sections.keys.first;
  var _start = const TimeOfDay(hour: 9, minute: 0);
  var _end = const TimeOfDay(hour: 10, minute: 0);
  bool _overnight = false;
  String _peopleInput = '';

  DateTime _instant(TimeOfDay time, {int days = 0}) => DateTime.utc(
    widget.day.year,
    widget.day.month,
    widget.day.day + days,
    time.hour,
    time.minute,
  ).subtract(const Duration(hours: 3));

  Future<void> _pickTime({required bool start}) async {
    final selected = await showTimePicker(
      context: context,
      initialTime: start ? _start : _end,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      if (start) {
        _start = selected;
      } else {
        _end = selected;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final locale = MaterialLocalizations.of(context);
    final start = _instant(_start);
    final end = _instant(_end, days: _overnight ? 1 : 0);
    final reservation = widget.kind == VenueIntervalKind.externalReservation;
    final peopleCount = int.tryParse(_peopleInput);
    final validPeople =
        _peopleInput.isEmpty ||
        (peopleCount != null && peopleCount > 0 && peopleCount <= 2147483647);
    final validHours =
        end.isAfter(start) &&
        (!reservation || (_start.minute == 0 && _end.minute == 0));
    final valid = validHours && validPeople;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          MediaQuery.viewInsetsOf(context).bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.kind.label} ekle',
              style: CelebrationTheme.heading.copyWith(fontSize: 25),
            ),
            const SizedBox(height: 6),
            Text(
              locale.formatFullDate(widget.day),
              style: const TextStyle(color: CelebrationTheme.muted),
            ),
            const SizedBox(height: 18),
            DropdownButtonFormField<String>(
              initialValue: _sectionId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Bölüm'),
              items: [
                for (final section in widget.sections.entries)
                  DropdownMenuItem(
                    value: section.key,
                    child: Text(section.value, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (value) => setState(() => _sectionId = value!),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                for (final first in [true, false]) ...[
                  if (!first) const SizedBox(width: 10),
                  Expanded(
                    child: Material(
                      color: first
                          ? CelebrationTheme.peach
                          : const Color(0xffe1efe7),
                      borderRadius: BorderRadius.circular(16),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _pickTime(start: first),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(first ? 'Başlangıç' : 'Bitiş'),
                              const SizedBox(height: 4),
                              FittedBox(
                                child: Text(
                                  locale.formatTimeOfDay(
                                    first ? _start : _end,
                                    alwaysUse24HourFormat: true,
                                  ),
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 22,
                                    color: first
                                        ? CelebrationTheme.berry
                                        : CelebrationTheme.sage,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Bitiş ertesi gün'),
              value: _overnight,
              onChanged: (value) => setState(() => _overnight = value ?? false),
            ),
            if (!end.isAfter(start))
              const Text('Bitiş saati başlangıçtan sonra olmalı.'),
            if (reservation) ...[
              TextField(
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Kişi sayısı (isteğe bağlı)',
                  errorText: validPeople ? null : 'Pozitif bir tam sayı gir.',
                ),
                onChanged: (value) =>
                    setState(() => _peopleInput = value.trim()),
              ),
              const SizedBox(height: 8),
              const Text(
                'Başlangıç ve bitişi tam saat seç. Etkinlikten sonra bir saat temizlik ayrılır.',
              ),
            ],
            if (widget.kind == VenueIntervalKind.manualBlock)
              const Text('Bu aralık yeni rezervasyonlara kapatılır.'),
            const SizedBox(height: 16),
            if (widget.preview) ...[
              const Text(
                'Önizlemede değişiklikler kaydedilmez.',
                style: TextStyle(color: CelebrationTheme.amber),
              ),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Takvime dön'),
              ),
            ] else
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Vazgeç'),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: FilledButton(
                      onPressed: valid
                          ? () => Navigator.pop(
                              context,
                              VenueIntervalRequest(
                                ownerId: widget.ownerId,
                                requestId: newReservationRequestId(),
                                sectionId: _sectionId,
                                startsAt: start,
                                endsAt: end,
                                kind: widget.kind,
                                peopleCount: peopleCount,
                              ),
                            )
                          : null,
                      child: const Text('Kaydet'),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
