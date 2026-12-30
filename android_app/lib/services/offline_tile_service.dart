import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../models/mountain.dart';

/// Gaya peta Google Maps yang digunakan pada aplikasi.
enum GoogleMapStyle {
  standard(id: 'gm_m', label: 'Google Standar', lyrs: 'm'),
  hybrid(id: 'gm_y', label: 'Google Satelit', lyrs: 'y'),
  terrain(id: 'gm_p', label: 'Google Terrain', lyrs: 'p');

  const GoogleMapStyle({
    required this.id,
    required this.label,
    required this.lyrs,
  });

  final String id;
  final String label;
  final String lyrs;

  String get urlTemplate =>
      'https://mt1.google.com/vt/lyrs=$lyrs&x={x}&y={y}&z={z}';
}

class TileCacheStats {
  const TileCacheStats({required this.tileCount, required this.totalBytes});

  final int tileCount;
  final int totalBytes;

  String get formattedSize {
    if (totalBytes < 1024) return '$totalBytes B';
    if (totalBytes < 1024 * 1024) {
      return '${(totalBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(totalBytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}

/// Layanan unduh & cache tile peta Google Maps agar bisa dibuka secara offline.
class OfflineTileService {
  OfflineTileService({http.Client? httpClient})
      : _httpClient = httpClient ?? http.Client();

  final http.Client _httpClient;
  Directory? _cachedRootDir;

  Future<Directory> _getTileRootDir() async {
    if (_cachedRootDir != null) return _cachedRootDir!;
    Directory baseDir;
    try {
      baseDir = await getApplicationDocumentsDirectory();
    } on MissingPluginException {
      baseDir = Directory.systemTemp;
    } catch (_) {
      baseDir = Directory.systemTemp;
    }
    final root = Directory('${baseDir.path}/map_tiles');
    if (!await root.exists()) {
      await root.create(recursive: true);
    }
    _cachedRootDir = root;
    return root;
  }

  Future<File> getTileFile(GoogleMapStyle style, int z, int x, int y) async {
    final root = await _getTileRootDir();
    return File('${root.path}/${style.id}/$z/$x/$y.png');
  }

  static int lonToTileX(double lon, int zoom) {
    final n = 1 << zoom;
    return ((lon + 180.0) / 360.0 * n).floor().clamp(0, n - 1);
  }

  static int latToTileY(double lat, int zoom) {
    final latRad = lat * math.pi / 180.0;
    final n = 1 << zoom;
    final y = ((1.0 -
                math.log(math.tan(latRad) + 1.0 / math.cos(latRad)) / math.pi) /
            2.0 *
            n)
        .floor();
    return y.clamp(0, n - 1);
  }

  /// Menghitung seluruh koordinat tile di sekitar gunung dan jalur posnya.
  List<TileCoordinates> computeTilesForMountain(
    Mountain mountain, {
    int minZoom = 11,
    int maxZoom = 15,
  }) {
    final points = <double>[];
    final lats = <double>[mountain.latitude];
    final lngs = <double>[mountain.longitude];

    for (final trail in mountain.trails) {
      for (final post in trail.posts) {
        lats.add(post.latitude);
        lngs.add(post.longitude);
      }
    }

    // Tambahkan padding ~3.5 km (sekitar 0.035 derajat) agar area sekitar jalur ikut terunduh.
    const pad = 0.035;
    final minLat = lats.reduce(math.min) - pad;
    final maxLat = lats.reduce(math.max) + pad;
    final minLng = lngs.reduce(math.min) - pad;
    final maxLng = lngs.reduce(math.max) + pad;
    points.clear();

    final tiles = <TileCoordinates>[];
    for (int z = minZoom; z <= maxZoom; z++) {
      final xStart = lonToTileX(minLng, z);
      final xEnd = lonToTileX(maxLng, z);
      final yStart = latToTileY(maxLat, z);
      final yEnd = latToTileY(minLat, z);

      for (int x = xStart; x <= xEnd; x++) {
        for (int y = yStart; y <= yEnd; y++) {
          tiles.add(TileCoordinates(x, y, z));
        }
      }
    }
    return tiles;
  }

  /// Mengunduh semua tile peta Google Maps untuk area gunung ke penyimpanan lokal.
  Future<int> downloadMountainTiles(
    Mountain mountain,
    GoogleMapStyle style, {
    int minZoom = 11,
    int maxZoom = 15,
    void Function(int completed, int total)? onProgress,
  }) async {
    final tiles = computeTilesForMountain(
      mountain,
      minZoom: minZoom,
      maxZoom: maxZoom,
    );
    final total = tiles.length;
    var completed = 0;
    var downloadedNew = 0;

    onProgress?.call(0, total);

    const batchSize = 6;
    for (var i = 0; i < tiles.length; i += batchSize) {
      final end = math.min(i + batchSize, tiles.length);
      final batch = tiles.sublist(i, end);

      await Future.wait(
        batch.map((coord) async {
          final file = await getTileFile(style, coord.z, coord.x, coord.y);
          if (await file.exists() && await file.length() > 0) {
            completed++;
            onProgress?.call(completed, total);
            return;
          }

          final url = style.urlTemplate
              .replaceAll('{z}', '${coord.z}')
              .replaceAll('{x}', '${coord.x}')
              .replaceAll('{y}', '${coord.y}');

          try {
            final resp = await _httpClient.get(
              Uri.parse(url),
              headers: const {'User-Agent': 'id.pendaki.gunung_indonesia'},
            ).timeout(const Duration(seconds: 12));

            if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
              await file.parent.create(recursive: true);
              await file.writeAsBytes(resp.bodyBytes, flush: true);
              downloadedNew++;
            }
          } catch (_) {
            // Lewati tile yang gagal tanpa menghentikan proses batch.
          } finally {
            completed++;
            onProgress?.call(completed, total);
          }
        }),
      );
    }

    return downloadedNew;
  }

  /// Mengecek apakah area gunung sudah tersedia di cache offline.
  Future<bool> isMountainCached(
    Mountain mountain,
    GoogleMapStyle style,
  ) async {
    final tiles = computeTilesForMountain(mountain, minZoom: 11, maxZoom: 13);
    if (tiles.isEmpty) return false;
    var hit = 0;
    for (final coord in tiles) {
      final file = await getTileFile(style, coord.z, coord.x, coord.y);
      if (await file.exists() && await file.length() > 0) {
        hit++;
      }
    }
    return hit >= (tiles.length * 0.8).ceil();
  }

  Future<TileCacheStats> getCacheStats() async {
    final root = await _getTileRootDir();
    if (!await root.exists()) {
      return const TileCacheStats(tileCount: 0, totalBytes: 0);
    }
    var count = 0;
    var bytes = 0;
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        count++;
        bytes += await entity.length();
      }
    }
    return TileCacheStats(tileCount: count, totalBytes: bytes);
  }

