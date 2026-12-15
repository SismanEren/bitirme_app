import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/auth/auth_session_controller.dart';
import '../features/auth/data/profile_repository.dart';
import '../features/auth/data/secure_session_storage.dart';
import '../features/reservations/data/reservation_journal.dart';
import '../features/reservations/data/reservation_rpc_repository.dart';
import '../features/venues/data/venue_calendar_repository.dart';
import '../features/venues/data/venue_catalog_repository.dart';
import '../main.dart' show MyApp;

const _projectRef = 'zrujpncyhcijzmkdqylp';
const _projectUrl = 'https://$_projectRef.supabase.co';
const _calendarProbe = bool.fromEnvironment('VENUE_CALENDAR_PROBE');
const _fixtureEmail = _calendarProbe
    ? 'bitirme-venue-calendar-probe@example.com'
    : 'bitirme-quote-probe@example.com';
const _fixturePhone = '12025550142';

void main() {
  if (!kDebugMode) throw UnsupportedError('Debug checkout probe only');
  const url = String.fromEnvironment('SUPABASE_URL');
  const key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  if (url != _projectUrl ||
      !RegExp(r'^sb_publishable_[A-Za-z0-9_-]+$').hasMatch(key)) {
    throw StateError('Expected the checkout test project');
  }
  runApp(_CheckoutFixtureLogin(publishableKey: key));
}

class _CheckoutFixtureLogin extends StatefulWidget {
  const _CheckoutFixtureLogin({required this.publishableKey});

  final String publishableKey;

  @override
  State<_CheckoutFixtureLogin> createState() => _CheckoutFixtureLoginState();
}

class _CheckoutFixtureLoginState extends State<_CheckoutFixtureLogin> {
  final _password = TextEditingController();
  late final _client = SupabaseClient(_projectUrl, widget.publishableKey);
  AuthSessionController? _session;
  bool _busy = false;
  String? _message;

  Future<void> _signIn() async {
    final password = _password.text;
    if (_busy || password.isEmpty) return;
    _password.clear();
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final response = await _client.auth
          .signInWithPassword(email: _fixtureEmail, password: password)
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      final user = response.user;
      final validFixture =
          user != null &&
          user.email == _fixtureEmail &&
          user.emailConfirmedAt != null &&
          (_calendarProbe ||
              (user.phone?.replaceFirst(RegExp(r'^\+'), '') == _fixturePhone &&
                  user.phoneConfirmedAt != null));
      if (!validFixture) {
        _message = 'Doğrulanmış geçici test hesabı bulunamadı.';
        await _client.auth.signOut(scope: SignOutScope.local);
        return;
      }
      // Sign-in stays in this debug client's memory. Use the exact main routes.
      _session = AuthSessionController(
        _client.auth,
        SecureSessionStorage(projectRef: 'main_checkout_probe_$_projectRef'),
      );
    } catch (_) {
      if (mounted) {
        _message = 'Geçici hesapla giriş yapılamadı. Şifreyi kontrol et.';
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _password.dispose();
    _session?.dispose();
    unawaited(_client.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_session case final session?) {
      return MyApp(
        authSession: session,
        venueCatalog: VenueCatalogRepository(_client),
        venueCalendarRepository: VenueCalendarRepository(_client),
        profileRepository: ProfileRepository(_client),
        reservationRepository: ReservationRpcRepository(_client),
        reservationJournal: SqliteReservationJournal(
          'hosted_main_checkout_probe.db',
        ),
      );
    }

    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(
          title: Text(
            _calendarProbe
                ? 'İşletme takvimi denemesi'
                : 'Ana uygulama rezervasyon denemesi',
          ),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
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
                onPressed: _busy ? null : _signIn,
                child: const Text('Test hesabıyla giriş yap'),
              ),
              if (_busy) const LinearProgressIndicator(),
              if (_message case final message?) Text(message),
            ],
          ),
        ),
      ),
    );
  }
}
