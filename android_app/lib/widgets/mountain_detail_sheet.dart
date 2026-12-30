import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/mountain.dart';
import '../services/weather_service.dart';

/// Warna penanda sesuai jenis pos pendakian.
Color postTypeColor(PostType type) {
  switch (type) {
    case PostType.basecamp:
      return const Color(0xFF2E7D32);
    case PostType.pos:
      return const Color(0xFFEF6C00);
    case PostType.camp:
      return const Color(0xFF1565C0);
    case PostType.waterSource:
      return const Color(0xFF00838F);
    case PostType.summit:
      return const Color(0xFFC62828);
  }
}

/// Ikon penanda sesuai jenis pos pendakian.
IconData postTypeIcon(PostType type) {
  switch (type) {
    case PostType.basecamp:
      return Icons.home_work_rounded;
    case PostType.pos:
      return Icons.signpost_rounded;
    case PostType.camp:
      return Icons.cabin_rounded;
    case PostType.waterSource:
      return Icons.water_drop_rounded;
    case PostType.summit:
      return Icons.flag_rounded;
  }
}

/// Bottom sheet detail gunung dan daftar titik koordinat setiap posnya.
class MountainDetailSheet extends StatefulWidget {
  const MountainDetailSheet({
    super.key,
    required this.mountain,
    required this.isSaved,
    required this.onToggleSave,
    required this.onFocusPost,
    required this.onAddCustomPost,
    this.onDownloadOffline,
    this.isOfflineCached = false,
    this.onUploadToWeb,
    this.onClose,
    this.highlightedPostId,
  });

  final Mountain mountain;
  final bool isSaved;
  final VoidCallback onToggleSave;
  final ValueChanged<HikingPost> onFocusPost;
  final ValueChanged<HikingPost> onAddCustomPost;
  final VoidCallback? onDownloadOffline;
  final bool isOfflineCached;
  final VoidCallback? onUploadToWeb;
  final VoidCallback? onClose;
  final String? highlightedPostId;

  @override
  State<MountainDetailSheet> createState() => _MountainDetailSheetState();
}

class _MountainDetailSheetState extends State<MountainDetailSheet> {
  final int _selectedTrailIndex = 0;
  final WeatherService _weatherService = WeatherService();
  MountainWeather? _weather;
  bool _loadingWeather = true;

  @override
  void initState() {
    super.initState();
    _loadWeather();
  }

