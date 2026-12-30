import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../data/indonesia_mountains.dart';
import '../models/mountain.dart';
import '../services/community_maps_service.dart';
import '../services/offline_tile_service.dart';
import '../services/osm_trail_service.dart';
import '../services/saved_maps_service.dart';
import '../widgets/mountain_detail_sheet.dart';

class MapScreen extends StatefulWidget {
  const MapScreen({super.key, this.focusRequest});

  final ValueNotifier<({Mountain mountain, HikingPost post})?>? focusRequest;

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  static const LatLng _indonesiaCenter = LatLng(-2.5, 118.0);
  static const double _indonesiaZoom = 4.5;

  final MapController _mapController = MapController();
  final TextEditingController _searchController = TextEditingController();
  final SavedMapsService _savedMapsService = SavedMapsService();
  final CommunityMapsService _communityMapsService = CommunityMapsService();
  final OfflineTileService _offlineTileService = OfflineTileService();
  final OsmTrailService _osmTrailService = OsmTrailService();

  late List<Mountain> _mountains;
  Set<String> _savedMountainIds = {};
  final Set<String> _cachedMountainIds = {};
  List<List<LatLng>> _activeOsmTrails = const [];
  Map<String, List<HikingPost>> _customPostsByMountain = {};
  String _webServerUrl = CommunityMapsService.defaultBaseUrl;
  String _selectedIsland = 'Semua';
  String _searchQuery = '';
  GoogleMapStyle _mapStyle = GoogleMapStyle.standard;

  Mountain? _selectedMountain;
  String? _highlightedPostId;

  StreamSubscription<Position>? _positionSub;
  StreamSubscription<CompassEvent>? _compassSub;
  LatLng? _userLatLng;
  double? _userAltitude;
  double? _userAccuracy;
  double? _headingDegrees;
  bool _isTrackingGps = false;
  bool _followUser = false;

  @override
  void initState() {
    super.initState();
    _mountains = List<Mountain>.from(defaultIndonesiaMountains);
    _loadSavedData();
    _startCompassListener();
    widget.focusRequest?.addListener(_handleExternalFocus);
  }

  void _handleExternalFocus() {
    final req = widget.focusRequest?.value;
    if (req == null || !mounted) return;
    _selectMountain(req.mountain);
    _focusOnPost(req.post);
  }

  Future<void> _loadSavedData() async {
    final savedIds = await _savedMapsService.loadSavedMountainIds();
    final customPosts = await _savedMapsService.loadCustomPosts();
    if (!mounted) return;
    setState(() {
      _savedMountainIds = savedIds;
      _customPostsByMountain = customPosts;
      _mountains = defaultIndonesiaMountains.map((m) {
        final extras = customPosts[m.id];
        if (extras == null || extras.isEmpty || m.trails.isEmpty) return m;
        final updatedTrail = m.trails.first.copyWith(
          posts: [...m.trails.first.posts, ...extras],
        );
        return m.copyWith(trails: [updatedTrail, ...m.trails.skip(1)]);
      }).toList();
    });
  }

  @override
  void dispose() {
    widget.focusRequest?.removeListener(_handleExternalFocus);
    _positionSub?.cancel();
    _compassSub?.cancel();
    _searchController.dispose();
    _mapController.dispose();
    super.dispose();
  }

  void _startCompassListener() {
    try {
      _compassSub = FlutterCompass.events?.listen(
        (event) {
          final heading = event.heading;
          if (heading == null || heading.isNaN || !mounted) return;
          setState(() {
            _headingDegrees = (heading + 360) % 360;
          });
        },
        onError: (_) {},
      );
    } catch (_) {
      // Compass sensor may not be available on all devices or in tests.
    }
  }

