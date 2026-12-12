import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:octane/features/map/map_screen.dart';
import 'package:octane/features/stations/discovery_format.dart';
import 'package:octane/features/stations/nearby_controller.dart';
import 'package:octane/features/stations/station.dart';
import 'package:octane/features/stations/station_verification_label.dart';

class NearbyScreen extends ConsumerStatefulWidget {
  const NearbyScreen({super.key, this.onViewOnMap});
  final ValueChanged<FuelStation>? onViewOnMap;
  @override
  ConsumerState<NearbyScreen> createState() => _NearbyScreenState();
}

class _NearbyScreenState extends ConsumerState<NearbyScreen> {
  final _search = TextEditingController();
  @override
  void initState() {
    super.initState();
    _search.text = ref.read(nearbyControllerProvider).filters.query;
    Future.microtask(() {
      if (!mounted) return;
      final state = ref.read(nearbyControllerProvider);
      if (state.result == null && !state.loading && state.error == null) {
        ref.read(nearbyControllerProvider.notifier).refresh();
      }
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _clear() {
    _search.clear();
    ref.read(nearbyControllerProvider.notifier).clear();
  }

  void _viewOnMap(FuelStation station) {
    ref.read(selectedMapStationProvider.notifier).state = station;
    if (widget.onViewOnMap != null) {
      widget.onViewOnMap!(station);
    } else {
      context.go('/map');
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(nearbyControllerProvider);
    final controller = ref.read(nearbyControllerProvider.notifier);
    final catalog = ref.watch(discoveryCatalogProvider);
    final filters = state.filters;
    final maxRadius =
        state.result?.maxRadiusMeters ?? catalog.valueOrNull?.maxRadiusMeters;
    final radii =
        <double>{
            500,
            1000,
            2000,
            5000,
            filters.radiusMeters,
            if (maxRadius != null && maxRadius >= 10000) 10000,
            if (maxRadius != null && maxRadius >= 50000) 50000,
            if (maxRadius != null && maxRadius >= 100000) 100000,
          }.where((r) => maxRadius == null || r <= maxRadius).toList()
          ..sort();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Nearby stations'),
        actions: [
          IconButton(
            tooltip: 'Refresh stations',
            onPressed: state.loading ? null : () => controller.refresh(),
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Retry location / recenter',
            onPressed:
                state.loading ? null : () => controller.refresh(recenter: true),
            icon: const Icon(Icons.my_location),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: controller.refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '${formatDistance(filters.radiusMeters)} radius · ${state.hasLocation ? 'Using browsing location' : 'Waiting for location'}',
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _search,
              maxLength: 200,
              onChanged: controller.setQuery,
              decoration: InputDecoration(
                hintText: 'Search name, brand or locality',
                prefixIcon: const Icon(Icons.search),
                counterText: '',
                suffixIcon: IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    _search.clear();
                    controller.setQuery('');
                  },
                ),
              ),
            ),
            const SizedBox(height: 8),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(filters.restricted ? 'Filters active' : 'Filters'),
              subtitle: const Text(
                'Fuel, availability, verification and radius',
              ),
              children: [
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Offered fuels · match any selection'),
                ),
                catalog.when(
                  loading:
                      () => const Padding(
                        padding: EdgeInsets.all(8),
                        child: Text('Loading fuel catalog…'),
                      ),
                  error:
                      (_, __) => Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Fuel catalog could not be loaded. Other discovery controls still work.',
                            ),
                          ),
                          TextButton(
                            onPressed:
                                () => ref.invalidate(discoveryCatalogProvider),
                            child: const Text('Retry fuels'),
                          ),
                        ],
                      ),
                  data:
                      (data) => Wrap(
                        spacing: 8,
                        children:
                            data.fuels
                                .map(
                                  (fuel) => FilterChip(
                                    label: Text(fuel.name),
                                    selected: filters.fuelIds.contains(fuel.id),
                                    onSelected:
                                        (selected) => controller.setFilters(
                                          filters.copyWith(
                                            fuelIds: [
                                              ...filters.fuelIds.where(
                                                (id) => id != fuel.id,
                                              ),
                                              if (selected) fuel.id,
                                            ],
                                          ),
                                        ),
                                  ),
                                )
                                .toList(),
                      ),
                ),
                DropdownButtonFormField<String>(
                  key: ValueKey('availability-${filters.availability}'),
                  initialValue: filters.availability ?? 'ALL',
                  decoration: const InputDecoration(
                    labelText: 'Reported availability',
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: 'ALL',
                      child: Text('All availability states'),
                    ),
                    DropdownMenuItem(
                      value: 'AVAILABLE',
                      child: Text(
                        'Available (fresh ≤${state.result?.freshMinutes ?? 30} min)',
                      ),
                    ),
                    const DropdownMenuItem(
                      value: 'UNAVAILABLE',
                      child: Text('Unavailable (fresh)'),
                    ),
                    const DropdownMenuItem(
                      value: 'LIMITED',
                      child: Text('Limited (fresh)'),
                    ),
                    const DropdownMenuItem(
                      value: 'UNKNOWN',
                      child: Text('Unknown'),
                    ),
                    const DropdownMenuItem(
                      value: 'STALE',
                      child: Text('Stale reports'),
                    ),
                  ],
                  onChanged:
                      (value) => controller.setFilters(
                        filters.copyWith(
                          availability: value,
                          clearAvailability: value == 'ALL',
                        ),
                      ),
                ),
                DropdownButtonFormField<String>(
                  key: ValueKey('verification-${filters.verification}'),
                  initialValue: filters.verification,
                  decoration: const InputDecoration(
                    labelText: 'Station verification',
                  ),
                  items: const [
                    DropdownMenuItem(value: 'ALL', child: Text('All stations')),
                    DropdownMenuItem(
                      value: 'VERIFIED',
                      child: Text('Verified stations'),
                    ),
                    DropdownMenuItem(
                      value: 'UNVERIFIED',
                      child: Text('Unverified stations'),
                    ),
                  ],
                  onChanged:
                      (value) => controller.setFilters(
                        filters.copyWith(verification: value),
                      ),
                ),
                DropdownButtonFormField<double>(
                  key: ValueKey('radius-${filters.radiusMeters}'),
                  initialValue: filters.radiusMeters,
                  decoration: const InputDecoration(labelText: 'Search radius'),
                  items:
                      radii
                          .map(
                            (r) => DropdownMenuItem(
                              value: r,
                              child: Text(formatDistance(r)),
                            ),
                          )
                          .toList(),
                  onChanged:
                      (value) => controller.setFilters(
                        filters.copyWith(radiusMeters: value),
                      ),
                ),
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.sort),
                  title: Text('Nearest first'),
                  subtitle: Text(
                    'Straight-line distances, not road travel distances',
                  ),
                ),
              ],
            ),
            if (filters.restricted ||
                filters.radiusMeters !=
                    (state.result?.defaultRadiusMeters ?? 5000))
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _clear,
                  child: const Text('Clear all filters'),
                ),
              ),
            if (state.loading) ...[
              const LinearProgressIndicator(),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  state.hasLocation
                      ? 'Loading stations…'
                      : 'Finding your location…',
                ),
              ),
            ],
            if (state.error != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      Text(discoveryError(state.error!)),
                      if (state.result != null)
                        const Text(
                          'Showing previous results; refresh did not complete.',
                        ),
                      TextButton(
                        onPressed:
                            () => controller.refresh(
                              recenter: !state.hasLocation,
                            ),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
            if (state.result != null &&
                !state.loading &&
                state.error == null &&
                state.result!.stations.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Column(
                  children: [
                    const Icon(Icons.local_gas_station_outlined, size: 48),
                    Text(
                      filters.restricted
                          ? 'No stations match your search and filters.'
                          : 'No stations nearby within this radius. Discovery covers Nerul; outside this area an empty list is expected.',
                    ),
                    if (filters.restricted)
                      TextButton(
                        onPressed: _clear,
                        child: const Text('Clear filters'),
                      ),
                  ],
                ),
              ),
            if (state.result?.hasMore == true)
              const Text(
                'Showing the nearest 100 matches. Narrow your search or radius for more specific results.',
              ),
            if (state.result != null) ...[
              const Text(
                'Last reported fuel states; availability is not guaranteed in real time.',
              ),
              if (state.loading)
                const Text('Showing previous results while updating.'),
              ...state.result!.stations.map(
                (station) => _stationCard(station, state),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _stationCard(FuelStation station, NearbyState state) {
    final selected = state.filters.fuelIds;
    final fuels = [...station.fuels]..sort(
      (a, b) => (selected.contains(b.id) ? 1 : 0).compareTo(
        selected.contains(a.id) ? 1 : 0,
      ),
    );
    final shown =
        selected.isEmpty
            ? fuels.take(3)
            : fuels.where((fuel) => selected.contains(fuel.id));
    final serverTime = state.result?.evaluatedAt;
    return Card(
      child: InkWell(
        onTap:
            () => showStationDetails(
              context,
              station,
              onViewOnMap: _viewOnMap,
              policy: state.result,
            ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      station.name,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  Text(formatDistance(station.distanceMeters)),
                ],
              ),
              if (station.brand.isNotEmpty) Text(station.brand),
              if (station.address.isNotEmpty || station.locality.isNotEmpty)
                Text(
                  station.address.isNotEmpty
                      ? station.address
                      : station.locality,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              StationVerificationLabel(station: station),
              const SizedBox(height: 8),
              ...shown.map(
                (fuel) => Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Text(
                    '${selected.contains(fuel.id) ? '✓ ' : ''}${fuel.name} — ${fuel.reportedAt == null ? 'Unknown' : 'Last reported ${availabilityLabel(fuel.availability).toLowerCase()}'}\n${formatFreshness(fuel, now: serverTime, policy: state.result)}',
                  ),
                ),
              ),
              if (fuels.isEmpty)
                const Text('Fuel offerings have not yet been established.'),
              if (selected.isEmpty && fuels.length > 3)
                Text('+${fuels.length - 3} more fuels in details'),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed:
                      () => context.push(
                        '/stations/${station.id}',
                        extra: station,
                      ),
                  icon: const Icon(Icons.info_outline),
                  label: const Text('Open station details'),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => _viewOnMap(station),
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('View on map'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
