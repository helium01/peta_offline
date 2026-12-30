import 'package:latlong2/latlong.dart';

/// Jenis titik pos pada jalur pendakian.
enum PostType {
  basecamp,
  pos,
  camp,
  waterSource,
  summit,
}

/// Representasi satu titik koordinat pos pada jalur pendakian gunung.
class HikingPost {
  const HikingPost({
    required this.id,
    required this.name,
    required this.elevationMdpl,
    required this.latitude,
    required this.longitude,
    required this.type,
    this.estimatedTime = '-',
    this.notes = '',
  });

  final String id;
  final String name;
  final int elevationMdpl;
  final double latitude;
  final double longitude;
  final PostType type;
  final String estimatedTime;
  final String notes;

  LatLng get latLng => LatLng(latitude, longitude);

  String get formattedCoordinates =>
      '${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}';

  String get typeLabel {
    switch (type) {
      case PostType.basecamp:
        return 'Basecamp';
      case PostType.pos:
        return 'Pos';
      case PostType.camp:
        return 'Area Camp';
      case PostType.waterSource:
        return 'Sumber Air';
      case PostType.summit:
        return 'Puncak';
    }
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'elevationMdpl': elevationMdpl,
        'latitude': latitude,
        'longitude': longitude,
        'type': type.name,
        'estimatedTime': estimatedTime,
        'notes': notes,
      };

  factory HikingPost.fromJson(Map<String, dynamic> json) {
    final typeName = json['type'] as String? ?? 'pos';
    final parsedType = PostType.values.firstWhere(
      (t) => t.name == typeName,
      orElse: () => PostType.pos,
    );
    return HikingPost(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      elevationMdpl: (json['elevationMdpl'] as num?)?.toInt() ?? 0,
      latitude: (json['latitude'] as num?)?.toDouble() ?? 0.0,
      longitude: (json['longitude'] as num?)?.toDouble() ?? 0.0,
      type: parsedType,
      estimatedTime: json['estimatedTime'] as String? ?? '-',
      notes: json['notes'] as String? ?? '',
    );
  }
}

/// Jalur pendakian resmi/populer yang memiliki daftar pos berurutan.
class HikingTrail {
  const HikingTrail({
    required this.name,
    required this.difficulty,
    required this.posts,
  });

  final String name;
  final String difficulty;
  final List<HikingPost> posts;

  HikingTrail copyWith({
    String? name,
    String? difficulty,
    List<HikingPost>? posts,
  }) {
    return HikingTrail(
      name: name ?? this.name,
      difficulty: difficulty ?? this.difficulty,
      posts: posts ?? this.posts,
    );
  }
}

/// Data gunung di Indonesia beserta jalur dan koordinat posnya.
class Mountain {
  const Mountain({
    required this.id,
    required this.name,
    required this.island,
    required this.province,
    required this.elevationMdpl,
    required this.latitude,
    required this.longitude,
    required this.isActiveVolcano,
    required this.description,
    required this.trails,
    this.imageUrl = '',
  });

  final String id;
  final String name;
  final String island;
  final String province;
  final int elevationMdpl;
  final double latitude;
  final double longitude;
  final bool isActiveVolcano;
  final String description;
  final List<HikingTrail> trails;
  final String imageUrl;

  LatLng get latLng => LatLng(latitude, longitude);

  String get formattedCoordinates =>
      '${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}';

  int get totalPosts =>
      trails.fold(0, (sum, trail) => sum + trail.posts.length);

  Mountain copyWith({
    List<HikingTrail>? trails,
    String? imageUrl,
  }) {
    return Mountain(
      id: id,
      name: name,
      island: island,
      province: province,
      elevationMdpl: elevationMdpl,
      latitude: latitude,
      longitude: longitude,
      isActiveVolcano: isActiveVolcano,
      description: description,
      trails: trails ?? this.trails,
      imageUrl: imageUrl ?? this.imageUrl,
    );
  }
}