  @override
  void didUpdateWidget(covariant MountainDetailSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mountain.id != widget.mountain.id) {
      _loadWeather();
    }
  }

  Future<void> _loadWeather() async {
    setState(() => _loadingWeather = true);
    final result = await _weatherService.fetchMountainWeather(
      latitude: widget.mountain.latitude,
      longitude: widget.mountain.longitude,
      elevationMdpl: widget.mountain.elevationMdpl,
    );
    if (!mounted) return;
    setState(() {
      _weather = result;
      _loadingWeather = false;
    });
  }

  Future<void> _copyCoordinates(HikingPost post) async {
    await Clipboard.setData(ClipboardData(text: post.formattedCoordinates));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Koordinat ${post.name} disalin: ${post.formattedCoordinates}',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _openInMaps(HikingPost post) async {
    final uri = Uri.parse(
      'https://www.google.com/maps/search/?api=1&query=${post.latitude},${post.longitude}',
    );
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tidak dapat membuka aplikasi peta.')),
      );
    }
  }

  Future<void> _openTrailInGoogleMaps(HikingTrail trail) async {
    if (trail.posts.isEmpty) return;
    final start = trail.posts.first;
    final end = trail.posts.last;
    final waypoints = trail.posts.length > 2
        ? trail.posts
            .sublist(1, trail.posts.length - 1)
            .map((p) => '${p.latitude},${p.longitude}')
            .join('|')
        : '';

    final uri = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'origin': '${start.latitude},${start.longitude}',
      'destination': '${end.latitude},${end.longitude}',
      if (waypoints.isNotEmpty) 'waypoints': waypoints,
      'travelmode': 'walking',
    });

    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tidak dapat membuka Google Maps.')),
      );
    }
  }

  Future<void> _showAddPostDialog() async {
    final nameController = TextEditingController();
    final elevController = TextEditingController();
    final latController = TextEditingController(
      text: widget.mountain.latitude.toStringAsFixed(5),
    );
    final lngController = TextEditingController(
      text: widget.mountain.longitude.toStringAsFixed(5),
    );
    final notesController = TextEditingController();
    PostType selectedType = PostType.pos;

    final created = await showDialog<HikingPost>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Tambah Pos Kustom'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        labelText: 'Nama Pos (mis. Pos 4)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<PostType>(
                      value: selectedType,
                      decoration: const InputDecoration(
                        labelText: 'Jenis Titik',
                        border: OutlineInputBorder(),
                      ),
                      items: PostType.values
                          .map(
                            (t) => DropdownMenuItem(
                              value: t,
                              child: Text(
                                HikingPost(
                                  id: '',
                                  name: '',
                                  elevationMdpl: 0,
                                  latitude: 0,
                                  longitude: 0,
                                  type: t,
                                ).typeLabel,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() => selectedType = val);
                        }
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: elevController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Ketinggian (mdpl)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: latController,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                              signed: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Latitude',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: lngController,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                              signed: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Longitude',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: notesController,
                      decoration: const InputDecoration(
                        labelText: 'Catatan (opsional)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Batal'),
                ),
                FilledButton(
                  onPressed: () {
                    final name = nameController.text.trim();
                    final lat = double.tryParse(latController.text.trim());
                    final lng = double.tryParse(lngController.text.trim());
                    final elev = int.tryParse(elevController.text.trim()) ?? 0;
                    if (name.isEmpty || lat == null || lng == null) {
                      return;
                    }
                    Navigator.pop(
                      context,
                      HikingPost(
                        id: 'custom-${DateTime.now().millisecondsSinceEpoch}',
                        name: name,
                        elevationMdpl: elev,
                        latitude: lat,
                        longitude: lng,
                        type: selectedType,
                        estimatedTime: 'Kustom',
                        notes: notesController.text.trim(),
                      ),
                    );
                  },
                  child: const Text('Simpan'),
                ),
              ],
            );
          },
        );
      },
    );

    if (created != null) {
      widget.onAddCustomPost(created);
    }
  }

  Widget _buildWeatherCard(ThemeData theme) {
    if (_loadingWeather) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.grey.shade100,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Row(
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 10),
            Text('Memuat prakiraan cuaca puncak...'),
          ],
        ),
      );
    }

    final w = _weather;
    if (w == null) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.grey.shade100,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Row(
          children: [
            Icon(Icons.cloud_off_rounded, size: 18, color: Colors.black54),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Cuaca puncak real-time membutuhkan koneksi internet.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFE8F5E9),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFC8E6C9)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                iconForWmoWeatherCode(w.weatherCode),
                color: const Color(0xFF1B5E20),
                size: 26,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Cuaca Puncak: ${w.temperatureC.round()}°C • ${describeWmoWeatherCode(w.weatherCode)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      'Angin ${w.windSpeedKmh.round()} km/j • Lembap ${w.humidityPercent}% • ${w.elevationUsed.round()} mdpl',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (w.daily.isNotEmpty) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 54,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: w.daily.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, idx) {
                  final d = w.daily[idx];
                  final shortDate = d.date.length >= 10
                      ? d.date.substring(5)
                      : d.date;
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          shortDate,
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          '${d.tempMin.round()}–${d.tempMax.round()}°C',
                          style: const TextStyle(fontSize: 11),
                        ),
                        Text(
                          describeWmoWeatherCode(d.weatherCode),
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.black54,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mountain = widget.mountain;
    final trail = mountain.trails[_selectedTrailIndex];
    final theme = Theme.of(context);

    return DraggableScrollableSheet(
      initialChildSize: 0.55,
      minChildSize: 0.25,
      maxChildSize: 0.90,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            boxShadow: const [
              BoxShadow(
                color: Colors.black26,
                blurRadius: 12,
                offset: Offset(0, -2),
              ),
            ],
          ),
          child: ListView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade400,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              if (mountain.imageUrl.isNotEmpty) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.network(
                    mountain.imageUrl,
                    height: 150,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          mountain.name,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${mountain.province} • ${mountain.island}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: Colors.grey.shade700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${mountain.elevationMdpl} mdpl',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: widget.isSaved ? 'Hapus dari Tersimpan' : 'Simpan Peta',
                    onPressed: widget.onToggleSave,
                    icon: Icon(
                      widget.isSaved
                          ? Icons.bookmark_rounded
                          : Icons.bookmark_border_rounded,
                      color: widget.isSaved
                          ? const Color(0xFF1B5E20)
                          : Colors.grey.shade700,
                    ),
                  ),
                  if (widget.onClose != null)
                    IconButton(
                      tooltip: 'Tutup detail',
                      onPressed: widget.onClose,
                      icon: const Icon(Icons.close_rounded),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  Chip(
                    avatar: Icon(
                      mountain.isActiveVolcano
                          ? Icons.volcano_rounded
                          : Icons.terrain_rounded,
                      size: 16,
                    ),
                    label: Text(
                      mountain.isActiveVolcano
                          ? 'Gunung Api Aktif'
                          : 'Non-Aktif',
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                  Chip(
                    avatar: const Icon(Icons.route_rounded, size: 16),
                    label: Text('${trail.name} (${trail.difficulty})'),
                    visualDensity: VisualDensity.compact,
                  ),
                  Chip(
                    avatar: const Icon(Icons.pin_drop_rounded, size: 16),
                    label: Text('${trail.posts.length} Titik Pos'),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                mountain.description,
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: widget.onToggleSave,
                      icon: Icon(
                        widget.isSaved
                            ? Icons.bookmark_added_rounded
                            : Icons.bookmark_add_outlined,
                        size: 18,
                      ),
                      label: Text(
                        widget.isSaved ? 'Peta Tersimpan' : 'Simpan Peta',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => _openTrailInGoogleMaps(trail),
                      icon: const Icon(Icons.directions_walk_rounded, size: 18),
                      label: const Text('Buka di Google Maps'),
                    ),
                  ),
                ],
              ),
              if (widget.onDownloadOffline != null) ...[
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: widget.onDownloadOffline,
                    icon: Icon(
                      widget.isOfflineCached
                          ? Icons.offline_pin_rounded
                          : Icons.download_for_offline_rounded,
                      size: 18,
                    ),
                    label: Text(
                      widget.isOfflineCached
                          ? 'Peta Offline Tersedia (Unduh Ulang)'
                          : 'Download Peta Area Ini (Offline)',
                    ),
                  ),
                ),
              ],
              if (widget.onUploadToWeb != null) ...[
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: widget.onUploadToWeb,
                    icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                    label: const Text('Upload Jalur ini ke Portal Web'),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              _buildWeatherCard(theme),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Titik Koordinat Pos Pendakian',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _showAddPostDialog,
                    icon: const Icon(Icons.add_location_alt_outlined, size: 18),
                    label: const Text('Tambah Pos'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ...trail.posts.asMap().entries.map((entry) {
                final index = entry.key;
                final post = entry.value;
                final color = postTypeColor(post.type);
                final isHighlighted = post.id == widget.highlightedPostId;

                return Card(
                  elevation: isHighlighted ? 3 : 0.5,
                  margin: const EdgeInsets.only(bottom: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: isHighlighted ? color : Colors.grey.shade300,
                      width: isHighlighted ? 1.8 : 1,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 16,
                              backgroundColor: color.withOpacity(0.15),
                              child: Icon(
                                postTypeIcon(post.type),
                                color: color,
                                size: 18,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${index + 1}. ${post.name}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 15,
                                    ),
                                  ),
                                  Text(
                                    '${post.typeLabel} • ${post.elevationMdpl} mdpl • Estimasi: ${post.estimatedTime}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey.shade700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.grey.shade100,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Koordinat: ${post.formattedCoordinates}',
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (post.notes.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            post.notes,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: Colors.grey.shade800,
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton.icon(
                              onPressed: () => widget.onFocusPost(post),
                              icon: const Icon(Icons.my_location, size: 16),
                              label: const Text('Fokus'),
                            ),
                            TextButton.icon(
                              onPressed: () => _copyCoordinates(post),
                              icon: const Icon(Icons.copy_rounded, size: 16),
                              label: const Text('Salin'),
                            ),
                            TextButton.icon(
                              onPressed: () => _openInMaps(post),
                              icon: const Icon(Icons.map_outlined, size: 16),
                              label: const Text('Maps'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ],
          ),
        );
      },
    );
  }
}
