import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

class DailyForecast {
  const DailyForecast({
    required this.date,
    required this.weatherCode,
    required this.tempMax,
    required this.tempMin,
    required this.precipitationMm,
  });

  final String date;
  final int weatherCode;
  final double tempMax;
  final double tempMin;
  final double precipitationMm;
}

class MountainWeather {
  const MountainWeather({
    required this.temperatureC,
    required this.humidityPercent,
    required this.windSpeedKmh,
    required this.weatherCode,
    required this.elevationUsed,
    required this.daily,
  });

  final double temperatureC;
  final int humidityPercent;
  final double windSpeedKmh;
  final int weatherCode;
  final double elevationUsed;
  final List<DailyForecast> daily;
}

String describeWmoWeatherCode(int code) {
  if (code == 0) return 'Cerah';
  if (code <= 3) return 'Berawan';
  if (code == 45 || code == 48) return 'Berkabut';
  if ((code >= 51 && code <= 67) || (code >= 80 && code <= 82)) {
    return 'Hujan';
  }
  if (code >= 95) return 'Badai Petir';
  return 'Berubah-ubah';
}

IconData iconForWmoWeatherCode(int code) {
  if (code == 0) return Icons.wb_sunny_rounded;
  if (code <= 3) return Icons.cloud_queue_rounded;
  if (code == 45 || code == 48) return Icons.foggy;
  if ((code >= 51 && code <= 67) || (code >= 80 && code <= 82)) {
    return Icons.umbrella_rounded;
  }
  if (code >= 95) return Icons.thunderstorm_rounded;
  return Icons.cloud_rounded;
}

/// Mengambil prakiraan cuaca puncak gunung berdasarkan koordinat & elevasi (Open-Meteo).
class WeatherService {
  WeatherService({http.Client? httpClient})
      : _httpClient = httpClient ?? http.Client();

  final http.Client _httpClient;

  Future<MountainWeather?> fetchMountainWeather({
    required double latitude,
    required double longitude,
    required int elevationMdpl,
  }) async {
    final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': latitude.toStringAsFixed(4),
      'longitude': longitude.toStringAsFixed(4),
      'elevation': '$elevationMdpl',
      'current':
          'temperature_2m,relative_humidity_2m,wind_speed_10m,weather_code',
      'daily':
          'weather_code,temperature_2m_max,temperature_2m_min,precipitation_sum',
      'forecast_days': '4',
      'timezone': 'auto',
    });

    try {
      final resp =
          await _httpClient.get(uri).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return null;

      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final current = data['current'] as Map<String, dynamic>?;
      final dailyMap = data['daily'] as Map<String, dynamic>?;
      if (current == null || dailyMap == null) return null;

      final times = (dailyMap['time'] as List<dynamic>? ?? const []);
      final codes = (dailyMap['weather_code'] as List<dynamic>? ?? const []);
      final maxs =
          (dailyMap['temperature_2m_max'] as List<dynamic>? ?? const []);
      final mins =
          (dailyMap['temperature_2m_min'] as List<dynamic>? ?? const []);
      final precips =
          (dailyMap['precipitation_sum'] as List<dynamic>? ?? const []);

      final forecasts = <DailyForecast>[];
      for (var i = 0; i < times.length; i++) {
        forecasts.add(
          DailyForecast(
            date: times[i].toString(),
            weatherCode: (codes[i] as num).toInt(),
            tempMax: (maxs[i] as num).toDouble(),
            tempMin: (mins[i] as num).toDouble(),
            precipitationMm: (precips[i] as num).toDouble(),
          ),
        );
      }

      return MountainWeather(
        temperatureC: (current['temperature_2m'] as num).toDouble(),
        humidityPercent: (current['relative_humidity_2m'] as num).toInt(),
        windSpeedKmh: (current['wind_speed_10m'] as num).toDouble(),
        weatherCode: (current['weather_code'] as num).toInt(),
        elevationUsed: (data['elevation'] as num?)?.toDouble() ??
            elevationMdpl.toDouble(),
        daily: forecasts,
      );
    } catch (_) {
      return null;
    }
  }
}
