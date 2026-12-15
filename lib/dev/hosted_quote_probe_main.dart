import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/auth/auth_session_controller.dart';
import '../features/auth/data/profile_repository.dart';
import '../features/auth/data/secure_session_storage.dart';
import '../features/reservations/data/reservation_journal.dart';
import '../features/reservations/data/reservation_operation.dart';
import '../features/reservations/data/reservation_quote.dart';
import '../features/reservations/data/reservation_rpc_repository.dart';
import '../features/reservations/reservation_confirmation_coordinator.dart';
import '../features/venues/data/venue_catalog_repository.dart';
import '../features/venues/venue_format.dart';

const _projectRef = 'zrujpncyhcijzmkdqylp';
const _projectUrl = 'https://$_projectRef.supabase.co';
const _fixtureEmail = 'bitirme-quote-probe@example.com';
const _fixturePhone = '+12025550142';
const _fixtureVenueId = '2668b5e3-8c2b-43be-9b7c-83b745123002';
const _fixtureSectionId = '4910d172-3d41-4cd0-9960-231045678003';
const _timeout = Duration(seconds: 15);
const _allowConfirmation = bool.fromEnvironment('QUOTE_PROBE_CONFIRM');

DateTime _istanbulTime(DateTime utc) =>
    utc.toUtc().add(const Duration(hours: 3));

