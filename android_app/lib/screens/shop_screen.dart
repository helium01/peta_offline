import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../services/community_maps_service.dart';

class OutdoorProduct {
  const OutdoorProduct({
    required this.id,
    required this.name,
    required this.category,
    required this.priceLabel,
    required this.description,
    required this.shopeeUrl,
    required this.tiktokUrl,
    this.assetPath = '',
    this.imageUrl = '',
  });

  factory OutdoorProduct.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? '').toString();
    final rawImg = (json['image_url'] ?? '').toString();
    return OutdoorProduct(
      id: id,
      name: (json['name'] ?? '').toString(),
      category: (json['category'] ?? '').toString(),
      priceLabel: (json['price_label'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      shopeeUrl: (json['shopee_url'] ?? '').toString(),
      tiktokUrl: (json['tiktok_url'] ?? '').toString(),
      assetPath: _defaultAssetById[id] ?? '',
      imageUrl: rawImg.startsWith('http') ? rawImg : '',
    );
  }

  static const Map<String, String> _defaultAssetById = {
    'jaket-gunung-waterproof': 'assets/images/products/jaket-gunung.jpg',
    'tenda-dome-2-3p': 'assets/images/products/tenda-dome.jpg',
    'sleeping-bag-polar': 'assets/images/products/sleeping-bag.jpg',
    'kompor-windproof-nesting': 'assets/images/products/kompor-nesting.jpg',
    'headlamp-led-outdoor': 'assets/images/products/headlamp-led.jpg',
    'sepatu-hiking-grip': 'assets/images/products/sepatu-hiking.jpg',
  };

  final String id;
  final String name;
  final String category;
  final String priceLabel;
  final String description;
  final String shopeeUrl;
  final String tiktokUrl;
  final String assetPath;
  final String imageUrl;
}

const List<OutdoorProduct> defaultOutdoorProducts = [
  OutdoorProduct(
    id: 'jaket-gunung-waterproof',
    name: 'Jaket Gunung Windproof & Waterproof',
    category: 'Pakaian & Jaket',
    priceLabel: 'Rp 249.000',
    description:
        'Outer layer tahan angin dan hujan ringan dengan seam-seal untuk cuaca puncak.',
    shopeeUrl: 'https://shopee.co.id/search?keyword=jaket+gunung+waterproof',
    tiktokUrl: 'https://www.tiktok.com/search?q=jaket+gunung+waterproof',
    assetPath: 'assets/images/products/jaket-gunung.jpg',
  ),
  OutdoorProduct(
    id: 'tenda-dome-2-3p',
    name: 'Tenda Dome Camping Double Layer (2–3 Orang)',
    category: 'Tenda & Tidur',
    priceLabel: 'Rp 485.000',
    description:
        'Double layer tahan badai hujan dan angin puncak, ringan dibawa.',
    shopeeUrl: 'https://shopee.co.id/search?keyword=tenda+gunung+double+layer',
    tiktokUrl: 'https://www.tiktok.com/search?q=tenda+gunung+double+layer',
    assetPath: 'assets/images/products/tenda-dome.jpg',
  ),
  OutdoorProduct(
    id: 'sleeping-bag-polar',
    name: 'Sleeping Bag Polar Bulu Hangat',
    category: 'Tenda & Tidur',
    priceLabel: 'Rp 135.000',
    description:
        'Nyaman untuk suhu 5–15°C, mencegah hipotermia saat bermalam di pos camp.',
    shopeeUrl: 'https://shopee.co.id/search?keyword=sleeping+bag+gunung+polar',
    tiktokUrl: 'https://www.tiktok.com/search?q=sleeping+bag+gunung',
    assetPath: 'assets/images/products/sleeping-bag.jpg',
  ),
  OutdoorProduct(
    id: 'kompor-windproof-nesting',
    name: 'Kompor Portable Windproof + Nesting Set',
    category: 'Masak & Logistik',
    priceLabel: 'Rp 165.000',
    description:
        'Paket kompor mawar tahan angin dan panci lipat ringan untuk masak air & logistik.',
    shopeeUrl:
        'https://shopee.co.id/search?keyword=kompor+portable+gunung+nesting',
    tiktokUrl: 'https://www.tiktok.com/search?q=kompor+portable+gunung',
    assetPath: 'assets/images/products/kompor-nesting.jpg',
  ),
  OutdoorProduct(
    id: 'headlamp-led-outdoor',
    name: 'Headlamp LED Rechargeable Tahan Air',
    category: 'Penerangan & Navigasi',
    priceLabel: 'Rp 89.000',
    description:
        'Wajib untuk summit attack dini hari, baterai awet dan mode SOS darurat.',
    shopeeUrl: 'https://shopee.co.id/search?keyword=headlamp+gunung+waterproof',
    tiktokUrl: 'https://www.tiktok.com/search?q=headlamp+gunung',
    assetPath: 'assets/images/products/headlamp-led.jpg',
  ),
  OutdoorProduct(
    id: 'sepatu-hiking-grip',
    name: 'Sepatu Gunung Anti-Slip Waterproof',
    category: 'Sepatu & Tas',
    priceLabel: 'Rp 345.000',
    description:
        'Sol karet ber-grip dalam untuk jalur tanah licin, akar, dan batuan vulkanik.',
    shopeeUrl:
        'https://shopee.co.id/search?keyword=sepatu+gunung+hiking+anti+slip',
    tiktokUrl: 'https://www.tiktok.com/search?q=sepatu+gunung+hiking',
    assetPath: 'assets/images/products/sepatu-hiking.jpg',
  ),
];

