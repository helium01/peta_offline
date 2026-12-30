import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/mountain.dart';

/// Mengambil & menyimpan cache jalur pendakian asli (berkelok) dari OpenStreetMap (Overpass API).
class OsmTrailService {
  OsmTrailService({http.Client? httpClient})
      : _httpClient = httpClient ?? http.Client();

  static const String _cachePrefix = 'osm_trails_';
  final http.Client _httpClient;

  Future<List<List<LatLng>>> loadCachedTrails(String mountainId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('$_cachePrefix$mountainId');
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .map(
            (line) => (line as List<dynamic>)
                .map(
                  (pt) => LatLng(
                    (pt[0] as num).toDouble(),
                    (pt[1] as num).toDouble(),
                  ),
                )
                .toList(),
          )
          .where((line) => line.length >= 2)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _saveCachedTrails(
    String mountainId,
    List<List<LatLng>> polylines,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(
      polylines
          .map(
            (line) => line.map((pt) => [pt.latitude, pt.longitude]).toList(),
          )
          .toList(),
    );
    await prefs.setString('$_cachePrefix$mountainId', encoded);
  }

  /// Mengambil jalur setapak OSM dari cache lokal, atau mengunduh dari Overpass API jika belum ada.
  Future<List<List<LatLng>>> getOrFetchMountainTrails(
    Mountain mountain, {
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final cached = await loadCachedTrails(mountain.id);
      if (cached.isNotEmpty) return cached;
    }

    final lats = <double>[mountain.latitude];
    final lngs = <double>[mountain.longitude];
    for (final trail in mountain.trails) {
      for (final post in trail.posts) {
        lats.add(post.latitude);
        lngs.add(post.longitude);
      }
    }

    const pad = 0.025;
    final south = lats.reduce(math.min) - pad;
    final north = lats.reduce(math.max) + pad;
    final west = lngs.reduce(math.min) - pad;
    final east = lngs.reduce(math.max) + pad;

    final query = '[out:json][timeout:15];'
        '(way["highway"~"path|footway|track"]($south,$west,$north,$east););'
        'out geom 80;';

    try {
      final uri = Uri.https('overpass-api.de', '/api/interpreter', {
        'data': query,
      });
      final resp =
          await _httpClient.get(uri).timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200) return const [];

      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final elements = decoded['elements'] as List<dynamic>? ?? const [];
      final polylines = <List<LatLng>>[];

      for (final el in elements) {
        final geom = (el as Map<String, dynamic>)['geometry'] as List<dynamic>?;
        if (geom == null || geom.length < 2) continue;
        final pts = geom
            .map(
              (pt) => LatLng(
                ((pt as Map<String, dynamic>)['lat'] as num).toDouble(),
                (pt['lon'] as num).toDouble(),
              ),
            )
            .toList();
        polylines.add(pts);
      }

      if (polylines.isNotEmpty) {
        await _saveCachedTrails(mountain.id, polylines);
      }
      return polylines;
    } catch (_) {
      return const [];
    }
  }
}
