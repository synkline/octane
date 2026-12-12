import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:octane/features/auth/auth_controller.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:octane/core/config/env_config.dart';
import 'package:octane/core/theme/app_colors.dart';
import 'package:octane/features/map/map_controller.dart';
import 'package:octane/features/stations/station.dart';
import 'package:octane/features/stations/station_verification_label.dart';
import 'package:octane/features/stations/report_availability_sheet.dart';
import 'package:octane/features/stations/report_image.dart';
import 'package:octane/features/stations/pending_evidence_upload.dart';
import 'package:octane/features/stations/photo_queue_controller.dart';
import 'package:octane/features/stations/nearby_controller.dart';
import 'package:octane/features/stations/discovery_format.dart';

Future<void> showStationDetails(
  BuildContext context,
  FuelStation station, {
  ValueChanged<FuelStation>? onViewOnMap,
  NearbyStations? policy,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  isDismissible: false,
  enableDrag: false,
  backgroundColor: AppColors.darkSurface,
  builder:
      (context) => _StationDetails(
        station: station,
        onViewOnMap: onViewOnMap,
        policy: policy,
      ),
);

class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key});

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen> {
  MapLibreMapController? _mapController;
  String? _drawnFor;
  bool _styleReady = false;
  FuelStation? _focusedStation;
  bool _focusOpened = false;
  bool _noStationsCardDismissed = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (!mounted) return;
      final selected = ref.read(selectedMapStationProvider);
      if (selected != null) {
        _focusedStation = selected;
        ref
            .read(mapControllerProvider.notifier)
            .adoptSelection(
              selected,
              ref.read(nearbyControllerProvider.notifier).location,
              discovery: ref.read(nearbyControllerProvider).result,
            );
        ref.read(selectedMapStationProvider.notifier).state = null;
        _syncMap();
      } else if (ref.read(mapControllerProvider).valueOrNull == null) {
        ref.read(mapControllerProvider.notifier).load();
      }
    });
  }

  void _onMapCreated(MapLibreMapController controller) {
    _mapController = controller;
    controller.onCircleTapped.add((circle) {
      final stationId = circle.data?['station_id'] as String?;
      final data = ref.read(mapControllerProvider).valueOrNull;
      if (stationId != null && data != null) {
        final matches = data.nearby.stations.where(
          (item) => item.id == stationId,
        );
        final station =
            matches.isEmpty
                ? (_focusedStation?.id == stationId ? _focusedStation : null)
                : matches.first;
        if (station != null) _showStation(station);
      }
    });
    _syncMap();
  }

  void _onStyleLoaded() {
    _styleReady = true;
    // MapLibre reloads the style after Android activity recreation; its annotations
    // are cleared even when the map data key itself has not changed.
    _drawnFor = null;
    _syncMap();
  }

  Future<void> _syncMap() async {
    final controller = _mapController;
    final data = ref.read(mapControllerProvider).valueOrNull;
    if (controller == null || !_styleReady || data == null) return;
    final mapKey =
        '${data.location.latitude},${data.location.longitude}:${_focusedStation?.id}:'
        '${data.nearby.stations.map((station) => '${station.id}:${station.verified}').join(',')}';
    if (_drawnFor == mapKey) return;
    _drawnFor = mapKey;
    await controller.animateCamera(
      CameraUpdate.newLatLngZoom(
        LatLng(
          _focusedStation?.latitude ?? data.location.latitude,
          _focusedStation?.longitude ?? data.location.longitude,
        ),
        EnvConfig.initialZoom,
      ),
    );
    await controller.clearCircles();
    final markerColor =
        '#${AppColors.primary.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}';
    final stations = [...data.nearby.stations];
    if (_focusedStation != null &&
        !stations.any((s) => s.id == _focusedStation!.id)) {
      stations.add(_focusedStation!);
    }
    for (final station in stations) {
      if (!mounted) return;
      await controller.addCircle(
        CircleOptions(
          geometry: LatLng(station.latitude, station.longitude),
          circleRadius: station.id == _focusedStation?.id ? 14 : 9,
          circleColor: station.verified ? markerColor : '#FFB74D',
          circleOpacity: station.verified ? 1 : 0.25,
          circleStrokeColor: station.verified ? '#FFFFFF' : '#FFB74D',
          circleStrokeWidth: station.verified ? 2 : 3,
        ),
        {'station_id': station.id},
      );
    }
    if (mounted && _focusedStation != null && !_focusOpened) {
      _focusOpened = true;
      _showStation(_focusedStation!);
    }
  }

  void _showStation(FuelStation station) {
    showStationDetails(
      context,
      station,
      policy: ref.read(mapControllerProvider).valueOrNull?.nearby,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(mapControllerProvider);
    ref.listen(mapControllerProvider, (_, next) {
      if (next.hasValue) _syncMap();
    });
    final data = state.valueOrNull;
    final cameraTarget =
        data == null
            ? const LatLng(
              EnvConfig.initialLatitude,
              EnvConfig.initialLongitude,
            )
            : LatLng(
              _focusedStation?.latitude ?? data.location.latitude,
              _focusedStation?.longitude ?? data.location.longitude,
            );

    return Stack(
      children: [
        MapLibreMap(
          styleString: EnvConfig.mapStyleUrl,
          initialCameraPosition: CameraPosition(
            target: cameraTarget,
            zoom: EnvConfig.initialZoom,
          ),
          onMapCreated: _onMapCreated,
          onStyleLoadedCallback: _onStyleLoaded,
          myLocationEnabled: data != null,
          trackCameraPosition: true,
          compassEnabled: true,
          attributionButtonPosition: AttributionButtonPosition.bottomRight,
        ),
        if (state.isLoading)
          const Center(
            child: CircularProgressIndicator(color: AppColors.primary),
          ),
        if (state.hasError)
          _StatusCard(
            icon: Icons.location_off,
            message: _friendlyError(state.error!),
            action: 'Try again',
            onPressed: () => ref.read(mapControllerProvider.notifier).load(),
          ),
        if (
          data != null &&
          data.nearby.stations.isEmpty &&
          !_noStationsCardDismissed
        )
          _StatusCard(
            icon: Icons.local_gas_station_outlined,
            message: 'No fuel stations found nearby.',
            action: 'Refresh',
            onPressed: () => ref.read(mapControllerProvider.notifier).load(),
            onClose: () => setState(() => _noStationsCardDismissed = true),
          ),
        const Positioned(
          bottom: 28,
          left: 12,
          child: Card(
            child: Padding(
              padding: EdgeInsets.all(8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.circle, size: 12, color: AppColors.primary),
                  Text(' Verified  '),
                  Icon(
                    Icons.circle_outlined,
                    size: 14,
                    color: Color(0xFFFFB74D),
                  ),
                  Text(' Unverified'),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          top: 12,
          right: 12,
          child: FloatingActionButton.small(
            heroTag: 'refresh-map',
            backgroundColor: AppColors.darkSurface,
            foregroundColor: Colors.white,
            onPressed: () => ref.read(mapControllerProvider.notifier).load(),
            child: const Icon(Icons.refresh),
          ),
        ),
      ],
    );
  }

  String _friendlyError(Object error) {
    final message = error.toString();
    if (message.contains('permanently denied')) {
      return 'Location access is blocked. Enable it in your device settings to find nearby stations.';
    }
    if (message.contains('permissions are denied')) {
      return 'Location permission is needed to find nearby stations.';
    }
    if (message.contains('disabled on device')) {
      return 'Turn on device location to find nearby stations.';
    }
    return 'Could not load your location or nearby stations. Check your connection and retry.';
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.icon,
    required this.message,
    required this.action,
    required this.onPressed,
    this.onClose,
  });
  final IconData icon;
  final String message;
  final String action;
  final VoidCallback onPressed;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) => Center(
    child: Card(
      margin: const EdgeInsets.all(24),
      color: AppColors.darkSurface,
      child: Stack(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(20, 20, onClose == null ? 20 : 52, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 36, color: AppColors.primary),
                const SizedBox(height: 12),
                Text(message, textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton(onPressed: onPressed, child: Text(action)),
              ],
            ),
          ),
          if (onClose != null)
            Positioned(
              top: 2,
              right: 2,
              child: IconButton(
                tooltip: 'Close',
                onPressed: onClose,
                icon: const Icon(Icons.close),
              ),
            ),
        ],
      ),
    ),
  );
}

