import 'dart:async';
import 'dart:convert';

import 'package:bitirme_app/features/auth/data/secure_session_storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'waits for a pending session write before removing the session',
    () async {
      const channel = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final writeStarted = Completer<void>();
      final releaseWrite = Completer<void>();
      String? stored;
      Object? written;
      var deleteStarted = false;

      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'write':
            final value = (call.arguments as Map)['value'] as String;
            written = jsonDecode(value);
            writeStarted.complete();
            await releaseWrite.future;
            stored = value;
            return null;
          case 'delete':
            deleteStarted = true;
            stored = null;
            return null;
          case 'read':
            return stored;
          default:
            throw MissingPluginException(call.method);
        }
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
      });

      final storage = SecureSessionStorage(projectRef: 'test');
      final write = storage.persistSession(
        '{"access_token":"fake","provider_token":"unused",'
        '"provider_refresh_token":"unused"}',
      );
      await writeStarted.future;
      final remove = storage.clearForSignOut();
      final lateWrite = storage.persistSession('{"access_token":"late"}');

      try {
        await Future<void>.delayed(Duration.zero);
        expect(deleteStarted, isFalse);
      } finally {
        releaseWrite.complete();
        await Future.wait([write, remove, lateWrite]);
      }

      expect(written, {'access_token': 'fake'});
      expect(await storage.hasAccessToken(), isFalse);
    },
  );
}
