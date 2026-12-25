import 'package:jwt_decode/jwt_decode.dart';
import '../core/utils/app_logger.dart';
import '../config/app_config.dart';

/// Helper for decoding JWTs and checking expiry/remaining time.
class TokenValidator {
  static bool matchesProductionIdentity(String? token, String use) {
    if (!AppConfig.isProduction) return true;
    if (token == null || (use != 'access' && use != 'id')) return false;
    try {
      final claims = Jwt.parseJwt(token);
      final client = claims[use == 'access' ? 'client_id' : 'aud'];
      return claims['iss'] ==
              'https://cognito-idp.${AppConfig.cognitoRegion}.amazonaws.com/${AppConfig.cognitoUserPoolId}' &&
          claims['token_use'] == use &&
          client == AppConfig.appClientId &&
          claims['sub'] is String &&
          (claims['sub'] as String).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Returns expiry as DateTime if the token contains an `exp` claim.
  static DateTime? getExpiryDate(String token) {
    try {
      final payload = Jwt.parseJwt(token);
      final exp = payload['exp'];
      if (exp is int || exp is double) {
        final seconds = exp is int ? exp : (exp as double).toInt();
        return DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
      }
    } catch (_) {
      // Ignore parse errors – handled by caller.
    }
    return null;
  }

  /// Whether the token is expired, with an optional safety buffer (default 5m).
  static bool isTokenExpired(
    String token, {
    Duration buffer = const Duration(minutes: 5),
  }) {
    final expiry = getExpiryDate(token);
    if (expiry == null) return true;
    return DateTime.now().isAfter(expiry.subtract(buffer));
  }

  /// Human-friendly remaining time until expiry (or null if unknown).
  static Duration? getTimeUntilExpiry(String token) {
    final expiry = getExpiryDate(token);
    if (expiry == null) return null;
    return expiry.difference(DateTime.now());
  }

  /// Logs token info to help with debugging expiry-related issues.
  static void logTokenInfo(String token, {String label = 'Token'}) {
    final expiry = getExpiryDate(token);
    final remaining = expiry == null ? null : expiry.difference(DateTime.now());
    AppLogger.info(
      '[TokenValidator] $label exp=${expiry?.toIso8601String() ?? "unknown"} '
      'remaining=${remaining?.inMinutes ?? "n/a"}m',
    );
  }
}
