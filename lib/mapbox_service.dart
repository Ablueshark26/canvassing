import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'map_widgets.dart' show mapboxToken, useMapbox;

/// A walking route along real streets through a list of stops.
class WalkingRoute {
  /// The path to draw on the map.
  final List<LatLng> points;
  final double distanceMeters;
  final double durationSeconds;

  const WalkingRoute({
    required this.points,
    required this.distanceMeters,
    required this.durationSeconds,
  });
}

/// Walking directions and street addresses from Mapbox.
///
/// Every call returns null (instead of throwing) when there is no Mapbox
/// token, no network, or Mapbox has no answer, so screens can fall back to
/// straight lines and plain coordinates.
///
/// Results are cached in memory only. Mapbox's terms don't allow storing
/// temporary geocoding results in your own database.
class MapboxService {
  MapboxService._();

  /// The Directions API accepts at most 25 waypoints per request.
  static const int _maxWaypoints = 25;

  static final Map<String, Future<WalkingRoute?>> _walkCache = {};
  static final Map<String, Future<String?>> _addressCache = {};

  // Shared, already-finished futures. Returning the same instance every time
  // keeps FutureBuilders from restarting on each rebuild.
  static final Future<WalkingRoute?> _noRoute = Future.value(null);
  static final Future<String?> _noAddress = Future.value(null);

  static String _pointKey(LatLng p) =>
      '${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}';

  // ---- Walking directions -------------------------------------------------

  static Future<WalkingRoute?> walkingRoute(List<LatLng> stops) {
    if (!useMapbox || stops.length < 2) return _noRoute;

    final key = stops.map(_pointKey).join('|');
    return _walkCache.putIfAbsent(key, () async {
      try {
        return await _fetchWalking(stops);
      } catch (_) {
        // Don't cache failures, so a later rebuild can try again.
        _walkCache.remove(key);
        return null;
      }
    });
  }

  static Future<WalkingRoute> _fetchWalking(List<LatLng> stops) async {
    final points = <LatLng>[];
    var distance = 0.0;
    var duration = 0.0;

    // Long routes are fetched in chunks that share their end/start stop.
    var start = 0;
    while (start < stops.length - 1) {
      final end = math.min(start + _maxWaypoints, stops.length);
      final leg = await _fetchChunk(stops.sublist(start, end));
      points.addAll(points.isEmpty ? leg.points : leg.points.skip(1));
      distance += leg.distanceMeters;
      duration += leg.durationSeconds;
      start = end - 1;
    }

    return WalkingRoute(
      points: points,
      distanceMeters: distance,
      durationSeconds: duration,
    );
  }

  static Future<WalkingRoute> _fetchChunk(List<LatLng> chunk) async {
    final coords = chunk.map((p) => '${p.longitude},${p.latitude}').join(';');
    final uri = Uri.https(
      'api.mapbox.com',
      '/directions/v5/mapbox/walking/$coords',
      {
        'geometries': 'geojson',
        'overview': 'full',
        'access_token': mapboxToken,
      },
    );

    final res = await http.get(uri).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw Exception('Directions failed (${res.statusCode})');
    }

    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final routes = body['routes'] as List<dynamic>? ?? const [];
    if (routes.isEmpty) throw Exception('No walking route found');

    final route = routes.first as Map<String, dynamic>;
    final coordinates =
        (route['geometry'] as Map<String, dynamic>)['coordinates']
            as List<dynamic>;

    return WalkingRoute(
      points: [
        for (final c in coordinates)
          LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
      ],
      distanceMeters: (route['distance'] as num).toDouble(),
      durationSeconds: (route['duration'] as num).toDouble(),
    );
  }

  // ---- Addresses ----------------------------------------------------------

  /// A short street address for a point, like "123 Main St", or null.
  static Future<String?> addressFor(LatLng point) {
    if (!useMapbox) return _noAddress;

    final key = _pointKey(point);
    return _addressCache.putIfAbsent(key, () async {
      try {
        return await _reverseGeocode(point) ??
            await _reverseGeocode(point, anyType: true);
      } catch (_) {
        _addressCache.remove(key);
        return null;
      }
    });
  }

  /// Address search as the user types. Results near [near] rank first.
  /// Returns an empty list on any failure. Not cached, because every
  /// keystroke is a different query.
  static Future<List<AddressSuggestion>> searchAddresses(
    String query, {
    LatLng? near,
  }) async {
    final q = query.trim();
    if (!useMapbox || q.length < 3) return const [];

    try {
      final uri = Uri(
        scheme: 'https',
        host: 'api.mapbox.com',
        pathSegments: ['geocoding', 'v5', 'mapbox.places', '$q.json'],
        queryParameters: {
          'autocomplete': 'true',
          'limit': '5',
          'types': 'address,poi',
          if (near != null) 'proximity': '${near.longitude},${near.latitude}',
          'access_token': mapboxToken,
        },
      );

      final res = await http.get(uri).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return const [];

      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final features = body['features'] as List<dynamic>? ?? const [];
      return [
        for (final f in features)
          if ((f as Map<String, dynamic>)['center'] is List &&
              f['place_name'] is String)
            AddressSuggestion(
              label: f['place_name'] as String,
              point: LatLng(
                ((f['center'] as List)[1] as num).toDouble(),
                ((f['center'] as List)[0] as num).toDouble(),
              ),
            ),
      ];
    } catch (_) {
      return const [];
    }
  }

  static Future<String?> _reverseGeocode(
    LatLng point, {
    bool anyType = false,
  }) async {
    final uri = Uri.https(
      'api.mapbox.com',
      '/geocoding/v5/mapbox.places/${point.longitude},${point.latitude}.json',
      {
        if (!anyType) 'types': 'address',
        'limit': '1',
        'access_token': mapboxToken,
      },
    );

    final res = await http.get(uri).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw Exception('Geocoding failed (${res.statusCode})');
    }

    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final features = body['features'] as List<dynamic>? ?? const [];
    if (features.isEmpty) return null;

    final f = features.first as Map<String, dynamic>;
    final street = f['text'] as String?;
    if (street == null || street.isEmpty) return null;
    final number = f['address'] as String?;
    return (number != null && number.isNotEmpty) ? '$number $street' : street;
  }
}

/// One result from an address search.
class AddressSuggestion {
  /// Full readable address, like "123 Main St, Springfield, Illinois 62701".
  final String label;
  final LatLng point;

  const AddressSuggestion({required this.label, required this.point});
}

/// "1.2 mi" or "350 ft".
String formatDistance(double meters) {
  final feet = meters * 3.28084;
  if (feet < 1000) return '${(feet / 10).round() * 10} ft';
  final miles = meters / 1609.344;
  return '${miles.toStringAsFixed(miles < 10 ? 1 : 0)} mi';
}

/// "25 min" or "1 hr 10 min".
String formatDuration(double seconds) {
  final minutes = (seconds / 60).round();
  if (minutes < 1) return '<1 min';
  if (minutes < 60) return '$minutes min';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '$h hr' : '$h hr $m min';
}
