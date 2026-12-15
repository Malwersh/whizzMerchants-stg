import 'merchant_order_tabs.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/app_config.dart';
import '../config/merchant_auth_routes.dart';

class BranchDeviceException implements Exception {
  final String code;
  final String? requestId;
  BranchDeviceException(this.code, {this.requestId});
  @override
  String toString() =>
      {
        'DEVICE_REVOKED': 'انتهى اعتماد الجهاز أو ألغاه المالك. أعد ربطه.',
        'SESSION_REVOKED': 'قُفلت مهامك. افتحها برمز PIN من جديد.',
        'MEMBERSHIP_REVOKED': 'تغيرت عضويتك أو سُحبت. راجع مالك الفرع.',
        'STORE_PERMISSION_REQUIRED':
            'حسابك غير مخوّل للعمل على جهاز الفرع. افتح مهامك من وضع الإدارة.',
        'STAFF_ACTIVATION_EXPIRED':
            'انتهى التحقق من التعيين. اطلب رمزًا جديدًا.',
        'INVITATION_EXPIRED_OR_CHANGED':
            'تغير التعيين أو انتهى. ارجع وحدّث قائمة الفرع.',
        'PHONE_UNAVAILABLE':
            'تعذر التحقق من الحساب. استخدم خيار إنشاء الحساب إذا كنت موظفًا جديدًا.',
        'INVALID_CODE': 'رمز التحقق غير صالح. حاول مرة أخرى.',
        'INVALID_PIN': 'رمز PIN غير صحيح. بعد خمس محاولات يلزم إعادة إعداده.',
        'PIN_RESET_REQUIRED': 'يلزم إعداد PIN بعد التحقق من هاتفك.',
        'WALLET_UNAVAILABLE': 'المحفظة غير متاحة لهذا الفرع حاليًا.',
        'FINANCIAL_READ_UNAVAILABLE':
            'تعذر تحميل بيانات المحفظة. أعد المحاولة.',
        'CATEGORY_UNAVAILABLE':
            'القسم غير متاح. حدّث قائمة الأقسام واختر قسمًا آخر.',
        'PRODUCT_UNAVAILABLE': 'المنتج غير متاح لهذا الفرع. حدّث القائمة.',
        'PRODUCT_REMOVED': 'حُذف هذا المنتج. لا تعيد المحاولة القديمة إنشاءه.',
        'REQUEST_ID_CONFLICT': 'تغير محتوى محاولة الحفظ. ابدأ محاولة جديدة.',
        'BRANCH_NOT_READY':
            'لا يمكن تشغيل الاستقبال. تحقق من جاهزية الفرع أو تواصل مع المنصة.',
        'INVALID_STATUS_REQUEST':
            'تعذر حفظ الحالة. حدّث الشاشة ثم حاول مجددًا.',
        'INVALID_DISCOUNT': 'راجع اسم الخصم وقيمته وفترته والحد الأدنى للطلب.',
        'DISCOUNT_UNAVAILABLE': 'الخصم غير متاح لهذا الفرع. حدّث القائمة.',
        'DISCOUNT_UNSUPPORTED':
            'هذا النوع من الخصومات للقراءة فقط في مسار الموظف حاليًا.',
        'DISCOUNT_EXPIRED': 'انتهت فترة الخصم. عدّل الفترة قبل تفعيله.',
        'INVALID_PRICE': 'أدخل سعرًا صحيحًا موجبًا بالدينار.',
        'INVALID_MENU_CREATE': 'راجع اسم المنتج وقسمه وبياناته.',
        'PERMISSION_REQUIRED': 'ليس لديك إذن لتنفيذ هذا الإجراء.',
        'PRINT_DEVICE_NOT_CONFIGURED': 'لم يُحدّد جهاز الطباعة الرئيسي للفرع.',
        'PRINT_TARGET_NOT_CONFIGURED': 'لم تُحدد طابعة لهذا النوع من الوصولات.',
        'ORDER_BUSINESS_SCOPE_INVALID': 'هذا الطلب لا يتبع الفرع الحالي.',
        'ORDER_STATE_CONFLICT': 'تغيّرت حالة الطلب. حدّث الطلب قبل الطباعة.',
        'CENTRAL_PRINT_NOT_ENABLED': 'الطباعة المركزية غير مفعلة لهذا الإصدار.',
        'ORDER_NOT_FOUND': 'تعذر العثور على الطلب في هذا الفرع.',
        'ORDER_CHANGED': 'تغيّرت حالة الطلب. حدّث القائمة وأعد المحاولة.',
        'MERCHANT_RESPONSE_EXPIRED': 'انتهت مهلة قبول الطلب.',
        'DISPATCH_ORDER_UNAVAILABLE': 'تعذّر بدء البحث عن سائق لهذا الطلب.',
        'ORDER_LIST_UNAVAILABLE': 'تعذر تحميل طلبات الفرع. أعد المحاولة.',
        'INVALID_WORKING_HOURS': 'تحقق من أوقات الفتح والإغلاق لكل يوم.',
        'WORKING_HOURS_CHANGED':
            'تغيّرت ساعات العمل. حدّث الأسبوع ثم أعد التعديل.',
        'PAYOUT_PERMISSION_REQUIRED': 'ليس لديك تفويض بهذا الإجراء المالي.',
        'PAYOUT_EXPLICIT_STAFF_GRANT_REQUIRED':
            'يلزم أن يحدّث المالك منحك المالية الصريحة. لقب المدير وحده لا يمنح صلاحية الصرف.',
        'PAYOUT_OWNER_REQUIRED':
            'هذا الإجراء خاص بالمالك؛ لا تستخدم جلسة الموظف لتغيير جهة الدفع.',
        'PAYOUT_BRANCH_SCOPE_REQUIRED': 'المستحقات تخص فرعًا آخر.',
        'PAYOUT_STATE_CHANGED': 'تغيرت حالة الصرف؛ حدّث القائمة.',
        'PAYOUT_STATEMENT_ALREADY_CLAIMED':
            'الكشف مرتبط بطلب صرف قائم. حدّث القائمة.',
        'PAYOUT_RECEIPT_AMOUNT_MISMATCH':
            'تأكيد الاستلام يتطلب كامل المبلغ المسجل.',
        'PAYOUT_DESTINATION_VERIFICATION_REQUIRED':
            'يحتاج المالك إلى توثيق جهة زين كاش أولًا.',
        'VERSION_OR_STATE_CONFLICT':
            'تغيرت البيانات. حدّث الشاشة ثم حاول مجددًا.',
      }[code] ??
      'تعذر الاتصال بالخادم. لم تُعتمد العملية؛ أعد المحاولة.';
}

