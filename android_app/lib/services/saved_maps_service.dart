import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/mountain.dart';

/// Layanan penyimpanan lokal untuk peta gunung tersimpan dan pos kustom.
class SavedMapsService {
  static const String _savedIdsKey = 'saved_mountain_ids';
  static const String _customPostsKey = 'custom_posts_by_mountain';

  Future<Set<String>> loadSavedMountainIds() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_savedIdsKey) ?? const <String>[];
    return list.toSet();
  }

  Future<void> saveMountainIds(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_savedIdsKey, ids.toList());
  }

  Future<Map<String, List<HikingPost>>> loadCustomPosts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_customPostsKey);
    if (raw == null || raw.isEmpty) return {};

    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return decoded.map((mountainId, value) {
      final list = (value as List<dynamic>)
          .map((item) => HikingPost.fromJson(item as Map<String, dynamic>))
          .toList();
      return MapEntry(mountainId, list);
    });
  }

  Future<void> saveCustomPosts(Map<String, List<HikingPost>> customPosts) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(
      customPosts.map(
        (key, posts) => MapEntry(key, posts.map((p) => p.toJson()).toList()),
      ),
    );
    await prefs.setString(_customPostsKey, encoded);
  }
}
