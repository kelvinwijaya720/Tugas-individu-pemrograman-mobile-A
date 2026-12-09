import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

// Ganti dengan token milikmu dari https://aqicn.org/data-platform/token/
// ("demo" hanya bisa untuk beberapa kota, misal: shanghai)
const String kApiToken = 'ISI_TOKEN';

void main() => runApp(const AirQualityApp());

/* ===================== MODEL ===================== */

class AqiData {
  final int aqi;
  final String cityName;
  final String time;
  final String dominantPollutant;
  final Map<String, double> pollutants;

  AqiData({
    required this.aqi,
    required this.cityName,
    required this.time,
    required this.dominantPollutant,
    required this.pollutants,
  });

  factory AqiData.fromJson(Map<String, dynamic> json) {
    final data = json['data'];
    final iaqi = (data['iaqi'] as Map<String, dynamic>?) ?? {};

    final pollutants = <String, double>{};
    iaqi.forEach((key, value) {
      if (value is Map && value['v'] != null) {
        pollutants[key] = (value['v'] as num).toDouble();
      }
    });

    return AqiData(
      aqi: int.tryParse(data['aqi'].toString()) ?? 0,
      cityName: data['city']?['name']?.toString() ?? '-',
      time: data['time']?['s']?.toString() ?? '-',
      dominantPollutant: data['dominentpol']?.toString() ?? '-',
      pollutants: pollutants,
    );
  }
}

/* ===================== SERVICE (REST API) ===================== */

class AqiService {
  static Future<AqiData> fetchAqi(String city) async {
    final uri = Uri.parse(
      'https://api.waqi.info/feed/${Uri.encodeComponent(city)}/?token=$kApiToken',
    );

    final response = await http.get(uri).timeout(const Duration(seconds: 15));

    if (response.statusCode != 200) {
      throw Exception('Server error (kode ${response.statusCode})');
    }

    final json = jsonDecode(response.body) as Map<String, dynamic>;

    if (json['status'] != 'ok') {
      throw Exception('Kota "$city" tidak ditemukan atau token tidak valid');
    }

    return AqiData.fromJson(json);
  }
}

/* ===================== LOCAL STORAGE ===================== */

class StorageService {
  static const _lastCityKey = 'last_city';
  static const _historyKey = 'search_history';

  static Future<String?> getLastCity() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_lastCityKey);
  }

  static Future<List<String>> getHistory() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_historyKey) ?? [];
  }

  static Future<void> saveCity(String city) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastCityKey, city);

    // Bonus: riwayat pencarian (maks. 5, tanpa duplikat)
    final history = prefs.getStringList(_historyKey) ?? [];
    history.removeWhere((c) => c.toLowerCase() == city.toLowerCase());
    history.insert(0, city);
    await prefs.setStringList(_historyKey, history.take(5).toList());
  }
}

/* ===================== HELPER AQI ===================== */

class AqiLevel {
  final String label;
  final String advice;
  final Color color;
  const AqiLevel(this.label, this.advice, this.color);

  static AqiLevel fromAqi(int aqi) {
    if (aqi <= 50) {
      return const AqiLevel('Baik', 'Udara bersih, aman untuk beraktivitas.',
          Color(0xFF2ECC71));
    } else if (aqi <= 100) {
      return const AqiLevel('Sedang',
          'Kualitas udara dapat diterima.', Color(0xFFF1C40F));
    } else if (aqi <= 150) {
      return const AqiLevel('Tidak Sehat bagi Kelompok Sensitif',
          'Kelompok sensitif sebaiknya kurangi aktivitas luar.',
          Color(0xFFE67E22));
    } else if (aqi <= 200) {
      return const AqiLevel('Tidak Sehat',
          'Kurangi aktivitas di luar ruangan, gunakan masker.',
          Color(0xFFE74C3C));
    } else if (aqi <= 300) {
      return const AqiLevel('Sangat Tidak Sehat',
          'Hindari aktivitas luar ruangan.', Color(0xFF8E44AD));
    }
    return const AqiLevel(
        'Berbahaya', 'Tetap di dalam ruangan!', Color(0xFF7E0023));
  }
}

/* ===================== UI ===================== */

class AirQualityApp extends StatelessWidget {
  const AirQualityApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Air Quality App',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF38BDF8),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _controller = TextEditingController();
  Future<AqiData>? _future;
  List<String> _history = [];