  Future<void> clearCache() async {
    final root = await _getTileRootDir();
    if (await root.exists()) {
      await root.delete(recursive: true);
      await root.create(recursive: true);
    }
  }
}

/// TileProvider yang membaca tile dari cache lokal terlebih dahulu,
/// lalu mengunduh dan menyimpannya ke disk jika belum ada.
class CachedGoogleTileProvider extends TileProvider {
  CachedGoogleTileProvider({
    required this.style,
    required this.tileService,
    http.Client? httpClient,
    super.headers,
  }) : _httpClient = httpClient ?? http.Client();

  final GoogleMapStyle style;
  final OfflineTileService tileService;
  final http.Client _httpClient;

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return _CachedGoogleTileImageProvider(
      url: getTileUrl(coordinates, options),
      coordinates: coordinates,
      style: style,
      tileService: tileService,
      httpClient: _httpClient,
      headers: headers,
    );
  }
}

@immutable
class _CachedGoogleTileImageProvider
    extends ImageProvider<_CachedGoogleTileImageProvider> {
  const _CachedGoogleTileImageProvider({
    required this.url,
    required this.coordinates,
    required this.style,
    required this.tileService,
    required this.httpClient,
    required this.headers,
  });

  final String url;
  final TileCoordinates coordinates;
  final GoogleMapStyle style;
  final OfflineTileService tileService;
  final http.Client httpClient;
  final Map<String, String> headers;

  @override
  Future<_CachedGoogleTileImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) {
    return SynchronousFuture<_CachedGoogleTileImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _CachedGoogleTileImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, decode),
      scale: 1.0,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<String>('URL', url),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(
    _CachedGoogleTileImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    final file = await tileService.getTileFile(
      style,
      coordinates.z,
      coordinates.x,
      coordinates.y,
    );

    if (await file.exists()) {
      final localBytes = await file.readAsBytes();
      if (localBytes.isNotEmpty) {
        final buffer = await ui.ImmutableBuffer.fromUint8List(localBytes);
        return decode(buffer);
      }
    }

    final response = await httpClient
        .get(Uri.parse(url), headers: headers)
        .timeout(const Duration(seconds: 15));

    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      throw NetworkImageLoadException(
        statusCode: response.statusCode,
        uri: Uri.parse(url),
      );
    }

    final bytes = response.bodyBytes;
    try {
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
    } catch (_) {
      // Abaikan jika penyimpanan tidak tersedia (mis. saat widget test).
    }

    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is _CachedGoogleTileImageProvider &&
        other.url == url &&
        other.style == style &&
        other.coordinates == coordinates;
  }

  @override
  int get hashCode => Object.hash(url, style, coordinates);
}
