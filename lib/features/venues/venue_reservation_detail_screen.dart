import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../design/booking_components.dart';
import '../../design/celebration_theme.dart';
import '../../design/feedback_components.dart';
import '../auth/auth_session_controller.dart';
import 'data/venue_calendar_repository.dart';
import 'data/venue_reservation_detail.dart';
import 'venue_format.dart';

class VenueReservationDetailScreen extends StatefulWidget {
  const VenueReservationDetailScreen({
    super.key,
    required this.session,
    required this.ownerId,
    required this.reservationId,
    this.preview = false,
    required this.repository,
  });

  final bool preview;
  final AuthSessionController session;
  final String ownerId;
  final String reservationId;
  final VenueCalendarRepository repository;

  @override
  State<VenueReservationDetailScreen> createState() =>
      _VenueReservationDetailScreenState();
}

class _VenueReservationDetailScreenState
    extends State<VenueReservationDetailScreen> {
  late bool _ownerLost;
  late Future<VenueReservationDetail> _detail;
  bool _cancelling = false;
  bool _dialogOpen = false;

  @override
  void initState() {
    super.initState();
    _ownerLost = widget.session.signedInUserId != widget.ownerId;
    widget.session.addListener(_trackOwner);
    if (!_ownerLost) _detail = _read();
  }

  @override
  void dispose() {
    widget.session.removeListener(_trackOwner);
    super.dispose();
  }

  void _trackOwner() {
    if (!_ownerLost && widget.session.signedInUserId != widget.ownerId) {
      setState(() => _ownerLost = true);
    }
  }

  Future<VenueReservationDetail> _read() => widget.repository
      .readReservationDetail(widget.ownerId, widget.reservationId);

  Future<void> _cancel(VenueCancellationMode mode) async {
    if (_ownerLost || _dialogOpen || _cancelling) return;
    _dialogOpen = true;
    final String? reason;
    try {
      reason = await showDialog<String>(
        context: context,
        builder: (_) => _VenueCancellationDialog(mode: mode),
      );
    } finally {
      _dialogOpen = false;
    }
    if (reason == null || !mounted || _ownerLost) return;
    setState(() => _cancelling = true);
    var message = 'Rezervasyon iptal edildi.';
    try {
      await widget.repository.cancelVenueReservation(
        widget.ownerId,
        widget.reservationId,
        mode,
        reason,
      );
    } on PostgrestException catch (error) {
      message = switch (error.message) {
        'EVENT_ALREADY_STARTED' => 'Etkinlik başladı. İptal süresi kapalı.',
        'NORMAL_VENUE_CANCELLATION_WINDOW_CLOSED' ||
        'EXCEPTIONAL_VENUE_CANCELLATION_WINDOW_CLOSED' =>
          'İptal koşulu değişti. Güncel ayrıntıyı kontrol et.',
        'REASON_REQUIRED' => 'İptal gerekçesi gerekli.',
        'REASON_TOO_LONG' => 'İptal gerekçesi çok uzun.',
        'RESERVATION_NOT_ACCESSIBLE' => 'Bu rezervasyona erişilemiyor.',
        _ => 'İptal sonucu doğrulanamadı. Ayrıntı yenileniyor.',
      };
    } catch (_) {
      message = 'İptal sonucu doğrulanamadı. Ayrıntı yenileniyor.';
    }
    if (!mounted || _ownerLost) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
    setState(() {
      _cancelling = false;
      _detail = _read();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Rezervasyon ayrıntısı'),
      actions: [
        IconButton(
          tooltip: 'Yenile',
          onPressed: _ownerLost || _cancelling
              ? null
              : () => setState(() => _detail = _read()),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: _ownerLost
          ? const Center(
              child: Text('Oturum değişti. Rezervasyonu yeniden aç.'),
            )
          : FutureBuilder<VenueReservationDetail>(
              future: _detail,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(
                    child: BookingLoading('Rezervasyon yükleniyor…'),
                  );
                }
                final detail = snapshot.data;
                if (detail != null) {
                  return _DetailBody(
                    detail: detail,
                    preview: widget.preview,
                    onCancel: _cancelling ? null : _cancel,
                    cancelling: _cancelling,
                  );
                }
                if (snapshot.error case final PostgrestException error
                    when error.message == 'RESERVATION_NOT_ACCESSIBLE') {
                  return const CenteredNotice('Bu rezervasyona erişilemiyor.');
                }
                return CenteredNotice(
                  'Ayrıntılar alınamadı.',
                  onRetry: () => setState(() => _detail = _read()),
                );
              },
            ),
    ),
  );
}

class _DetailBody extends StatelessWidget {
  const _DetailBody({
    required this.detail,
    required this.preview,
    required this.onCancel,
    required this.cancelling,
  });

  final bool preview;
  final VenueReservationDetail detail;
  final ValueChanged<VenueCancellationMode>? onCancel;
  final bool cancelling;

  String _date(BuildContext context, DateTime time) =>
      formatVenueDateTime(context, time.add(const Duration(hours: 3)));

  @override
  Widget build(BuildContext context) {
    final reservation = detail.reservation;
    final theme = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (preview)
          const BookingLine(
            Icons.visibility_outlined,
            'Önizleme · Örnek rezervasyon',
            tone: CelebrationTheme.amber,
          ),
        Text(
          detail.venueName,
          style: CelebrationTheme.heading.copyWith(fontSize: 27),
        ),
        const SizedBox(height: 6),
        Text('${reservation.sectionName} · ${reservation.source.label}'),
        const SizedBox(height: 16),
        BookingPanel(
          children: [
            Text(
              reservation.statusLabel,
              style: theme.titleMedium?.copyWith(color: CelebrationTheme.ink),
            ),
            const SizedBox(height: 8),
            BookingLine(
              Icons.event_outlined,
              '${_date(context, reservation.startsAt)} – ${_date(context, reservation.endsAt)}',
              strong: true,
              tone: CelebrationTheme.ink,
            ),
            BookingLine(
              Icons.cleaning_services_outlined,
              'Temizlik bitişi ${_date(context, reservation.cleanupEndsAt)}',
            ),
            if (reservation.peopleCount case final count?)
              BookingLine(Icons.groups_outlined, '$count kişi'),
          ],
        ),
        if (detail.contact case final contact?) ...[
          const SizedBox(height: 16),
          BookingPanel(
            children: [
              Text('Rezervasyon iletişimi', style: theme.titleMedium),
              Text(contact.name),
              SelectableText(
                'Rezervasyonda kullanılan telefon ${contact.phone}',
              ),
              if (detail.currentPhone case final phone?)
                SelectableText('Güncel doğrulanmış telefon $phone'),
            ],
          ),
        ],
        if (reservation.totalKurus case final total?) ...[
          const SizedBox(height: 16),
          BookingPanel(
            children: [
              Text('Ücret', style: theme.titleMedium),
              for (final item in detail.priceItems)
                Text(
                  '${item.name} · ${item.quantity} adet · ${formatVenuePrice(context, item.totalKurus)}',
                ),
              const Divider(),
              BookingTotal(formatVenuePrice(context, total)),
            ],
          ),
        ],
        const SizedBox(height: 16),
        BookingPanel(
          children: [
            Text('İptal durumu', style: theme.titleMedium),
            const SizedBox(height: 8),
            if (preview)
              Text(
                'Olağan iptal süresi ${_date(context, detail.normalCancellationUntil)} tarih ve saatine kadar. Önizlemede iptal yapılamaz.',
              )
            else
              Text(switch (detail.cancellationMode) {
                VenueCancellationMode.normal =>
                  'Olağan iptal süresi ${_date(context, detail.normalCancellationUntil)} tarih ve saatine kadar.',
                VenueCancellationMode.exceptionalServiceUnavailable => 'Etkinlik başlayana kadar istisnai hizmet verememe koşulu geçerli.',
                null => 'Yeni iptal süresi kapalı.',
              }),
            if (detail.cancelledAt case final cancelledAt?)
              Text('İptal zamanı ${_date(context, cancelledAt)}'),
            if (detail.completedVenueCancellation case final mode?)
              Text(mode.label),
            if (detail.cancellationReason case final reason?)
              Text('İptal gerekçesi $reason'),
            const SizedBox(height: 6),
            if (detail.cancellationMode case final mode? when !preview)
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton(
                  onPressed: onCancel == null ? null : () => onCancel!(mode),
                  child: Text(
                    mode == VenueCancellationMode.normal
                        ? 'İşletme olarak iptal et'
                        : 'Hizmet verememe nedeniyle iptal et',
                  ),
                ),
              ),
            if (cancelling) const BookingLoading('İptal işlemi sürüyor…'),
          ],
        ),
      ],
    );
  }
}

class _VenueCancellationDialog extends StatefulWidget {
  const _VenueCancellationDialog({required this.mode});

  final VenueCancellationMode mode;

  @override
  State<_VenueCancellationDialog> createState() =>
      _VenueCancellationDialogState();
}

class _VenueCancellationDialogState extends State<_VenueCancellationDialog> {
  String _reason = '';

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.mode.label),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Etkinlik ve temizlik saatleri takvimde kapalı kalacak.'),
        TextField(
          decoration: const InputDecoration(labelText: 'İptal gerekçesi'),
          minLines: 2,
          maxLines: 4,
          maxLength: 500,
          onChanged: (value) => setState(() => _reason = value.trim()),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Vazgeç'),
      ),
      FilledButton(
        onPressed: _reason.isEmpty
            ? null
            : () => Navigator.pop(context, _reason),
        child: const Text('İptali onayla'),
      ),
    ],
  );
}
