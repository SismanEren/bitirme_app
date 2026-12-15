import 'dart:async';

import 'package:bitirme_app/features/auth/auth_session_controller.dart';
import 'package:bitirme_app/features/auth/data/profile_repository.dart';
import 'package:bitirme_app/features/auth/profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('keeps profile reads and writes with the active account', (
    tester,
  ) async {
    final session = _TestSession();
    final repository = _TestRepository();
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AccountProfileScreen(controller: session, repository: repository),
      ),
    );

    expect(find.text('Profilini görmek için giriş yap.'), findsOneWidget);
    expect(repository.loadedAccounts, isEmpty);

    session.switchTo('account-a');
    await tester.pump();
    expect(repository.loadedAccounts, ['account-a']);

    session.switchTo('account-b');
    await tester.pumpAndSettle();
    repository.firstRead.complete((firstName: 'Geciken', lastName: 'Profil'));
    await tester.pumpAndSettle();
    expect(find.text('Geciken'), findsNothing);
    expect(repository.loadedAccounts, ['account-a', 'account-b']);
    expect(find.text('Önerilen'), findsOneWidget);
    expect(repository.savedNames, isEmpty);

    final names = find.byType(TextFormField);
    final save = find.text('Kaydet');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Bu alan gerekli.'), findsOneWidget);

    await tester.enterText(names.first, ' Çağla Nur ');
    await tester.enterText(names.last, ' Öz-Türk ');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(repository.savedNames, [
      (accountId: 'account-b', firstName: 'Çağla Nur', lastName: 'Öz-Türk'),
    ]);
    expect(find.text('Profil kaydedildi.'), findsOneWidget);

    session.switchTo(null);
    await tester.pumpAndSettle();
    expect(find.text('Çağla Nur'), findsNothing);
    expect(find.text('Profilini görmek için giriş yap.'), findsOneWidget);

    session.switchTo('account-b');
    await tester.pumpAndSettle();
    expect(find.text('Çağla Nur'), findsOneWidget);
    expect(find.text('Öz-Türk'), findsOneWidget);
  });
}

class _TestSession extends Fake implements AuthSessionController {
  final _changes = ChangeNotifier();
  String? _accountId;

  @override
  String? get signedInUserId => _accountId;

  @override
  ProfileName? get suggestedProfileName =>
      (firstName: 'Önerilen', lastName: null);

  void switchTo(String? accountId) {
    _accountId = accountId;
    _changes.notifyListeners();
  }

  @override
  void addListener(VoidCallback listener) => _changes.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _changes.removeListener(listener);

  @override
  void dispose() => _changes.dispose();
}

class _TestRepository extends Fake implements ProfileRepository {
  final firstRead = Completer<ProfileName>();
  final loadedAccounts = <String>[];
  final savedNames =
      <({String accountId, String firstName, String lastName})>[];
  ProfileName _secondName = (firstName: null, lastName: null);

  @override
  Future<ProfileName> load(String accountId) async {
    loadedAccounts.add(accountId);
    return accountId == 'account-a' ? firstRead.future : _secondName;
  }

  @override
  Future<ProfileName> save(
    String accountId,
    String firstName,
    String lastName,
  ) async {
    savedNames.add((
      accountId: accountId,
      firstName: firstName,
      lastName: lastName,
    ));
    return _secondName = (firstName: firstName, lastName: lastName);
  }
}
