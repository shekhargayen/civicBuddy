import 'dart:async';
import 'dart:convert';

import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

/// Area name used when it cannot be looked up (e.g. no internet).
const String unknownArea = 'Unknown Area';

class LocationService {
  /// Gets the user's current GPS position.
  ///
  /// Throws an exception if:
  /// - Location services are disabled
  /// - Location permission is denied
  /// - Location permission is permanently denied
  ///
  /// Waits for an accurate GPS fix (see [_accurateFix]); [onAccuracy] gets
  /// the accuracy in metres of the best fix so far, for showing progress.
  Future<Position> getCurrentLocation({
    void Function(double meters)? onAccuracy,
  }) async {
    // Check whether GPS/location service is enabled.
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();

    if (!serviceEnabled) {
      throw Exception('Location services are disabled. Please turn on GPS.');
    }

    // Check permission.
    LocationPermission permission = await Geolocator.checkPermission();

    // Request permission if necessary.
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();

      if (permission == LocationPermission.denied) {
        throw Exception('Location permission was denied.');
      }
    }

    // Permission permanently denied.
    if (permission == LocationPermission.deniedForever) {
      throw Exception(
        'Location permission is permanently denied. '
        'Please enable it from Settings.',
      );
    }

    return _accurateFix(onAccuracy);
  }

  // A fix this accurate (metres) is used at once; after [_settleTime] one
  // within [_goodEnough] is accepted; after [_maxWait] the best fix so far.
  static const double _target = 10;
  static const double _goodEnough = 25;
  static const Duration _settleTime = Duration(seconds: 8);
  static const Duration _maxWait = Duration(seconds: 25);

  /// Listens to live GPS (not the phone's last cached or Wi-Fi/tower
  /// estimate) until a precise fix arrives, reporting each fix's accuracy.
  Future<Position> _accurateFix(
    void Function(double meters)? onAccuracy,
  ) async {
    final started = DateTime.now();
    final done = Completer<Position>();
    Position? best;

    void finish() {
      if (done.isCompleted) return;
      if (best != null) {
        done.complete(best);
      } else {
        done.completeError(
          Exception(
            'Could not get a GPS fix. Move to an open area (away from tall '
            'buildings) and try again.',
          ),
        );
      }
    }

    final subscription =
        Geolocator.getPositionStream(
          locationSettings: AndroidSettings(
            accuracy: LocationAccuracy.best,
            intervalDuration: const Duration(seconds: 1),
            distanceFilter: 0,
          ),
        ).listen(
          (position) {
            // Skip a stale fix replayed from before this request.
            if (position.timestamp.isBefore(
              started.subtract(const Duration(seconds: 3)),
            )) {
              return;
            }

            if (best == null || position.accuracy < best!.accuracy) {
              best = position;
            }
            onAccuracy?.call(best!.accuracy);

            final waited = DateTime.now().difference(started);
            if (best!.accuracy <= _target ||
                (waited >= _settleTime && best!.accuracy <= _goodEnough)) {
              finish();
            }
          },
          onError: (Object e) {
            if (!done.isCompleted) done.completeError(e);
          },
        );

    // Accept a good-enough fix that arrived before the settle time.
    final settle = Timer(_settleTime, () {
      if (best != null && best!.accuracy <= _goodEnough) finish();
    });
    final giveUp = Timer(_maxWait, finish);

    try {
      return await done.future;
    } finally {
      settle.cancel();
      giveUp.cancel();
      await subscription.cancel();
    }
  }

  /// Converts latitude and longitude into a readable area name.
  /// Area name (sub-locality, locality, ...) for a position: the phone's
  /// geocoder first, then OpenStreetMap's Nominatim, which also works on
  /// phones whose built-in geocoder is missing or returns nothing.
  /// [unknownArea] when both fail (e.g. offline).
  Future<String> getAreaName({
    required double latitude,
    required double longitude,
  }) async {
    final fromPhone = await _areaFromPhoneGeocoder(latitude, longitude);
    if (fromPhone != null) return fromPhone;

    final fromOsm = await _areaFromNominatim(latitude, longitude);
    return fromOsm ?? unknownArea;
  }

  Future<String?> _areaFromPhoneGeocoder(
    double latitude,
    double longitude,
  ) async {
    try {
      final placemarks = await placemarkFromCoordinates(
        latitude,
        longitude,
      ).timeout(const Duration(seconds: 10));
      if (placemarks.isEmpty) return null;

      final place = placemarks.first;
      // Most specific first.
      return [
            place.subLocality,
            place.locality,
            place.subAdministrativeArea,
            place.administrativeArea,
          ]
          .where((value) => value != null && value.trim().isNotEmpty)
          .map((value) => value!.trim())
          .firstOrNull;
    } catch (_) {
      return null;
    }
  }

  // Nominatim usage policy: identify the app; at most one request a second
  // (one per point / button tap here).
  static const _nominatimHeaders = {
    'User-Agent': 'CivicBuddy/1.8 (https://github.com/shekhargayen/civicBuddy)',
    'Accept-Language': 'en',
  };

  Future<String?> _areaFromNominatim(double latitude, double longitude) async {
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'format': 'jsonv2',
        'lat': '$latitude',
        'lon': '$longitude',
        'zoom': '16',
        'addressdetails': '1',
      });
      final response = await http
          .get(uri, headers: _nominatimHeaders)
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;

      final address = (jsonDecode(response.body) as Map)['address'];
      if (address is! Map) return null;
      // Most specific first, similar to the phone geocoder.
      for (final key in const [
        'neighbourhood',
        'suburb',
        'quarter',
        'city_district',
        'village',
        'town',
        'city',
        'county',
        'state_district',
      ]) {
        final value = address[key]?.toString().trim() ?? '';
        if (value.isNotEmpty) return value;
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}
