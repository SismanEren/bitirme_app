import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Persists the Supabase session separately for each configured backend.
class SecureSessionStorage extends LocalStorage implements GotrueAsyncStorage {
  SecureSessionStorage({required this.projectRef})
    : _key = 'session_$projectRef';

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(
      resetOnError: false,
      storageNamespace: 'bitirme_auth_session_v1',
    ),
  );

  final String projectRef;
  final String _key;
  bool _acceptSessionWrites = true;
  Future<void> _pendingMutation = Future<void>.value();

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async => await accessToken() != null;

  @override
  Future<String?> accessToken() => _read(_key);

  Future<String?> _read(String key) async {
    await _pendingMutation;
    try {
      return await _storage.read(key: key);
    } catch (_) {
      throw StateError('Secure session could not be read.');
    }
  }

  @override
  Future<void> persistSession(String persistSessionString) {
    return _mutate(() async {
      if (!_acceptSessionWrites) return;
      final session = jsonDecode(persistSessionString) as Map<String, dynamic>;
      // The app uses Supabase Auth and does not call Google APIs as the user.
      session
        ..remove('provider_token')
        ..remove('provider_refresh_token');
      await _write(_key, jsonEncode(session));
    });
  }

  @override
  Future<void> removePersistedSession() => _mutate(() => _delete(_key));

  Future<void> clearForSignOut() {
    _acceptSessionWrites = false;
    return removePersistedSession();
  }

  void allowSessionWrites() {
    _acceptSessionWrites = true;
  }

  String _pkceKey(String key) => 'pkce_${projectRef}_$key';

  @override
  Future<String?> getItem({required String key}) => _read(_pkceKey(key));

  @override
  Future<void> setItem({required String key, required String value}) =>
      _mutate(() => _write(_pkceKey(key), value));

  @override
  Future<void> removeItem({required String key}) =>
      _mutate(() => _delete(_pkceKey(key)));

  Future<void> _write(String key, String value) async {
    await _storage.write(key: key, value: value);
    if (await _storage.read(key: key) != value) {
      throw StateError('Secure storage write could not be verified.');
    }
  }

  Future<void> _delete(String key) async {
    await _storage.delete(key: key);
    if (await _storage.read(key: key) != null) {
      throw StateError('Secure storage removal could not be verified.');
    }
  }

  Future<void> _mutate(Future<void> Function() action) {
    // The SDK does not await earlier storage work before emitting another event.
    final mutation = _pendingMutation.then((_) async {
      try {
        await action();
      } catch (_) {
        throw StateError('Secure session update failed.');
      }
    });
    _pendingMutation = mutation.then<void>((_) {}, onError: (Object _) {});
    return mutation;
  }
}
