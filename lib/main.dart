import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'design/celebration_theme.dart';
import 'dev/booking_preparation_preview.dart';
import 'dev/calendar_customer_demo.dart';
import 'dev/operations_preview.dart';
import 'dev/venue_calendar_preview.dart';
import 'features/auth/auth_session_controller.dart';
import 'features/auth/booking_account_screen.dart';
import 'features/auth/data/phone_verification_gateway.dart';
import 'features/auth/data/profile_repository.dart';
import 'features/auth/data/secure_session_storage.dart';
import 'features/auth/profile_screen.dart';
import 'features/auth/session_panel.dart';
import 'features/reservations/customer_reservations_screen.dart';
import 'features/reservations/data/reservation_journal.dart';
import 'features/reservations/data/reservation_quote.dart';
import 'features/reservations/data/reservation_rpc_repository.dart';
import 'features/reservations/reservation_checkout_screen.dart';
import 'features/reservations/reservation_confirmation_coordinator.dart';
import 'features/venues/data/venue_catalog_repository.dart';
import 'features/venues/data/gemini_search.dart';
import 'features/venues/data/venue_calendar_repository.dart';
import 'features/venues/venue_calendar_screen.dart';
import 'features/venues/venue_catalog_screen.dart';
import 'features/venues/venue_detail_screen.dart';
import 'features/venues/venue_selection_summary.dart';

Future<void> main() => startBitirmeApp();

Future<void> startBitirmeApp({PhoneVerificationGateway? phoneDemo}) async {
  WidgetsFlutterBinding.ensureInitialized();
  const url = String.fromEnvironment('SUPABASE_URL');
  const key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  if (url.isEmpty && key.isEmpty) {
    runApp(const MyApp());
    return;
  }

  final endpoint = Uri.tryParse(url);
  final hostedProject = RegExp(r'^([a-z0-9]+)\.supabase\.co$');
  final projectRef = hostedProject.firstMatch(endpoint?.host ?? '')?.group(1);
  if (endpoint == null ||
      endpoint.scheme != 'https' ||
      projectRef == null ||
      endpoint.userInfo.isNotEmpty ||
      endpoint.hasPort ||
      endpoint.hasQuery ||
      endpoint.hasFragment ||
      (endpoint.path.isNotEmpty && endpoint.path != '/') ||
      !RegExp(r'^sb_publishable_[A-Za-z0-9_-]+$').hasMatch(key)) {
    runApp(
      const MyApp(sessionMessage: 'Supabase yapılandırmasını kontrol et.'),
    );
    return;
  }

  try {
    final appLinks = defaultTargetPlatform == TargetPlatform.android
        ? AppLinks()
        : null;
    final storage = SecureSessionStorage(projectRef: projectRef);
    final sdk = await Supabase.initialize(
      url: endpoint.origin,
      publishableKey: key,
      debug: false,
      authOptions: FlutterAuthClientOptions(
        detectSessionInUri: false,
        localStorage: storage,
        pkceAsyncStorage: storage,
      ),
    );
    runApp(
      MyApp(
        venueCatalog: VenueCatalogRepository(sdk.client),
        extract: GeminiSearch(sdk.client).extract,
        venueCalendarRepository: VenueCalendarRepository(sdk.client),
        profileRepository: ProfileRepository(sdk.client),
        reservationRepository: ReservationRpcRepository(sdk.client),
        reservationJournal: SqliteReservationJournal(
          'reservation_operations_$projectRef.db',
        ),
        phoneDemo: kDebugMode ? phoneDemo : null,
        authSession: AuthSessionController(
          sdk.client.auth,
          storage,
          googleLinks: appLinks?.uriLinkStream,
        ),
      ),
    );
  } catch (_) {
    runApp(const MyApp(sessionMessage: 'Güvenli oturum başlatılamadı.'));
  }
}

class MyApp extends StatefulWidget {
  const MyApp({
    super.key,
    this.authSession,
    this.sessionMessage,
    this.venueCatalog,
    this.extract,
    this.venueCalendarRepository,
    this.profileRepository,
    this.phoneDemo,
    this.reservationRepository,
    this.reservationJournal,
  });

  final VenueCatalogRepository? venueCatalog;
  final DraftExtractor? extract;
  final VenueCalendarRepository? venueCalendarRepository;
  final ProfileRepository? profileRepository;
  final PhoneVerificationGateway? phoneDemo;
  final AuthSessionController? authSession;
  final ReservationRpcRepository? reservationRepository;
  final ReservationJournal? reservationJournal;
  final String? sessionMessage;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  static const _venueDetailRoute = 'venue-detail';
  static const _profileRoute = 'profile';
  static const _bookingAccountRoute = 'booking-account';
  static const _reservationOperationsRoute = 'reservation-operations';
  static const _reservationsRoute = 'customer-reservations';
  ReservationConfirmationCoordinator? _confirmation;

  @override
  void initState() {
    super.initState();
    final session = widget.authSession;
    final journal = widget.reservationJournal;
    final repository = widget.reservationRepository;
    if (session != null &&
        journal != null &&
        repository != null &&
        widget.phoneDemo == null) {
      _confirmation = ReservationConfirmationCoordinator(
        journal,
        repository,
        session: session,
      );
    }
  }

