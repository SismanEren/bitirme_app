import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'data/secure_session_storage.dart';

enum SessionStatus {
  signedOut,
  signedIn,
  restoring,
  restoreUnconfirmed,
  signingOut,
  localCleanupFailed,
  serverSignOutUnconfirmed,
}

class AuthSessionController extends ChangeNotifier {
  AuthSessionController(
    this._auth,
    this._storage, {
    Stream<Uri>? googleLinks,
    this.openGoogleBrowser,
  }) {
    if (googleLinks != null) {
      unawaited(_queueGoogleWork(_restoreGoogleAttempt));
      _googleSubscription = googleLinks.listen(
        _onGoogleLink,
        onError: (Object _) {},
      );
    }
    _subscription = _auth.onAuthStateChange.listen(
      (_) {
        _restoreFailed = false;
        notifyListeners();
      },
      onError: (Object _) {
        _restoreFailed = true;
        notifyListeners();
      },
    );
  }

  final GoTrueClient _auth;
  final SecureSessionStorage _storage;
  late final StreamSubscription<AuthState> _subscription;

  static final _googleCallback = Uri.parse('tr.bitirmeapp.dev://auth/callback');
  static final _attemptIdPattern = RegExp(r'^[A-Za-z0-9_-]{22}$');
  static const _googleAttemptKey = 'google_attempt';
  // GoTrue 2.27.3 uses this key for the active PKCE verifier.
  static const _verifierKey = 'supabase.auth.token-code-verifier';
  static const _attemptLifetime = Duration(minutes: 30);

  final Future<bool> Function(Uri redirect)? openGoogleBrowser;
  StreamSubscription<Uri>? _googleSubscription;
  Future<void> _googleQueue = Future<void>.value();
  int _googleWorkCount = 0;
  ({String id, int startedAt})? _googleAttempt;
  String? _googleOutcome;

  bool _restoreFailed = false;
  bool _signingOut = false;
  bool _localCleanupFailed = false;
  bool _serverSignOutUnconfirmed = false;
  bool _disposed = false;

  SessionStatus get status {
    if (_signingOut) return SessionStatus.signingOut;
    if (_localCleanupFailed) return SessionStatus.localCleanupFailed;
    if (_serverSignOutUnconfirmed) {
      return SessionStatus.serverSignOutUnconfirmed;
    }
    final session = _auth.currentSession;
    if (session == null) return SessionStatus.signedOut;
    if (!session.isExpired) return SessionStatus.signedIn;
    return _restoreFailed
        ? SessionStatus.restoreUnconfirmed
        : SessionStatus.restoring;
  }

  String? get signedInUserId =>
      status == SessionStatus.signedIn ? _auth.currentSession?.user.id : null;

  ({String? firstName, String? lastName})? get suggestedProfileName {
    final user = _auth.currentSession?.user;
    if (user?.appMetadata['provider'] != 'google') return null;

    final metadata = user?.userMetadata;
    final first = metadata?['given_name'];
    final last = metadata?['family_name'];
    return (
      firstName: first is String ? first.trim() : null,
      lastName: last is String ? last.trim() : null,
    );
  }

  bool get canSignOut =>
      _googleWorkCount == 0 &&
      !_signingOut &&
      (_auth.currentSession != null || _localCleanupFailed);

  bool get _canChangeGoogleAttempt =>
      _googleSubscription != null &&
      _googleWorkCount == 0 &&
      _canAcceptGoogleSession;

  bool get _canAcceptGoogleSession =>
      !_disposed &&
      !_signingOut &&
      !_localCleanupFailed &&
      _auth.currentSession == null;

  bool get canStartGoogleSignIn =>
      _canChangeGoogleAttempt && _googleAttempt == null;

  bool get canCancelGoogleSignIn =>
      _canChangeGoogleAttempt && _googleAttempt != null;

  String? get googleMessage {
    if (_googleWorkCount > 0) return 'Google girişi kontrol ediliyor…';
    if (_googleAttempt != null) {
      return 'Tarayıcıdan dönüş bekleniyor.';
    }
    return _googleOutcome;
  }

  Future<void> startGoogleSignIn() async {
    if (!canStartGoogleSignIn) return;
    await _queueGoogleWork(() async {
      if (!_canAcceptGoogleSession) return;
      _googleOutcome = null;
      try {
        await _clearGoogleAttempt();
        final random = Random.secure();
        final id = base64Url
            .encode(List<int>.generate(16, (_) => random.nextInt(256)))
            .replaceAll('=', '');
        final started = DateTime.now().millisecondsSinceEpoch;
        await _storage.setItem(key: _googleAttemptKey, value: '$id:$started');
        _googleAttempt = (id: id, startedAt: started);
        if (!_canAcceptGoogleSession) {
          await _clearGoogleAttempt();
          return;
        }
        final redirect = _googleCallback.replace(
          queryParameters: {'attempt': id},
        );
        final launched =
            await (openGoogleBrowser?.call(redirect) ??
                _auth.signInWithOAuth(
                  OAuthProvider.google,
                  redirectTo: redirect.toString(),
                  authScreenLaunchMode: LaunchMode.externalApplication,
                ));
        if (!launched) throw StateError('Browser launch failed.');
        _serverSignOutUnconfirmed = false;
      } catch (_) {
        await _clearGoogleAttempt();
        _googleOutcome = 'Google giriş ekranı açılamadı. Tekrar dene.';
      }
    });
  }

