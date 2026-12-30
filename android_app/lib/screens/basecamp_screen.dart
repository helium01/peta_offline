import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/indonesia_mountains.dart';
import '../models/mountain.dart';

/// Layar direktori informasi basecamp & titik awal pendakian seluruh gunung.
class BasecampScreen extends StatefulWidget {
  const BasecampScreen({
    super.key,
    required this.onOpenOnMap,
  });

  final void Function(Mountain mountain, HikingPost basecamp) onOpenOnMap;

  @override
  State<BasecampScreen> createState() => _BasecampScreenState();
}

class _BasecampScreenState extends State<BasecampScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String _selectedIsland = 'Semua';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<({Mountain mountain, HikingTrail trail, HikingPost basecamp})>
      get _filteredBasecamps {
    final results =
        <({Mountain mountain, HikingTrail trail, HikingPost basecamp})>[];
    final q = _query.trim().toLowerCase();

    for (final mountain in defaultIndonesiaMountains) {
      if (_selectedIsland != 'Semua' && mountain.island != _selectedIsland) {
        continue;
      }
      for (final trail in mountain.trails) {
        final basecamps = trail.posts
            .where((p) => p.type == PostType.basecamp)
            .toList();
        final primary = basecamps.isNotEmpty
            ? basecamps.first
            : (trail.posts.isNotEmpty ? trail.posts.first : null);
        if (primary == null) continue;

        final matches = q.isEmpty ||
            mountain.name.toLowerCase().contains(q) ||
            mountain.province.toLowerCase().contains(q) ||
            trail.name.toLowerCase().contains(q) ||
            primary.name.toLowerCase().contains(q) ||
            primary.notes.toLowerCase().contains(q);

        if (matches) {
          results.add((mountain: mountain, trail: trail, basecamp: primary));
        }
      }
    }
    return results;
  }

  Future<void> _copyCoords(HikingPost post) async {
    await Clipboard.setData(ClipboardData(text: post.formattedCoordinates));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Koordinat ${post.name} disalin: ${post.formattedCoordinates}',
        ),
      ),
    );
  }

  Future<void> _openInGoogleMaps(HikingPost post) async {
    final uri = Uri.parse(
      'https://www.google.com/maps/search/?api=1&query=${post.latitude},${post.longitude}',
    );
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tidak dapat membuka Google Maps.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _filteredBasecamps;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Info & Lokasi Basecamp'),
        centerTitle: false,
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: theme.colorScheme.primaryContainer.withOpacity(0.55),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.home_work_rounded,
                  color: theme.colorScheme.primary,
                  size: 28,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Titik registrasi, elevasi start, dan koordinat GPS basecamp resmi pendakian di Indonesia.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: 'Cari basecamp, gunung, atau jalur...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      )
                    : null,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                isDense: true,
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 36,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: indonesiaIslands.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (context, index) {
                final island = indonesiaIslands[index];
                final selected = _selectedIsland == island;
                return ChoiceChip(
                  label: Text(island),
                  selected: selected,
                  onSelected: (_) => setState(() => _selectedIsland = island),
                  selectedColor: const Color(0xFF1B5E20),
                  labelStyle: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.white : Colors.black87,
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: items.isEmpty
                ? const Center(
                    child: Text('Basecamp tidak ditemukan.'),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final entry = items[index];
                      final m = entry.mountain;
                      final t = entry.trail;
                      final bc = entry.basecamp;

                      return Card(
                        elevation: 1.5,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          bc.name,
                                          style: theme.textTheme.titleMedium
                                              ?.copyWith(
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${m.name} • ${t.name}',
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                            color: const Color(0xFF1B5E20),
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.green.shade50,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      '${bc.elevationMdpl} mdpl',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.green.shade900,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '${m.province} (${m.island}) • Puncak ${m.elevationMdpl} mdpl • ${t.posts.length} pos',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: Colors.grey.shade700,
                                ),
                              ),
                              if (bc.notes.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  bc.notes,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ],
                              const SizedBox(height: 6),
                              InkWell(
                                onTap: () => _copyCoords(bc),
                                borderRadius: BorderRadius.circular(6),
                                child: Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 2),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.gps_fixed_rounded,
                                        size: 14,
                                        color: Colors.black54,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        bc.formattedCoordinates,
                                        style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 12,
                                          color: Colors.black87,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      const Icon(
                                        Icons.copy_rounded,
                                        size: 13,
                                        color: Colors.black45,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: () =>
                                          widget.onOpenOnMap(m, bc),
                                      icon: const Icon(
                                        Icons.map_rounded,
                                        size: 17,
                                      ),
                                      label: const Text('Lihat di Peta'),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: FilledButton.tonalIcon(
                                      onPressed: () => _openInGoogleMaps(bc),
                                      icon: const Icon(
                                        Icons.directions_rounded,
                                        size: 17,
                                      ),
                                      label: const Text('Google Maps'),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
