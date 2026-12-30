import 'package:flutter/material.dart';

import 'screens/home_shell.dart';

void main() {
  runApp(const GunungIndonesiaApp());
}

class GunungIndonesiaApp extends StatelessWidget {
  const GunungIndonesiaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Peta & Info Gunung Indonesia',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1B5E20),
        ),
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF1B5E20),
          foregroundColor: Colors.white,
          elevation: 0,
        ),
      ),
      home: const HomeShell(),
    );
  }
}