  Future<void> cancelGoogleSignIn() async {
    if (!canCancelGoogleSignIn) return;
    await _queueGoogleWork(() async {
      await _clearGoogleAttempt();
      _googleOutcome = 'Google girişi iptal edildi.';
    });
  }

  Future<void> _restoreGoogleAttempt() async {
    final record = await _storage.getItem(key: _googleAttemptKey);
    final parts = record?.split(':');
    final verifier = await _storage.getItem(key: _verifierKey);
    if (parts == null && verifier == null) return;
    final started = parts?.length == 2 ? int.tryParse(parts![1]) : null;
    if (_canAcceptGoogleSession &&
        started != null &&
        _isAttemptCurrent(started) &&
        _attemptIdPattern.hasMatch(parts!.first) &&
        verifier != null &&
        verifier.isNotEmpty) {
      _googleAttempt = (id: parts.first, startedAt: started);
      return;
    }
    await _clearGoogleAttempt();
  }

  bool _isAttemptCurrent(int startedAt) {
    final age = DateTime.now().millisecondsSinceEpoch - startedAt;
    return age >= 0 && age < _attemptLifetime.inMilliseconds;
  }

  void _onGoogleLink(Uri link) {
    if (!_canAcceptGoogleSession ||
        link.scheme != _googleCallback.scheme ||
        link.authority != _googleCallback.authority ||
        link.path != _googleCallback.path) {
      return;
    }
    final parameters = link.queryParametersAll;
    final attempts = parameters['attempt'];
    if (attempts?.length != 1 ||
        !_attemptIdPattern.hasMatch(attempts!.single) ||
        (_googleWorkCount == 0 && _googleAttempt?.id != attempts.single) ||
        parameters.containsKey('access_token') ||
        parameters.containsKey('refresh_token')) {
      return;
    }
    final codes = parameters['code'];
    final isError =
        codes == null &&
        (parameters.containsKey('error') ||
            parameters.containsKey('error_code'));
    if (!isError &&
        (link.hasFragment ||
            parameters.length != 2 ||
            codes?.length != 1 ||
            codes!.single.isEmpty)) {
      return;
    }
    unawaited(
      _queueGoogleWork(
        () =>
            _consumeGoogleLink(attempts.single, isError ? null : codes!.single),
      ),
    );
  }

  Future<void> _consumeGoogleLink(String id, String? code) async {
    final attempt = _googleAttempt;
    if (!_canAcceptGoogleSession || attempt == null || attempt.id != id) return;
    if (!_isAttemptCurrent(attempt.startedAt) || code == null) {
      await _clearGoogleAttempt();
      _googleOutcome = 'Google girişi tamamlanamadı. Yeni bir giriş başlat.';
      return;
    }
    // Consume before contacting Auth so a repeat delivery cannot use this code.
    _googleAttempt = null;
    try {
      await _storage.removeItem(key: _googleAttemptKey);
    } catch (_) {
      await _storage.removeItem(key: _verifierKey);
      rethrow;
    }
    if (!_canAcceptGoogleSession) {
      await _clearGoogleAttempt();
      return;
    }

    _storage.allowSessionWrites();
    try {
      final response = await _auth.exchangeCodeForSession(code);
      final session = _auth.currentSession;
      if (session == null || session.user.id != response.session.user.id) {
        return;
      }
      try {
        await _storage.persistSession(jsonEncode(session.toJson()));
        _googleOutcome = null;
      } catch (_) {
        _googleOutcome = 'Oturum açıldı. Bu cihazda saklandığı doğrulanamadı.';
      }
    } catch (_) {
      await _clearGoogleAttempt();
      _googleOutcome = 'Google girişi doğrulanamadı. Yeni bir giriş başlat.';
    }
  }

  Future<void> _clearGoogleAttempt() async {
    _googleAttempt = null;
    await Future.wait([
      _storage.removeItem(key: _googleAttemptKey),
      _storage.removeItem(key: _verifierKey),
    ]);
  }

  Future<void> _queueGoogleWork(Future<void> Function() action) {
    _googleWorkCount++;
    final pending = _googleQueue
        .then((_) async {
          if (_disposed) return;
          try {
            await action();
          } catch (_) {
            _googleOutcome = 'Google girişinin yerel kaydı doğrulanamadı.';
          }
        })
        .whenComplete(() {
          _googleWorkCount--;
          if (!_disposed) notifyListeners();
        });
    _googleQueue = pending;
    if (!_disposed) notifyListeners();
    return pending;
  }

  Future<void> signOut() async {
    if (!canSignOut) return;
    _signingOut = true;
    _googleOutcome = null;
    notifyListeners();

    final hadSession = _auth.currentSession != null;
    final localCleanup = _storage.clearForSignOut();
    final serverCleanup = _auth
        .signOut()
        .timeout(const Duration(seconds: 10))
        .then((_) => true, onError: (Object _) => false);

    try {
      await localCleanup;
      _localCleanupFailed = false;
    } catch (_) {
      _localCleanupFailed = true;
    }

    final serverConfirmed = await serverCleanup;
    if (hadSession) _serverSignOutUnconfirmed = !serverConfirmed;
    _signingOut = false;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription.cancel());
    unawaited(_googleSubscription?.cancel());
    super.dispose();
  }
}
