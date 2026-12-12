import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:octane/core/location/location_service.dart';
import 'package:octane/core/network/api_client.dart';
import 'package:octane/features/auth/auth_controller.dart';
import 'package:octane/features/map/map_controller.dart';
import 'package:octane/features/stations/discovery_filters.dart';
import 'package:octane/features/stations/discovery_format.dart';
import 'package:octane/features/stations/nearby_controller.dart';
import 'package:octane/features/stations/nearby_screen.dart';
import 'package:octane/features/stations/report_image.dart';
import 'package:octane/features/stations/station.dart';
import 'package:octane/features/stations/station_contribution.dart';
import 'package:octane/features/stations/station_repository.dart';
import 'helpers/auth_fakes.dart';

const _station = FuelStation(
  id: 'station-a',
  name: 'Nerul fuel stop',
  brand: 'Test Operator',
  address: 'Sector Twenty, Nerul',
  latitude: 19.049,
  longitude: 73.027,
  distanceMeters: 450,
  verificationStatus: 'COMMUNITY_ADDED',
  isVerified: false,
  fuels: [
    StationFuel(
      id: 'cng',
      name: 'Catalog CNG',
      category: 'GAS',
      availability: FuelAvailability.unknown,
    ),
  ],
);
const _results = NearbyStations(radiusMeters: 5000, stations: [_station]);
const _empty = NearbyStations(radiusMeters: 5000, stations: []);
const _catalog = FuelCatalog(
  fuels: [
    CatalogFuel(id: 'cng', name: 'Catalog CNG', category: 'GAS'),
    CatalogFuel(id: 'petrol', name: 'Catalog Petrol', category: 'CONVENTIONAL'),
  ],
  policy: StationCreationPolicy(
    maxGpsAccuracy: 35,
    maxDistance: 150,
    south: 19.015,
    north: 19.055,
    west: 72.995,
    east: 73.035,
  ),
);

class _Location extends LocationService {
  int calls = 0;
  Object? error;
  Future<GpsReading>? pending;
  @override
  Future<GpsReading> getCurrentLocation({Duration? timeLimit}) async {
    calls++;
    if (error != null) throw error!;
    if (pending != null) return pending!;
    return GpsReading(
      latitude: 19.049,
      longitude: 73.027,
      accuracyMeters: 80,
      timestamp: DateTime.now(),
    ); // Browsing allows coarse fixes.
  }
}

class _Repository extends StationRepository {
  _Repository() : super(ApiClient());
  int catalogCalls = 0;
  final requests = <DiscoveryFilters>[];
  Future<FuelCatalog>? catalogFuture;
  final responses = <Future<NearbyStations>>[];
  NearbyStations result = _results;
  Object? error;
  @override
  Future<FuelCatalog> getFuelCatalog() async {
    catalogCalls++;
    if (catalogFuture != null) return catalogFuture!;
    return _catalog;
  }

  @override
  Future<NearbyStations> discover({
    required double latitude,
    required double longitude,
    required DiscoveryFilters filters,
  }) async {
    requests.add(filters);
    if (responses.isNotEmpty) return responses.removeAt(0);
    if (error != null) throw error!;
    return result;
  }

  @override
  Future<List<StationImageEvidence>> getStationEvidence(
    String stationId,
  ) async => [];
}

Future<ProviderContainer> _mount(
  WidgetTester tester,
  _Repository repository, {
  _Location? location,
  ValueChanged<FuelStation>? onMap,
  GoRouter? router,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authControllerProvider.overrideWith((ref) => FakeAuthController()),
        stationRepositoryProvider.overrideWithValue(repository),
        locationServiceProvider.overrideWithValue(location ?? _Location()),
      ],
      child:
          router == null
              ? MaterialApp(home: NearbyScreen(onViewOnMap: onMap))
              : MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pump();
  return ProviderScope.containerOf(tester.element(find.byType(NearbyScreen)));
}

