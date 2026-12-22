import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../design/celebration_theme.dart';
import '../../design/feedback_components.dart';
import '../auth/auth_session_controller.dart';
import '../reservations/data/reservation_journal.dart';
import 'data/venue_calendar_repository.dart';
import 'data/venue_interval_operation.dart';
import 'venue_interval_form.dart';
import 'venue_week_strip.dart';
import 'venue_reservations_screen.dart';
import 'venue_reservation_detail_screen.dart';
import 'venue_format.dart';

class VenueCalendarEntry extends StatefulWidget {
  const VenueCalendarEntry({
    super.key,
    required this.session,
    required this.ownerId,
    required this.repository,
    this.journal,
    this.customerView,
    this.preview,
  });

  final AuthSessionController session;
  final String ownerId;
  final VenueCalendarRepository repository;
  final VenueIntervalJournal? journal;
  final VenueCalendarRepository? preview;
  final ({String venueId, Widget Function(DateTime) build})? customerView;

  @override
  State<VenueCalendarEntry> createState() => _VenueCalendarEntryState();
}

class _VenueCalendarEntryState extends State<VenueCalendarEntry> {
  Future<bool>? _assignment;
  bool _checkedManually = false;

  void _refreshAssignment() {
    if (widget.session.signedInUserId != widget.ownerId) return;
    setState(() {
      _checkedManually = true;
      _assignment = null;
    });
  }

  String _accessMessage(Object? error) {
    final id = widget.ownerId;
    final prefix = id.length > 8 ? '${id.substring(0, 8)}…' : id;
    final message = switch (error) {
      null => 'Bu hesap için mekân ataması yok.',
      TimeoutException() => 'Bağlantı zaman aşımına uğradı.',
      FormatException() => 'İşletme bilgisi okunamadı.',
      StateError() =>
        'İşletme erişimi kontrol edilemedi. Oturumunu kontrol et.',
      PostgrestException(code: final code?)
          when RegExp(r'^[A-Z0-9]{5,10}$').hasMatch(code) =>
        'İşletme erişimi kontrol edilemedi ($code).',
      _ => 'İşletme erişimi kontrol edilemedi. Bağlantını kontrol et.',
    };
    return '$message\nHesap kimliği · $prefix';
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: _assignment ??= widget.repository.hasAssignment(widget.ownerId),
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator(
          semanticsLabel: 'İşletme erişimi kontrol ediliyor',
        );
      }
      final demo = snapshot.data == false && widget.preview != null;
      if (!demo && snapshot.data != true) {
        if (snapshot.hasError || _checkedManually) {
          return BookingNotice(
            _accessMessage(snapshot.error),
            actionLabel: 'Yeniden kontrol et',
            onRetry: _refreshAssignment,
          );
        }
        return TextButton.icon(
          onPressed: _refreshAssignment,
          icon: const Icon(Icons.storefront_outlined, size: 18),
          label: const Text('İşletme erişimini kontrol et'),
        );
      }
      return OutlinedButton.icon(
        icon: const Icon(Icons.storefront_outlined, size: 20),
        onPressed: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => _VenueCalendarScreen(
              session: widget.session,
              ownerId: widget.ownerId,
              repository: demo ? widget.preview! : widget.repository,
              preview: demo,
              journal: demo ? null : widget.journal,
              customerView: demo ? null : widget.customerView,
            ),
          ),
        ),
        label: Text(
          demo ? 'İşletme takvimini önizle' : 'İşletme görünümüne geç',
        ),
      );
    },
  );
}

class _VenueCalendarScreen extends StatefulWidget {
  final bool preview;
  const _VenueCalendarScreen({
    required this.preview,
    required this.session,
    required this.ownerId,
    required this.repository,
    required this.journal,
    required this.customerView,
  });

  final ({String venueId, Widget Function(DateTime) build})? customerView;

  final AuthSessionController session;
  final String ownerId;
  final VenueCalendarRepository repository;
  final VenueIntervalJournal? journal;

  @override
  State<_VenueCalendarScreen> createState() => _VenueCalendarScreenState();
}

class _VenueCalendarScreenState extends State<_VenueCalendarScreen> {
  final _today = DateTime.now().toUtc().add(const Duration(hours: 3));
  late DateTime _day = DateTime(_today.year, _today.month, _today.day);
  late Future<VenueCalendar> _calendar;
  bool _ownerLost = false;
  VenueIntervalRequest? _pendingInterval;
  bool _journalReady = false;
  bool _working = false;
  bool _formOpen = false;

