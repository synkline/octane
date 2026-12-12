enum FuelAvailability { available, unavailable, limited, unknown }

FuelAvailability fuelAvailabilityFromJson(Object? value) {
  switch (value) {
    case 'AVAILABLE':
      return FuelAvailability.available;
    case 'UNAVAILABLE':
      return FuelAvailability.unavailable;
    case 'LIMITED':
      return FuelAvailability.limited;
    default:
      return FuelAvailability.unknown;
  }
}

class StationFuel {
  const StationFuel({
    required this.id,
    required this.name,
    required this.category,
    required this.availability,
    this.freshness,
    this.reportedAt,
  });

  final String id;
  final String name;
  final String category;
  final FuelAvailability availability;
  final String? freshness;
  final DateTime? reportedAt;

  factory StationFuel.fromJson(Map<String, dynamic> json) => StationFuel(
    id: json['id'] as String,
    name: json['name'] as String,
    category: json['category'] as String,
    availability: fuelAvailabilityFromJson(json['availability_status']),
    freshness: json['freshness'] as String?,
    reportedAt:
        json['reported_at'] == null
            ? null
            : DateTime.parse(json['reported_at'] as String),
  );

  StationFuel copyWith({
    FuelAvailability? availability,
    String? freshness,
    DateTime? reportedAt,
  }) => StationFuel(
    id: id,
    name: name,
    category: category,
    availability: availability ?? this.availability,
    freshness: freshness ?? this.freshness,
    reportedAt: reportedAt ?? this.reportedAt,
  );
}

class FuelStation {
  const FuelStation({
    required this.id,
    required this.name,
    required this.brand,
    required this.latitude,
    required this.longitude,
    required this.distanceMeters,
    required this.verificationStatus,
    required this.fuels,
    this.isVerified,
    this.source = 'LEGACY',
    this.address = '',
    this.locality = '',
    this.hasDistance = true,
  });

  final String id;
  final String name;
  final String brand;
  final double latitude;
  final double longitude;
  final double distanceMeters;
  final String verificationStatus;
  final bool? isVerified;
  final String source;
  String get sourceLabel =>
      source == 'OSM' ? 'OpenStreetMap' : source.toLowerCase();
  final String address;
  final String locality;
  final bool hasDistance;
  bool get verified =>
      (isVerified ?? true) &&
      (verificationStatus == 'VERIFIED' || verificationStatus == 'OFFICIAL');
  String get verificationLabel =>
      verified ? 'Verified station' : 'Unverified station';
  final List<StationFuel> fuels;

  factory FuelStation.fromJson(Map<String, dynamic> json) => FuelStation(
    id: json['id'] as String,
    name:
        (json['name'] as String?)?.trim().isNotEmpty == true
            ? json['name'] as String
            : 'Unnamed fuel station',
    brand: json['brand'] as String? ?? '',
    latitude: (json['latitude'] as num).toDouble(),
    longitude: (json['longitude'] as num).toDouble(),
    distanceMeters: (json['distance_m'] as num?)?.toDouble() ?? 0,
    hasDistance: json['distance_m'] != null,
    verificationStatus: json['verification_status'] as String,
    isVerified: json['is_verified'] as bool?,
    source: json['source'] as String? ?? 'LEGACY',
    address: json['address'] as String? ?? '',
    locality: json['locality'] as String? ?? '',
    fuels: (json['fuel_types'] as List<dynamic>)
        .map((fuel) => StationFuel.fromJson(fuel as Map<String, dynamic>))
        .toList(growable: false),
  );

  FuelStation copyWith({List<StationFuel>? fuels}) => FuelStation(
    id: id,
    name: name,
    brand: brand,
    latitude: latitude,
    longitude: longitude,
    distanceMeters: distanceMeters,
    verificationStatus: verificationStatus,
    isVerified: isVerified,
    source: source,
    address: address,
    locality: locality,
    hasDistance: hasDistance,
    fuels: fuels ?? this.fuels,
  );
}

class NearbyStations {
  const NearbyStations({
    required this.radiusMeters,
    required this.stations,
    this.hasMore = false,
    this.evaluatedAt,
    this.freshMinutes = 30,
    this.recentHours = 2,
    this.staleHours = 6,
    this.maxRadiusMeters = 100000,
    this.defaultRadiusMeters = 5000,
  });

  final double radiusMeters;
  final List<FuelStation> stations;
  final bool hasMore;
  final DateTime? evaluatedAt;
  final int freshMinutes, recentHours, staleHours;
  final double maxRadiusMeters, defaultRadiusMeters;

  NearbyStations withStations(List<FuelStation> value) => NearbyStations(
    radiusMeters: radiusMeters,
    stations: value,
    hasMore: hasMore,
    evaluatedAt: evaluatedAt,
    freshMinutes: freshMinutes,
    recentHours: recentHours,
    staleHours: staleHours,
    maxRadiusMeters: maxRadiusMeters,
    defaultRadiusMeters: defaultRadiusMeters,
  );

  factory NearbyStations.fromJson(Map<String, dynamic> json) => NearbyStations(
    radiusMeters: (json['radius_m'] as num).toDouble(),
    hasMore: json['has_more'] as bool? ?? false,
    evaluatedAt: DateTime.tryParse(json['evaluated_at'] as String? ?? ''),
    freshMinutes:
        (json['freshness_policy']?['fresh_minutes'] as num?)?.toInt() ?? 30,
    recentHours:
        (json['freshness_policy']?['recent_hours'] as num?)?.toInt() ?? 2,
    staleHours:
        (json['freshness_policy']?['stale_hours'] as num?)?.toInt() ?? 6,
    maxRadiusMeters: (json['max_radius_m'] as num?)?.toDouble() ?? 100000,
    defaultRadiusMeters: (json['default_radius_m'] as num?)?.toDouble() ?? 5000,
    stations: (json['stations'] as List<dynamic>)
        .map((station) => FuelStation.fromJson(station as Map<String, dynamic>))
        .toList(growable: false),
  );
}
