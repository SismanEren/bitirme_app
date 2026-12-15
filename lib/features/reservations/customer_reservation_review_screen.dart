import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../design/booking_components.dart';
import '../../design/celebration_theme.dart';
import '../../design/feedback_components.dart';
import '../auth/auth_session_controller.dart';
import '../venues/venue_format.dart';
import 'data/customer_reservation.dart';
import 'data/reservation_review_status.dart';
import 'data/reservation_rpc_repository.dart';

class CustomerReservationReviewScreen extends StatefulWidget {
  const CustomerReservationReviewScreen({
    super.key,
    required this.session,
    required this.ownerId,
    required this.reservation,
    required this.repository,
  });

  final AuthSessionController session;
  final String ownerId;
  final CustomerReservation reservation;
  final ReservationRpcRepository repository;

  @override
  State<CustomerReservationReviewScreen> createState() =>
      _CustomerReservationReviewScreenState();
}

class _CustomerReservationReviewScreenState
    extends State<CustomerReservationReviewScreen> {
  final _comment = TextEditingController();
  ReservationReviewDetails? _details;
  int? _rating;
  bool _ownerLost = false;
  bool _loading = false;
  bool _submitting = false;
  bool _mustRefresh = false;
  bool _retrySameDraft = false;
  String? _notice;
  String? _pendingDeleteId;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_trackOwner);
    _ownerLost = widget.session.signedInUserId != widget.ownerId;
    unawaited(_loadStatus());
  }

  void _trackOwner() {
    if (_ownerLost || widget.session.signedInUserId == widget.ownerId) return;
    setState(() {
      _ownerLost = true;
      _details = null;
      _notice = null;
      _pendingDeleteId = null;
      _clearDraft();
    });
  }

  @override
  void dispose() {
    widget.session.removeListener(_trackOwner);
    _comment.dispose();
    super.dispose();
  }

  void _clearDraft() {
    _rating = null;
    _comment.clear();
    _mustRefresh = false;
    _retrySameDraft = false;
  }

  Future<void> _loadStatus() async {
    if (_ownerLost || _loading || _submitting) return;
    setState(() {
      _loading = true;
      _notice = null;
    });
    try {
      final details = await widget.repository.getReviewStatus(
        widget.ownerId,
        widget.reservation.id,
      );
      if (!mounted || _ownerLost) return;
      setState(() {
        _details = details;
        _mustRefresh = false;
        if (details.status != ReservationReviewStatus.eligible) {
          _clearDraft();
        } else if (_retrySameDraft) {
          _notice = 'Henüz kayıt görünmüyor. Aynı puan ve yorumla tekrar deneyebilirsin.';
        }
        if (_pendingDeleteId case final id?) {
          if (details.activeReview?.id == id) {
            _notice =
                'Değerlendirme hâlâ görünüyor. Silmeyi tekrar deneyebilirsin.';
          } else {
            _pendingDeleteId = null;
            _notice = 'Değerlendirme silindi.';
          }
        }
      });
    } catch (error) {
      if (!mounted || _ownerLost) return;
      setState(() {
        _details = null;
        _notice =
            error is PostgrestException &&
                error.message == 'RESERVATION_NOT_ACCESSIBLE'
            ? 'Bu rezervasyona erişilemiyor.'
            : 'Değerlendirme durumu alınamadı.';
      });
    } finally {
      if (mounted && !_ownerLost) setState(() => _loading = false);
    }
  }

  Future<void> _submit() async {
    final rating = _rating;
    if (rating == null ||
        _ownerLost ||
        _loading ||
        _submitting ||
        _mustRefresh ||
        _details?.status != ReservationReviewStatus.eligible) {
      return;
    }

    final comment = _comment.text.trim();
    if (comment.runes.length > 1000) {
      setState(() => _notice = 'Yorum en fazla 1000 karakter olabilir.');
      return;
    }

    setState(() {
      _submitting = true;
      _notice = null;
    });
    try {
      final details = await widget.repository.submitReview(
        widget.ownerId,
        widget.reservation.id,
        rating: rating,
        comment: comment.isEmpty ? null : comment,
      );
      if (!mounted || _ownerLost) return;
      setState(() {
        _details = details;
        _notice = 'Değerlendirme kaydedildi.';
        _clearDraft();
      });
    } catch (error) {
      if (!mounted || _ownerLost) return;
      final code = error is PostgrestException ? error.message : null;
      setState(() {
        _notice = switch (code) {
          'INVALID_REVIEW_RATING' => '1 ile 5 arasında bir puan seç.',
          'REVIEW_COMMENT_TOO_LONG' => 'Yorum en fazla 1000 karakter olabilir.',
          'REVIEW_PROFILE_REQUIRED' =>
            'Önce Profilim ekranında adını ve soyadını tamamla.',
          _ => null,
        };
        if (_notice != null) {
          _retrySameDraft = false;
          return;
        }

        _mustRefresh = true;
        _retrySameDraft = true;
        _notice = switch (code) {
          'RESERVATION_NOT_ACCESSIBLE' => 'Bu rezervasyona erişilemiyor.',
          'RESERVATION_CANCELLED' =>
            'İptal edilen rezervasyonlar değerlendirilemez.',
          'RESERVATION_NOT_ENDED' =>
            'Etkinlik bittikten sonra değerlendirme yapabilirsin.',
          'REVIEW_RIGHT_USED' || 'REVIEW_IMMUTABLE' =>
            'Bu rezervasyonun değerlendirme hakkı kullanıldı.',
          'ACTIVE_VENUE_REVIEW_EXISTS' =>
            'Bu mekânda zaten bir değerlendirmen var.',
          'OWN_VENUE_REVIEW_FORBIDDEN' =>
            'Yetkili olduğun mekâna değerlendirme yazamazsın.',
          _ => 'Gönderim sonucu doğrulanamadı. Durumu yenile.',
        };
      });
    } finally {
      if (mounted && !_ownerLost) setState(() => _submitting = false);
    }
  }

  Future<void> _confirmDelete(String reviewId) async {
    if (_ownerLost ||
        _loading ||
        _submitting ||
        _mustRefresh ||
        (_pendingDeleteId != null && _pendingDeleteId != reviewId)) {
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Değerlendirme silinsin mi?'),
        content: const Text(
          'Puan ve yorum kaldırılacak. Bu rezervasyonun değerlendirme hakkı kullanılmış olarak kalacak.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Değerlendirmeyi sil'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        _ownerLost ||
        _loading ||
        _submitting ||
        _details?.activeReview?.id != reviewId) {
      return;
    }

    setState(() {
      _submitting = true;
      _notice = null;
      _pendingDeleteId = reviewId;
    });
    try {
      await widget.repository.deleteReview(widget.ownerId, reviewId);
      if (!mounted || _ownerLost) return;
      setState(() => _details = null);
    } catch (_) {
      if (!mounted || _ownerLost) return;
      setState(() {
        _mustRefresh = true;
        _notice = 'Silme sonucu doğrulanamadı. Durumu yenile.';
      });
      return;
    } finally {
      if (mounted && !_ownerLost) setState(() => _submitting = false);
    }
    await _loadStatus();
  }

  String _statusMessage(ReservationReviewStatus status) => switch (status) {
    ReservationReviewStatus.eligible => 'Bu rezervasyon değerlendirmeye uygun.',
    ReservationReviewStatus.cancelled =>
      'İptal edilen rezervasyonlar değerlendirilemez.',
    ReservationReviewStatus.notEnded =>
      'Etkinlik bittikten sonra değerlendirme yapabilirsin.',
    ReservationReviewStatus.rightUsed =>
      'Bu rezervasyonun değerlendirme hakkı kullanıldı.',
    ReservationReviewStatus.activeVenueReviewExists =>
      'Bu mekânda zaten bir değerlendirmen var.',
    ReservationReviewStatus.ownVenueForbidden =>
      'Yetkili olduğun mekâna değerlendirme yazamazsın.',
  };

  @override
  Widget build(BuildContext context) {
    final reservation = widget.reservation;
    final details = _details;
    final canEdit = !_submitting && !_retrySameDraft;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Değerlendirme durumu',
          maxLines: 2,
          style: TextStyle(fontSize: 19),
        ),
        actions: [
          IconButton(
            tooltip: 'Durumu yenile',
            onPressed: _ownerLost || _loading || _submitting
                ? null
                : _loadStatus,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: _ownerLost
            ? const Center(
                child: Text('Oturum değişti. Rezervasyonlarını yeniden aç.'),
              )
            : ListView(
                padding: const EdgeInsets.all(16),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  Text(
                    reservation.venueName,
                    style: CelebrationTheme.heading.copyWith(fontSize: 26),
                  ),
                  const SizedBox(height: 6),
                  Text(reservation.sectionName),
                  BookingLine(
                    Icons.event_outlined,
                    formatVenueDateTime(
                      context,
                      reservation.startsAt.add(const Duration(hours: 3)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_loading || _submitting)
                    BookingLoading(
                      _loading
                          ? 'Değerlendirme yükleniyor…'
                          : 'Değerlendirme güncelleniyor…',
                    ),
                  if (_notice case final message?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Semantics(
                        liveRegion: true,
                        child: BookingLine(
                          Icons.info_outline,
                          message,
                          tone: CelebrationTheme.ink,
                          strong: true,
                        ),
                      ),
                    ),
                  if (!_loading && details != null)
                    BookingPanel(
                      children: [
                        if (details.activeReview case final review?) ...[
                          Text(
                            details.isThisReservationReviewed
                                ? 'Değerlendirmen'
                                : 'Bu mekândaki değerlendirmen',
                            style: CelebrationTheme.heading.copyWith(
                              fontSize: 22,
                              letterSpacing: -.6,
                            ),
                          ),
                          const SizedBox(height: 8),
                          BookingLine(
                            Icons.star_rounded,
                            'Puanın ${review.rating}/5',
                            tone: CelebrationTheme.amber,
                            strong: true,
                          ),
                          if (review.comment case final comment?)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(comment),
                            ),
                          TextButton(
                            onPressed: _submitting || _mustRefresh
                                ? null
                                : () => _confirmDelete(review.id),
                            child: const Text('Değerlendirmeyi sil'),
                          ),
                          if (!details.isThisReservationReviewed)
                            const Divider(),
                        ],
                        if (!details.isThisReservationReviewed)
                          BookingLine(
                            details.status == ReservationReviewStatus.eligible
                                ? Icons.check_circle_outline
                                : Icons.info_outline,
                            _statusMessage(details.status),
                            tone:
                                details.status ==
                                    ReservationReviewStatus.eligible
                                ? CelebrationTheme.sage
                                : CelebrationTheme.ink,
                          ),
                        if (details.status ==
                            ReservationReviewStatus.eligible) ...[
                          const SizedBox(height: 12),
                          Text(
                            'Puan seç',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 5,
                            children: [
                              for (var score = 1; score <= 5; score++)
                                ChoiceChip(
                                  showCheckmark: false,
                                  selectedColor: CelebrationTheme.berry,
                                  labelStyle: TextStyle(
                                    color: _rating == score
                                        ? Colors.white
                                        : CelebrationTheme.ink,
                                  ),
                                  labelPadding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  label: Text('$score'),
                                  selected: score == _rating,
                                  onSelected: canEdit
                                      ? (selected) => setState(() {
                                          _rating = selected ? score : null;
                                        })
                                      : null,
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _comment,
                            readOnly: !canEdit,
                            minLines: 2,
                            maxLines: 5,
                            decoration: const InputDecoration(
                              labelText: 'Yorum (isteğe bağlı)',
                              alignLabelWithHint: true,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const BookingLine(
                            Icons.public_rounded,
                            'Puanın ve varsa yorumun herkese açık yayımlanmak üzere kaydedilir.',
                          ),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed:
                                _rating == null || _submitting || _mustRefresh
                                ? null
                                : _submit,
                            child: Text(
                              _retrySameDraft
                                  ? 'Aynı değerlendirmeyi tekrar gönder'
                                  : 'Değerlendirmeyi gönder',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      ],
                    ),
                ],
              ),
      ),
    );
  }
}