  Future<void> _openServerReview(
    BuildContext context,
    String ownerId,
    ReservationQuoteRequest request,
    int previousTotalKurus,
  ) => Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => ReservationCheckoutScreen(
        session: widget.authSession!,
        coordinator: _confirmation!,
        ownerId: ownerId,
        loadQuote: () =>
            widget.reservationRepository!.prepareQuote(ownerId, request),
        previousTotalKurus: previousTotalKurus,
      ),
    ),
  );

  late final _router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, _) {
          final repository = widget.venueCatalog;
          final calendar = widget.venueCalendarRepository;
          final authSession = widget.authSession;
          if (repository == null) {
            return MyHomePage(
              title: 'Bitirme Projesi - Deneme',
              authSession: authSession,
              sessionMessage: widget.sessionMessage,
            );
          }
          return VenueCatalogScreen(
            loadVenues: repository.listIzmitVenues,
            extract: widget.extract,
            accountPanel: authSession == null
                ? null
                : SessionPanel(
                    controller: authSession,
                    previewAction:
                        kDebugMode &&
                            const bool.fromEnvironment('BOOKING_PREVIEW')
                        ? const BookingPreparationPreviewEntry()
                        : null,
                    buildVenueCalendarEntry: calendar == null
                        ? null
                        : (ownerId) => VenueCalendarEntry(
                            key: ValueKey(ownerId),
                            session: authSession,
                            ownerId: ownerId,
                            repository: calendar,
                            customerView: CalendarCustomerDemo.enabled
                                ? (
                                    venueId: CalendarCustomerDemo.venueId,
                                    build: (day) => CalendarCustomerDemo(day),
                                  )
                                : null,
                            preview:
                                kDebugMode &&
                                    const bool.fromEnvironment(
                                      'VENUE_CALENDAR_PREVIEW',
                                    )
                                ? VenueCalendarPreview()
                                : null,
                            journal: switch (widget.reservationJournal) {
                              final VenueIntervalJournal journal => journal,
                              _ => null,
                            },
                          ),
                    onOpenProfile: widget.profileRepository == null
                        ? null
                        : () => context.pushNamed<void>(_profileRoute),
                    onOpenReservations: widget.reservationRepository == null
                        ? null
                        : () => context.pushNamed<void>(_reservationsRoute),
                    onOpenReservationOperations: _confirmation == null
                        ? null
                        : () => context.pushNamed<void>(
                            _reservationOperationsRoute,
                          ),
                  ),
            onOpenVenue: (venueId, preview) => context.pushNamed<void>(
              _venueDetailRoute,
              pathParameters: {'venueId': venueId},
              extra: preview,
            ),
          );
        },
        routes: [
          GoRoute(
            path: 'rezervasyonlarim',
            name: _reservationsRoute,
            redirect: (_, _) =>
                widget.reservationRepository == null ||
                    widget.authSession?.signedInUserId == null
                ? '/'
                : null,
            builder: (_, _) {
              final session = widget.authSession;
              final ownerId = session?.signedInUserId;
              final repository = widget.reservationRepository;
              if (session == null || ownerId == null || repository == null) {
                return Scaffold(
                  appBar: AppBar(title: const Text('Rezervasyonlarım')),
                  body: const Center(
                    child: Text('Rezervasyonlarını görmek için giriş yap.'),
                  ),
                );
              }
              return CustomerReservationsScreen(
                session: session,
                ownerId: ownerId,
                repository: repository,
              );
            },
          ),
          GoRoute(
            path: 'rezervasyon-islemlerim',
            name: _reservationOperationsRoute,
            redirect: (_, _) =>
                _confirmation == null ||
                    widget.authSession?.signedInUserId == null
                ? '/'
                : null,
            builder: (context, _) {
              final session = widget.authSession;
              final ownerId = session?.signedInUserId;
              final coordinator = _confirmation;
              if (session == null || ownerId == null || coordinator == null) {
                return Scaffold(
                  appBar: AppBar(title: const Text('Rezervasyon işlemlerim')),
                  body: const Center(
                    child: Text('İşlemleri görmek için giriş yap.'),
                  ),
                );
              }
              return ReservationCheckoutScreen(
                session: session,
                coordinator: coordinator,
                ownerId: ownerId,
                onOpenReservations: widget.reservationRepository == null
                    ? null
                    : () => context.pushNamed<void>(_reservationsRoute),
                previewAction:
                    kDebugMode && const bool.fromEnvironment('BOOKING_PREVIEW')
                    ? const OperationsPreviewEntry()
                    : null,
              );
            },
          ),
          GoRoute(
            path: 'profil',
            name: _profileRoute,
            redirect: (_, _) =>
                widget.authSession == null || widget.profileRepository == null
                ? '/'
                : null,
            builder: (_, _) => AccountProfileScreen(
              controller: widget.authSession!,
              repository: widget.profileRepository!,
            ),
          ),
          GoRoute(
            path: 'rezervasyon-hazirligi',
            name: _bookingAccountRoute,
            redirect: (_, _) =>
                widget.authSession == null || widget.profileRepository == null
                ? '/'
                : null,
            builder: (context, state) => BookingAccountScreen(
              selectionSummary: switch (state.extra) {
                final VenueBookingPlan plan => VenueSelectionSummary(plan),
                _ => null,
              },
              controller: widget.authSession!,
              repository: widget.profileRepository!,
              openProfile: () => context.pushNamed<void>(_profileRoute),
              phoneDemo: widget.phoneDemo,
              serverReviewAvailable: _confirmation != null,
            ),
          ),
          GoRoute(
            path: 'mekanlar/:venueId',
            name: _venueDetailRoute,
            redirect: (_, _) => widget.venueCatalog == null ? '/' : null,
            builder: (_, state) {
              final repository = widget.venueCatalog!;
              final preview = state.extra;
              final session = widget.authSession;
              return VenueDetailScreen(
                venueId: state.pathParameters['venueId']!,
                loadDetail: repository.getVenueDetail,
                loadCandidates: repository.getVenueCandidates,
                loadReviews: repository.listVenueReviews,
                loadSelection: repository.previewReservationSelection,
                preview: preview is VenueSearchPreview ? preview : null,
                accountStep: session == null || widget.profileRepository == null
                    ? null
                    : (
                        controller: session,
                        openServerReview: _confirmation == null
                            ? null
                            : _openServerReview,
                        open: (context, plan) =>
                            context.pushNamed<BookingReviewContact>(
                              _bookingAccountRoute,
                              extra: plan,
                            ),
                      ),
              );
            },
          ),
        ],
      ),
    ],
    errorBuilder: (context, _) => Scaffold(
      appBar: AppBar(title: const Text('Bitirme Projesi')),
      body: Center(
        child: TextButton(
          onPressed: () => context.go('/'),
          child: const Text('Ekran bulunamadı. Ana sayfaya dön.'),
        ),
      ),
    ),
  );

  @override
  void dispose() {
    _confirmation?.dispose();
    if (widget.reservationJournal case final SqliteReservationJournal journal) {
      unawaited(journal.close());
    }
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Bitirme Projesi',
      locale: const Locale('tr'),
      supportedLocales: const [Locale('tr')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      debugShowCheckedModeBanner: false,
      theme: CelebrationTheme.light(),
      builder: (_, child) => ListenableProvider<AuthSessionController?>.value(
        value: widget.authSession,
        child: child!,
      ),
      routerConfig: _router,
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({
    super.key,
    required this.title,
    this.authSession,
    this.sessionMessage,
  });

  // This widget is the home page of your application. It is stateful, meaning
  // that it has a State object (defined below) that contains fields that affect
  // how it looks.

  // This class is the configuration for the state. It holds the values (in this
  // case the title) provided by the parent (in this case the App widget) and
  // always marked "final".

  final String title;
  final AuthSessionController? authSession;
  final String? sessionMessage;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  int _counter = 0;

  void _incrementCounter() {
    setState(() {
      // This call to setState tells the Flutter framework that something has
      // changed in this State, which causes it to rerun the build method below
      // so that the display can reflect the updated values. If we changed
      // _counter without calling setState(), then the build method would not be
      // called again, and so nothing would appear to happen.
      _counter++;
    });
  }

  @override
  Widget build(BuildContext context) {
    // This method is rerun every time setState is called, for instance as done
    // by the _incrementCounter method above.
    //
    // The Flutter framework has been optimized to make rerunning build methods
    // fast, so that you can just rebuild anything that needs updating rather
    // than having to individually change instances of widgets.
    return Scaffold(
      appBar: AppBar(
        // TRY THIS: Try changing the color here to a specific color (to
        // Colors.amber, perhaps?) and trigger a hot reload to see the AppBar
        // change color while the other colors stay the same.
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        // Here we take the value from the MyHomePage object that was created by
        // the App.build method, and use it to set our appbar title.
        title: Text(widget.title),
      ),
      body: Center(
        // Center is a layout widget. It takes a single child and positions it
        // in the middle of the parent.
        child: Column(
          // Column is also a layout widget. It takes a list of children and
          // arranges them vertically. By default, it sizes itself to fit its
          // children horizontally, and tries to be as tall as its parent.
          //
          // Column has various properties to control how it sizes itself and
          // how it positions its children. Here we use mainAxisAlignment to
          // center the children vertically; the main axis here is the vertical
          // axis because Columns are vertical (the cross axis would be
          // horizontal).
          //
          // TRY THIS: Invoke "debug painting" (choose the "Toggle Debug Paint"
          // action in the IDE, or press "p" in the console), to see the
          // wireframe for each widget.
          mainAxisAlignment: .center,
          children: [
            if (widget.sessionMessage case final message?) Text(message),
            if (widget.authSession case final controller?)
              SessionPanel(controller: controller),
            const Text('You have pushed the button this many times:'),
            Text(
              '$_counter',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _incrementCounter,
        tooltip: 'Increment',
        child: const Icon(Icons.add),
      ),
    );
  }
}