  Future<void> _toggleGpsTracking() async {
    if (_isTrackingGps) {
      if (!_followUser && _userLatLng != null) {
        setState(() => _followUser = true);
        _mapController.move(_userLatLng!, math.max(_mapController.camera.zoom, 15.0));
        return;
      }
      await _positionSub?.cancel();
      _positionSub = null;
      if (!mounted) return;
      setState(() {
        _isTrackingGps = false;
        _followUser = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pelacakan GPS dimatikan.')),
      );
      return;
    }

    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Aktifkan GPS / Lokasi di perangkat terlebih dahulu.'),
          ),
        );
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Izin lokasi ditolak. Aktifkan izin lokasi di Pengaturan.',
            ),
          ),
        );
        return;
      }

      setState(() {
        _isTrackingGps = true;
        _followUser = true;
      });

      final current = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      _applyPositionUpdate(current, centerMap: true);

      _positionSub = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 5,
        ),
      ).listen(
        (pos) => _applyPositionUpdate(pos, centerMap: _followUser),
        onError: (_) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Sinyal GPS terputus sementara.')),
          );
        },
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isTrackingGps = false;
        _followUser = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengaktifkan GPS: $e')),
      );
    }
  }

  void _applyPositionUpdate(Position pos, {required bool centerMap}) {
    if (!mounted) return;
    final nextLatLng = LatLng(pos.latitude, pos.longitude);
    setState(() {
      _userLatLng = nextLatLng;
      _userAltitude = pos.altitude;
      _userAccuracy = pos.accuracy;
      if (_headingDegrees == null && pos.heading >= 0 && !pos.heading.isNaN) {
        _headingDegrees = pos.heading % 360;
      }
    });
    if (centerMap) {
      _mapController.move(
        nextLatLng,
        math.max(_mapController.camera.zoom, 15.0),
      );
    }
  }

  String _cardinalDirection(double degrees) {
    const dirs = ['U', 'TL', 'T', 'TG', 'S', 'BD', 'B', 'BL'];
    final index = (((degrees + 22.5) % 360) / 45).floor() % 8;
    return dirs[index];
  }

  ({HikingPost post, double meters})? _nearestPost(List<HikingPost> posts) {
    final user = _userLatLng;
    if (user == null || posts.isEmpty) return null;
    const distance = Distance();
    HikingPost? closest;
    var minMeters = double.infinity;
    for (final post in posts) {
      final d = distance.as(LengthUnit.Meter, user, post.latLng);
      if (d < minMeters) {
        minMeters = d;
        closest = post;
      }
    }
    if (closest == null) return null;
    return (post: closest, meters: minMeters);
  }

  String _formatDistance(double meters) {
    if (meters >= 1000) {
      return '${(meters / 1000).toStringAsFixed(2)} km';
    }
    return '${meters.round()} m';
  }

  List<Mountain> get _filteredMountains {
    return _mountains.where((m) {
      final matchesIsland =
          _selectedIsland == 'Semua' || m.island == _selectedIsland;
      final q = _searchQuery.trim().toLowerCase();
      final matchesQuery = q.isEmpty ||
          m.name.toLowerCase().contains(q) ||
          m.province.toLowerCase().contains(q) ||
          m.island.toLowerCase().contains(q);
      return matchesIsland && matchesQuery;
    }).toList();
  }

  void _selectMountain(Mountain mountain) {
    setState(() {
      _selectedMountain = mountain;
      _highlightedPostId = null;
      _activeOsmTrails = const [];
    });
    _refreshMountainOfflineStatus(mountain);
    _loadOsmTrailsForSelected(mountain);

    final points = mountain.trails.isNotEmpty
        ? mountain.trails.first.posts.map((p) => p.latLng).toList()
        : [mountain.latLng];

    if (points.length >= 2) {
      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(points),
          padding: const EdgeInsets.fromLTRB(48, 130, 48, 320),
        ),
      );
    } else {
      _mapController.move(mountain.latLng, 13.0);
    }
  }

  void _focusOnPost(HikingPost post) {
    setState(() {
      _highlightedPostId = post.id;
    });
    _mapController.move(post.latLng, 14.8);
  }

  void _addCustomPostToSelected(HikingPost newPost) {
    final current = _selectedMountain;
    if (current == null || current.trails.isEmpty) return;

    final updatedTrail = current.trails.first.copyWith(
      posts: [...current.trails.first.posts, newPost],
    );
    final updatedMountain = current.copyWith(
      trails: [updatedTrail, ...current.trails.skip(1)],
    );

    final updatedCustomMap = Map<String, List<HikingPost>>.from(
      _customPostsByMountain,
    );
    updatedCustomMap[current.id] = [
      ...(updatedCustomMap[current.id] ?? const []),
      newPost,
    ];

    setState(() {
      _mountains = _mountains
          .map((m) => m.id == updatedMountain.id ? updatedMountain : m)
          .toList();
      _customPostsByMountain = updatedCustomMap;
      _selectedMountain = updatedMountain;
      _highlightedPostId = newPost.id;
    });
    _savedMapsService.saveCustomPosts(updatedCustomMap);
    _mapController.move(newPost.latLng, 14.5);
  }

  void _toggleSaveMountain(Mountain mountain) {
    final nextSaved = Set<String>.from(_savedMountainIds);
    final added = nextSaved.add(mountain.id);
    if (!added) {
      nextSaved.remove(mountain.id);
    }
    setState(() {
      _savedMountainIds = nextSaved;
    });
    _savedMapsService.saveMountainIds(nextSaved);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          added
              ? '${mountain.name} disimpan ke Peta Tersimpan.'
              : '${mountain.name} dihapus dari Peta Tersimpan.',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _uploadMountainToWeb(Mountain mountain) async {
    final nameController = TextEditingController(text: 'Pendaki Nusantara');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Upload ke Portal Web'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Unggah ${mountain.name} (${mountain.totalPosts} pos) ke server portal web agar dapat diunduh pendaki lain.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: nameController,
              decoration: const InputDecoration(
                labelText: 'Nama Pengunggah',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Upload'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    try {
      await _communityMapsService.uploadMountain(
        mountain: mountain,
        uploaderName: nameController.text,
        baseUrl: _webServerUrl,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${mountain.name} berhasil diunggah ke web!')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal upload: $e')),
      );
    }
  }

  void _showCommunityWebModal() {
    final urlController = TextEditingController(text: _webServerUrl);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return DraggableScrollableSheet(
              initialChildSize: 0.72,
              minChildSize: 0.4,
              maxChildSize: 0.92,
              expand: false,
              builder: (context, scrollController) {
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Peta Komunitas (Web)',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: urlController,
                              decoration: const InputDecoration(
                                labelText: 'URL Server Web',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () {
                              setState(() {
                                _webServerUrl = urlController.text.trim();
                              });
                              setModalState(() {});
                            },
                            child: const Text('Muat'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Divider(height: 1),
                    Expanded(
                      child: FutureBuilder<List<Mountain>>(
                        future: _communityMapsService.fetchMaps(
                          baseUrl: _webServerUrl,
                        ),
                        builder: (context, snapshot) {
                          if (snapshot.connectionState ==
                              ConnectionState.waiting) {
                            return const Center(
                              child: CircularProgressIndicator(),
                            );
                          }
                          if (snapshot.hasError) {
                            return Center(
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: Text(
                                  'Tidak dapat terhubung ke $_webServerUrl.\n'
                                  'Pastikan server web berjalan atau sesuaikan URL di atas.',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            );
                          }
                          final webMaps = snapshot.data ?? const [];
                          if (webMaps.isEmpty) {
                            return const Center(
                              child: Text('Belum ada peta di server web.'),
                            );
                          }
                          return ListView.separated(
                            controller: scrollController,
                            itemCount: webMaps.length,
                            separatorBuilder: (_, __) =>
                                const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final m = webMaps[index];
                              return ListTile(
                                title: Text(
                                  m.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                subtitle: Text(
                                  '${m.province} • ${m.elevationMdpl} mdpl • ${m.totalPosts} pos',
                                ),
                                trailing: FilledButton.tonalIcon(
                                  onPressed: () {
                                    setState(() {
                                      _mountains.removeWhere(
                                        (x) => x.id == m.id,
                                      );
                                      _mountains.insert(0, m);
                                    });
                                    Navigator.pop(context);
                                    _selectMountain(m);
                                  },
                                  icon: const Icon(
                                    Icons.download_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('Buka'),
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  void _resetView() {
    setState(() {
      _selectedMountain = null;
      _highlightedPostId = null;
    });
    _mapController.move(_indonesiaCenter, _indonesiaZoom);
  }

  void _showMountainListModal({bool savedOnly = false}) {
    final list = savedOnly
        ? _mountains.where((m) => _savedMountainIds.contains(m.id)).toList()
        : _filteredMountains;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return DraggableScrollableSheet(
          initialChildSize: 0.7,
          minChildSize: 0.4,
          maxChildSize: 0.9,
          expand: false,
          builder: (context, scrollController) {
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        savedOnly
                            ? 'Peta Tersimpan (${list.length})'
                            : 'Daftar Gunung (${list.length})',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: list.isEmpty
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              'Belum ada peta gunung tersimpan.\nPilih gunung lalu tekan "Simpan Peta".',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      : ListView.separated(
                          controller: scrollController,
                          itemCount: list.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final m = list[index];
                            return ListTile(
                              leading: CircleAvatar(
                                backgroundColor: m.isActiveVolcano
                                    ? Colors.red.shade50
                                    : Colors.green.shade50,
                                child: Icon(
                                  m.isActiveVolcano
                                      ? Icons.volcano_rounded
                                      : Icons.landscape_rounded,
                                  color: m.isActiveVolcano
                                      ? Colors.red.shade700
                                      : Colors.green.shade800,
                                ),
                              ),
                              title: Text(
                                m.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              subtitle: Text(
                                '${m.province} • ${m.elevationMdpl} mdpl • ${m.totalPosts} pos',
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () {
                                Navigator.pop(context);
                                _selectMountain(m);
                              },
                            );
                          },
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _loadOsmTrailsForSelected(Mountain mountain) async {
    final trails = await _osmTrailService.getOrFetchMountainTrails(mountain);
    if (!mounted || _selectedMountain?.id != mountain.id) return;
    setState(() => _activeOsmTrails = trails);
  }

  Future<void> _refreshMountainOfflineStatus(Mountain mountain) async {
    final cached = await _offlineTileService.isMountainCached(
      mountain,
      _mapStyle,
    );
    if (!mounted) return;
    setState(() {
      if (cached) {
        _cachedMountainIds.add(mountain.id);
      } else {
        _cachedMountainIds.remove(mountain.id);
      }
    });
  }

  Future<void> _downloadMountainOffline(Mountain mountain) async {
    final progress = ValueNotifier<(int, int)>((0, 1));
    var dialogClosed = false;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return AlertDialog(
          title: Text('Unduh Peta ${mountain.name}'),
          content: ValueListenableBuilder<(int, int)>(
            valueListenable: progress,
            builder: (_, val, __) {
              final done = val.$1;
              final total = val.$2 <= 0 ? 1 : val.$2;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Gaya: ${_mapStyle.label} (Zoom 11–15)'),
                  const SizedBox(height: 12),
                  LinearProgressIndicator(value: done / total),
                  const SizedBox(height: 8),
                  Text('$done / $total tile selesai'),
                ],
              );
            },
          ),
        );
      },
    ).then((_) => dialogClosed = true);

    try {
      final downloadedNew = await _offlineTileService.downloadMountainTiles(
        mountain,
        _mapStyle,
        onProgress: (done, total) {
          progress.value = (done, total);
        },
      );
      final osmTrails = await _osmTrailService.getOrFetchMountainTrails(
        mountain,
      );
      if (mounted && _selectedMountain?.id == mountain.id && osmTrails.isNotEmpty) {
        setState(() => _activeOsmTrails = osmTrails);
      }
      if (mounted && !dialogClosed) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      if (!mounted) return;
      final nextSaved = Set<String>.from(_savedMountainIds)..add(mountain.id);
      setState(() {
        _cachedMountainIds.add(mountain.id);
        _savedMountainIds = nextSaved;
      });
      await _savedMapsService.saveMountainIds(nextSaved);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Peta offline ${mountain.name} siap ($downloadedNew tile baru diunduh).',
          ),
        ),
      );
    } catch (e) {
      if (mounted && !dialogClosed) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengunduh peta offline: $e')),
      );
    } finally {
      progress.dispose();
    }
  }

  Future<void> _showMapLayerModal() async {
    final stats = await _offlineTileService.getCacheStats();
    if (!mounted) return;

    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Jenis Peta Google Maps',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                for (final style in GoogleMapStyle.values)
                  RadioListTile<GoogleMapStyle>(
                    value: style,
                    groupValue: _mapStyle,
                    title: Text(style.label),
                    onChanged: (val) {
                      if (val == null) return;
                      setState(() => _mapStyle = val);
                      if (_selectedMountain != null) {
                        _refreshMountainOfflineStatus(_selectedMountain!);
                      }
                      Navigator.pop(ctx);
                    },
                  ),
                const Divider(),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Cache Offline: ${stats.tileCount} tile (${stats.formattedSize})',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    if (stats.tileCount > 0)
                      TextButton.icon(
                        onPressed: () async {
                          final modalNav = Navigator.of(ctx);
                          final messenger = ScaffoldMessenger.of(context);
                          await _offlineTileService.clearCache();
                          if (!mounted) return;
                          setState(() => _cachedMountainIds.clear());
                          modalNav.pop();
                          messenger.showSnackBar(
                            const SnackBar(
                              content: Text('Cache peta offline dibersihkan.'),
                            ),
                          );
                        },
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: const Text('Hapus Cache'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredMountains;
    final selected = _selectedMountain;
    final activeTrailPosts =
        (selected != null && selected.trails.isNotEmpty)
            ? selected.trails.first.posts
            : const <HikingPost>[];

    return Scaffold(
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _indonesiaCenter,
              initialZoom: _indonesiaZoom,
              minZoom: 3.5,
              maxZoom: 17.5,
              onPositionChanged: (_, hasGesture) {
                if (hasGesture && _followUser && mounted) {
                  setState(() => _followUser = false);
                }
              },
              onTap: (_, __) {
                if (_selectedMountain != null) {
                  setState(() => _highlightedPostId = null);
                }
              },
            ),
            children: [
              TileLayer(
                urlTemplate: _mapStyle.urlTemplate,
                tileProvider: CachedGoogleTileProvider(
                  style: _mapStyle,
                  tileService: _offlineTileService,
                ),
                userAgentPackageName: 'id.pendaki.gunung_indonesia',
              ),
              if (_activeOsmTrails.isNotEmpty || activeTrailPosts.length >= 2)
                PolylineLayer(
                  polylines: [
                    if (_activeOsmTrails.isNotEmpty)
                      for (final osmLine in _activeOsmTrails)
                        Polyline(
                          points: osmLine,
                          strokeWidth: 3.0,
                          color: const Color(0xFFEF6C00).withOpacity(0.9),
                        )
                    else if (activeTrailPosts.length >= 2)
                      Polyline(
                        points:
                            activeTrailPosts.map((p) => p.latLng).toList(),
                        strokeWidth: 3.5,
                        color: const Color(0xFF1B5E20),
                      ),
                  ],
                ),
              MarkerLayer(
                markers: filtered.map((mountain) {
                  final isSelected = selected?.id == mountain.id;
                  return Marker(
                    point: mountain.latLng,
                    width: isSelected ? 140 : 120,
                    height: 58,
                    child: GestureDetector(
                      onTap: () => _selectMountain(mountain),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? const Color(0xFF1B5E20)
                                  : Colors.white.withOpacity(0.92),
                              borderRadius: BorderRadius.circular(8),
                              boxShadow: const [
                                BoxShadow(
                                  color: Colors.black26,
                                  blurRadius: 4,
                                ),
                              ],
                            ),
                            child: Text(
                              mountain.name.replaceFirst('Gunung ', ''),
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: isSelected ? Colors.white : Colors.black87,
                              ),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Icon(
                            mountain.isActiveVolcano
                                ? Icons.volcano_rounded
                                : Icons.landscape_rounded,
                            color: isSelected
                                ? const Color(0xFF1B5E20)
                                : (mountain.isActiveVolcano
                                    ? Colors.red.shade700
                                    : Colors.green.shade800),
                            size: isSelected ? 28 : 24,
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
              if (activeTrailPosts.isNotEmpty)
                MarkerLayer(
                  markers: activeTrailPosts.map((post) {
                    final color = postTypeColor(post.type);
                    final isHighlighted = post.id == _highlightedPostId;
                    return Marker(
                      point: post.latLng,
                      width: 140,
                      height: 54,
                      child: GestureDetector(
                        onTap: () => _focusOnPost(post),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: isHighlighted ? color : Colors.white,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: color, width: 1.2),
                              ),
                              child: Text(
                                post.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: isHighlighted
                                      ? Colors.white
                                      : Colors.black87,
                                ),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Container(
                              width: isHighlighted ? 20 : 16,
                              height: isHighlighted ? 20 : 16,
                              decoration: BoxDecoration(
                                color: color,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              if (_userLatLng != null)
                CircleLayer(
                  circles: [
                    CircleMarker(
                      point: _userLatLng!,
                      radius: (_userAccuracy ?? 15).clamp(8.0, 120.0),
                      useRadiusInMeter: true,
                      color: const Color(0xFF1E88E5).withOpacity(0.16),
                      borderColor: const Color(0xFF1E88E5).withOpacity(0.45),
                      borderStrokeWidth: 1.5,
                    ),
                  ],
                ),
              if (_userLatLng != null)
                MarkerLayer(
                  markers: [
                    Marker(
                      point: _userLatLng!,
                      width: 44,
                      height: 44,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          if (_headingDegrees != null)
                            Transform.rotate(
                              angle: _headingDegrees! * math.pi / 180,
                              child: const Align(
                                alignment: Alignment.topCenter,
                                child: Icon(
                                  Icons.navigation_rounded,
                                  color: Color(0xFF1565C0),
                                  size: 20,
                                ),
                              ),
                            ),
                          Container(
                            width: 16,
                            height: 16,
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E88E5),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white,
                                width: 2.5,
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Colors.black38,
                                  blurRadius: 4,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
            ],
          ),

          // Search bar & island filter chips
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Material(
                    elevation: 4,
                    borderRadius: BorderRadius.circular(14),
                    child: TextField(
                      controller: _searchController,
                      onChanged: (value) =>
                          setState(() => _searchQuery = value),
                      decoration: InputDecoration(
                        hintText: 'Cari gunung atau provinsi...',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: _searchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                },
                              )
                            : null,
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 12,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 36,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: indonesiaIslands.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 6),
                      itemBuilder: (context, index) {
                        final island = indonesiaIslands[index];
                        final selectedChip = _selectedIsland == island;
                        return ChoiceChip(
                          label: Text(island),
                          selected: selectedChip,
                          onSelected: (_) {
                            setState(() => _selectedIsland = island);
                          },
                          selectedColor: const Color(0xFF1B5E20),
                          labelStyle: TextStyle(
                            color: selectedChip ? Colors.white : Colors.black87,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                          backgroundColor: Colors.white.withOpacity(0.95),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Compass & Live GPS telemetry HUD on the left
          if (_headingDegrees != null || _isTrackingGps)
            Positioned(
              left: 12,
              top: MediaQuery.of(context).padding.top + 115,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_headingDegrees != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.94),
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: const [
                          BoxShadow(color: Colors.black26, blurRadius: 4),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Transform.rotate(
                            angle: -_headingDegrees! * math.pi / 180,
                            child: const Icon(
                              Icons.explore_rounded,
                              color: Color(0xFFC62828),
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '${_headingDegrees!.round().toString().padLeft(3, '0')}° ${_cardinalDirection(_headingDegrees!)}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Colors.black87,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (_isTrackingGps && _userLatLng != null) ...[
                    const SizedBox(height: 6),
                    Builder(
                      builder: (context) {
                        final nearest = _nearestPost(activeTrailPosts);
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0D47A1).withOpacity(0.9),
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: const [
                              BoxShadow(color: Colors.black26, blurRadius: 4),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '${_userLatLng!.latitude.toStringAsFixed(5)}, ${_userLatLng!.longitude.toStringAsFixed(5)}',
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                              Text(
                                'Elevasi: ${(_userAltitude ?? 0).round()} mdpl • ±${(_userAccuracy ?? 0).round()} m',
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Colors.white70,
                                ),
                              ),
                              if (nearest != null)
                                Text(
                                  'Terdekat (${nearest.post.name}): ${_formatDistance(nearest.meters)}',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFFFFEB3B),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),

          // Floating action controls on the right
          Positioned(
            right: 12,
            top: MediaQuery.of(context).padding.top + 115,
            child: Column(
              children: [
                FloatingActionButton.small(
                  heroTag: 'btn-gps',
                  tooltip: _isTrackingGps
                      ? (_followUser
                          ? 'Matikan Live GPS'
                          : 'Pusatkan ke Lokasi Saya')
                      : 'Aktifkan Live GPS',
                  onPressed: _toggleGpsTracking,
                  backgroundColor: _isTrackingGps
                      ? const Color(0xFF1E88E5)
                      : Colors.white,
                  foregroundColor: _isTrackingGps
                      ? Colors.white
                      : const Color(0xFF1B5E20),
                  child: Icon(
                    _isTrackingGps
                        ? (_followUser
                            ? Icons.gps_fixed_rounded
                            : Icons.gps_not_fixed_rounded)
                        : Icons.my_location_rounded,
                  ),
                ),
                const SizedBox(height: 8),
                FloatingActionButton.small(
                  heroTag: 'btn-layer',
                  tooltip: 'Gaya Peta (${_mapStyle.label})',
                  onPressed: _showMapLayerModal,
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFF1B5E20),
                  child: Icon(
                    _mapStyle == GoogleMapStyle.hybrid
                        ? Icons.satellite_alt_rounded
                        : _mapStyle == GoogleMapStyle.terrain
                            ? Icons.terrain_rounded
                            : Icons.map_rounded,
                  ),
                ),
                const SizedBox(height: 8),
                FloatingActionButton.small(
                  heroTag: 'btn-reset',
                  tooltip: 'Reset Peta Indonesia',
                  onPressed: _resetView,
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFF1B5E20),
                  child: const Icon(Icons.public_rounded),
                ),
                const SizedBox(height: 8),
                FloatingActionButton.small(
                  heroTag: 'btn-web',
                  tooltip: 'Peta Komunitas (Web)',
                  onPressed: _showCommunityWebModal,
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFF1B5E20),
                  child: const Icon(Icons.cloud_download_rounded),
                ),
                const SizedBox(height: 8),
                FloatingActionButton.small(
                  heroTag: 'btn-saved',
                  tooltip: 'Peta Tersimpan',
                  onPressed: () => _showMountainListModal(savedOnly: true),
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFF1B5E20),
                  child: const Icon(Icons.bookmarks_rounded),
                ),
                const SizedBox(height: 8),
                FloatingActionButton.small(
                  heroTag: 'btn-list',
                  tooltip: 'Daftar Gunung',
                  onPressed: () => _showMountainListModal(),
                  backgroundColor: const Color(0xFF1B5E20),
                  foregroundColor: Colors.white,
                  child: const Icon(Icons.list_alt_rounded),
                ),
              ],
            ),
          ),

          // Selected mountain detail sheet
          if (selected != null)
            Align(
              alignment: Alignment.bottomCenter,
              child: MountainDetailSheet(
                mountain: selected,
                isSaved: _savedMountainIds.contains(selected.id),
                isOfflineCached: _cachedMountainIds.contains(selected.id),
                onToggleSave: () => _toggleSaveMountain(selected),
                onDownloadOffline: () => _downloadMountainOffline(selected),
                onUploadToWeb: () => _uploadMountainToWeb(selected),
                onClose: () => setState(() {
                  _selectedMountain = null;
                  _highlightedPostId = null;
                }),
                highlightedPostId: _highlightedPostId,
                onFocusPost: _focusOnPost,
                onAddCustomPost: _addCustomPostToSelected,
              ),
            ),
        ],
      ),
    );
  }
}