  @override
  void initState() {
    super.initState();
    _ownerLost = widget.session.signedInUserId != widget.ownerId;
    widget.session.addListener(_trackOwner);
    if (!_ownerLost) {
      _calendar = widget.repository.readDay(widget.ownerId, _day);
      if (widget.journal != null) unawaited(_restoreInterval());
    }
  }

  void _trackOwner() {
    if (!_ownerLost && widget.session.signedInUserId != widget.ownerId) {
      setState(() => _ownerLost = true);
    }
  }

  @override
  void dispose() {
    widget.session.removeListener(_trackOwner);
    super.dispose();
  }

  void _loadDay(DateTime day) {
    if (_ownerLost) return;
    setState(() {
      _day = day;
      _calendar = widget.repository.readDay(widget.ownerId, day);
    });
  }

  Future<void> _pickDay() async {
    final day = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
    );
    if (mounted && day != null) _loadDay(day);
  }

  Future<void> _openBooking(String id) async {
    if (_working || _ownerLost || widget.preview) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => VenueReservationDetailScreen(
          session: widget.session,
          ownerId: widget.ownerId,
          reservationId: id,
          repository: widget.repository,
        ),
      ),
    );
    if (mounted && !_ownerLost) _loadDay(_day);
  }

  Future<void> _customerView(Widget Function(DateTime) buildCustomer) async {
    final day = _day;
    await Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => buildCustomer(day)));
    if (mounted && !_ownerLost) _loadDay(day);
  }

  Future<void> _openReservations() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => VenueReservationsScreen(
          session: widget.session,
          ownerId: widget.ownerId,
          repository: widget.repository,
          preview: widget.preview,
        ),
      ),
    );
    if (mounted && !_ownerLost) _loadDay(_day);
  }

  Future<void> _restoreInterval() async {
    try {
      final entry = await widget.journal!.readInterval(widget.ownerId);
      if (!mounted || _ownerLost) return;
      setState(() {
        _pendingInterval = entry;
        _journalReady = true;
      });
    } catch (_) {
      if (mounted && !_ownerLost) {
        _showMessage('Bekleyen takvim işlemi okunamadı.');
      }
    }
  }

  Future<void> _openForm(VenueCalendar calendar) async {
    if (_formOpen || _working || _ownerLost || _pendingInterval != null) return;
    _formOpen = true;
    try {
      final kind = await showModalBottomSheet<VenueIntervalKind>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Takvime ekle', style: CelebrationTheme.heading),
                const SizedBox(height: 6),
                Text(MaterialLocalizations.of(context).formatFullDate(_day)),
                const SizedBox(height: 16),
                for (final option in VenueIntervalKind.values)
                  Card(
                    clipBehavior: Clip.antiAlias,
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      onTap: () => Navigator.pop(context, option),
                      leading: CircleAvatar(
                        backgroundColor: option.tone.withValues(alpha: .1),
                        foregroundColor: option.tone,
                        child: Icon(option.icon, size: 21),
                      ),
                      title: Text(
                        '${option.label} ekle',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      if (kind == null || !mounted || _ownerLost) return;
      final request = await showModalBottomSheet<VenueIntervalRequest>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => VenueIntervalForm(
          preview: widget.preview,
          ownerId: widget.ownerId,
          day: _day,
          sections: calendar.sectionNames,
          kind: kind,
        ),
      );
      if (request == null || widget.preview || !mounted || _ownerLost) return;
      setState(() => _working = true);
      try {
        await widget.journal!.recordInterval(request);
      } catch (_) {
        if (!mounted || _ownerLost) return;
        setState(() {
          _journalReady = false;
          _working = false;
        });
        _showMessage('Takvim işlemi cihaza kaydedilemedi.');
        await _restoreInterval();
        return;
      }
      if (!mounted || _ownerLost) return;
      _pendingInterval = request;
      await _resolveInterval(send: true);
    } finally {
      _formOpen = false;
    }
  }

  Future<void> _resolveInterval({required bool send}) async {
    final request = _pendingInterval;
    if (request == null || _ownerLost) return;
    setState(() => _working = true);
    try {
      final result = send
          ? await widget.repository.createInterval(request)
          : await widget.repository.readIntervalOutcome(request);
      if (!mounted || _ownerLost) return;
      _showMessage(switch (result) {
        VenueIntervalOutcome.active => '${request.kind.label} kaydedildi.',
        VenueIntervalOutcome.inactive =>
          '${request.kind.label} artık etkin değil.',
        VenueIntervalOutcome.rejected => '${request.kind.label} kaydedilemedi.',
        VenueIntervalOutcome.invalidInterval =>
          'Gelecekte bir tarih ve geçerli bir saat aralığı seç.',
        VenueIntervalOutcome.capacity =>
          'Kişi sayısı bölüm kapasitesine uygun değil.',
        VenueIntervalOutcome.missingCoverage =>
          'Etkinlik ve temizlik saatleri açık saatlerin dışında kalıyor.',
        VenueIntervalOutcome.conflict =>
          'Etkinlik veya temizlik süresi takvimdeki bir kayıtla çakışıyor.',
        VenueIntervalOutcome.unknown => 'İşlemin sonucu henüz belli değil.',
      });
      if (result == VenueIntervalOutcome.unknown) return;
      if (result == VenueIntervalOutcome.active) {
        final day = request.startsAt.add(const Duration(hours: 3));
        _loadDay(DateTime(day.year, day.month, day.day));
      }
      try {
        await widget.journal!.removeInterval(request);
      } catch (_) {
        if (mounted && !_ownerLost) {
          _showMessage(
            'Sonuç alındı. Bekleyen işlemi kaldırmak için sonucu tekrar sorgula.',
          );
        }
        return;
      }
      if (mounted && !_ownerLost) _pendingInterval = null;
    } catch (_) {
      if (mounted && !_ownerLost) {
        _showMessage('İşlemin sonucu doğrulanamadı. Tekrar sorgulayabilirsin.');
      }
    } finally {
      if (mounted && !_ownerLost) setState(() => _working = false);
    }
  }

  Future<void> _changeInterval(
    String intervalId,
    String sectionName,
    String intervalText, {
    required bool reopen,
  }) async {
    if (_working || _formOpen || _ownerLost) return;
    _formOpen = true;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(
            reopen
                ? 'Kapatma yeniden açılsın mı?'
                : 'Açık saat kaldırılsın mı?',
          ),
          content: Text(
            '$sectionName\n$intervalText\n\n'
            '${reopen ? 'Rezervasyon uygunluğu kalan açık saatlere ve engellere göre hesaplanacak.' : 'Yeni rezervasyonlar kalan açık saatlere göre değerlendirilecek.'}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(reopen ? 'Yeniden aç' : 'Kaldır'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || _ownerLost) return;
      setState(() => _working = true);
      if (reopen) {
        await widget.repository.reopenCalendarBlock(widget.ownerId, intervalId);
      } else {
        await widget.repository.removeOpenWindow(widget.ownerId, intervalId);
      }
      if (!mounted || _ownerLost) return;
      _showMessage(
        reopen ? 'Kapatma yeniden açıldı.' : 'Açık saat kaldırıldı.',
      );
      _loadDay(_day);
    } catch (_) {
      if (mounted && !_ownerLost) {
        _showMessage('İşlem sonucu doğrulanamadı. Takvim yenileniyor.');
        _loadDay(_day);
      }
    } finally {
      _formOpen = false;
      if (mounted && !_ownerLost && _working) {
        setState(() => _working = false);
      }
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('İşletme takvimi'),
      actions: [
        IconButton(
          tooltip: 'Takvimi yenile',
          onPressed: _ownerLost || _working ? null : () => _loadDay(_day),
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
    ),
    body: SafeArea(
      child: _ownerLost
          ? const Center(child: Text('Oturum değişti. Takvimi yeniden aç.'))
          : Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.preview)
                        const Text(
                          'Önizleme · Örnek kayıtlar, değişiklikler kaydedilmez.',
                          style: TextStyle(
                            color: CelebrationTheme.amber,
                            fontSize: 13,
                          ),
                        ),
                      VenueWeekStrip(
                        day: _day,
                        today: _today,
                        onPick: _working ? null : _pickDay,
                        onChange: _working ? null : _loadDay,
                      ),
                      const SizedBox(height: 16),
                      if (_working)
                        const BookingLoading('Takvim güncelleniyor…'),
                      if (_pendingInterval case final request?)
                        Card(
                          color: CelebrationTheme.peach,
                          margin: const EdgeInsets.only(bottom: 12),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${request.kind.label} · Sonuç bekleniyor',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  formatVenueDateTime(
                                    context,
                                    request.startsAt.add(
                                      const Duration(hours: 3),
                                    ),
                                  ),
                                ),
                                Wrap(
                                  children: [
                                    TextButton(
                                      onPressed: _working
                                          ? null
                                          : () => _resolveInterval(send: false),
                                      child: const Text('Sonucu sorgula'),
                                    ),
                                    TextButton(
                                      onPressed: _working
                                          ? null
                                          : () => _resolveInterval(send: true),
                                      child: const Text(
                                        'Aynı isteği tekrar gönder',
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      FutureBuilder<VenueCalendar>(
                        future: _calendar,
                        builder: _buildDay,
                      ),
                    ],
                  ),
                ),
              ),
            ),
    ),
  );
  Widget _buildDay(
    BuildContext context,
    AsyncSnapshot<VenueCalendar> snapshot,
  ) {
    if (snapshot.connectionState != ConnectionState.done) {
      return const BookingLoading('Takvim yükleniyor…');
    }
    if (snapshot.error case final PostgrestException error) {
      if (error.message == 'VENUE_ASSIGNMENT_REQUIRED') {
        return const BookingNotice('Bu hesap için mekân ataması yok.');
      }
      if (error.message == 'CALENDAR_RESULT_TOO_LARGE') {
        return const BookingNotice(
          'Seçilen günde gösterilemeyecek kadar çok kayıt var.',
        );
      }
    }
    final calendar = snapshot.data;
    if (calendar == null) {
      return BookingNotice('Takvim alınamadı.', onRetry: () => _loadDay(_day));
    }
    final canAdd =
        (_journalReady || widget.preview) &&
        _pendingInterval == null &&
        calendar.sectionNames.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: const Color(0xff472533),
          borderRadius: BorderRadius.circular(22),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  calendar.venueName,
                  style: CelebrationTheme.heading.copyWith(
                    fontSize: 25,
                    color: Colors.white,
                    letterSpacing: -.6,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  MaterialLocalizations.of(context).formatFullDate(_day),
                  style: const TextStyle(color: CelebrationTheme.peach),
                ),
                const SizedBox(height: 10),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        padding: EdgeInsets.zero,
                      ),
                      onPressed: _working ? null : _openReservations,
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(child: Text('Rezervasyonlar')),
                          SizedBox(width: 6),
                          Icon(Icons.east_rounded, size: 18),
                        ],
                      ),
                    ),
                    if (canAdd)
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: CelebrationTheme.peach,
                          foregroundColor: CelebrationTheme.ink,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          minimumSize: const Size(80, 40),
                        ),
                        onPressed: _working ? null : () => _openForm(calendar),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('Ekle'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (widget.customerView case final buildCustomer?
            when calendar.venueId == buildCustomer.venueId)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: OutlinedButton.icon(
              onPressed: _working
                  ? null
                  : () => _customerView(buildCustomer.build),
              icon: const Icon(Icons.person_outline_rounded),
              label: const Text('Müşteri görünümü'),
            ),
          ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(
                'Günlük akış',
                style: CelebrationTheme.heading.copyWith(
                  fontSize: 23,
                  letterSpacing: -.6,
                ),
              ),
            ),
            if (!DateUtils.isSameDay(_day, _today))
              TextButton(
                onPressed: _working
                    ? null
                    : () => _loadDay(DateUtils.dateOnly(_today)),
                child: const Text('Bugün'),
              ),
          ],
        ),
        const SizedBox(height: 10),
        _CalendarDay(
          calendar: calendar,
          day: _day,
          preview: widget.preview,
          onChange: _working ? null : _changeInterval,
          onBooking: _working ? null : _openBooking,
        ),
      ],
    );
  }
}

