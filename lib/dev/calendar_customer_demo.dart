import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../design/booking_components.dart';
import '../design/feedback_components.dart';
import '../features/auth/auth_session_controller.dart';
import '../features/auth/booking_account_screen.dart';
import '../features/auth/data/profile_repository.dart';
import '../features/auth/data/secure_session_storage.dart';
import '../features/auth/profile_screen.dart';
import '../features/reservations/customer_reservations_screen.dart';
import '../features/reservations/data/reservation_journal.dart';
import '../features/reservations/data/reservation_rpc_repository.dart';
import '../features/reservations/reservation_checkout_screen.dart';
import '../features/reservations/reservation_confirmation_coordinator.dart';
import '../features/venues/data/venue_catalog_repository.dart';
import '../features/venues/data/venue_detail.dart';
import '../features/venues/venue_detail_screen.dart';
import '../features/venues/venue_selection_preview_sheet.dart';
import '../features/venues/venue_selection_summary.dart';

// Opt-in presentation build only. This client never replaces the Google session.
class CalendarCustomerDemo extends StatefulWidget {
  const CalendarCustomerDemo(this.day, {super.key});
  final DateTime day;
  static const venueId = 'b9000000-0000-4000-8000-000000000201';
  static const project = 'https://zrujpncyhcijzmkdqylp.supabase.co';
  static const enabled =
      bool.fromEnvironment('CALENDAR_CUSTOMER_DEMO') &&
      String.fromEnvironment('SUPABASE_URL') == project;
  @override
  State<CalendarCustomerDemo> createState() => _CalendarCustomerDemoState();
}

class _CalendarCustomerDemoState extends State<CalendarCustomerDemo> {
  static const _email = 'bitirme-quote-probe@example.com';
  final _password = TextEditingController();
  late final _client = SupabaseClient(
    CalendarCustomerDemo.project,
    const String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY'),
  );
  late final _catalog = VenueCatalogRepository(_client);
  late final _profile = ProfileRepository(_client);
  late final _booking = ReservationRpcRepository(_client);
  final _journal = SqliteReservationJournal('separate_calendar_customer.db');
  AuthSessionController? _session;
  ReservationConfirmationCoordinator? _coordinator;
  VenueDetail? _venue;
  bool _busy = false;
  String? _error;

  Future<void> _signIn() async {
    if (_busy || !CalendarCustomerDemo.enabled || _password.text.isEmpty) {
      return;
    }
    final password = _password.text;
    _password.clear();
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final user =
          (await _client.auth
                  .signInWithPassword(email: _email, password: password)
                  .timeout(const Duration(seconds: 15)))
              .user;
      if (!mounted) return;
      if (user == null ||
          user.email != _email ||
          user.emailConfirmedAt == null ||
          user.phoneConfirmedAt == null ||
          user.phone?.replaceFirst(RegExp(r'^\+'), '') != '12025550142') {
        _error = 'Doğrulanmış test müşterisi bulunamadı.';
        await _client.auth.signOut(scope: SignOutScope.local);
        return;
      }
      final venue = await _catalog
          .getVenueDetail(CalendarCustomerDemo.venueId)
          .timeout(const Duration(seconds: 10));
      if (!mounted) return;
      if (venue == null || venue.id != CalendarCustomerDemo.venueId) {
        _error = 'Deneme mekânı şu anda müşteri aramasına açık değil.';
        return;
      }
      final session = AuthSessionController(
        _client.auth,
        SecureSessionStorage(projectRef: 'calendar_customer_demo'),
      );
      _session = session;
      _venue = venue;
      _coordinator = ReservationConfirmationCoordinator(
        _journal,
        _booking,
        session: session,
      );
    } on AuthException {
      _error = 'Test hesabına giriş yapılamadı. Müşteri şifresini kontrol et.';
    } catch (_) {
      _error = 'Bağlantı kurulamadı. Lütfen tekrar dene.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _closeClient() async {
    try {
      if (_client.auth.currentSession != null) {
        await _client.auth
            .signOut(scope: SignOutScope.local)
            .timeout(const Duration(seconds: 5));
      }
    } catch (_) {
      // The isolated client has no persistent auth storage.
    } finally {
      await _client.dispose();
    }
  }

