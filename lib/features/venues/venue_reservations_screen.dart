import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../design/booking_components.dart';
import '../../design/celebration_theme.dart';
import '../../design/feedback_components.dart';
import '../auth/auth_session_controller.dart';
import 'data/venue_calendar_repository.dart';
import 'data/venue_reservation_list.dart';
import 'venue_format.dart';
import 'venue_reservation_detail_screen.dart';

class VenueReservationsScreen extends StatefulWidget {
  const VenueReservationsScreen({
    super.key,
    required this.session,
    required this.ownerId,
    required this.repository,
    this.preview = false,
  });

  final bool preview;
  final AuthSessionController session;
  final String ownerId;
  final VenueCalendarRepository repository;

  @override
  State<VenueReservationsScreen> createState() =>
      _VenueReservationsScreenState();
}

class _VenueReservationsScreenState extends State<VenueReservationsScreen> {
  var _view = VenueReservationView.all;
  VenueReservationSource? _source;
  String? _sectionId;
  DateTimeRange? _dates;
  Map<String, String> _sections = const {};
  List<VenueReservationRow> _items = const [];
  int _offset = 0;
  int _loadId = 0;
  bool _ownerLost = false;
  bool _loading = false;
  bool _hasMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ownerLost = widget.session.signedInUserId != widget.ownerId;
    widget.session.addListener(_trackOwner);
    unawaited(_load(reset: true));
  }

  @override
  void dispose() {
    widget.session.removeListener(_trackOwner);
    super.dispose();
  }

  void _trackOwner() {
    if (!_ownerLost && widget.session.signedInUserId != widget.ownerId) {
      setState(() {
        _ownerLost = true;
        _items = const [];
        _sections = const {};
      });
    }
  }

  DateTime _dayStart(DateTime date, {int days = 0}) => DateTime.utc(
    date.year,
    date.month,
    date.day + days,
  ).subtract(const Duration(hours: 3));

  Future<void> _load({required bool reset}) async {
    if (_ownerLost || (_loading && !reset)) return;
    final loadId = ++_loadId;
    setState(() {
      if (reset) {
        _items = const [];
        _offset = 0;
        _hasMore = false;
      }
      _error = null;
      _loading = true;
    });
    try {
      final dates = _dates;
      final page = await widget.repository.listReservations(
        widget.ownerId,
        view: _view,
        offset: _offset,
        source: _source,
        sectionId: _sectionId,
        rangeStart: dates == null ? null : _dayStart(dates.start),
        rangeEnd: dates == null ? null : _dayStart(dates.end, days: 1),
      );
      if (!mounted || _ownerLost || loadId != _loadId) return;
      final byId = {
        for (final item in _items) item.id: item,
        for (final item in page.items) item.id: item,
      };
      _items = byId.values.toList(growable: false);
      _sections = page.sections;
      _offset += page.items.length;
      _hasMore = page.hasMore;
    } catch (error) {
      if (!mounted || _ownerLost || loadId != _loadId) return;
      if (error is PostgrestException &&
          error.message == 'VENUE_ASSIGNMENT_REQUIRED') {
        _items = const [];
        _sections = const {};
        _error = 'Bu hesap için mekân ataması yok.';
      } else {
        _error = 'Rezervasyon listesi alınamadı.';
      }
    } finally {
      if (mounted && !_ownerLost && loadId == _loadId) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _pickDates() async {
    final selected = await showDateRangePicker(
      context: context,
      initialDateRange: _dates,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
    );
    if (!mounted || _ownerLost || selected == null) return;
    _dates = selected;
    await _load(reset: true);
  }

  Future<void> _openDetail(String reservationId) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => VenueReservationDetailScreen(
          session: widget.session,
          ownerId: widget.ownerId,
          reservationId: reservationId,
          preview: widget.preview,
          repository: widget.repository,
        ),
      ),
    );
    if (mounted && !_ownerLost) await _load(reset: true);
  }

  Widget _filters(BuildContext context) {
    final dates = _dates;
    final locale = MaterialLocalizations.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final width =
            box.maxWidth >= 290 &&
                MediaQuery.textScalerOf(context).scale(14) < 17
            ? (box.maxWidth - 12) / 2
            : box.maxWidth;
        return Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: width,
              child: DropdownButtonFormField<VenueReservationView>(
                initialValue: _view,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Durum'),
                items: [
                  for (final view in VenueReservationView.values)
                    DropdownMenuItem(value: view, child: Text(view.label)),
                ],
                onChanged: (view) {
                  if (view == null) return;
                  _view = view;
                  unawaited(_load(reset: true));
                },
              ),
            ),
            SizedBox(
              width: width,
              child: DropdownButtonFormField<VenueReservationSource>(
                initialValue: _source,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Kaynak'),
                hint: const Text('Tümü'),
                items: const [
                  DropdownMenuItem(child: Text('Tümü')),
                  DropdownMenuItem(
                    value: VenueReservationSource.app,
                    child: Text('Uygulama'),
                  ),
                  DropdownMenuItem(
                    value: VenueReservationSource.external,
                    child: Text(
                      'Dış rezervasyon',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                onChanged: (source) {
                  _source = source;
                  unawaited(_load(reset: true));
                },
              ),
            ),
            if (_sections.isNotEmpty)
              SizedBox(
                width: width,
                child: DropdownButtonFormField<String>(
                  initialValue: _sections.containsKey(_sectionId)
                      ? _sectionId
                      : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Bölüm'),
                  hint: const Text('Tümü'),
                  items: [
                    const DropdownMenuItem(child: Text('Tümü')),
                    for (final entry in _sections.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(
                          entry.value,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (sectionId) {
                    _sectionId = sectionId;
                    unawaited(_load(reset: true));
                  },
                ),
              ),
            if (dates == null)
              TextButton.icon(
                onPressed: _pickDates,
                icon: const Icon(Icons.date_range),
                label: const Text('Tarih aralığı'),
              )
            else
              InputChip(
                label: Text(
                  '${locale.formatCompactDate(dates.start)} – ${locale.formatCompactDate(dates.end)}',
                ),
                onPressed: _pickDates,
                onDeleted: () {
                  _dates = null;
                  unawaited(_load(reset: true));
                },
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('İşletme rezervasyonları')),
    body: SafeArea(
      child: _ownerLost
          ? const Center(
              child: Text('Oturum değişti. Rezervasyon listesini yeniden aç.'),
            )
          : RefreshIndicator(
              onRefresh: () => _load(reset: true),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(14),
                children: [
                  if (widget.preview)
                    const BookingLine(
                      Icons.visibility_outlined,
                      'Önizleme · Örnek rezervasyonlar',
                      tone: CelebrationTheme.amber,
                    ),
                  _filters(context),
                  const SizedBox(height: 16),
                  for (final item in _items)
                    _VenueReservationTile(
                      key: ValueKey(item.id),
                      item: item,
                      onTap: () => _openDetail(item.id),
                    ),
                  if (_loading)
                    const BookingLoading('Rezervasyonlar yükleniyor…')
                  else if (_error case final message?)
                    BookingNotice(
                      message,
                      onRetry: () => _load(reset: _items.isEmpty),
                    )
                  else if (_items.isEmpty)
                    const Text('Bu seçime uygun rezervasyon yok.')
                  else if (_hasMore)
                    TextButton(
                      onPressed: () => _load(reset: false),
                      child: const Text('Daha fazla göster'),
                    ),
                ],
              ),
            ),
    ),
  );
}

class _VenueReservationTile extends StatelessWidget {
  const _VenueReservationTile({
    super.key,
    required this.item,
    required this.onTap,
  });

  final VenueReservationRow item;
  final VoidCallback onTap;

  String _date(BuildContext context, DateTime time) =>
      formatVenueDateTime(context, time.add(const Duration(hours: 3)));

  @override
  Widget build(BuildContext context) {
    final tone = item.phase == VenueReservationView.cancelled
        ? CelebrationTheme.berry
        : item.phase == VenueReservationView.past
        ? CelebrationTheme.muted
        : CelebrationTheme.sage;
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item.statusLabel,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: tone,
                      ),
                    ),
                  ),
                  const Icon(
                    Icons.north_east_rounded,
                    size: 18,
                    color: CelebrationTheme.muted,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '${item.sectionName} · ${item.source.label}',
                style: CelebrationTheme.heading.copyWith(
                  fontSize: 21,
                  letterSpacing: -.5,
                ),
              ),
              const SizedBox(height: 8),
              BookingLine(
                Icons.event_outlined,
                '${_date(context, item.startsAt)} – ${_date(context, item.endsAt)}',
                tone: CelebrationTheme.ink,
                strong: true,
              ),
              BookingLine(
                Icons.cleaning_services_outlined,
                'Temizlik bitişi ${_date(context, item.cleanupEndsAt)}',
              ),
              if (item.peopleCount case final count?)
                BookingLine(Icons.groups_outlined, '$count kişi'),
              if (item.totalKurus case final total?)
                BookingTotal(formatVenuePrice(context, total)),
            ],
          ),
        ),
      ),
    );
  }
}
