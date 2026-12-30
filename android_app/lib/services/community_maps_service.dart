import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/mountain.dart';

/// Klien REST API untuk mengunggah dan mengunduh peta pendakian dari portal web.
class CommunityMapsService {
  static const String defaultBaseUrl = 'http://10.0.2.2:8080';

  Future<List<Mountain>> fetchMaps({
    String baseUrl = defaultBaseUrl,
    http.Client? client,
  }) async {
    final httpClient = client ?? http.Client();
    try {
      final uri = Uri.parse('${_normalize(baseUrl)}/api/maps');
      final response =
          await httpClient.get(uri).timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        throw Exception('Server mengembalikan status ${response.statusCode}');
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final rawList = body['maps'] as List<dynamic>? ?? const [];
      return rawList
          .map((item) => _mapJsonToMountain(item as Map<String, dynamic>))
          .toList();
    } finally {
      if (client == null) httpClient.close();
    }
  }

  Future<void> uploadMountain({
    required Mountain mountain,
    required String uploaderName,
    String baseUrl = defaultBaseUrl,
    http.Client? client,
  }) async {
    if (mountain.trails.isEmpty) {
      throw Exception('Gunung tidak memiliki jalur pendakian.');
    }
    final trail = mountain.trails.first;
    final payload = {
      'mountain_name': mountain.name,
      'province': mountain.province,
      'island': mountain.island,
      'elevation_mdpl': mountain.elevationMdpl,
      'trail_name': trail.name,
      'difficulty': trail.difficulty,
      'uploader_name': uploaderName.trim().isEmpty
          ? 'Pengguna Android'
          : uploaderName.trim(),
      'description': mountain.description,
      'posts': trail.posts.map((p) => p.toJson()).toList(),
    };

    final httpClient = client ?? http.Client();
    try {
      final uri = Uri.parse('${_normalize(baseUrl)}/api/maps');
      final response = await httpClient
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 201) {
        final err = jsonDecode(response.body) as Map<String, dynamic>;
        throw Exception(err['error'] ?? 'Gagal mengunggah peta.');
      }
    } finally {
      if (client == null) httpClient.close();
    }
  }

  String _normalize(String url) =>
      url.endsWith('/') ? url.substring(0, url.length - 1) : url;

  Mountain _mapJsonToMountain(Map<String, dynamic> json) {
    final postsRaw = json['posts'] as List<dynamic>? ?? const [];
    final posts = postsRaw
        .map((p) => HikingPost.fromJson(p as Map<String, dynamic>))
        .toList();
    final centerLat = posts.isNotEmpty ? posts.last.latitude : -2.5;
    final centerLng = posts.isNotEmpty ? posts.last.longitude : 118.0;

    return Mountain(
      id: 'web-${json['id']}',
      name: json['mountain_name'] as String? ?? 'Gunung Komunitas',
      island: json['island'] as String? ?? 'Lainnya',
      province: json['province'] as String? ?? '-',
      elevationMdpl: (json['elevation_mdpl'] as num?)?.toInt() ?? 0,
      latitude: centerLat,
      longitude: centerLng,
      isActiveVolcano: false,
      description:
          '${json['description'] ?? ''} (Diunggah oleh: ${json['uploader_name'] ?? 'Anonim'})'
              .trim(),
      trails: [
        HikingTrail(
          name: json['trail_name'] as String? ?? 'Jalur Komunitas',
          difficulty: json['difficulty'] as String? ?? 'Sedang',
          posts: posts,
        ),
      ],
    );
  }
}
