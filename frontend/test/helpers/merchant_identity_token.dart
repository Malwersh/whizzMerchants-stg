import 'dart:convert';

import 'package:whizz_merchants/config/app_config.dart';

String merchantIdentityToken(String use,
    {String subject = 'merchant', int seconds = 3600}) {
  final claims = {
    'iss':
        'https://cognito-idp.${AppConfig.cognitoRegion}.amazonaws.com/${AppConfig.cognitoUserPoolId}',
    (use == 'id' ? 'aud' : 'client_id'): AppConfig.appClientId,
    'sub': subject,
    'token_use': use,
    'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + seconds,
  };
  return 'e30.${base64Url.encode(utf8.encode(jsonEncode(claims)))}.fixture';
}