class BranchDeviceService {
  final http.Client client;
  BranchDeviceService({http.Client? client}) : client = client ?? http.Client();
  Future<Map<String, dynamic>> operation(String token, String path,
      {String? session, Map<String, dynamic>? body, String? method}) async {
    var base = AppConfig.baseUrl;
    if (AppConfig.isProduction) {
      final requested = Uri.tryParse(path);
      final isOrderOperation = requested != null &&
          !requested.hasScheme &&
          !requested.hasAuthority &&
          !requested.hasFragment &&
          RegExp(
            r'^merchant/(orders/[A-Za-z0-9_.:-]{1,150}|order/[A-Za-z0-9_.:-]{1,150}/(confirm|reject|status))$',
          ).hasMatch(requested.path) &&
          (!requested.hasQuery ||
              (requested.path.startsWith('merchant/orders/') &&
                  requested.queryParametersAll.entries.every((entry) =>
                      entry.value.length == 1 &&
                      (entry.key == 'status'
                          ? merchantArchiveFilters.contains(entry.value.single)
                          : entry.key == 'offset' &&
                              (int.tryParse(entry.value.single) ?? -1) >= 0))));
      final isCatalogOrHours = requested != null &&
          !requested.hasScheme &&
          !requested.hasAuthority &&
          !requested.hasFragment &&
          RegExp(
            r'^(?:categories|products(?:/[A-Za-z0-9_-]{1,150})?|businesses/[A-Za-z0-9_-]{1,150}/working-hours)$',
          ).hasMatch(requested.path) &&
          requested.queryParameters.entries.every((entry) =>
              entry.key == 'businessId' ||
              requested.path == 'products' &&
                  ((method == null || method == 'GET') &&
                          body == null &&
                          entry.key == 'taxonomy' &&
                          entry.value == '1' ||
                      method == 'POST' &&
                          entry.key == 'upload' &&
                          entry.value == 'product-image'));
      if (!isOrderOperation && !isCatalogOrHours) {
        throw BranchDeviceException('UNAVAILABLE');
      }
      base = isOrderOperation
          ? MerchantAuthRoutes.branchOrdersBase
          : MerchantAuthRoutes.branchOperationsBase;
      MerchantAuthRoutes.validateProductionEndpoint(base);
    }
    final uri = Uri.parse('$base/branch-device/$path');
    final headers = {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
      if (session != null) 'X-Staff-Session': session
    };
    final request = http.Request(method ?? (body == null ? 'GET' : 'PUT'), uri)
      ..headers.addAll(headers);
    if (body != null) request.body = jsonEncode(body);
    final response = await client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 20));
    final data = Map<String, dynamic>.from(jsonDecode(response.body));
    if (response.statusCode < 200 || response.statusCode >= 300)
      throw BranchDeviceException(data['code'] ?? 'UNAVAILABLE');
    return data;
  }

  Future<Map<String, dynamic>> call(String token, Map<String, dynamic> body,
      {String? session}) async {
    final isPush = AppConfig.isProduction && body['action'] == 'register_push';
    final base = isPush
        ? MerchantAuthRoutes.branchOrderPushBase
        : AppConfig.isProduction
            ? MerchantAuthRoutes.branchFinanceBase
            : AppConfig.baseUrl;
    if (AppConfig.isProduction) {
      MerchantAuthRoutes.validateProductionEndpoint(base);
    }
    final path = isPush
        ? '/branch-device/push'
        : AppConfig.isProduction && body['action'] == 'settlements'
            ? '/branch-device/settlements'
            : '/branch-device';
    final response = await client
        .post(Uri.parse('$base$path'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
              if (session != null) 'X-Staff-Session': session
            },
            body: jsonEncode(body))
        .timeout(const Duration(seconds: 20));
    final data = Map<String, dynamic>.from(jsonDecode(response.body));
    if (response.statusCode != 200) {
      final message = data['message'] ?? data['Message'];
      if (const {'reception', 'verify_device_approval'}
              .contains(body['action']) &&
          session == null &&
          response.statusCode == 403 &&
          data['code'] == null &&
          message is String &&
          message.contains('with an explicit deny')) {
        throw BranchDeviceException('DEVICE_REVOKED');
      }
      throw BranchDeviceException(
        data['code'] is String ? data['code'] as String : 'UNAVAILABLE',
        requestId: response.headers['x-amzn-requestid'],
      );
    }
    return data;
  }
}