  @override
  void initState() {
    super.initState();
    _loadSaved();
  }

  // Muat kota terakhir yang dicari saat aplikasi dibuka
  Future<void> _loadSaved() async {
    final lastCity = await StorageService.getLastCity();
    final history = await StorageService.getHistory();
    if (!mounted) return;
    setState(() => _history = history);

    if (lastCity != null && lastCity.isNotEmpty) {
      _controller.text = lastCity;
      _search(lastCity, save: false);
    }
  }

  void _search(String city, {bool save = true}) {
    city = city.trim();
    if (city.isEmpty) return;
    FocusScope.of(context).unfocus();

    setState(() {
      _controller.text = city;
      _future = AqiService.fetchAqi(city).then((data) async {
        if (save) {
          await StorageService.saveCity(city);
          final history = await StorageService.getHistory();
          if (mounted) setState(() => _history = history);
        }
        return data;
      });
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Air Quality App'),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              _buildSearchBar(),
              if (_history.isNotEmpty) _buildHistory(),
              const SizedBox(height: 16),
              Expanded(child: _buildResult()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchBar() {
    return TextField(
      controller: _controller,
      textInputAction: TextInputAction.search,
      onSubmitted: _search,
      decoration: InputDecoration(
        hintText: 'Cari kota (contoh: jakarta)',
        prefixIcon: const Icon(Icons.location_city),
        suffixIcon: IconButton(
          icon: const Icon(Icons.search),
          onPressed: () => _search(_controller.text),
        ),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }

  Widget _buildHistory() {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: SizedBox(
        height: 40,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: _history.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, i) => ActionChip(
            avatar: const Icon(Icons.history, size: 16),
            label: Text(_history[i]),
            onPressed: () => _search(_history[i]),
          ),
        ),
      ),
    );
  }

  // FutureBuilder: menangani Loading, Success, dan Error
  Widget _buildResult() {
    if (_future == null) {
      return const Center(
        child: Text(
          'Masukkan nama kota untuk melihat kualitas udara.',
          textAlign: TextAlign.center,
        ),
      );
    }

    return FutureBuilder<AqiData>(
      future: _future,
      builder: (context, snapshot) {
        // 1. LOADING
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }

        // 2. ERROR
        if (snapshot.hasError) {
          final message =
              snapshot.error.toString().replaceFirst('Exception: ', '');
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 64, color: Colors.red),
                const SizedBox(height: 12),
                Text(message, textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () => _search(_controller.text, save: false),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Coba Lagi'),
                ),
              ],
            ),
          );
        }

        // 3. SUCCESS
        if (snapshot.hasData) {
          return _AqiCard(data: snapshot.data!);
        }

        return const SizedBox.shrink();
      },
    );
  }
}

class _AqiCard extends StatelessWidget {
  final AqiData data;
  const _AqiCard({required this.data});

  static const _labels = {
    'pm25': 'PM2.5',
    'pm10': 'PM10',
    'o3': 'Ozon (O₃)',
    'no2': 'NO₂',
    'so2': 'SO₂',
    'co': 'CO',
    't': 'Suhu (°C)',
    'h': 'Kelembapan (%)',
  };

  @override
  Widget build(BuildContext context) {
    final level = AqiLevel.fromAqi(data.aqi);

    return ListView(
      children: [
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: level.color,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            children: [
              Text(
                data.cityName,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text(
                '${data.aqi}',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 72,
                    fontWeight: FontWeight.bold),
              ),
              const Text('AQI',
                  style: TextStyle(color: Colors.white70, fontSize: 14)),
              const SizedBox(height: 8),
              Text(
                level.label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                level.advice,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.science_outlined),
                title: const Text('Polutan Dominan'),
                trailing: Text(data.dominantPollutant.toUpperCase()),
              ),
              ListTile(
                leading: const Icon(Icons.access_time),
                title: const Text('Update Terakhir'),
                subtitle: Text(data.time),
              ),
              const Divider(height: 1),
              ...data.pollutants.entries
                  .where((e) => _labels.containsKey(e.key))
                  .map(
                    (e) => ListTile(
                      dense: true,
                      title: Text(_labels[e.key]!),
                      trailing: Text(e.value.toStringAsFixed(1)),
                    ),
                  ),
            ],
          ),
        ),
      ],
    );
  }
}
