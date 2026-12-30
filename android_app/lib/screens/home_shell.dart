import 'package:flutter/material.dart';

import '../models/mountain.dart';
import 'basecamp_screen.dart';
import 'checklist_info_screen.dart';
import 'map_screen.dart';
import 'shop_screen.dart';
import 'survival_screen.dart';

/// Kerangka navigasi utama dengan 4 tab informatif:
/// Peta, Info Basecamp, Panduan Survival, dan Checklist Pendakian.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _currentIndex = 0;
  final ValueNotifier<({Mountain mountain, HikingPost post})?> _focusRequest =
      ValueNotifier(null);

  @override
  void dispose() {
    _focusRequest.dispose();
    super.dispose();
  }

  void _openBasecampOnMap(Mountain mountain, HikingPost basecamp) {
    setState(() => _currentIndex = 0);
    _focusRequest.value = (mountain: mountain, post: basecamp);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: [
          MapScreen(focusRequest: _focusRequest),
          BasecampScreen(onOpenOnMap: _openBasecampOnMap),
          SurvivalScreen(
            onOpenShop: () => setState(() => _currentIndex = 4),
          ),
          const ChecklistInfoScreen(),
          const ShopScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (index) => setState(() => _currentIndex = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.map_outlined),
            selectedIcon: Icon(Icons.map_rounded),
            label: 'Peta',
          ),
          NavigationDestination(
            icon: Icon(Icons.home_work_outlined),
            selectedIcon: Icon(Icons.home_work_rounded),
            label: 'Basecamp',
          ),
          NavigationDestination(
            icon: Icon(Icons.health_and_safety_outlined),
            selectedIcon: Icon(Icons.health_and_safety_rounded),
            label: 'Survival',
          ),
          NavigationDestination(
            icon: Icon(Icons.checklist_rtl_outlined),
            selectedIcon: Icon(Icons.checklist_rtl_rounded),
            label: 'Panduan',
          ),
          NavigationDestination(
            icon: Icon(Icons.shopping_bag_outlined),
            selectedIcon: Icon(Icons.shopping_bag_rounded),
            label: 'Gear',
          ),
        ],
      ),
    );
  }
}