Future<void> _openFilters(WidgetTester tester) async {
  await tester.tap(find.byType(ExpansionTile));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _choose(WidgetTester tester, String label, String option) async {
  final dropdown = find.byWidgetPredicate(
    (w) => w is InputDecorator && w.decoration.labelText == label,
  );
  await tester.ensureVisible(dropdown);
  await tester.tap(dropdown);
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

void main() {
  WidgetController.hitTestWarningShouldBeFatal = true;
  test(
    'repository encodes repeated fuels and public discovery query',
    () async {
      final dio = Dio(BaseOptions(baseUrl: 'http://test/api/v1/'));
      RequestOptions? sent;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            sent = request;
            handler.resolve(
              Response(
                requestOptions: request,
                data: {'radius_m': 1000, 'stations': []},
              ),
            );
          },
        ),
      );
      await StationRepository(ApiClient(customDio: dio)).discover(
        latitude: 19.03,
        longitude: 73.01,
        filters: const DiscoveryFilters(
          query: ' Nerul ',
          fuelIds: ['cng', 'petrol'],
          availability: 'AVAILABLE',
          verification: 'UNVERIFIED',
          radiusMeters: 1000,
        ),
      );
      expect(sent!.uri.queryParametersAll['fuel_type_ids'], ['cng', 'petrol']);
      expect(sent!.queryParameters['q'], 'Nerul');
      expect(sent!.queryParameters['availability_status'], 'AVAILABLE');
      expect(sent!.queryParameters['verification'], 'UNVERIFIED');
      expect(sent!.queryParameters['sort'], 'distance');
      expect(sent!.headers.containsKey('Authorization'), false);
    },
  );

  test('distance formatting uses metres and straight-line kilometres', () {
    expect(formatDistance(450), '450 m');
    expect(formatDistance(1200), '1.2 km');
    expect(formatDistance(3500), '3.5 km');
  });

  test(
    'freshness handles missing future recent aging stale and UTC boundaries',
    () {
      final now = DateTime.utc(2026, 12, 10, 12);
      StationFuel fuel(Duration age) => StationFuel(
        id: 'cng',
        name: 'CNG',
        category: 'GAS',
        availability: FuelAvailability.available,
        reportedAt: now.subtract(age),
      );
      expect(
        formatFreshness(_station.fuels.first, now: now),
        'No availability reports',
      );
      expect(
        formatFreshness(fuel(const Duration(seconds: 20)), now: now),
        'Updated just now',
      );
      expect(
        formatFreshness(fuel(const Duration(minutes: 12)), now: now),
        'Updated 12 minutes ago',
      );
      expect(
        formatFreshness(fuel(const Duration(minutes: 30)), now: now),
        isNot(contains('Recent')),
      );
      expect(
        formatFreshness(fuel(const Duration(minutes: 31)), now: now),
        contains('Recent'),
      );
      expect(
        formatFreshness(fuel(const Duration(hours: 2)), now: now),
        contains('Recent'),
      );
      expect(
        formatFreshness(fuel(const Duration(hours: 3)), now: now),
        contains('Aging'),
      );
      expect(
        formatFreshness(fuel(const Duration(hours: 6)), now: now),
        contains('Aging'),
      );
      expect(
        formatFreshness(fuel(const Duration(hours: 7)), now: now),
        'Updated 7 hours ago · Stale',
      );
      expect(
        formatFreshness(fuel(const Duration(hours: 25)), now: now),
        'Updated yesterday · Stale',
      );
      expect(
        formatFreshness(fuel(const Duration(seconds: -1)), now: now),
        contains('future'),
      );
      expect(
        formatFreshness(
          fuel(const Duration(minutes: 31)),
          now: now,
          policy: const NearbyStations(
            radiusMeters: 5000,
            stations: [],
            freshMinutes: 60,
          ),
        ),
        isNot(contains('Recent')),
      );
    },
  );

  for (final oldFails in [false, true]) {
    test(
      'outdated ${oldFails ? 'error' : 'success'} cannot replace a newer result',
      () async {
        final repo = _Repository();
        final location = _Location();
        final old = Completer<NearbyStations>();
        final latest = Completer<NearbyStations>();
        repo.responses.addAll([old.future, latest.future]);
        final controller = NearbyController(location, repo);
        final first = controller.refresh();
        await Future<void>.delayed(Duration.zero);
        final second = controller.setFilters(
          const DiscoveryFilters(query: 'new'),
        );
        await Future<void>.delayed(Duration.zero);
        latest.complete(_results);
        await second;
        if (oldFails) {
          old.completeError(Exception('old failure'));
        } else {
          old.complete(_empty);
        }
        await first;
        expect(controller.state.result, _results);
        expect(controller.state.error, isNull);
        expect(controller.state.filters.query, 'new');
        controller.dispose();
      },
    );
  }

  test(
    'repeated refresh coalesces and filter requests reuse browsing GPS',
    () async {
      final repo = _Repository();
      final location = _Location();
      final pending = Completer<NearbyStations>();
      repo.responses.add(pending.future);
      final controller = NearbyController(location, repo);
      final one = controller.refresh();
      final two = controller.refresh();
      expect(identical(one, two), true);
      await Future<void>.delayed(Duration.zero);
      expect(repo.requests, hasLength(1));
      pending.complete(_results);
      await one;
      await controller.setFilters(const DiscoveryFilters(fuelIds: ['cng']));
      await controller.refresh();
      expect(location.calls, 1);
      await controller.refresh(recenter: true);
      expect(location.calls, 2);
      controller.dispose();
    },
  );

  test(
    'refresh failure preserves previous results and retry recovers',
    () async {
      final repo = _Repository();
      final controller = NearbyController(_Location(), repo);
      await controller.refresh();
      repo.error = Exception('offline');
      await controller.refresh();
      expect(controller.state.result, _results);
      expect(controller.state.error, isNotNull);
      repo.error = null;
      await controller.refresh();
      expect(controller.state.error, isNull);
      controller.dispose();
    },
  );

  test(
    'server default radius is applied and clear resets all controls',
    () async {
      final repo =
          _Repository()
            ..result = const NearbyStations(
              radiusMeters: 1000,
              defaultRadiusMeters: 1000,
              stations: [],
            );
      final controller = NearbyController(
        _Location(),
        repo,
        initialPolicy: Future.value(
          const FuelCatalog(
            fuels: [],
            policy: _catalogPolicy,
            defaultRadiusMeters: 1000,
            maxRadiusMeters: 2000,
          ),
        ),
      );
      await controller.refresh();
      expect(repo.requests.last.radiusMeters, 1000);
      await controller.setFilters(
        const DiscoveryFilters(
          query: 'x',
          fuelIds: ['cng'],
          availability: 'STALE',
          verification: 'VERIFIED',
          radiusMeters: 2000,
        ),
      );
      await controller.clear();
      expect(controller.state.filters.restricted, false);
      expect(controller.state.filters.radiusMeters, 1000);
      controller.dispose();
    },
  );

  test(
    'map selection preserves identity and centres without another discovery request',
    () {
      final repo = _Repository();
      final controller = MapController(_Location(), repo);
      controller.adoptSelection(_station, null);
      final data = controller.state.requireValue;
      expect(data.location.latitude, _station.latitude);
      expect(data.location.longitude, _station.longitude);
      expect(data.nearby.stations.single, same(_station));
      expect(repo.requests, isEmpty);
      controller.dispose();
    },
  );

  test(
    'contribution refresh waits for older discovery then requests updated data',
    () async {
      final repo = _Repository();
      final pending = Completer<NearbyStations>();
      repo.responses.add(pending.future);
      final controller = NearbyController(_Location(), repo);
      final old = controller.refresh();
      await Future<void>.delayed(Duration.zero);
      final afterContribution = controller.refreshAfterContribution();
      pending.complete(_empty);
      await old;
      await afterContribution;
      expect(repo.requests, hasLength(2));
      expect(controller.state.result, _results);
      controller.dispose();
    },
  );

  test('disposed controller ignores late network responses', () async {
    final repo = _Repository();
    final pending = Completer<NearbyStations>();
    repo.responses.add(pending.future);
    final controller = NearbyController(_Location(), repo);
    final request = controller.refresh();
    await Future<void>.delayed(Duration.zero);
    controller.dispose();
    pending.complete(_results);
    await request;
  });

  testWidgets('guest sees stations distance trust unknown and map action', (
    tester,
  ) async {
    final repo = _Repository();
    FuelStation? selected;
    await _mount(tester, repo, onMap: (station) => selected = station);
    await tester.pumpAndSettle();
    expect(find.text('Nearby stations'), findsOneWidget);
    expect(find.text('Nerul fuel stop'), findsOneWidget);
    expect(find.text('450 m'), findsOneWidget);
    expect(find.textContaining('Unverified station'), findsOneWidget);
    expect(find.textContaining('No availability reports'), findsOneWidget);
    expect(find.text('Log in'), findsNothing);
    await tester.ensureVisible(find.text('View on map'));
    await tester.tap(find.text('View on map'));
    expect(selected?.id, _station.id);
  });

  testWidgets(
    'initial GPS acquisition and station loading are bounded states',
    (tester) async {
      final gps = Completer<GpsReading>();
      final stations = Completer<NearbyStations>();
      final repo = _Repository()..responses.add(stations.future);
      await _mount(tester, repo, location: _Location()..pending = gps.future);
      expect(find.text('Finding your location…'), findsOneWidget);
      gps.complete(
        GpsReading(
          latitude: 19.04,
          longitude: 73.02,
          accuracyMeters: 80,
          timestamp: DateTime.now(),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      stations.complete(_results);
      await tester.pumpAndSettle();
      expect(find.text('Nerul fuel stop'), findsOneWidget);
    },
  );

  testWidgets('empty nearby results explain geographic scope', (tester) async {
    await _mount(tester, _Repository()..result = _empty);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('No stations nearby within this radius'),
      findsOneWidget,
    );
  });

  testWidgets('debounced search sends only latest text and supports clear', (
    tester,
  ) async {
    final repo = _Repository();
    await _mount(tester, repo);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'N');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(find.byType(TextField), 'Nerul');
    await tester.pump(const Duration(milliseconds: 349));
    expect(repo.requests, hasLength(1));
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpAndSettle();
    expect(repo.requests, hasLength(2));
    expect(repo.requests.last.query, 'Nerul');
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(repo.requests.last.query, '');
  });

  testWidgets('empty filtered results allow clearing restrictive filters', (
    tester,
  ) async {
    final repo = _Repository()..result = _empty;
    await _mount(tester, repo);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(
      find.text('No stations match your search and filters.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Clear filters'));
    await tester.pumpAndSettle();
    expect(repo.requests.last.restricted, false);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '',
    );
  });

  testWidgets(
    'network failure offers retry and retains results on refresh failure',
    (tester) async {
      final repo = _Repository();
      await _mount(tester, repo);
      await tester.pumpAndSettle();
      repo.error = DioException(
        requestOptions: RequestOptions(),
        type: DioExceptionType.connectionError,
      );
      await tester.tap(find.byTooltip('Refresh stations'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Check your network'), findsOneWidget);
      expect(find.text('Nerul fuel stop'), findsOneWidget);
      repo.error = null;
      await tester.ensureVisible(find.text('Retry'));
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Check your network'), findsNothing);
    },
  );

  for (final message in [
    'Location permissions are denied.',
    'Location permissions are permanently denied, enable in settings.',
    'Location services are disabled on device.',
    'TimeoutException: GPS',
  ]) {
    testWidgets('location recovery for $message', (tester) async {
      await _mount(
        tester,
        _Repository(),
        location: _Location()..error = Exception(message),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          message.contains('Timeout')
              ? 'GPS timed out'
              : message.contains('disabled')
              ? 'services are disabled'
              : message.contains('permanently')
              ? 'permanently denied'
              : 'permission was denied',
        ),
        findsOneWidget,
      );
      expect(find.text('Retry'), findsOneWidget);
    });
  }

  testWidgets(
    'fuel catalog loading and error can recover without blocking browsing',
    (tester) async {
      final catalog = Completer<FuelCatalog>();
      final repo = _Repository()..catalogFuture = catalog.future;
      await _mount(tester, repo);
      await _openFilters(tester);
      expect(find.text('Loading fuel catalog…'), findsOneWidget);
      catalog.completeError(Exception('offline'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Fuel catalog could not be loaded'),
        findsOneWidget,
      );
      expect(find.text('Nerul fuel stop'), findsOneWidget);
      repo.catalogFuture = null;
      await tester.tap(find.text('Retry fuels'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilterChip, 'Catalog CNG'), findsOneWidget);
    },
  );

  testWidgets(
    'fuel availability verification radius and clear update discovery',
    (tester) async {
      final repo = _Repository();
      await _mount(tester, repo);
      await tester.pumpAndSettle();
      await _openFilters(tester);
      await tester.ensureVisible(
        find.widgetWithText(FilterChip, 'Catalog CNG'),
      );
      await tester.tap(find.widgetWithText(FilterChip, 'Catalog CNG'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.widgetWithText(FilterChip, 'Catalog Petrol'),
      );
      await tester.tap(find.widgetWithText(FilterChip, 'Catalog Petrol'));
      await tester.pumpAndSettle();
      expect(repo.requests.last.fuelIds, ['cng', 'petrol']);
      await _choose(
        tester,
        'Reported availability',
        'Available (fresh ≤30 min)',
      );
      expect(repo.requests.last.availability, 'AVAILABLE');
      await _choose(tester, 'Station verification', 'Unverified stations');
      expect(repo.requests.last.verification, 'UNVERIFIED');
      await _choose(tester, 'Search radius', '1.0 km');
      expect(repo.requests.last.radiusMeters, 1000);
      await _choose(tester, 'Search radius', '50.0 km');
      expect(repo.requests.last.radiusMeters, 50000);
      await _choose(tester, 'Search radius', '100.0 km');
      expect(repo.requests.last.radiusMeters, 100000);
      await tester.ensureVisible(find.text('Clear all filters'));
      await tester.tap(find.text('Clear all filters'));
      await tester.pumpAndSettle();
      expect(repo.requests.last.restricted, false);
      expect(repo.requests.last.radiusMeters, 5000);
    },
  );

  testWidgets(
    'pull to refresh and contribution revision refresh current discovery',
    (tester) async {
      final repo = _Repository();
      final container = await _mount(tester, repo);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).first, const Offset(0, 400));
      await tester.pumpAndSettle();
      expect(repo.requests.length, 2);
      container.read(discoveryRevisionProvider.notifier).state++;
      await tester.pumpAndSettle();
      expect(repo.requests.length, 3);
    },
  );

  testWidgets(
    'station selection reuses details and preserves reporting action',
    (tester) async {
      await _mount(tester, _Repository());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nerul fuel stop'));
      await tester.pumpAndSettle();
      expect(find.text('Fuel availability'), findsOneWidget);
      expect(find.text('Report availability'), findsOneWidget);
      expect(find.text('View on map'), findsNWidgets(2));
      await tester.tap(find.byTooltip('Close station'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('view on map navigates and preserves the selected station ID', (
    tester,
  ) async {
    final router = GoRouter(
      initialLocation: '/nearby',
      routes: [
        GoRoute(path: '/nearby', builder: (_, __) => const NearbyScreen()),
        GoRoute(
          path: '/map',
          builder: (_, __) => const Scaffold(body: Text('Map destination')),
        ),
      ],
    );
    final container = await _mount(tester, _Repository(), router: router);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('View on map'));
    await tester.tap(find.text('View on map'));
    await tester.pumpAndSettle();
    expect(find.text('Map destination'), findsOneWidget);
    expect(container.read(selectedMapStationProvider)?.id, _station.id);
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
  });

  testWidgets('Nearby opens dedicated details and retains search on back', (
    tester,
  ) async {
    final router = GoRouter(
      initialLocation: '/nearby',
      routes: [
        GoRoute(path: '/nearby', builder: (_, __) => const NearbyScreen()),
        GoRoute(
          path: '/stations/:id',
          builder:
              (_, state) => Scaffold(
                appBar: AppBar(),
                body: Text('Dedicated ${state.pathParameters['id']}'),
              ),
        ),
      ],
    );
    final repo = _Repository();
    await _mount(tester, repo, router: router);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Nerul');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Open station details'));
    await tester.tap(find.text('Open station details'));
    await tester.pumpAndSettle();
    expect(find.text('Dedicated station-a'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Nerul',
    );
    expect(repo.requests.last.query, 'Nerul');
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
  });

  testWidgets('stale availability remains a last reported state', (
    tester,
  ) async {
    final now = DateTime.now().toUtc();
    final station = _station.copyWith(
      fuels: [
        StationFuel(
          id: 'cng',
          name: 'Catalog CNG',
          category: 'GAS',
          availability: FuelAvailability.available,
          reportedAt: now.subtract(const Duration(hours: 7)),
          freshness: 'STALE',
        ),
      ],
    );
    final repo =
        _Repository()
          ..result = NearbyStations(
            radiusMeters: 5000,
            stations: [station],
            evaluatedAt: now,
          );
    await _mount(tester, repo);
    await tester.pumpAndSettle();
    expect(find.textContaining('Last reported available'), findsOneWidget);
    expect(find.textContaining('Stale'), findsOneWidget);
  });
}

const _catalogPolicy = StationCreationPolicy(
  maxGpsAccuracy: 35,
  maxDistance: 150,
  south: 19.015,
  north: 19.055,
  west: 72.995,
  east: 73.035,
);
