import 'package:bitirme_app/design/celebration_theme.dart';
import 'package:bitirme_app/dev/operations_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'examples are interactive without a signed-in account on narrow screens',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: CelebrationTheme.light(),
          home: const Scaffold(body: Center(child: OperationsPreviewEntry())),
        ),
      );

      Future<void> tap(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('Örnek işlemleri dene');
      expect(find.text('Önizleme · Gerçek işlem yapılmaz.'), findsOneWidget);
      await tap('Sonucu sorgula');
      expect(find.textContaining('Sonuç alınamadı'), findsOneWidget);
      await tap('Sonucu sorgula');
      expect(find.text('Aynı işlemi tekrar dene'), findsOneWidget);
      await tap('Sonucu sorgula');
      expect(find.text('Rezervasyon kesinleşti.'), findsOneWidget);
      await tap('Tamam');
      await tap('Süresi dolmuş');
      expect(find.textContaining('Özetin süresi doldu'), findsOneWidget);
      await tap('İptal');
      expect(find.text('İşletme bu rezervasyonu iptal etti.'), findsOneWidget);
    },
  );
}
