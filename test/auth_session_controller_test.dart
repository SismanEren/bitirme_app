import 'dart:async';

import 'package:bitirme_app/features/auth/auth_session_controller.dart';
import 'package:bitirme_app/features/auth/data/secure_session_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test(
    'waits for local deletion and reports an unconfirmed server logout',
    () async {
      final auth = _OfflineAuth();
      final storage = _DelayedStorage();
      final controller = AuthSessionController(auth, storage);
      addTearDown(auth.dispose);
      addTearDown(controller.dispose);

      final signOut = controller.signOut();
      expect(storage.started, isTrue);
      expect(controller.status, SessionStatus.signingOut);
      expect(controller.canSignOut, isFalse);

      storage.release.complete();
      await signOut;
      expect(controller.status, SessionStatus.serverSignOutUnconfirmed);
      expect(controller.canSignOut, isFalse);
    },
  );

  test('offers a retry after local deletion fails', () async {
    final auth = _OfflineAuth();
    final storage = _DelayedStorage()..fail = true;
    final controller = AuthSessionController(auth, storage);
    addTearDown(auth.dispose);
    addTearDown(controller.dispose);

    final signOut = controller.signOut();
    storage.release.complete();
    await signOut;
    expect(controller.status, SessionStatus.localCleanupFailed);
    expect(controller.canSignOut, isTrue);

    storage.fail = false;
    await controller.signOut();
    expect(controller.status, SessionStatus.serverSignOutUnconfirmed);
    expect(controller.canSignOut, isFalse);
  });

  test(
    'cold callback exchanges once and rejects callbacks while signed in',
    () async {
      final storage = _GoogleTestStorage();
      final id = 'A' * 22;
      storage.items['google_attempt'] =
          '$id:${DateTime.now().millisecondsSinceEpoch}';
      storage.items[_verifierKey] = 'saved-verifier';
      final auth = _GoogleTestAuth(storage);
      final links = StreamController<Uri>();
      final controller = AuthSessionController(
        auth,
        storage,
        googleLinks: links.stream,
      );
      addTearDown(links.close);
      addTearDown(auth.dispose);
      addTearDown(controller.dispose);

      final redirect = Uri.parse(
        'tr.bitirmeapp.dev://auth/callback?attempt=$id',
      );
      final callback = _withCode(redirect);
      links
        ..add(
          redirect.replace(
            path: '/another',
            queryParameters: {'attempt': id, 'code': 'wrong-path'},
          ),
        )
        ..add(Uri.parse('$redirect&attempt=$id&code=duplicate-attempt'))
        ..add(Uri.parse('$redirect&code=fragment#access_token=fake'))
        ..add(callback)
        ..add(callback);
      await Future<void>.delayed(Duration.zero);

      expect(auth.exchanges, 1);
      expect(auth.lastCode, 'fake');
      expect(storage.items, isEmpty);
      expect(storage.hasSession, isTrue);
      expect(controller.status, SessionStatus.signedIn);
      links.add(callback);
      await Future<void>.delayed(Duration.zero);
      expect(auth.exchanges, 1);

      await controller.signOut();
      expect(controller.canStartGoogleSignIn, isTrue);
      expect(storage.hasSession, isFalse);
    },
  );

  test('cancelled callback cannot replace the next sign-in attempt', () async {
    final storage = _GoogleTestStorage();
    final auth = _GoogleTestAuth(storage);
    final links = StreamController<Uri>();
    final redirects = <Uri>[];
    final controller = AuthSessionController(
      auth,
      storage,
      googleLinks: links.stream,
      openGoogleBrowser: (redirect) async {
        redirects.add(redirect);
        await auth.getOAuthSignInUrl(
          provider: OAuthProvider.google,
          redirectTo: redirect.toString(),
        );
        return true;
      },
    );
    addTearDown(links.close);
    addTearDown(auth.dispose);
    addTearDown(controller.dispose);
    await Future<void>.delayed(Duration.zero);

    await controller.startGoogleSignIn();
    expect(controller.canCancelGoogleSignIn, isTrue);
    expect(storage.items[_verifierKey], isNotEmpty);
    await controller.cancelGoogleSignIn();
    expect(storage.items, isEmpty);

    await controller.startGoogleSignIn();
    expect(redirects[0], isNot(redirects[1]));
    links.add(_withCode(redirects[0]));
    await Future<void>.delayed(Duration.zero);
    expect(auth.exchanges, 0);
    expect(controller.canCancelGoogleSignIn, isTrue);

    links.add(_withCode(redirects[1]));
    await Future<void>.delayed(Duration.zero);
    expect(auth.exchanges, 1);
    expect(controller.status, SessionStatus.signedIn);
    await controller.signOut();

    await controller.startGoogleSignIn();
    links.add(_withCode(redirects[2]));
    await Future<void>.delayed(Duration.zero);
    expect(auth.exchanges, 2);
    expect(storage.hasSession, isTrue);
  });

  test(
    'failed exchange cleans PKCE state and does not retry the code',
    () async {
      final storage = _GoogleTestStorage();
      final id = 'B' * 22;
      storage.items['google_attempt'] =
          '$id:${DateTime.now().millisecondsSinceEpoch}';
      storage.items[_verifierKey] = 'saved-verifier';
      final auth = _GoogleTestAuth(storage)..failExchange = true;
      final links = StreamController<Uri>();
      final controller = AuthSessionController(
        auth,
        storage,
        googleLinks: links.stream,
      );
      addTearDown(links.close);
      addTearDown(auth.dispose);
      addTearDown(controller.dispose);

      final callback = Uri.parse(
        'tr.bitirmeapp.dev://auth/callback?attempt=$id&code=fake',
      );
      links
        ..add(callback)
        ..add(callback);
      await Future<void>.delayed(Duration.zero);

      expect(auth.exchanges, 1);
      expect(auth.lastCode, 'fake');
      expect(storage.items, isEmpty);
      expect(controller.status, SessionStatus.signedOut);
      expect(controller.canStartGoogleSignIn, isTrue);
    },
  );
}

