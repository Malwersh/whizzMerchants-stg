import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:whizz_merchants/services/merchant_places_service.dart';
import 'package:whizz_merchants/config/app_config.dart';
import 'package:whizz_merchants/config/merchant_auth_routes.dart';
import 'helpers/merchant_identity_token.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
      'Iraqi search and chosen place share a session and return precise coordinates',
      () async {
    final requests = <Uri>[];
    final service = MerchantPlacesService(
        apiKey: 'fixture',
        client: MockClient((request) async {
          requests.add(request.url);
          return http.Response(
              jsonEncode(request.url.path.contains('autocomplete')
                  ? {
                      'status': 'OK',
                      'predictions': [
                        {'place_id': 'najaf', 'description': 'النجف، العراق'}
                      ]
                    }
                  : {
                      'status': 'OK',
                      'result': {
                        'formatted_address': 'النجف',
                        'geometry': {
                          'location': {'lat': 31.99, 'lng': 44.33}
                        }
                      }
                    }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }));
    final results = await service.search('النجف');
    final point = await service.details(results.single.id);
    expect(requests.first.queryParameters['components'], 'country:iq');
    expect(requests.first.queryParameters['language'], 'ar');
    expect(requests[0].queryParameters['sessiontoken'],
        requests[1].queryParameters['sessiontoken']);
    expect(point.latitude, 31.99);
    expect(point.longitude, 44.33);
    await service.search('بغداد');
    expect(requests.last.queryParameters['sessiontoken'],
        isNot(requests.first.queryParameters['sessiontoken']));
    service.dispose();
  });
  test('Google denial is explicit rather than an empty successful search',
      () async {
    final service = MerchantPlacesService(
        apiKey: 'fixture',
        client: MockClient(
            (_) async => http.Response('{"status":"REQUEST_DENIED"}', 200)));
    await expectLater(service.search('النجف'), throwsException);
    service.dispose();
  });

  test('search and place selection use the authenticated API for the current environment',
      () async {
    final token = merchantIdentityToken('id');
    FlutterSecureStorage.setMockInitialValues({'secure_id_token': token});
    final requests = <Uri>[];
    final service = MerchantPlacesService(client: MockClient((request) async {
      expect(request.headers['Authorization'], 'Bearer $token');
      requests.add(request.url);
      return http.Response(
        jsonEncode(request.url.queryParameters.containsKey('query')
            ? {
                'suggestions': [
                  {
                    'placeId': 'najaf',
                    'title': 'النجف',
                    'subtitle': 'النجف، العراق'
                  }
                ]
              }
            : {
                'place': {
                  'latitude': 31.99,
                  'longitude': 44.33,
                  'formattedAddress': 'النجف، العراق'
                }
              }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }));
    addTearDown(service.dispose);

    final results = await service.search('النجف');
    final point = await service.details(results.single.id);
    final expectedRoute = MerchantAuthRoutes.resolve(
        environment: AppConfig.environment,
        baseUrl: AppConfig.baseUrl,
        path: 'branch-drafts');
    expect(requests.every((uri) => uri.host == expectedRoute.host), isTrue);
    expect(requests.every((uri) => uri.path.endsWith('/auth/branch-drafts')),
        isTrue);
    expect(
        requests
            .every((uri) => uri.queryParameters['view'] == 'location-search'),
        isTrue);
    expect(requests[0].queryParameters['query'], 'النجف');
    expect(requests[1].queryParameters['placeId'], 'najaf');
    expect(results.single.label, 'النجف');
    expect(point.latitude, 31.99);
    expect(point.longitude, 44.33);
  }, skip: !AppConfig.isStaging && !AppConfig.isProduction);
}