class _StationDetails extends ConsumerStatefulWidget {
  const _StationDetails({required this.station, this.onViewOnMap, this.policy});
  final FuelStation station;
  final ValueChanged<FuelStation>? onViewOnMap;
  final NearbyStations? policy;

  @override
  ConsumerState<_StationDetails> createState() => _StationDetailsState();
}

class _StationDetailsState extends ConsumerState<_StationDetails> {
  late FuelStation _station = widget.station;
  late Future<List<StationImageEvidence>> _evidenceFuture;
  bool _retryingEvidence = false;
  String? _pendingUploadError;

  @override
  void initState() {
    super.initState();
    _evidenceFuture = _loadEvidence();
  }

  Future<List<StationImageEvidence>> _loadEvidence() =>
      ref.read(stationRepositoryProvider).getStationEvidence(_station.id);

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _station.name,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  tooltip: 'Close station',
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              _station.hasDistance
                  ? '${_station.brand}  ·  ${_distance(_station.distanceMeters)} away'
                  : _station.brand,
            ),
            StationVerificationLabel(station: _station),
            if (_station.source == 'OSM') const Text('Source: OpenStreetMap'),
            TextButton.icon(
              icon: const Icon(Icons.info_outline),
              label: const Text('Open station details'),
              onPressed: () {
                final router = GoRouter.of(context);
                Navigator.of(context).pop();
                router.push('/stations/${_station.id}', extra: _station);
              },
            ),
            if (widget.onViewOnMap != null)
              TextButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onViewOnMap!(_station);
                },
                icon: const Icon(Icons.map_outlined),
                label: const Text('View on map'),
              ),
            const SizedBox(height: 14),
            Text(
              'Fuel availability',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (_station.fuels.isEmpty)
              const Text(
                'Fuel offerings have not yet been established. Availability reporting requires a known supported fuel.',
              ),
            ..._station.fuels.map(
              (fuel) => ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.local_gas_station,
                  color: _statusColor(fuel.availability),
                ),
                title: Text(fuel.name),
                subtitle: Text(formatFreshness(fuel, policy: widget.policy)),
                trailing: Text(
                  'Last reported\n${_statusText(fuel.availability)}',
                ),
              ),
            ),
            _buildEvidenceSection(),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed:
                    _station.fuels.isEmpty
                        ? null
                        : () async {
                          if (ref.read(authControllerProvider).userId == null) {
                            final loggedIn = await context.push<bool>('/login');
                            if (loggedIn != true ||
                                !context.mounted ||
                                ref.read(authControllerProvider).userId ==
                                    null) {
                              return;
                            }
                          }
                          final updated =
                              await showModalBottomSheet<FuelStation>(
                                context: context,
                                isScrollControlled: true,
                                backgroundColor: AppColors.darkSurface,
                                builder:
                                    (context) => ReportAvailabilitySheet(
                                      station: _station,
                                    ),
                              );
                          if (updated != null && mounted) {
                            setState(() {
                              _station = updated;
                              _evidenceFuture = _loadEvidence();
                            });
                          }
                        },
                icon: const Icon(Icons.edit_location_alt),
                label: const Text('Report availability'),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _buildEvidenceSection() {
    final pending = ref.watch(pendingEvidenceUploadProvider);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (pending != null &&
            pending.stationId == _station.id &&
            pending.userId == ref.watch(authControllerProvider).userId)
          _buildPendingEvidenceCard(pending),
        _buildEvidenceGallery(),
      ],
    );
  }

  Widget _buildPendingEvidenceCard(PendingEvidenceUpload pending) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'This report was submitted; its photo is still waiting to upload.',
          ),
          if (_pendingUploadError != null) ...[
            const SizedBox(height: 4),
            Text(
              _pendingUploadError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed:
                  _retryingEvidence
                      ? null
                      : () => _retryPendingEvidence(pending),
              icon:
                  _retryingEvidence
                      ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                      : const Icon(Icons.refresh),
              label: Text(
                _retryingEvidence ? 'Uploading…' : 'Retry photo upload',
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Future<void> _retryPendingEvidence(PendingEvidenceUpload pending) async {
    if (_retryingEvidence ||
        ref.read(authControllerProvider).userId != pending.userId) {
      return;
    }
    final epoch = ref.read(authControllerProvider.notifier).generation;
    setState(() {
      _retryingEvidence = true;
      _pendingUploadError = null;
    });
    try {
      final queue = ref.read(photoQueueProvider.notifier);
      final saved = pending.id == null ? await queue.enqueue(pending) : pending;
      if (!await queue.retry(saved)) throw StateError('Photo remains pending');
      if (!mounted ||
          ref.read(authControllerProvider).userId != pending.userId ||
          ref.read(authControllerProvider.notifier).generation != epoch) {
        return;
      }
      ref.read(discoveryRevisionProvider.notifier).state++;
      if (ref.read(pendingEvidenceUploadProvider)?.reportId ==
          pending.reportId) {
        ref.read(pendingEvidenceUploadProvider.notifier).state = null;
      }
      try {
        await ref.read(mapControllerProvider.notifier).load();
      } catch (_) {
        // Photo upload already succeeded; a location refresh can be retried later.
      }
      if (mounted &&
          ref.read(authControllerProvider).userId == pending.userId &&
          ref.read(authControllerProvider.notifier).generation == epoch) {
        final stations =
            ref.read(mapControllerProvider).valueOrNull?.nearby.stations ??
            const <FuelStation>[];
        final matches = stations.where((station) => station.id == _station.id);
        final refreshed = matches.isEmpty ? null : matches.first;
        setState(() {
          if (refreshed != null) _station = refreshed;
          _evidenceFuture = _loadEvidence();
          _pendingUploadError = null;
        });
      }
    } catch (_) {
      if (mounted &&
          ref.read(authControllerProvider).userId == pending.userId &&
          ref.read(authControllerProvider.notifier).generation == epoch) {
        setState(
          () =>
              _pendingUploadError =
                  'Photo remains pending. Open Profile → Pending uploads for its status, retry or discard. The report is saved.',
        );
      }
    } finally {
      if (mounted) setState(() => _retryingEvidence = false);
    }
  }

  Widget _buildEvidenceGallery() => FutureBuilder<List<StationImageEvidence>>(
    future: _evidenceFuture,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting) {
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 8),
              Text('Loading photo evidence…'),
            ],
          ),
        );
      }
      if (snapshot.hasError) {
        return Row(
          children: [
            const Expanded(child: Text('Photo evidence could not be loaded.')),
            IconButton(
              tooltip: 'Retry evidence',
              onPressed:
                  () => setState(() => _evidenceFuture = _loadEvidence()),
              icon: const Icon(Icons.refresh),
            ),
          ],
        );
      }
      final evidence = snapshot.data ?? const <StationImageEvidence>[];
      if (evidence.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 14),
          Text(
            'Photo evidence',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 142,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: evidence.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                final item = evidence[index];
                return InkWell(
                  onTap: () => _showEvidence(item),
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 112,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: CachedNetworkImage(
                            imageUrl: _imageUrl(item.imageUrl),
                            width: 112,
                            height: 98,
                            fit: BoxFit.cover,
                            placeholder:
                                (_, __) => const SizedBox(
                                  width: 112,
                                  height: 98,
                                  child: Center(
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                ),
                            errorWidget:
                                (_, __, ___) => const SizedBox(
                                  width: 112,
                                  height: 98,
                                  child: Center(
                                    child: Icon(Icons.broken_image_outlined),
                                  ),
                                ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${item.fuelTypeName} · ${item.freshness.toLowerCase()}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                        Text(
                          item.reportedAt.toLocal().toString().substring(0, 16),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      );
    },
  );

  String _imageUrl(String path) =>
      Uri.parse(EnvConfig.apiBaseUrl).resolve(path).toString();

  Future<void> _showEvidence(StationImageEvidence evidence) => showDialog<void>(
    context: context,
    builder:
        (context) => AlertDialog(
          title: Text('${evidence.fuelTypeName} report photo'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 320,
                height: 320,
                child: InteractiveViewer(
                  child: CachedNetworkImage(
                    imageUrl: _imageUrl(evidence.imageUrl),
                    fit: BoxFit.contain,
                    placeholder:
                        (_, __) =>
                            const Center(child: CircularProgressIndicator()),
                    errorWidget:
                        (_, __, ___) => const Center(
                          child: Icon(Icons.broken_image_outlined, size: 48),
                        ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '${evidence.availabilityStatus.toLowerCase()} · ${evidence.freshness.toLowerCase()} · ${evidence.reportedAt.toLocal().toString().substring(0, 16)}',
              ),
              if (evidence.freshness == 'AGING' ||
                  evidence.freshness == 'STALE')
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'This photo is from an older report and may not show current availability.',
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
  );

  static String _distance(double meters) =>
      meters >= 1000
          ? '${(meters / 1000).toStringAsFixed(1)} km'
          : '${meters.round()} m';

  static String _statusText(FuelAvailability status) => switch (status) {
    FuelAvailability.available => 'Available',
    FuelAvailability.unavailable => 'Unavailable',
    FuelAvailability.limited => 'Limited',
    FuelAvailability.unknown => 'Unknown',
  };

  static Color _statusColor(FuelAvailability status) => switch (status) {
    FuelAvailability.available => AppColors.statusAvailable,
    FuelAvailability.unavailable => AppColors.statusUnavailable,
    FuelAvailability.limited => AppColors.statusLimited,
    FuelAvailability.unknown => AppColors.statusUnknown,
  };
}
