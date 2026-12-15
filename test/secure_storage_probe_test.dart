import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bitirme_app/dev/secure_storage_probe_main.dart';

// These tests fake the platform channel. Android persistence needs device tests.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Map<String, String> values;
  late List<MethodCall> calls;
  String? failingMethod;
  bool ignoreDelete = false;

  setUp(() {
    values = {};
    calls = [];
    failingMethod = null;
    ignoreDelete = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == failingMethod) {
            throw PlatformException(
              code: 'probe_read_failed',
              message: 'This raw error message must not reach the screen.',
            );
          }
          final arguments = call.arguments as Map;
          final key = arguments['key'] as String;
          switch (call.method) {
            case 'write':
              values[key] = arguments['value'] as String;
              return null;
            case 'read':
              return values[key];
            case 'delete':
              if (!ignoreDelete) values.remove(key);
              return null;
            default:
              throw MissingPluginException('Unexpected method: ${call.method}');
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets(
    'reads explicitly and retains fake data across widget recreation',
    (tester) async {
      await tester.pumpWidget(const SecureStorageProbeApp());
      expect(calls, isEmpty);

      await tester.tap(find.text('Oku'));
      await tester.pumpAndSettle();
      expect(find.text('Kayıt bulunamadı.'), findsOneWidget);

      await tester.tap(find.text('Yaz ve doğrula'));
      await tester.pumpAndSettle();
      expect(
        find.text('Yazıldı ve doğrulandı: deneme-degeri-01'),
        findsOneWidget,
      );
      final write = calls.firstWhere((call) => call.method == 'write');
      final options = (write.arguments as Map)['options'] as Map;
      expect(options['resetOnError'], 'false');
      expect(options['storageNamespace'], 'bitirme_secure_probe_v1');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(const SecureStorageProbeApp());
      expect(find.text('Henüz okunmadı.'), findsOneWidget);
      await tester.tap(find.text('Oku'));
      await tester.pumpAndSettle();
      expect(find.text('Okundu: deneme-degeri-01'), findsOneWidget);

      await tester.tap(find.text('Sil ve doğrula'));
      await tester.pumpAndSettle();
      expect(find.text('Silindi; kayıt bulunamadı.'), findsOneWidget);
      expect(values, isEmpty);
    },
  );

  testWidgets('failed read-back does not claim success or delete saved data', (
    tester,
  ) async {
    failingMethod = 'read';
    await tester.pumpWidget(const SecureStorageProbeApp());
    await tester.tap(find.text('Yaz ve doğrula'));
    await tester.pumpAndSettle();

    expect(find.textContaining('probe_read_failed'), findsOneWidget);
    expect(find.textContaining('Yazıldı ve doğrulandı:'), findsNothing);
    expect(find.textContaining('This raw error message'), findsNothing);
    expect(values['probe_value'], 'deneme-degeri-01');
    expect(calls.where((call) => call.method.startsWith('delete')), isEmpty);
  });

  testWidgets('delete acknowledgement is checked before reporting deletion', (
    tester,
  ) async {
    values['probe_value'] = 'deneme-degeri-01';
    ignoreDelete = true;
    await tester.pumpWidget(const SecureStorageProbeApp());
    await tester.tap(find.text('Sil ve doğrula'));
    await tester.pumpAndSettle();

    expect(
      find.text('Silme doğrulanamadı; kayıt hâlâ okunuyor.'),
      findsOneWidget,
    );
    expect(find.text('Silindi; kayıt bulunamadı.'), findsNothing);
  });
}
