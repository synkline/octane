import 'package:octane/core/location/location_service.dart';

class CatalogFuel {
  const CatalogFuel({
    required this.id,
    required this.name,
    required this.category,
  });
  final String id;
  final String name;
  final String category;
  factory CatalogFuel.fromJson(Map<String, dynamic> json) => CatalogFuel(
    id: json['id'] as String,
    name: json['name'] as String,
    category: json['category'] as String,
  );
}

class StationCreationPolicy {
  const StationCreationPolicy({
    required this.maxGpsAccuracy,
    required this.maxDistance,
    required this.south,
    required this.north,
    required this.west,
    required this.east,
  });
  final double maxGpsAccuracy, maxDistance, south, north, west, east;
  bool contains(double latitude, double longitude) =>
      latitude >= south &&
      latitude <= north &&
      longitude >= west &&
      longitude <= east;
  String? locationError(GpsReading gps, double latitude, double longitude) {
    if (!gps.accuracyMeters.isFinite ||
        gps.accuracyMeters <= 0 ||
        gps.accuracyMeters > maxGpsAccuracy) {
      return 'GPS accuracy must be ${maxGpsAccuracy.toStringAsFixed(0)} m or better. Move to an open area and refresh GPS.';
    }
    if (!contains(latitude, longitude)) {
      return 'Select a station inside the supported Nerul development boundary.';
    }
    return null;
  }

  factory StationCreationPolicy.fromJson(Map<String, dynamic> json) =>
      StationCreationPolicy(
        maxGpsAccuracy: (json['max_gps_accuracy_m'] as num).toDouble(),
        maxDistance: (json['max_effective_distance_m'] as num).toDouble(),
        south: (json['scope_south'] as num).toDouble(),
        north: (json['scope_north'] as num).toDouble(),
        west: (json['scope_west'] as num).toDouble(),
        east: (json['scope_east'] as num).toDouble(),
      );
}

class FuelCatalog {
  const FuelCatalog({
    required this.fuels,
    required this.policy,
    this.defaultRadiusMeters = 5000,
    this.maxRadiusMeters = 100000,
  });
  final List<CatalogFuel> fuels;
  final StationCreationPolicy policy;
  final double defaultRadiusMeters, maxRadiusMeters;
  factory FuelCatalog.fromJson(Map<String, dynamic> json) => FuelCatalog(
    defaultRadiusMeters:
        (json['discovery_policy']?['default_radius_m'] as num?)?.toDouble() ??
        5000,
    maxRadiusMeters:
        (json['discovery_policy']?['max_radius_m'] as num?)?.toDouble() ??
        100000,
    fuels:
        (json['fuel_types'] as List)
            .map((f) => CatalogFuel.fromJson(f as Map<String, dynamic>))
            .toList(),
    policy: StationCreationPolicy.fromJson(
      json['station_creation_policy'] as Map<String, dynamic>,
    ),
  );
}

class DuplicateCandidate {
  const DuplicateCandidate({
    required this.id,
    required this.name,
    required this.brand,
    required this.address,
    required this.latitude,
    required this.longitude,
    required this.distance,
    required this.blocksCreation,
    required this.strength,
    required this.verificationStatus,
    this.isVerified = false,
  });
  final String id, name, brand, address, strength, verificationStatus;
  final double latitude, longitude, distance;
  final bool blocksCreation;
  final bool isVerified;
  String get verificationLabel =>
      isVerified &&
              (verificationStatus == 'VERIFIED' ||
                  verificationStatus == 'OFFICIAL')
          ? 'Verified station'
          : 'Unverified station';
  factory DuplicateCandidate.fromJson(Map<String, dynamic> json) =>
      DuplicateCandidate(
        id: json['id'] as String,
        name: json['name'] as String,
        brand: json['brand'] as String,
        address: json['address'] as String,
        latitude: (json['latitude'] as num).toDouble(),
        longitude: (json['longitude'] as num).toDouble(),
        distance: (json['distance_m'] as num).toDouble(),
        blocksCreation: json['blocks_creation'] as bool,
        strength: json['strength'] as String,
        verificationStatus: json['verification_status'] as String,
        isVerified: json['is_verified'] as bool? ?? false,
      );
}

class StationContribution {
  const StationContribution({
    required this.name,
    required this.brand,
    required this.address,
    required this.latitude,
    required this.longitude,
    required this.gps,
    required this.fuelIds,
    this.confirmedDistinctIds = const [],
  });
  final String name, brand, address;
  final double latitude, longitude;
  final GpsReading gps;
  final List<String> fuelIds, confirmedDistinctIds;
  Map<String, dynamic> toJson() => {
    'name': name,
    'brand': brand,
    'address': address,
    'latitude': latitude,
    'longitude': longitude,
    'reporter_latitude': gps.latitude,
    'reporter_longitude': gps.longitude,
    'gps_accuracy_meters': gps.accuracyMeters,
    'fuel_type_ids': fuelIds,
    'confirmed_distinct_station_ids': confirmedDistinctIds,
  };
}