  @override
  void dispose() {
    _password.dispose();
    _coordinator?.dispose();
    _session?.dispose();
    unawaited(_journal.close());
    unawaited(_closeClient());
    super.dispose();
  }

  Future<T?> _open<T>(Widget screen) =>
      Navigator.of(context)
          .push<T>(MaterialPageRoute<T>(builder: (_) => screen));

  void _returnToCalendar() {
    if (!mounted) return;
    final customer = ModalRoute.of(context);
    if (customer == null || !customer.isActive) return;
    final navigator = Navigator.of(context);
    navigator.popUntil((route) => route == customer);
    navigator.pop();
  }

  VenueAccountStep _account(AuthSessionController session) => (
    controller: session,
    open: (_, plan) => _open<BookingReviewContact>(
      BookingAccountScreen(
        selectionSummary: VenueSelectionSummary(plan),
        controller: session,
        repository: _profile,
        serverReviewAvailable: true,
        openProfile: () => _open<void>(
          AccountProfileScreen(controller: session, repository: _profile),
        ),
      ),
    ),
    openServerReview: (_, ownerId, request, total) => _open<void>(
      ReservationCheckoutScreen(
        session: session,
        coordinator: _coordinator!,
        ownerId: ownerId,
        loadQuote: () => _booking.prepareQuote(ownerId, request),
        previousTotalKurus: total,
        onConfirmed: _returnToCalendar,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final venue = _venue;
    return Scaffold(
      appBar: AppBar(title: const Text('Müşteri görünümü')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            if (session == null || venue == null)
              BookingPanel(
                children: [
                  Text(
                    'Test müşterisi',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Ayrı bir müşteri hesabıyla giriş yap. İşletme oturumun açık kalır. Rezervasyon test takvimine kaydedilir.',
                  ),
                  const SizedBox(height: 12),
                  const Text(_email),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _password,
                    enabled: !_busy,
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    onSubmitted: (_) => _signIn(),
                    decoration: const InputDecoration(
                      labelText: 'Test müşterisi şifresi',
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _busy ? null : _signIn,
                    child: const Text('Müşteri olarak giriş yap'),
                  ),
                  if (_busy) const BookingLoading('Oturum açılıyor…'),
                  if (_error case final error?) BookingNotice(error),
                ],
              )
            else ...[
              Text(venue.name, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 6),
              const Text(
                'Test müşterisi · Rezervasyon test takvimine kaydedilir.',
              ),
              const SizedBox(height: 14),
              VenueAvailability(
                venue: venue,
                initialDay: widget.day,
                initialPeople: 20,
                loadCandidates: _catalog.getVenueCandidates,
                loadSelection: _catalog.previewReservationSelection,
                accountStep: _account(session),
              ),
              if (session.signedInUserId case final owner?) ...[
                TextButton.icon(
                  onPressed: () => _open<void>(
                    CustomerReservationsScreen(
                      session: session,
                      ownerId: owner,
                      repository: _booking,
                    ),
                  ),
                  icon: const Icon(Icons.event_available_outlined),
                  label: const Text('Rezervasyonlarım'),
                ),
                TextButton(
                  onPressed: () => _open<void>(
                    ReservationCheckoutScreen(
                      session: session,
                      ownerId: owner,
                      coordinator: _coordinator!,
                    ),
                  ),
                  child: const Text('Bekleyen işlemler'),
                ),
              ],
            ],
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _busy ? null : () => Navigator.of(context).pop(),
              child: const Text('İşletme takvimine dön'),
            ),
          ],
        ),
      ),
    );
  }
}