extension on VenueIntervalKind {
  Color get tone => switch (this) {
    VenueIntervalKind.opening => CelebrationTheme.sage,
    VenueIntervalKind.manualBlock => CelebrationTheme.amber,
    VenueIntervalKind.externalReservation => CelebrationTheme.berry,
  };
  IconData get icon => switch (this) {
    VenueIntervalKind.opening => Icons.schedule_rounded,
    VenueIntervalKind.manualBlock => Icons.lock_outline_rounded,
    VenueIntervalKind.externalReservation => Icons.event_available_outlined,
  };
}

class _CalendarDay extends StatelessWidget {
  const _CalendarDay({
    required this.calendar,
    required this.day,
    required this.preview,
    this.onChange,
    this.onBooking,
  });

  final ValueChanged<String>? onBooking;

  final VenueCalendar calendar;
  final DateTime day;
  final bool preview;
  final void Function(String, String, String, {required bool reopen})? onChange;

  @override
  Widget build(BuildContext context) {
    final entries =
        [
          for (final row in calendar.openWindows)
            (row: row, kind: VenueIntervalKind.opening),
          for (final row in calendar.reservations)
            (row: row, kind: VenueIntervalKind.externalReservation),
          for (final row in calendar.blocks)
            (row: row, kind: VenueIntervalKind.manualBlock),
        ]..sort((a, b) {
          final order = a.row.startsAt.compareTo(b.row.startsAt);
          return order != 0 ? order : a.kind.index.compareTo(b.kind.index);
        });
    if (entries.isEmpty) {
      return const Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            children: [
              Icon(
                Icons.event_note_outlined,
                color: CelebrationTheme.berry,
                size: 32,
              ),
              SizedBox(height: 10),
              Text('Bu gün için kayıt yok.'),
            ],
          ),
        ),
      );
    }
    return Column(
      children: [
        for (final entry in entries) _tile(context, entry.row, entry.kind),
      ],
    );
  }

  Widget _tile(
    BuildContext context,
    VenueCalendarInterval row,
    VenueIntervalKind kind,
  ) {
    final cancelled =
        kind == VenueIntervalKind.externalReservation &&
        row.cleanupEndsAt == null;
    final tone = cancelled ? CelebrationTheme.muted : kind.tone;
    final reopen = kind == VenueIntervalKind.manualBlock;
    final section = calendar.sectionNames[row.sectionId] ?? 'Bölüm';
    String time(DateTime instant, {bool full = false}) {
      final local = instant.add(const Duration(hours: 3));
      if (full || !DateUtils.isSameDay(local, day)) {
        return formatVenueDateTime(context, local);
      }
      return MaterialLocalizations.of(context).formatTimeOfDay(
        TimeOfDay.fromDateTime(local),
        alwaysUse24HourFormat: true,
      );
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 13, 8, 13),
        child: Row(
          children: [
            CircleAvatar(
              radius: 19,
              backgroundColor: tone.withValues(alpha: .1),
              foregroundColor: tone,
              child: Icon(
                cancelled ? Icons.event_busy_outlined : kind.icon,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${time(row.startsAt)} – ${time(row.endsAt)}',
                    style: TextStyle(
                      color: tone,
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '$section · ${row.label}',
                    style: const TextStyle(fontSize: 13),
                  ),
                  if (row.cleanupEndsAt case final end?)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Temizlik bitişi ${time(end)}',
                        style: const TextStyle(
                          fontSize: 13,
                          color: CelebrationTheme.muted,
                        ),
                      ),
                    ),
                  if (!preview && kind == VenueIntervalKind.externalReservation)
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        alignment: Alignment.centerLeft,
                        minimumSize: const Size(48, 36),
                      ),
                      onPressed: onBooking == null
                          ? null
                          : () => onBooking!(row.id),
                      child: Text(
                        !cancelled && row.startsAt.isAfter(DateTime.now())
                            ? 'Ayrıntı ve iptal'
                            : 'Ayrıntı',
                      ),
                    ),
                ],
              ),
            ),
            if (!preview && kind != VenueIntervalKind.externalReservation)
              IconButton(
                tooltip: reopen ? 'Kapatmayı yeniden aç' : 'Açık saati kaldır',
                onPressed: onChange == null
                    ? null
                    : () => onChange!(
                        row.id,
                        section,
                        '${time(row.startsAt, full: true)} – ${time(row.endsAt, full: true)}',
                        reopen: reopen,
                      ),
                icon: Icon(
                  reopen
                      ? Icons.lock_open_rounded
                      : Icons.delete_outline_rounded,
                  size: 21,
                  color: CelebrationTheme.muted,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
