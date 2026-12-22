import 'dart:async';

import 'package:flutter/material.dart';

import '../../design/booking_components.dart';
import '../../design/celebration_theme.dart';
import '../../design/feedback_components.dart';
import '../auth/auth_session_controller.dart';
import '../venues/venue_format.dart';
import 'customer_reservation_review_screen.dart';
import 'data/customer_reservation.dart';
import 'data/reservation_operation.dart';
import 'data/reservation_rpc_repository.dart';

class CustomerReservationsScreen extends StatefulWidget {
  const CustomerReservationsScreen({
    super.key,
    required this.session,
    required this.ownerId,
    required this.repository,
  });

  final AuthSessionController session;
  final String ownerId;
  final ReservationRpcRepository repository;

  @override
  State<CustomerReservationsScreen> createState() =>
      _CustomerReservationsScreenState();
}

class _CustomerReservationsScreenState
    extends State<CustomerReservationsScreen> {
  List<CustomerReservation> _items = const [];
  int _nextOffset = 0;
  bool _loading = false;
  bool _hasMore = false;
  bool _failed = false;
  bool _retryFromStart = false;
  bool _ownerLost = false;
  DateTime? _evaluatedAt;
  String? _cancellingId;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_trackOwner);
    _ownerLost = widget.session.signedInUserId != widget.ownerId;
    unawaited(_load(reset: true));
  }

  void _trackOwner() {
    if (_ownerLost || widget.session.signedInUserId == widget.ownerId) return;
    setState(() {
      _ownerLost = true;
      _items = const [];
    });
  }

  @override
  void dispose() {
    widget.session.removeListener(_trackOwner);
    super.dispose();
  }

  Future<void> _load({required bool reset}) async {
    if (_loading || _ownerLost || _cancellingId != null) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.repository.listMyReservations(
        widget.ownerId,
        offset: reset ? 0 : _nextOffset,
      );
      if (!mounted || _ownerLost) return;
      final visible = reset ? const <CustomerReservation>[] : _items;
      final byId = {for (final item in visible) item.id: item};
      for (final item in page.items) {
        byId[item.id] = item;
      }
      _items = byId.values.toList(growable: false);
      _nextOffset = page.offset + page.items.length;
      _hasMore = page.hasMore;
      _evaluatedAt = page.evaluatedAt;
    } catch (_) {
      if (mounted && !_ownerLost) {
        _failed = true;
        _retryFromStart = reset;
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _cancel(CustomerReservation reservation) async {
    if (_cancellingId != null || _loading || _ownerLost) return;
    setState(() => _cancellingId = reservation.id);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Rezervasyonu iptal et?'),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${reservation.venueName} · ${reservation.sectionName}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              BookingLine(
                Icons.event_outlined,
                _interval(context, reservation),
              ),
              const SizedBox(height: 8),
              const Text('Onayladığında bu rezervasyon iptal edilecek.'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('İptali onayla'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || _ownerLost) return;

      final result = await widget.repository.cancelMyReservation(
        widget.ownerId,
        reservation.id,
      );
      if (!mounted || _ownerLost) return;
      _evaluatedAt = result.evaluatedAt;
      final status = result.status;
      if (status == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bu rezervasyonun iptal süresi doldu.')),
        );
        return;
      }

      _items = [
        for (final item in _items)
          if (item.id == reservation.id)
            CustomerReservation.withCancellation(item, status)
          else
            item,
      ];
    } catch (_) {
      if (mounted && !_ownerLost) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('İptal sonucu doğrulanamadı.'),
            action: SnackBarAction(
              label: 'Listeyi yenile',
              onPressed: () => unawaited(_load(reset: true)),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _cancellingId = null);
    }
  }

  void _openReviewStatus(CustomerReservation reservation) {
    if (_ownerLost || _cancellingId != null) return;
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => CustomerReservationReviewScreen(
            session: widget.session,
            ownerId: widget.ownerId,
            reservation: reservation,
            repository: widget.repository,
          ),
        ),
      ),
    );
  }

  Future<void> _openCancellationDetails(CustomerReservation reservation) async {
    if (_ownerLost || _cancellingId != null) return;

    final session = widget.session;
    final repository = widget.repository;
    final ownerId = widget.ownerId;
    Future<CustomerVenueCancellation> readDetails() =>
        repository.getVenueCancellation(ownerId, reservation.id);
    Future<CustomerVenueCancellation>? details;
    await showDialog<void>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: session,
        builder: (context, _) => StatefulBuilder(
          builder: (context, refresh) => AlertDialog(
            scrollable: true,
            title: const Text('İptal ayrıntısı'),
            content: !mounted || _ownerLost || session.signedInUserId != ownerId
                ? const Text('Oturum değişti. Rezervasyonlarını yeniden aç.')
                : FutureBuilder<CustomerVenueCancellation>(
                    future: details ??= readDetails(),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const BookingLoading(
                          'İptal ayrıntıları yükleniyor…',
                        );
                      }
                      final cancellation = snapshot.data;
                      if (cancellation == null) {
                        return BookingNotice(
                          'İptal ayrıntısı alınamadı.',
                          onRetry: () => refresh(() => details = readDetails()),
                        );
                      }
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${reservation.venueName} · ${reservation.sectionName}',
                          ),
                          const SizedBox(height: 12),
                          const Text('İşletme tarafından iptal edildi'),
                          if (cancellation.exceptional)
                            const Text('İstisnai hizmet verememe'),
                          if (cancellation.cancelledAt case final instant?)
                            Text(
                              'İptal zamanı ${formatVenueDateTime(context, instant.add(const Duration(hours: 3)))}',
                            ),
                          const SizedBox(height: 12),
                          if (cancellation.reason case final reason?) ...[
                            const Text('İptal gerekçesi'),
                            Text(reason),
                          ] else
                            const Text(
                              'Bu kayıt için iptal gerekçesi bulunmuyor.',
                            ),
                        ],
                      );
                    },
                  ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Kapat'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Rezervasyonlarım'),
        actions: [
          IconButton(
            tooltip: 'Listeyi yenile',
            onPressed: _ownerLost || _loading || _cancellingId != null
                ? null
                : () => _load(reset: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: _ownerLost
            ? const Center(
                child: Text('Oturum değişti. Rezervasyonlarını yeniden aç.'),
              )
            : RefreshIndicator(
                onRefresh: () => _load(reset: true),
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(16),
                  itemCount: _items.length + 1,
                  itemBuilder: (context, index) {
                    if (index < _items.length) {
                      final item = _items[index];
                      final evaluatedAt = _evaluatedAt;
                      return _ReservationCard(
                        reservation: item,
                        cancelling: _cancellingId == item.id,
                        onOpenReviewStatus: _cancellingId == null
                            ? () => _openReviewStatus(item)
                            : null,
                        onOpenCancellationDetails:
                            item.status == BookingStatus.cancelledByVenue
                            ? () => _openCancellationDetails(item)
                            : null,
                        showCancel:
                            evaluatedAt != null &&
                            item.canCancelAt(evaluatedAt),
                        onCancel: _loading || _cancellingId != null
                            ? null
                            : () => _cancel(item),
                      );
                    }
                    if (_loading) {
                      return const BookingLoading('Rezervasyonlar yükleniyor…');
                    }
                    if (_failed) {
                      return BookingNotice(
                        'Rezervasyonlar alınamadı.',
                        onRetry: () => _load(reset: _retryFromStart),
                      );
                    }
                    if (_items.isEmpty) {
                      return BookingPanel(
                        children: [
                          const SizedBox(height: 12),
                          const Center(
                            child: CircleAvatar(
                              radius: 28,
                              backgroundColor: CelebrationTheme.peach,
                              foregroundColor: CelebrationTheme.berry,
                              child: Icon(
                                Icons.calendar_today_outlined,
                                size: 26,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Henüz rezervasyonun yok.',
                            textAlign: TextAlign.center,
                            style: CelebrationTheme.heading.copyWith(
                              fontSize: 23,
                              letterSpacing: -.6,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Bir mekân ayırdığında tarihini, ücretini ve rezervasyon durumunu burada görebilirsin.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: CelebrationTheme.muted),
                          ),
                          const SizedBox(height: 20),
                          FilledButton(
                            onPressed: () =>
                                Navigator.of(context)
                                    .popUntil((route) => route.isFirst),
                            child: const Text('Mekânlara göz at'),
                          ),
                        ],
                      );
                    }
                    if (_hasMore) {
                      return OutlinedButton(
                        onPressed: () => _load(reset: false),
                        child: const Text('Daha fazla göster'),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),
              ),
      ),
    );
  }
}

class _ReservationCard extends StatelessWidget {
  const _ReservationCard({
    required this.reservation,
    required this.cancelling,
    required this.showCancel,
    required this.onCancel,
    required this.onOpenCancellationDetails,
    required this.onOpenReviewStatus,
  });

  final CustomerReservation reservation;
  final bool cancelling;
  final bool showCancel;
  final VoidCallback? onCancel;
  final VoidCallback? onOpenCancellationDetails;
  final VoidCallback? onOpenReviewStatus;

  @override
  Widget build(BuildContext context) {
    final type = Theme.of(context).textTheme;
    final cancelled = reservation.status != BookingStatus.confirmed;
    final past = reservation.timePhase == ReservationTimePhase.past;
    final tone = cancelled
        ? CelebrationTheme.berry
        : past
        ? CelebrationTheme.muted
        : CelebrationTheme.sage;
    final status = switch (reservation.status) {
      BookingStatus.cancelledByCustomer => 'Müşteri tarafından iptal edildi',
      BookingStatus.cancelledByVenue => 'İşletme tarafından iptal edildi',
      BookingStatus.confirmed => switch (reservation.timePhase) {
        ReservationTimePhase.upcoming => 'Kesinleşti',
        ReservationTimePhase.ongoing => 'Devam ediyor',
        ReservationTimePhase.past => 'Geçmiş rezervasyon',
        ReservationTimePhase.cancelled => 'İptal edildi',
      },
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: BookingPanel(
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              Semantics(
                liveRegion: true,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: tone.withValues(alpha: .09),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          cancelled
                              ? Icons.cancel_outlined
                              : past
                              ? Icons.history_rounded
                              : Icons.check_circle_outline_rounded,
                          color: tone,
                          size: 16,
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            status,
                            style: type.labelMedium?.copyWith(
                              color: tone,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Text(
                formatVenuePrice(context, reservation.totalKurus),
                style: type.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: CelebrationTheme.ink,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            reservation.venueName,
            style: CelebrationTheme.heading.copyWith(
              fontSize: 25,
              letterSpacing: -.6,
            ),
          ),
          const SizedBox(height: 6),
          BookingLine(
            Icons.groups_outlined,
            '${reservation.sectionName} · ${reservation.peopleCount} kişi',
          ),
          BookingLine(
            Icons.event_outlined,
            _interval(context, reservation),
            tone: CelebrationTheme.ink,
            strong: true,
          ),
          if (!cancelled &&
              reservation.timePhase == ReservationTimePhase.upcoming)
            BookingLine(
              Icons.schedule_rounded,
              showCancel
                  ? 'İptal için son saat ${formatVenueDateTime(context, reservation.cancellationDeadline.add(const Duration(hours: 3)))}'
                  : 'İptal süresi doldu.',
              tone: CelebrationTheme.amber,
            ),
          const Divider(height: 22),
          SelectableText(
            'Rezervasyon kimliği ${reservation.id}',
            style: type.bodySmall?.copyWith(color: CelebrationTheme.muted),
          ),
          const SizedBox(height: 6),
          TextButton.icon(
            onPressed: onOpenReviewStatus,
            icon: const Icon(Icons.star_outline_rounded, size: 20),
            label: const Text(
              'Değerlendirme durumu',
              textAlign: TextAlign.center,
            ),
          ),
          if (onOpenCancellationDetails != null)
            OutlinedButton(
              onPressed: onOpenCancellationDetails,
              child: const Text(
                'İptal ayrıntısını gör',
                textAlign: TextAlign.center,
              ),
            ),
          if (showCancel)
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: CelebrationTheme.muted,
                side: const BorderSide(color: CelebrationTheme.line),
              ),
              onPressed: onCancel,
              child: Text(
                cancelling ? 'İptal ediliyor…' : 'Rezervasyonu iptal et',
                textAlign: TextAlign.center,
              ),
            ),
        ],
      ),
    );
  }
}

String _interval(BuildContext context, CustomerReservation reservation) {
  const offset = Duration(hours: 3);
  final start = reservation.startsAt.add(offset);
  final end = reservation.endsAt.add(offset);
  final locale = MaterialLocalizations.of(context);
  if (!DateUtils.isSameDay(start, end)) {
    return '${formatVenueDateTime(context, start)} – ${formatVenueDateTime(context, end)}';
  }
  String time(DateTime value) => locale.formatTimeOfDay(
    TimeOfDay.fromDateTime(value),
    alwaysUse24HourFormat: true,
  );
  return '${locale.formatFullDate(start)}\n${time(start)} – ${time(end)}';
}