/// Layar rekomendasi & toko perlengkapan outdoor (Shopee & TikTok Shop).
class ShopScreen extends StatefulWidget {
  const ShopScreen({super.key});

  @override
  State<ShopScreen> createState() => _ShopScreenState();
}

class _ShopScreenState extends State<ShopScreen> {
  final TextEditingController _searchController = TextEditingController();
  List<OutdoorProduct> _products = List.from(defaultOutdoorProducts);
  String _query = '';
  String _selectedCategory = 'Semua';

  @override
  void initState() {
    super.initState();
    _syncProductsFromPortal();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _syncProductsFromPortal() async {
    try {
      final uri =
          Uri.parse('${CommunityMapsService.defaultBaseUrl}/api/products');
      final resp = await http.get(uri).timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
        final list = (decoded['products'] as List<dynamic>? ?? const [])
            .map((e) => OutdoorProduct.fromJson(e as Map<String, dynamic>))
            .toList();
        if (mounted && list.isNotEmpty) {
          setState(() => _products = list);
        }
      }
    } catch (_) {
      // Gunakan daftar bawaan saat offline / server lokal tidak aktif.
    }
  }

  List<String> get _categories {
    final cats = _products.map((p) => p.category).toSet().toList();
    return ['Semua', ...cats];
  }

  List<OutdoorProduct> get _filteredProducts {
    final q = _query.trim().toLowerCase();
    return _products.where((p) {
      final matchCat =
          _selectedCategory == 'Semua' || p.category == _selectedCategory;
      final matchQ = q.isEmpty ||
          p.name.toLowerCase().contains(q) ||
          p.category.toLowerCase().contains(q) ||
          p.description.toLowerCase().contains(q);
      return matchCat && matchQ;
    }).toList();
  }

  Future<void> _openStoreUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tidak dapat membuka link toko.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _filteredProducts;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Toko & Rekomendasi Gear'),
        actions: [
          IconButton(
            tooltip: 'Segarkan Produk',
            onPressed: _syncProductsFromPortal,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: 'Cari jaket, tenda, kompor, sepatu...',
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
          SizedBox(
            height: 36,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: _categories.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (_, idx) {
                final cat = _categories[idx];
                final selected = _selectedCategory == cat;
                return ChoiceChip(
                  label: Text(cat),
                  selected: selected,
                  onSelected: (_) => setState(() => _selectedCategory = cat),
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
                ? const Center(child: Text('Produk tidak ditemukan.'))
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, idx) {
                      final p = items[idx];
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
                              if (p.assetPath.isNotEmpty || p.imageUrl.isNotEmpty) ...[
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: p.imageUrl.isNotEmpty
                                      ? Image.network(
                                          p.imageUrl,
                                          height: 155,
                                          width: double.infinity,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) =>
                                              p.assetPath.isNotEmpty
                                                  ? Image.asset(
                                                      p.assetPath,
                                                      height: 155,
                                                      width: double.infinity,
                                                      fit: BoxFit.cover,
                                                    )
                                                  : const SizedBox.shrink(),
                                        )
                                      : Image.asset(
                                          p.assetPath,
                                          height: 155,
                                          width: double.infinity,
                                          fit: BoxFit.cover,
                                        ),
                                ),
                                const SizedBox(height: 10),
                              ],
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Chip(
                                    label: Text(
                                      p.category,
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  Text(
                                    p.priceLabel,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF1B5E20),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                p.name,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                p.description,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: Colors.grey.shade700,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  if (p.shopeeUrl.isNotEmpty)
                                    Expanded(
                                      child: FilledButton.icon(
                                        onPressed: () =>
                                            _openStoreUrl(p.shopeeUrl),
                                        style: FilledButton.styleFrom(
                                          backgroundColor:
                                              const Color(0xFFEE4D2D),
                                        ),
                                        icon: const Icon(
                                          Icons.shopping_bag_rounded,
                                          size: 16,
                                        ),
                                        label: const Text('Shopee'),
                                      ),
                                    ),
                                  if (p.shopeeUrl.isNotEmpty &&
                                      p.tiktokUrl.isNotEmpty)
                                    const SizedBox(width: 8),
                                  if (p.tiktokUrl.isNotEmpty)
                                    Expanded(
                                      child: FilledButton.icon(
                                        onPressed: () =>
                                            _openStoreUrl(p.tiktokUrl),
                                        style: FilledButton.styleFrom(
                                          backgroundColor:
                                              const Color(0xFF111827),
                                        ),
                                        icon: const Icon(
                                          Icons.storefront_rounded,
                                          size: 16,
                                        ),
                                        label: const Text('TikTok Shop'),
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
