import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../design/booking_components.dart';
import '../../design/celebration_theme.dart';
import '../../design/feedback_components.dart';
import 'operation_components.dart';
import '../auth/auth_session_controller.dart';
import '../venues/venue_format.dart';
import 'data/reservation_operation.dart';
import 'data/reservation_quote.dart';
import 'quote_approval.dart';
import 'reservation_confirmation_coordinator.dart';

class ReservationCheckoutScreen extends StatefulWidget {
  const ReservationCheckoutScreen({
    super.key,
    required this.session,
    required this.coordinator,
    required this.ownerId,
    this.loadQuote,
    this.onOpenReservations,
    this.previewAction,
    this.previousTotalKurus,
    this.onConfirmed,
  });

  final AuthSessionController session;
  final ReservationConfirmationCoordinator coordinator;
  final String ownerId;
  final Future<ReservationQuote> Function()? loadQuote;
  final int? previousTotalKurus;
  final VoidCallback? onConfirmed;
  final VoidCallback? onOpenReservations;
  final Widget? previewAction;

  @override
  State<ReservationCheckoutScreen> createState() =>
      _ReservationCheckoutScreenState();
}

class _ReservationCheckoutScreenState extends State<ReservationCheckoutScreen> {
  Future<ReservationQuote>? _quote;
  Future<List<PendingReservationConfirmation>>? _pending;
  ReservationConfirmationUpdate? _update;
  bool _ownerLost = false;
  String? _progress;
  bool get _busy => _progress != null;
  String? _failedRequestId;
  bool _submitted = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_trackOwner);
    _ownerLost = widget.session.signedInUserId != widget.ownerId;
    if (_ownerLost) return;
    if (widget.loadQuote case final load?) {
      _quote = load();
    } else {
      _pending = widget.coordinator.listPending();
    }
  }

  void _trackOwner() {
    if (_ownerLost || widget.session.signedInUserId == widget.ownerId) return;
    setState(() {
      _ownerLost = true;
      _quote = null;
      _pending = null;
      _update = null;
    });
  }

  @override
  void dispose() {
    widget.session.removeListener(_trackOwner);
    super.dispose();
  }

  Future<void> _readResult(
    Future<ReservationConfirmationUpdate> Function() action, {
    String? requestId,
    String progress = 'Sonuç sorgulanıyor…',
  }) async {
    if (_busy || _ownerLost) return;
    setState(() {
      _progress = progress;
      _failedRequestId = null;
      _message = null;
    });
    try {
      final update = await action();
      if (mounted && !_ownerLost) _update = update;
    } catch (_) {
      if (mounted && !_ownerLost) {
        _failedRequestId = requestId;
        _message = requestId == null
            ? 'Sonuç alınamadı. Yeni bir istek göndermeden önce Hesabım üzerinden İşlemlerim’e bak.'
            : 'Sonuç alınamadı. Bağlantını kontrol edip tekrar sorgula.';
      }
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  Future<void> _submit(
    ReservationQuote quote,
    int acceptedKurus,
    bool cancellationAccepted,
  ) async {
    if (_submitted ||
        _ownerLost ||
        _busy ||
        acceptedKurus != quote.totalKurus ||
        (quote.requiresNoCancellationAcknowledgement &&
            !cancellationAccepted)) {
      return;
    }
    _submitted = true;
    await _readResult(
      () => widget.coordinator.submit(
        quote.id,
        acknowledgeNoCustomerCancellation: cancellationAccepted,
      ),
      progress: 'Rezervasyon onaylanıyor…',
    );
  }

  Future<void> _finish(ReservationConfirmationUpdate update) async {
    if (_busy || _ownerLost) return;
    setState(() {
      _progress = 'İşlem kapatılıyor…';
      _message = null;
    });
    try {
      await widget.coordinator.markPresented(update);
      if (!mounted || _ownerLost) return;
      if (_quote != null) {
        if (widget.onConfirmed != null &&
            update.result.reservationStatus == BookingStatus.confirmed) {
          widget.onConfirmed!();
        } else {
          Navigator.of(context).pop();
        }
      } else {
        _update = null;
        _pending = widget.coordinator.listPending();
      }
    } catch (_) {
      if (mounted && !_ownerLost) {
        _message = 'İşlem kaydı kapatılamadı. Tekrar dene.';
      }
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  void _check(String id) {
    _readResult(() => widget.coordinator.check(id), requestId: id);
  }

  void _reloadOperations() {
    if (_busy || _ownerLost) return;
    setState(() {
      _message = null;
      _failedRequestId = null;
      _update = null;
      _pending = widget.coordinator.listPending();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.loadQuote == null
            ? 'Rezervasyon işlemlerim'
            : 'Rezervasyon onay özeti',
      ),
    ),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [_content()],
      ),
    ),
  );

  Widget _content() {
    if (_ownerLost) {
      return const BookingNotice(
        'Oturum değişti. Rezervasyon işlemini yeniden aç.',
      );
    }
    if (_progress case final progress?) return BookingLoading(progress);
    final update = _update;
    if (_message != null && (_failedRequestId != null || update == null)) {
      final id = _failedRequestId;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BookingNotice(
            _message!,
            onRetry: id == null ? null : () => _check(id),
            actionLabel: 'Sonucu sorgula',
          ),
          if (_quote == null)
            TextButton(
              onPressed: _reloadOperations,
              child: const Text('İşlemlere dön'),
            )
          else if (id == null)
            TextButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Text('Geri dön'),
            ),
        ],
      );
    }
    if (update != null) {
      final id = update.entry.requestId;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_message case final message?) ...[
            BookingNotice(message),
            const SizedBox(height: 12),
          ],
          OperationOutcome(
            result: update.result,
            onCheck: () => _check(id),
            onRetry: () => _readResult(
              () => widget.coordinator.retry(id),
              requestId: id,
              progress: 'İşlem tekrar deneniyor…',
            ),
            onFinish: () => _finish(update),
          ),
          if (_quote == null &&
              update.result.state == ReservationOperationState.unknown)
            TextButton(
              onPressed: _reloadOperations,
              child: const Text('İşlemlere dön'),
            ),
        ],
      );
    }
    if (_quote case final quote?) {
      return FutureBuilder<ReservationQuote>(
        future: quote,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const BookingLoading('Rezervasyon özeti hazırlanıyor…');
          }
          if (snapshot.data case final data?) {
            return _quoteDetails(context, data);
          }
          if (snapshot.error case PostgrestException(
            message: 'meal_package_not_available' ||
                'extra_service_not_available',
          )) {
            return BookingNotice(
              'Seçtiğin hizmetlerden biri artık bu saat için sunulmuyor. Güncel seçenekleri ve toplamı kontrol et.',
              actionLabel: 'Seçime dön',
              onRetry: () => Navigator.of(context).maybePop(),
            );
          }
          return BookingNotice(_quoteError(snapshot.error));
        },
      );
    }
    return FutureBuilder<List<PendingReservationConfirmation>>(
      future: _pending,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const BookingLoading('İşlemler yükleniyor…');
        }
        final entries = snapshot.data;
        if (entries == null) {
          return BookingNotice(
            'İşlemler alınamadı.',
            onRetry: _reloadOperations,
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PendingOperations(
              entries: entries,
              onCheck: _check,
              onOpenReservations: widget.onOpenReservations,
            ),
            if (widget.previewAction case final action?) ...[
              const SizedBox(height: 12),
              action,
            ],
          ],
        );
      },
    );
  }

  Widget _quoteDetails(BuildContext context, ReservationQuote quote) {
    String date(DateTime instant) => formatVenueDateTime(
      context,
      instant.toUtc().add(const Duration(hours: 3)),
    );
    String price(int kurus) => formatVenuePrice(context, kurus);
    final previous = widget.previousTotalKurus;
    final type = Theme.of(context).textTheme;
    final canCancel = !quote.requiresNoCancellationAcknowledgement;
    String lineDetail(QuotePriceItem item) {
      if (item.kind == QuotePriceKind.sectionHour) {
        final start = item.startsAt!.toUtc().add(const Duration(hours: 3));
        final end = item.endsAt!.toUtc().add(const Duration(hours: 3));
        String hour(DateTime t) => MaterialLocalizations.of(context)
            .formatTimeOfDay(
              TimeOfDay.fromDateTime(t),
              alwaysUse24HourFormat: true,
            );
        return DateUtils.isSameDay(start, end)
            ? '${hour(start)} – ${hour(end)}'
            : '${date(item.startsAt!)} – ${date(item.endsAt!)}';
      }
      if (item.kind == QuotePriceKind.foodPackage) {
        return '${item.quantity} kişi × ${price(item.unitPriceKurus)}';
      }
      return item.description ?? '';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          quote.venueName,
          style: CelebrationTheme.heading.copyWith(fontSize: 26),
        ),
        const SizedBox(height: 6),
        BookingLine(
          Icons.people_outline,
          '${quote.sectionName} · ${quote.peopleCount} kişi',
        ),
        BookingLine(
          Icons.calendar_today_outlined,
          '${date(quote.startsAt)} – ${date(quote.endsAt)}',
          tone: CelebrationTheme.ink,
        ),
        const SizedBox(height: 14),
        BookingPanel(
          children: [
            Text('Ücret ayrıntıları', style: type.titleMedium),
            for (final item in quote.priceItems)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 3,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.name, style: type.titleSmall),
                          if (lineDetail(item) case final detail
                              when detail.isNotEmpty)
                            Text(detail, style: type.bodySmall),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: Text(
                        price(item.totalKurus),
                        textAlign: TextAlign.end,
                        style: type.titleSmall,
                      ),
                    ),
                  ],
                ),
              ),
            const Divider(height: 24),
            BookingTotal(price(quote.totalKurus)),
          ],
        ),
        const SizedBox(height: 12),
        BookingPanel(
          children: [
            Text('Rezervasyon iletişimi', style: type.titleMedium),
            BookingLine(
              Icons.person_outline,
              '${quote.contact.firstName} ${quote.contact.lastName}',
            ),
            BookingLine(Icons.phone_outlined, quote.contact.phone),
          ],
        ),
        const SizedBox(height: 12),
        BookingPanel(
          tinted: true,
          children: [
            BookingLine(
              Icons.event_busy_outlined,
              canCancel
                  ? 'İptal için son saat ${date(quote.cancelUntil)}'
                  : 'Bu rezervasyonu kesinleştirdikten sonra iptal edemezsin.',
              tone: CelebrationTheme.ink,
              strong: true,
            ),
            BookingLine(
              Icons.timer_outlined,
              'Özet geçerliliği ${date(quote.validUntil)}',
              tone: CelebrationTheme.ink,
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (!_submitted) ...[
          QuoteApproval(
            key: ValueKey(quote.id),
            previousKurus: previous,
            totalKurus: quote.totalKurus,
            cannotCancel: quote.requiresNoCancellationAcknowledgement,
            onConfirm: (amount, accepted) => _submit(quote, amount, accepted),
          ),
          if (previous != null && previous != quote.totalKurus)
            TextButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Text('Seçime dön'),
            ),
        ],
      ],
    );
  }

  String _quoteError(Object? error) => switch (error) {
    PostgrestException(message: 'verified_phone_required') =>
      'Rezervasyon için telefonunun doğrulanmış olması gerekiyor.',
    PostgrestException(message: 'profile_incomplete') =>
      'Rezervasyon için profilini tamamla.',
    PostgrestException(message: 'selection_not_available') =>
      'Seçtiğin bölüm ve saat artık uygun değil.',
    _ => 'Rezervasyon özeti alınamadı. Seçime dönüp tekrar dene.',
  };
}