const _verifierKey = 'supabase.auth.token-code-verifier';

Uri _withCode(Uri redirect) => redirect.replace(
  queryParameters: {...redirect.queryParameters, 'code': 'fake'},
);

class _GoogleTestAuth extends GoTrueClient {
  _GoogleTestAuth(this.storage)
    : super(asyncStorage: storage, autoRefreshToken: false);

  final _GoogleTestStorage storage;
  Session? _session;
  int exchanges = 0;
  String? lastCode;
  bool failExchange = false;

  @override
  Session? get currentSession => _session;

  @override
  Future<AuthSessionUrlResponse> exchangeCodeForSession(String authCode) async {
    exchanges++;
    lastCode = authCode;
    expect(storage.items.containsKey('google_attempt'), isFalse);
    expect(storage.items[_verifierKey], isNotEmpty);
    if (failExchange) throw const AuthException('Synthetic response failure');
    await storage.removeItem(key: _verifierKey);
    final session = Session(
      accessToken: 'fake-token',
      tokenType: 'bearer',
      user: User(
        id: 'test-user',
        appMetadata: {},
        userMetadata: {},
        aud: '',
        createdAt: '',
      ),
    );
    _session = session;
    return AuthSessionUrlResponse(session: session, redirectType: null);
  }

  @override
  Future<void> signOut({SignOutScope scope = SignOutScope.local}) async {
    _session = null;
  }
}

class _GoogleTestStorage extends SecureSessionStorage {
  _GoogleTestStorage() : super(projectRef: 'test');

  final items = <String, String>{};
  bool _acceptWrites = true;
  bool hasSession = false;

  @override
  Future<String?> getItem({required String key}) async => items[key];

  @override
  Future<void> setItem({required String key, required String value}) async {
    items[key] = value;
  }

  @override
  Future<void> removeItem({required String key}) async {
    items.remove(key);
  }

  @override
  void allowSessionWrites() => _acceptWrites = true;

  @override
  Future<void> persistSession(String persistSessionString) async {
    if (_acceptWrites) hasSession = true;
  }

  @override
  Future<void> clearForSignOut() async {
    _acceptWrites = false;
    hasSession = false;
  }
}

class _OfflineAuth extends GoTrueClient {
  _OfflineAuth() : super(autoRefreshToken: false);

  Session? _session = Session(
    accessToken: 'fake-token',
    tokenType: 'bearer',
    user: User(
      id: 'test-user',
      appMetadata: {},
      userMetadata: {},
      aud: '',
      createdAt: '',
    ),
  );

  @override
  Session? get currentSession => _session;

  @override
  Future<void> signOut({SignOutScope scope = SignOutScope.local}) async {
    if (_session == null) return;
    _session = null;
    throw StateError('Mock network failure.');
  }
}

class _DelayedStorage extends SecureSessionStorage {
  _DelayedStorage() : super(projectRef: 'test');

  final release = Completer<void>();
  bool started = false;
  bool fail = false;

  @override
  Future<void> clearForSignOut() async {
    started = true;
    await release.future;
    if (fail) throw StateError('Mock storage failure.');
  }
}