void main() {
  if (!kDebugMode) throw UnsupportedError('Debug reservation quote probe only');
  runApp(
    const MaterialApp(
      locale: Locale('tr'),
      supportedLocales: [Locale('tr')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: _HostedQuoteProbe(),
    ),
  );
}

class _HostedQuoteProbe extends StatefulWidget {
  const _HostedQuoteProbe();

  @override
  State<_HostedQuoteProbe> createState() => _HostedQuoteProbeState();
}

class _HostedQuoteProbeState extends State<_HostedQuoteProbe> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _message;
  ReservationQuote? _quote;
  SupabaseClient? _client;
  AuthSessionController? _session;
  ReservationConfirmationCoordinator? _confirmation;
  final _journal = SqliteReservationJournal('hosted_quote_probe_operations.db');
  String? _requestId;
  ReservationConfirmationUpdate? _update;
  bool _acknowledged = false;
  bool _finished = false;

  @override
  void dispose() {
    _password.dispose();
    unawaited(_closeConfirmation());
    super.dispose();
  }

  Future<void> _closeConfirmation() async {
    final client = _client;
    if (client == null) return;
    _client = null;
    _confirmation?.dispose();
    _confirmation = null;
    _session?.dispose();
    _session = null;
    try {
      await _closeClient(client);
    } finally {
      await _journal.close();
    }
  }

  Future<void> _closeClient(SupabaseClient client) async {
    try {
      if (client.auth.currentSession != null) {
        await client.auth.signOut(scope: SignOutScope.local).timeout(_timeout);
      }
    } catch (_) {
      // This client keeps its session in memory.
    } finally {
      await client.dispose();
    }
  }

  Future<void> _loadQuote() async {
    if (_busy || _quote != null || _confirmation != null) return;
    const url = String.fromEnvironment('SUPABASE_URL');
    const key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
    const date = String.fromEnvironment('QUOTE_PROBE_DATE');
    if (url != _projectUrl ||
        !RegExp(r'^sb_publishable_[A-Za-z0-9_-]+$').hasMatch(key) ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date)) {
      setState(() => _message = 'Deneme projesinin bağlantı ayarları eksik.');
      return;
    }
    final password = _password.text;
    if (password.isEmpty) {
      setState(() => _message = 'Geçici test hesabının şifresini gir.');
      return;
    }
    _password.clear();
    setState(() {
      _message = null;
      _busy = true;
    });

    // This client keeps the disposable account separate from the app's secure session.
    final client = SupabaseClient(url, key);
    var retained = false;
    try {
      final auth = await client.auth
          .signInWithPassword(email: _fixtureEmail, password: password)
          .timeout(_timeout);
      final user = auth.user;
      if (user == null || user.email != _fixtureEmail || !mounted) {
        throw StateError('Expected the disposable account');
      }
      final booking = ReservationRpcRepository(client);
      if (_allowConfirmation) {
        final session = AuthSessionController(
          client.auth,
          SecureSessionStorage(projectRef: 'quote_probe_$_projectRef'),
        );
        _client = client;
        retained = true;
        _session = session;
        final confirmation = _confirmation = ReservationConfirmationCoordinator(
          _journal,
          booking,
          session: session,
        );
        final pending = await confirmation.listPending();
        if (!mounted) return;
        if (pending.isNotEmpty) {
          _requestId = pending.first.requestId;
          return;
        }
      }
      final profile = ProfileRepository(client);
      await profile.load(user.id).timeout(_timeout);
      await profile.save(user.id, 'Deneme', 'Kullanıcısı').timeout(_timeout);

      const peopleCount = 20;
      final catalog = VenueCatalogRepository(client);
      const filter = (
        peopleCount: peopleCount,
        eventTime: (date: date, startHour: 14, durationHours: 2),
        budget: null,
      );
      final candidates = await catalog
          .getVenueCandidates(_fixtureVenueId, filter)
          .timeout(_timeout);
      final candidate = candidates
          .where(
            (candidate) =>
                candidate.sectionId == _fixtureSectionId &&
                candidate.sectionPriceKurus != null,
          )
          .firstOrNull;
      if (candidate == null) {
        if (mounted) _message = 'Seçilen bölüm ve saat artık uygun değil.';
        return;
      }
      final quote = await booking.prepareQuote(
        user.id,
        ReservationQuoteRequest(
          sectionId: candidate.sectionId,
          startsAt: candidate.startsAt,
          endsAt: candidate.endsAt,
          peopleCount: peopleCount,
        ),
      );
      if (quote.contact.phone != _fixturePhone) {
        throw const FormatException('Unexpected fixture contact');
      }
      if (mounted) _quote = quote;
    } on AuthException {
      if (mounted) _message = 'Geçici test hesabıyla giriş yapılamadı.';
    } on PostgrestException catch (error) {
      if (mounted) {
        _message = switch (error.message) {
          'verified_phone_required' => 'Sunucu doğrulanmış telefon istiyor.',
          'selection_not_available' =>
            'Seçilen bölüm ve saat artık uygun değil.',
          _ => 'Sunucu özeti hazırlanamadı.',
        };
      }
    } catch (_) {
      if (mounted) {
        _message =
            'Sunucu özeti doğrulanamadı. Bağlantıyı kontrol edip tekrar dene.';
      }
    } finally {
      try {
        if (_client == client) {
          if (!mounted || (_quote == null && _requestId == null)) {
            await _closeConfirmation();
          }
        } else if (!retained) {
          await _closeClient(client);
        }
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Future<void> _runConfirmation() async {
    final confirmation = _confirmation;
    if (_busy || _finished || confirmation == null) return;
    final requestId = _requestId;
    final quote = _quote;
    if (requestId == null &&
        (quote == null ||
            (quote.requiresNoCancellationAcknowledgement && !_acknowledged))) {
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final update = requestId == null
          ? await confirmation.submit(
              quote!.id,
              acknowledgeNoCustomerCancellation: _acknowledged,
            )
          : await confirmation.check(requestId);
      if (!mounted) return;
      _requestId = update.entry.requestId;
      _update = update;
    } catch (_) {
      if (!mounted) return;
      _message =
          'Sonuç alınamadı. İşlem kaydı varsa yeniden sorgulayabilirsin.';
      try {
        final pending = await confirmation.listPending();
        if (mounted) _requestId ??= pending.firstOrNull?.requestId;
      } catch (_) {
        // Keep any request already shown so a later lookup uses the same ID.
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _finishConfirmation() async {
    final update = _update;
    final confirmation = _confirmation;
    if (_busy || _finished || update == null || confirmation == null) return;
    setState(() => _busy = true);
    try {
      await confirmation.markPresented(update);
      if (mounted) _finished = true;
      await _closeConfirmation();
    } catch (_) {
      if (mounted) {
        _message = 'İşlem kaydı kapatılamadı. Tekrar deneyebilirsin.';
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final quote = _quote;
    final result = _update?.result;
    return Scaffold(
      appBar: AppBar(title: const Text('Rezervasyon onay özeti')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              _allowConfirmation
                  ? 'Emülatör denemesi. Onay yalnız test projesinde rezervasyon oluşturur.'
                  : 'Emülatör denemesi. Rezervasyon oluşturulmaz.',
            ),
            const SizedBox(height: 16),
            if (quote == null && _requestId == null) ...[
              const Text(_fixtureEmail),
              TextField(
                controller: _password,
                enabled: !_busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'Geçici hesap şifresi',
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy ? null : _loadQuote,
                child: const Text('Sunucudan özet al'),
              ),
            ],
            if (quote != null) ...[
              Text(
                quote.venueName,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text('${quote.sectionName} · ${quote.peopleCount} kişi'),
              Text(
                'Başlangıç ${formatVenueDateTime(context, _istanbulTime(quote.startsAt))}',
              ),
              Text(
                'Bitiş ${formatVenueDateTime(context, _istanbulTime(quote.endsAt))}',
              ),
              const SizedBox(height: 12),
              for (final item in quote.priceItems)
                Text(
                  '${item.name}: ${formatVenuePrice(context, item.totalKurus)}',
                ),
              Text('Toplam ${formatVenuePrice(context, quote.totalKurus)}'),
              const SizedBox(height: 12),
              Text('${quote.contact.firstName} ${quote.contact.lastName}'),
              Text('${quote.contact.phone} (kurgusal)'),
              Text(
                'İptal için son saat ${formatVenueDateTime(context, _istanbulTime(quote.cancelUntil))}',
              ),
              Text(
                'Özet geçerliliği ${formatVenueDateTime(context, _istanbulTime(quote.validUntil))}',
              ),
            ],
            if (_allowConfirmation &&
                (quote != null || _requestId != null)) ...[
              const SizedBox(height: 16),
              if (_requestId == null &&
                  quote?.requiresNoCancellationAcknowledgement == true)
                CheckboxListTile(
                  title: const Text(
                    'Müşteri olarak iptal edemeyeceğimi anladım.',
                  ),
                  value: _acknowledged,
                  onChanged: _busy
                      ? null
                      : (checked) =>
                            setState(() => _acknowledged = checked ?? false),
                ),
              if (!_finished)
                FilledButton(
                  onPressed:
                      _busy ||
                          (_requestId == null &&
                              quote?.requiresNoCancellationAcknowledgement ==
                                  true &&
                              !_acknowledged)
                      ? null
                      : _runConfirmation,
                  child: Text(
                    _requestId == null
                        ? 'Test rezervasyonunu kesinleştir'
                        : 'Sonucu tekrar sorgula',
                  ),
                ),
              if (result != null) ...[
                Text(switch (result.state) {
                  ReservationOperationState.succeeded =>
                    switch (result.reservationStatus) {
                      BookingStatus.confirmed => 'Rezervasyon kesinleşti.',
                      BookingStatus.cancelledByCustomer ||
                      BookingStatus.cancelledByVenue =>
                        'Rezervasyon iptal edilmiş.',
                      null => 'Rezervasyon durumu doğrulanamadı.',
                    },
                  ReservationOperationState.rejected =>
                    'Rezervasyon reddedildi (${result.reasonCode}).',
                  ReservationOperationState.unknown =>
                    'Sunucu henüz kesin bir sonuç vermedi.',
                }),
                if (result.reservationId case final id?)
                  SelectableText('Rezervasyon kimliği $id'),
                if (!_finished &&
                    result.state != ReservationOperationState.unknown)
                  OutlinedButton(
                    onPressed: _busy ? null : _finishConfirmation,
                    child: const Text('Testi kapat'),
                  ),
              ],
            ],
            if (_busy) const LinearProgressIndicator(),
            if (_message case final message?) Text(message),
          ],
        ),
      ),
    );
  }
}
