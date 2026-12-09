import 'dart:convert';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import '../config/app_config.dart';
import 'person_onboarding_service.dart';

class MerchantPlace {
  final String id, label;
  final String? subtitle;
  const MerchantPlace(this.id, this.label, {this.subtitle});
}

class MerchantLocation {
  final double latitude, longitude;
  final String? address;
  const MerchantLocation(this.latitude, this.longitude, {this.address});

  static Future<MerchantLocation> currentDevice({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const FormatException(
          'فعّل خدمة الموقع أو حدّد موقع الفرع على الخريطة.');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission != LocationPermission.always &&
        permission != LocationPermission.whileInUse) {
      throw const FormatException(
          'اسمح بالوصول إلى الموقع أو حدّد موقع الفرع على الخريطة.');
    }
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: timeout,
        ),
      );
      return MerchantLocation(position.latitude, position.longitude);
    } catch (_) {
      throw const FormatException(
          'تعذّر تحديد موقع جهازك. يمكنك اختيار موقع الفرع على الخريطة.');
    }
  }
}

class MerchantPlacesService {
  final http.Client _client;
  final String? _key;
  late final _onboarding = PersonOnboardingService(client: _client);
  bool get _useBackendSearch =>
      (AppConfig.isStaging || AppConfig.isProduction) && _key == null;
  String _session = const Uuid().v4();
  MerchantPlacesService({http.Client? client, String? apiKey})
      : _client = client ?? http.Client(),
        _key = apiKey;

  Future<Map<String, dynamic>> _backendSearch(Map<String, String> parameters) {
    final query =
        Uri(queryParameters: {'view': 'location-search', ...parameters});
    return _onboarding.call('branch-drafts$query');
  }

  Future<Map<String, dynamic>> _get(
      String path, Map<String, String> parameters) async {
    if (_key == null && !dotenv.isInitialized)
      await dotenv.load(fileName: '.env');
    final key = _key ?? dotenv.env['GOOGLE_MAPS_API_KEY'];
    if (key == null || key.isEmpty) throw Exception('تعذر تهيئة بحث Google.');
    final response = await _client
        .get(Uri.https('maps.googleapis.com', '/maps/api/place/$path/json', {
          ...parameters,
          'key': key,
          'language': 'ar',
          'sessiontoken': _session
        }))
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200)
      throw Exception('تعذر الاتصال ببحث العناوين. أعد المحاولة.');
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (!['OK', 'ZERO_RESULTS'].contains(data['status']))
      throw Exception('تعذر تحميل نتائج Google. أعد المحاولة.');
    return data;
  }

  Future<List<MerchantPlace>> search(String query) async {
    final search = query.trim();
    if (search.length < 3 || search.length > 160) return [];
    if (_useBackendSearch) {
      final data = await _backendSearch({'query': search});
      return [
        for (final row in data['suggestions'] as List)
          MerchantPlace(row['placeId'] as String, row['title'] as String,
              subtitle: row['subtitle'] as String?),
      ];
    }
    final data = await _get(
        'autocomplete', {'input': search, 'components': 'country:iq'});
    return [
      for (final row in data['predictions'] ?? [])
        MerchantPlace(row['place_id'], row['description'])
    ];
  }

  Future<MerchantLocation> details(String id) async {
    if (_useBackendSearch) {
      final data = await _backendSearch({'placeId': id});
      final point = data['place'] as Map;
      return MerchantLocation(
        (point['latitude'] as num).toDouble(),
        (point['longitude'] as num).toDouble(),
        address: point['formattedAddress'] as String?,
      );
    }
    final data = await _get(
        'details', {'place_id': id, 'fields': 'geometry,formatted_address'});
    final result = data['result'], point = result['geometry']['location'];
    _session = const Uuid().v4();
    return MerchantLocation(
        (point['lat'] as num).toDouble(), (point['lng'] as num).toDouble(),
        address: result['formatted_address']);
  }

  void dispose() => _client.close();
}
