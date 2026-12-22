part of 'venue_detail_screen.dart';

/// Uses the public customer search. No business calendar data is exposed.
class VenueAvailability extends StatefulWidget {
  const VenueAvailability({
    super.key,
    required this.venue,
    required this.loadCandidates,
    required this.loadSelection,
    required this.accountStep,
    this.initialDay,
    this.initialPeople,
  });

  final VenueDetail venue;
  final Future<List<VenueCandidate>> Function(
    String,
    VenueCatalogFilter, {
    required Set<VenueSearchService> wantedServices,
  })
  loadCandidates;
  final Future<VenueSelectionPreview> Function(
    String,
    VenueCandidate,
    int,
    VenueBudget?,
    VenueServiceSelection,
  )
  loadSelection;
  final VenueAccountStep? accountStep;
  final DateTime? initialDay;
  final int? initialPeople;

  @override
  State<VenueAvailability> createState() => _VenueAvailabilityState();
}

class _VenueAvailabilityState extends State<VenueAvailability> {
  late final _people = TextEditingController(
    text: widget.initialPeople?.toString() ?? '',
  );
  late DateTime? _day = widget.initialDay;
  int _start = 14;
  int _hours = 1;
  bool _busy = false;
  String? _notice;
  List<VenueCandidate>? _matches;
  int? _checkedPeople;

  @override
  void dispose() {
    _people.dispose();
    super.dispose();
  }

  void _change(VoidCallback change) {
    setState(() {
      change();
      _notice = null;
      _matches = null;
      _checkedPeople = null;
    });
  }

  Future<void> _date() async {
    final now = DateTime.now().toUtc().add(const Duration(hours: 3));
    final today = DateTime(now.year, now.month, now.day);
    final day = await showDatePicker(
      context: context,
      firstDate: today,
      initialDate: _day == null || _day!.isBefore(today) ? today : _day,
      lastDate: DateTime(2100, 12, 31),
    );
    if (mounted && day != null) _change(() => _day = day);
  }

  Future<void> _check() async {
    if (_busy) return;
    final day = _day;
    final count = int.tryParse(_people.text.trim());
    if (day == null || count == null || count < 1 || count > 2147483647) {
      setState(() => _notice = 'Tarih seç ve geçerli bir kişi sayısı gir.');
      return;
    }
    if (!widget.venue.sections.any(
      (s) => count >= (s.minPeople ?? 1) && count <= s.maxPeople,
    )) {
      setState(() => _notice = 'Bu kişi sayısına uygun bölüm yok.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _notice = null;
      _matches = null;
      _checkedPeople = count;
    });
    try {
      final rows = await widget
          .loadCandidates(widget.venue.id, (
            peopleCount: count,
            budget: null,
            eventTime: (
              date: day.toIso8601String().split('T').first,
              startHour: _start,
              durationHours: _hours,
            ),
          ), wantedServices: const {})
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      _matches = rows;
      if (rows.isEmpty) {
        _notice = 'Bu saat müsait değil. Salon dolu, temizlikte veya çalışma saatleri dışında olabilir. Başka bir saat dene.';
      }
    } on VenueStartTimeInPast {
      _notice = 'Gelecekte bir tarih ve saat seç.';
    } catch (_) {
      _notice = 'Müsaitlik kontrol edilemedi. Tekrar dene.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final type = Theme.of(context).textTheme;
    final day = _day;
    final count = _checkedPeople;
    final last = _start + _hours;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BookingPanel(
          children: [
            Text('Müsaitlik kontrolü', style: type.titleMedium),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              icon: const Icon(Icons.calendar_today_outlined, size: 17),
              onPressed: _busy ? null : _date,
              label: Text(
                day == null
                    ? 'Tarih seç'
                    : MaterialLocalizations.of(context).formatFullDate(day),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _people,
              enabled: !_busy,
              decoration: const InputDecoration(labelText: 'Kişi sayısı'),
              keyboardType: TextInputType.number,
              onChanged: (_) => _change(() {}),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<int>(
                    isExpanded: true,
                    initialValue: _start,
                    decoration: const InputDecoration(labelText: 'Başlangıç'),
                    items: [
                      for (var h = 0; h < 24; h++)
                        DropdownMenuItem(
                          value: h,
                          child: Text('${h.toString().padLeft(2, '0')}:00'),
                        ),
                    ],
                    onChanged: _busy ? null : (h) => _change(() => _start = h!),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    isExpanded: true,
                    initialValue: _hours,
                    decoration: const InputDecoration(labelText: 'Süre'),
                    items: [
                      for (var h = 1; h <= 24; h++)
                        DropdownMenuItem(value: h, child: Text('$h saat')),
                    ],
                    onChanged: _busy ? null : (h) => _change(() => _hours = h!),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'Bitiş ${last >= 24 ? "ertesi gün " : ""}${(last % 24).toString().padLeft(2, "0")}:00 · Ardından 1 saat temizlik',
              style: type.bodySmall,
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _busy ? null : _check,
              icon: const Icon(Icons.schedule, size: 18),
              label: Text(_busy ? 'Kontrol ediliyor…' : 'Saati kontrol et'),
            ),
          ],
        ),
        if (_notice case final message?)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: BookingNotice(message),
          ),
        if (count != null && _matches != null && _matches!.isNotEmpty) ...[
          const SizedBox(height: 14),
          const BookingLine(
            Icons.check_circle_outline,
            'Seçtiğin saat müsait',
            tone: CelebrationTheme.sage,
            strong: true,
          ),
          const SizedBox(height: 8),
          for (final candidate in _matches!)
            Provider<VenueAccountStep?>.value(
              value: widget.accountStep,
              child: _VenueCandidateCard(
                candidate: candidate,
                venueName: widget.venue.name,
                wantedServices: const {},
                previewSelection: (candidate, services) => widget.loadSelection(
                  widget.venue.id,
                  candidate,
                  count,
                  null,
                  services,
                ),
                afterSelection: () {
                  if (mounted) _check();
                },
              ),
            ),
        ],
      ],
    );
  }
}
