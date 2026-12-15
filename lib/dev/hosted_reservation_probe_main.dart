import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/auth/data/secure_session_storage.dart';
import '../features/reservations/data/reservation_operation.dart';
import '../features/reservations/data/reservation_quote.dart';
import '../features/reservations/data/reservation_rpc_repository.dart';

const _testProject = 'zrujpncyhcijzmkdqylp';
const _sectionId = '4910d172-3d41-4cd0-9960-231045678003';
const _timeout = Duration(seconds: 12);

void main() {
  if (!kDebugMode) throw UnsupportedError('Debug reservation probe only');
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(home: _HostedReservationProbe()));
}

class _HostedReservationProbe extends StatefulWidget {
  const _HostedReservationProbe();

  @override
  State<_HostedReservationProbe> createState() =>
      _HostedReservationProbeState();
}

class _HostedReservationProbeState extends State<_HostedReservationProbe> {
  Future<Supabase>? _backend;
  bool _busy = false;
  List<String> _results = const [];

  Future<Supabase> _initialize() async {
    const url = String.fromEnvironment('SUPABASE_URL');
    const key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
    if (url != 'https://$_testProject.supabase.co' ||
        !key.startsWith('sb_publishable_')) {
      throw StateError('Expected the reservation test project');
    }
    final storage = SecureSessionStorage(projectRef: _testProject);
    return Supabase.initialize(
      url: url,
      publishableKey: key,
      debug: false,
      authOptions: FlutterAuthClientOptions(
        detectSessionInUri: false,
        localStorage: storage,
        pkceAsyncStorage: storage,
      ),
    );
  }

  Future<void> _run() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _results = const [];
    });
    try {
      final client = (await (_backend ??= _initialize())).client;
      final session = client.auth.currentSession;
      if (session == null || session.isExpired) {
        _results = const [
          'Deneme için uygulamada açık bir test oturumu gerekli.',
        ];
        return;
      }
      final results = <String>[];
      final bearer = 'Bearer ${session.accessToken}';
      Future<Map<String, dynamic>> request(
        String name,
        Map<String, Object?> parameters,
      ) => client
          .rpc<Map<String, dynamic>>(name, params: parameters)
          .setHeader('Authorization', bearer)
          .retry(enabled: false)
          .timeout(_timeout);

      final profile = await client
          .rpc('get_my_profile')
          .maybeSingle()
          .setHeader('Authorization', bearer)
          .retry(enabled: false)
          .timeout(_timeout);
      results.add(
        profile?['first_name'] is String && profile?['last_name'] is String
            ? 'Oturum açık. Kendi profilin okundu.'
            : 'Oturum açık. Profilinde eksik bilgi var.',
      );

      final list = await request('list_my_reservations', {
        'p_request_id': newReservationRequestId(),
      });
      final items = list['items'] as List<dynamic>;
      if (list['ok'] != true) throw const FormatException('Invalid list');
      results.add('Rezervasyonlarım çalıştı. Kayıt sayısı ${items.length}.');

      final booking = ReservationRpcRepository(client);
      final operation = await booking.readResult(
        session.user.id,
        newReservationRequestId(),
      );
      results.add(
        operation.state == ReservationOperationState.unknown
            ? 'Sorgulanan deneme kimliği için işlem kaydı bulunmadı.'
            : 'Deneme kimliği için beklenmeyen bir işlem sonucu geldi.',
      );

      // A past time guarantees that this probe cannot persist a quote even
      // if the test account gains a verified phone before the request.
      final now = DateTime.now().toUtc();
      final past = DateTime.utc(
        now.year,
        now.month,
        now.day,
      ).subtract(const Duration(days: 1));
      try {
        await booking.prepareQuote(
          session.user.id,
          ReservationQuoteRequest(
            sectionId: _sectionId,
            startsAt: past,
            endsAt: past.add(const Duration(hours: 1)),
            peopleCount: 20,
          ),
        );
        results.add('Telefon kontrolünde beklenmeyen bir yanıt geldi.');
      } on PostgrestException catch (error) {
        results.add(
          error.code == 'P0001' && error.message == 'verified_phone_required'
              ? 'Onay özeti için telefon doğrulaması istendi.'
              : 'Bu hesapla telefon önkoşulu doğrulanamadı.',
        );
      }
      if (client.auth.currentSession?.user.id == session.user.id) {
        _results = results;
      } else {
        _results = const ['Oturum değişti. Kontrolleri yeniden çalıştır.'];
      }
    } catch (_) {
      _results = const [
        'Sunucu kontrolleri tamamlanamadı. Tekrar deneyebilirsin.',
      ];
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Rezervasyon sunucu denemesi')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text('Bu denemede rezervasyon oluşturulmaz.'),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy ? null : _run,
              child: const Text('Sunucu kontrollerini çalıştır'),
            ),
            const SizedBox(height: 12),
            if (_busy) const LinearProgressIndicator(),
            for (final result in _results)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(result),
              ),
          ],
        ),
      ),
    );
  }
}
