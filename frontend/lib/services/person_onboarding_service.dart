import 'merchant_financial_session_state.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/app_config.dart';
import '../config/merchant_auth_routes.dart';
import 'auth_header_builder.dart';
import 'token_refresh_service.dart';
import 'app_auth_service.dart';

class PhoneAlreadyRegisteredException implements Exception {
  const PhoneAlreadyRegisteredException();
}

class BranchReceptionUnavailable implements Exception {
  const BranchReceptionUnavailable();
}

class LegalRegistrationException implements Exception {
  final String code;
  LegalRegistrationException(this.code);
  @override
  String toString() => code;
}

String commercialAgreementsPath(String businessId,
    {bool agreementOnly = true}) {
  final path =
      'commercial-agreements?businessId=${Uri.encodeComponent(businessId)}';
  return agreementOnly && !AppConfig.isProduction
      ? '$path&view=agreement'
      : path;
}

class MerchantFinancialUnlockRequired implements Exception {
  const MerchantFinancialUnlockRequired();

  @override
  String toString() => 'افتح القسم المالي برمز التحقق أولًا.';
}

class DevicePairingFailure implements Exception {
  const DevicePairingFailure(this.code, this.retryAfter);
  final String code;
  final Duration? retryAfter;
}

class BranchDraftFailure implements Exception {
  final String message;
  const BranchDraftFailure(this.message);
}

class MerchantEntryRequestFailure implements Exception {
  const MerchantEntryRequestFailure(this.endpoint, this.status);
  final String endpoint;
  final int status;
}

class PersonOnboardingService {
  final http.Client client;
  PersonOnboardingService({http.Client? client})
      : client = client ?? http.Client();
  int? _phoneChallengeRevision;
  bool deferPhoneSessionCommit = false;
  Future<bool> startPhoneSignIn(String phone) {
    final response = AppAuthService.startPhoneSignIn(phone);
    _phoneChallengeRevision = AppAuthService.personalAuthRevision;
    return response;
  }

  Future<bool> verifyPhoneCode(String code) async =>
      _phoneChallengeRevision != null &&
      (await AppAuthService.confirmPhoneCode(code,
              expectedRevision: _phoneChallengeRevision,
              deferCommit: deferPhoneSessionCommit))
          .success;
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    final uri = MerchantAuthRoutes.resolve(
        environment: AppConfig.environment,
        baseUrl: AppConfig.baseUrl,
        path: path,
        action: body?['action']);
    final headers = authenticated
        ? await AuthHeaderBuilder.build()
        : <String, String>{'Content-Type': 'application/json'};
    // Gateway verifies the ID token; the commercial service independently
    // validates the access token and checks the live Cognito account.
    final route = uri.pathSegments.last;
    final requiresAccessToken = const {
          'commercial-agreements',
          'settlement-schedules',
          'ownership-transfer'
        }.contains(path.split('?').first) ||
        (AppConfig.isProduction &&
            const {'branch-staff', 'branch-devices'}.contains(route));
    if (authenticated && requiresAccessToken) {
      final accessToken = await TokenRefreshService.getValidUserAccessToken();
      if (accessToken == null || accessToken.isEmpty) {
        throw Exception('أعد تسجيل الدخول لعرض البيانات المالية والاتفاقيات.');
      }
      headers['Access-Token'] = accessToken;
      if (Uri.parse(path).queryParameters['administration'] != 'true' &&
          ['settlement-schedules', 'commercial-agreements']
              .contains(path.split('?').first) &&
          !MerchantAuthRoutes.financialSessionActions
              .contains(body?['action'])) {
        final branch = (body?['branchId'] ??
                body?['businessId'] ??
                Uri.parse(path).queryParameters['branchId'] ??
                Uri.parse(path).queryParameters['businessId'])
            ?.toString();
        final session = branch == null
            ? null
            : MerchantFinancialSessionState.instance.access(branch);
        if (session != null) {
          headers['X-Financial-Session'] = jsonEncode(session);
        }
      }
    }
    final response = await (body == null
            ? client.get(uri, headers: headers)
            : client.post(uri, headers: headers, body: jsonEncode(body)))
        .timeout(const Duration(seconds: 20));
    final query = uri.queryParameters;
    final entryRequest =
        (route == 'person-profile' && query['view'] == 'entry_roles') ||
            (route == 'branch-staff' && query['administration'] == 'true');
    if (entryRequest && response.statusCode != 200) {
      throw MerchantEntryRequestFailure(route, response.statusCode);
    }
    final branchRequest = const {
      'branch-drafts',
      'branch-drafts/config',
      'branch-drafts/rebase',
      'branch-drafts/submit',
      'branch-assets',
    }.contains(path.split('?').first);
    final Map<String, dynamic> data;
    try {
      final payload = jsonDecode(utf8.decode(response.bodyBytes));
      if (payload is! Map<String, dynamic>) {
        throw const FormatException('Expected a JSON object');
      }
      data = payload;
    } on FormatException {
      if (!branchRequest) rethrow;
      throw const BranchDraftFailure(
          'تعذّر قراءة استجابة الخدمة. أعد المحاولة بعد قليل.');
    }
    if (response.statusCode != 200 ||
        (branchRequest && data['success'] == false)) {
      if ((path == 'kitchen-screens' &&
              const {'review', 'approve', 'configure', 'revoke'}
                  .contains(body?['action'])) ||
          path.startsWith('device-pairing/v2/') ||
          (path == 'branch-devices' &&
              const {
                'review_pairing_v2',
                'approve_pairing_v2',
                'pairing_approval_status_v2'
              }.contains(body?['action'])) ||
          (path == 'branch-devices' &&
              const {'PAIRING_APPROVAL', 'PERSONAL_DEVICE'}
                  .contains(body?['purpose']) &&
              const {
                'pairing_phone_start',
                'pairing_phone_confirm',
                'confirm_personal_device'
              }.contains(body?['action']))) {
        final retryAfter = int.tryParse(response.headers['retry-after'] ?? '');
        throw DevicePairingFailure(
            data['code'] is String
                ? data['code'] as String
                : 'DEVICE_ACTIVATION_UNAVAILABLE',
            retryAfter != null && retryAfter > 0
                ? Duration(seconds: retryAfter)
                : null);
      }
      if (branchRequest) {
        throw BranchDraftFailure(const <String, String>{
              'REGISTRATION_CERTIFICATE_REQUIRED':
                  'أرفق شهادة التسجيل المطلوبة لهذا النوع من الأنشطة ثم تابع.',
              'ASSET_UNAVAILABLE':
                  'أحد المرفقات المحفوظة غير متاح. استبدله أو أزله إن كان اختياريًا، ثم أعد المحاولة.',
              'INVALID_ASSET':
                  'تعذّر قراءة المرفق. اختر صورة JPEG أو PNG أخرى.',
              'UNSUPPORTED_ASSET_FORMAT':
                  'صيغة المرفق غير مدعومة. اختر صورة JPEG أو PNG.',
              'ASSET_SIZE_LIMIT':
                  'حجم الصورة بعد تجهيزها يتجاوز الحد المسموح (٣ ميغابايت). اختر صورة أصغر.',
              'ASSET_ID_CONFLICT':
                  'تعذّر حفظ المرفق. اختر الصورة مجددًا وأعد رفعها.',
              'ASSET_EXPIRED': 'انتهت صلاحية المرفق. أعد رفعه ثم تابع.',
              'DRAFT_NOT_EDITABLE':
                  'المسودة لم تعد قابلة للتعديل. راجع حالتها في مطاعمي وأنشطتي.',
              'DRAFT_NOT_FOUND':
                  'تعذّر العثور على المسودة. ارجع إلى مطاعمي وأنشطتي وحدّث القائمة.',
              'BRANCH_DETAILS_REQUIRED':
                  'أكمل عنوان الفرع وموقعه وحدد ساعات عمل ليوم واحد على الأقل.',
              'INVALID_DRAFT':
                  'تحقّق من اسم الفرع وطول العنوان والوصف ثم أعد المحاولة.',
              'INVALID_PHONE':
                  'أدخل رقم هاتف عراقيًا صحيحًا أو اتركه فارغًا لاستخدام رقم المالك.',
              'INVALID_HOURS':
                  'راجع ساعات العمل. يجب أن يكون وقت الإغلاق بعد الفتح وألّا تتداخل الفترات.',
              'INVALID_LOCATION': 'أعد تحديد موقع الفرع على الخريطة.',
              'INVALID_REGION': 'أعد اختيار البلد والمحافظة والقضاء والناحية.',
              'REGION_PATH_REQUIRED': 'اختر البلد والمحافظة والقضاء والناحية.',
              'REGION_UNAVAILABLE':
                  'إحدى المناطق المختارة غير متاحة. أعد تحميل المناطق واختر موقع الفرع.',
              'REGION_NOT_FOUND':
                  'نقطة الموقع غير مشمولة بالخدمة. صحّح الدبوس واختر المنطقة المطابقة.',
              'LOCATION_NOT_COVERED':
                  'نقطة الموقع غير مشمولة بالخدمة. صحّح موقع النشاط على الخريطة.',
              'LOCATION_OUTSIDE_REGION':
                  'موقع الدبوس خارج المنطقة المختارة. صحّح الدبوس أو غيّر المنطقة.',
              'REGISTRATION_CLOSED':
                  'التسجيل غير متاح لهذا النشاط أو المنطقة حاليًا. تبقى المسودة محفوظة.',
              'BUSINESS_TYPE_UNAVAILABLE':
                  'نوع النشاط غير متاح. اختر نوعًا آخر من القائمة.',
              'CONFIG_UNAVAILABLE':
                  'تعذّر تحميل متطلبات التسجيل. أعد المحاولة بعد قليل.',
              'CONFIG_VERSION_UNAVAILABLE':
                  'حدّث المسودة لمراجعة أحدث متطلبات التسجيل.',
              'PARTNERSHIP_AGREEMENT_REQUIRED':
                  'حدّث المسودة وافتح اتفاقية الشراكة للموافقة قبل التقديم.',
              'VERSION_OR_STATE_CONFLICT':
                  'تغيّرت حالة المسودة أو بياناتها. افتحها مجددًا من مطاعمي وأنشطتي.',
              'ACCOUNT_CLOSING':
                  'الحساب قيد الحذف. راجع حالة الطلب في إدارة حسابك.',
              'PROFILE_REQUIRED':
                  'أكمل بياناتك الشخصية في حساب المالك ثم تابع.',
              'ORGANIZATION_UNAVAILABLE':
                  'العلامة التجارية المختارة غير متاحة لهذا الحساب. حدّث قائمة الفروع.',
              'UNAUTHORIZED':
                  'انتهت جلسة المالك. سجّل الدخول مجددًا ثم افتح المسودة.',
            }[data['code']] ??
            (response.statusCode == 401
                ? 'انتهت جلسة المالك. سجّل الدخول مجددًا ثم افتح المسودة.'
                : 'تعذّر إكمال العملية من خدمة تسجيل الفروع. أعد المحاولة بعد قليل.'));
      }
      final receptionData = body?['data'];
      if (route == 'branch-setup' &&
          body?['action'] == 'set_online' &&
          receptionData is Map &&
          receptionData['online'] == true &&
          response.statusCode == 409 &&
          data['code'] == 'BRANCH_UNAVAILABLE') {
        throw const BranchReceptionUnavailable();
      }
      if (path == 'person-registration' &&
          data['code'] == 'PHONE_ALREADY_REGISTERED') {
        throw const PhoneAlreadyRegisteredException();
      }
      if (data['code'] == 'PAYOUT_FINANCIAL_UNLOCK_REQUIRED' ||
          data['code'] == 'PAYOUT_FINANCIAL_IDENTITY_CHANGED') {
        MerchantFinancialSessionState.instance.clear();
      }
      if (data['code'] == 'PAYOUT_FINANCIAL_UNLOCK_REQUIRED') {
        throw const MerchantFinancialUnlockRequired();
      }
      if ([
        'LEGAL_VERSION_CHANGED',
        'LEGAL_ACCEPTANCE_REQUIRED',
        'LEGAL_DOCUMENTS_UNAVAILABLE'
      ].contains(data['code'])) {
        throw LegalRegistrationException(data['code']);
      }
      if (path.startsWith('commercial-agreements?') &&
          const {'offer-funding', 'goods-funding-proposal'}
              .contains(Uri.tryParse(path)?.queryParameters['view']) &&
          data['code'] is String) {
        throw LegalRegistrationException(data['code'] as String);
      }
      if (path == 'branch-devices' &&
          const {
            'read_print_policy',
            'save_print_policy',
            'set_print_mode',
            'read_print_reconciliation',
            'resolve_print_job_for_rollback'
          }.contains(body?['action'])) {
        throw Exception(const {
              'VERSION_OR_STATE_CONFLICT':
                  'تغيّرت إعدادات الفرع. حدّث القائمة ثم حاول مجددًا.',
              'DEVICE_UNAVAILABLE':
                  'الجهاز المحدد لم يعد معتمدًا. حدّث القائمة واختر جهازًا آخر.',
              'INVALID_PRINT_POLICY':
                  'راجع الجهاز الرئيسي وأنواع الوصولات وعدد النسخ.',
              'PRINT_TARGET_NOT_CONFIGURED':
                  'حدّث قائمة الطابعات واختر طابعة متاحة على الجهاز الرئيسي.',
              'PRINT_LEGACY_CUTOVER_UNCONFIRMED':
                  'أكّد تعطيل الطباعة التلقائية في كل النسخ القديمة أولًا.',
              'PRINT_PAUSE_REQUIRED': 'أوقف الطباعة المركزية مؤقتًا أولًا.',
              'PRINT_RECONCILIATION_REQUIRED':
                  'راجع مهام الطباعة المعلّقة وغير المؤكدة قبل الاستعادة.',
              'PRINT_JOB_IN_PROGRESS':
                  'ما زالت المهمة قيد الإرسال. انتظر ثم حدّث القائمة.',
              'PERMISSION_REQUIRED': 'حسابك غير مخوّل بإدارة سياسة الطباعة.',
              'OWNERSHIP_TRANSFER_PENDING':
                  'تغيير سياسة الطباعة متوقف أثناء نقل ملكية الفرع.',
            }[data['code']] ??
            'تعذّر تحميل أو حفظ سياسة الطباعة. حاول مجددًا.');
      }
      throw Exception(<String, String>{
            'BUSINESS_UNAVAILABLE': 'تعذر فتح اتفاقية الفرع من هذا الحساب.',
            'COMMERCIAL_PERIOD_EXPIRED':
                'انتهت مدة هذه النسخة. اطلب تحديث الاتفاقية.',
            'VERSION_OR_STATE_CONFLICT':
                'تغيّرت نسخة الاتفاقية. حدّث القائمة وحاول مجددًا.',
            'RECENT_VERIFICATION_REQUIRED':
                'أعد تسجيل الدخول بالهاتف ثم حاول مجددًا خلال خمس دقائق.',
            'TRANSFER_STATE_CHANGED':
                'تغيّرت حالة طلب النقل. حدّث التفاصيل وحاول مجددًا.',
            'ACCOUNT_CLOSING':
                'حسابك قيد الإغلاق. راجع حالة طلب الحذف من إدارة حسابك.',
            'PARTNERSHIP_AGREEMENT_REQUIRED':
                'حدّث الدعوة وراجع نسخة الاتفاقية المتاحة قبل قبولها.',
            'TRANSFER_NOT_FOUND':
                'لم يُعثر على طلب نقل مرتبط بحسابك بهذا المرجع.',
            'INVALID_TRANSFER_RECIPIENT':
                'تحقق من رقم هاتف المالك الجديد المسجّل في تطبيق وز للتاجر.',
            'TRANSFER_RECIPIENT_CHANGED':
                'تغيّر الحساب المرتبط بالرقم. راجع اسم المالك الجديد ثم أعد المحاولة.',
            'TRANSFER_ALREADY_PENDING':
                'يوجد طلب نقل ملكية مفتوح لهذه المؤسسة.',
            'TRANSFER_ORGANIZATION_UNAVAILABLE':
                'تعذر العثور على المؤسسة المرتبطة بهذا الفرع.',
            'TRANSFER_SCOPE_CHANGED': 'تغير نطاق الفروع. حدّث بيانات الطلب.',
            'TRANSFER_DESTINATION_RATE_LIMIT': 'انتظر دقيقة قبل طلب رمز جديد.',
            'TRANSFER_DESTINATION_CODE_INVALID':
                'الرمز غير صحيح أو انتهت صلاحيته.',
            'TRANSFER_RECIPIENT_PROFILE_REQUIRED':
                'تأكد من أن هاتفك الموثّق يطابق رقم هاتف ملفك الشخصي.',
            'OWNERSHIP_TRANSFER_UNAVAILABLE': 'نقل الملكية غير متاح حاليًا.',
            'KITCHEN_NOT_ENABLED':
                'خدمة شاشات المطبخ لم تُفعّل لهذا الإصدار بعد.',
            'KITCHEN_PAIRING_EXPIRED':
                'انتهت صلاحية رمز الشاشة أو استُخدم. أنشئ رمزًا جديدًا من التلفزيون.',
            'KITCHEN_STATE_CHANGED':
                'تغيرت إعدادات الشاشة. حدّث القائمة قبل إعادة المحاولة.',
            'KITCHEN_RATE_LIMIT': 'محاولات كثيرة. انتظر قليلًا ثم حاول مجددًا.',
            'INVALID_KITCHEN_CONFIGURATION':
                'اكتب اسم الشاشة واختر نمط استخدامها.',
            'RECENT_SIGN_IN_REQUIRED':
                'لربط شاشة جديدة، أعد التحقق من دخول حساب المالك ثم حاول خلال خمس دقائق.',
            'MENU_CHANGED':
                'تغيّرت بيانات الفرع أو المسودة. حدّث الصفحة قبل إعادة المحاولة.',
            'BRANCH_UNAVAILABLE': 'تعذر فتح تجهيز الفرع من هذا الحساب.',
            'MENU_CATEGORY_UNAVAILABLE':
                'هذه الفئة غير متاحة. حدّث القائمة واختر فئة أخرى.',
            'WORKING_HOURS_REQUIRED':
                'حدد فترة صحيحة في يوم عمل واحد على الأقل.',
            'MENU_TOO_LARGE':
                'وصلت قائمة الفرع إلى الحد الأقصى للفئات أو الأصناف.',
            'INVALID_MENU_FIELDS': 'تحقق من اسم الصنف والفئة والسعر والكمية.',
            'OWNER_REQUIRED': 'ربط شاشات المطبخ متاح لمالك الفرع فقط.',
            'PAYOUT_FINANCIAL_INVALID_CODE': 'رمز التحقق غير صحيح.',
            'PAYOUT_FINANCIAL_VERIFICATION_UNAVAILABLE':
                'خدمة رمز التحقق المالي غير متاحة مؤقتًا. حاول بعد قليل.',
            'PAYOUT_FINANCIAL_CHALLENGE_EXPIRED':
                'انتهت صلاحية الرمز أو محاولاته. أرسل رمزًا جديدًا.',
            'PAYOUT_FINANCIAL_RATE_LIMIT':
                'انتظر قبل إعادة الإرسال. يُسمح بخمس رسائل في الساعة.',
            'PAYOUT_FINANCIAL_OWNER_REQUIRED':
                'التحقق المالي متاح لمالك هذا الفرع فقط.',
            'PAYOUT_NO_CORRECTION_CREDIT':
                'لا يوجد مستحق تصحيح معتمد وغير مصروف لطلبه.',
            'PAYOUT_CORRECTION_SOURCE_INVALID':
                'تعذر التحقق من مستحق التصحيح؛ راجع الإدارة.',
            'CORRECTION_ACTIVE_SETTLEMENT':
                'يوجد طلب تسوية يحجز التصحيحات. أكمله أو ألغِه قبل طلب جديد.',
            'CORRECTION_SOURCE_LIMIT':
                'تحتاج هذه التصحيحات إلى مراجعة المالية قبل إنشاء التسوية.',
            'CORRECTION_POLICY_REQUIRED':
                'راجع الإدارة لتأكيد سياسة تصحيحات التسويات أولًا.',
            'CORRECTION_RESERVATION_CHANGED':
                'تغير حجز التصحيح. حدّث البيانات دون تكرار طلب الصرف.',
            'CORRECTION_SETTLED_PROOF_INVALID':
                'تحتاج إثباتات تسوية التصحيح إلى مراجعة الإدارة.',
            'PAYOUT_OFFSET_ONLY':
                'هذا الطلب يُسوّى بالمقاصة، ولا يتطلب تسليم نقد.',
            'PAYOUT_REAUTH_REQUIRED':
                'أعد تسجيل الدخول برمز هاتف جديد ثم حاول خلال خمس دقائق.',
            'PAYOUT_DESTINATION_VERIFICATION_REQUIRED':
                'تحقق من رقم زين كاش لهذا الطلب أولًا.',
            'PAYOUT_INVALID_PHONE': 'أدخل رقم محفظة زين كاش عراقيًا صحيحًا.',
            'PAYOUT_INVALID_CODE': 'رمز التحقق غير صحيح.',
            'PAYOUT_DESTINATION_EXPIRED':
                'انتهى التحقق أو محاولاته. ابدأ تحققًا جديدًا.',
            'PAYOUT_DESTINATION_RATE_LIMIT':
                'انتظر دقيقة قبل إعادة الإرسال. الحد خمس مرات خلال الساعة.',
            'PAYOUT_CODE_SEND_UNCONFIRMED':
                'لم نتأكد من إرسال الرمز. أعد المحاولة نفسها؛ قد يصلك الرمز السابق.',
            'PAYOUT_STATEMENT_ALREADY_CLAIMED':
                'هذا الكشف مرتبط بطلب صرف قائم. حدّث القائمة.',
            'PAYOUT_STATE_CHANGED': 'تغيرت حالة الطلب. حدّث القائمة.',
            'PAYOUT_RECEIPT_AMOUNT_MISMATCH':
                'تأكيد الاستلام يخص كامل المبلغ المثبت فقط.',
            'PAYOUT_ACCOUNT_CHANGED':
                'تغيرت الحركات أثناء التصفح. حدّث الحساب لعرض رصيد متطابق.',
            'PAYOUT_ACCOUNT_INVALID_FILTER':
                'اختر تاريخ بداية ونهاية صحيحين، بفترة لا تتجاوز سنة.',
            'PAYOUT_ACCOUNT_INVALID_CURSOR':
                'أعد تحديث الحساب قبل تحميل بقية الحركات.',
            'PAYOUT_OWNER_REQUIRED': 'هذا الإجراء متاح لمالك المطعم فقط.',
            'PAYOUT_OWNER_CHANGED':
                'تغير مالك المطعم؛ تحتاج العملية إلى مراجعة الإدارة.',
            'PAYOUT_STATEMENT_APPROVAL_REQUIRED':
                'انتظر اعتماد الإدارة للكشف أولًا.',
            'RECENT_SIGN_IN_REQUIRED':
                'لحماية جهاز الفرع وPIN، أعد تسجيل الدخول برمز هاتف جديد ثم حاول خلال خمس دقائق.',
            'INVALID_ACTIVITY_PERIOD':
                'اختر يومي بداية ونهاية صحيحين لفترة السجل.',
            'INVALID_ACTIVITY_REFERENCE':
                'أدخل معرف المنتج أو الفرع كاملًا دون مسافات.',
            'INVALID_PAIRING_CODE':
                'رمز الربط غير صالح أو انتهت صلاحيته. تحقق منه مع المالك.',
            'PAIRING_RATE_LIMIT':
                'محاولات كثيرة. انتظر خمس دقائق قبل المحاولة مجددًا.',
            'DEVICE_ACTIVATION_UNAVAILABLE':
                'تفعيل جهاز التشغيل غير متاح الآن. حاول مجددًا لاحقًا.',
            'PAIRING_EXPIRED':
                'انتهى رمز الربط أو استُخدم. اطلب رمزًا جديدًا من المالك.',
            'INVALID_DEVICE_NAME':
                'أدخل اسمًا واضحًا للجهاز لا يتجاوز 60 حرفًا.',
            'DEVICE_REVOKED': 'الجهاز غير معتمد أو انتهت صلاحيته.',
            'DEVICE_SCOPE_REQUIRED': 'هذا الجهاز مرتبط بفرع آخر.',
            'MEMBERSHIP_REQUIRED': 'تحتاج عضوية فعالة في هذا الفرع.',
            'STORE_PERMISSION_REQUIRED':
                'حسابك غير مخوّل للعمل على جهاز الفرع. افتح مهامك من وضع الإدارة.',
            'INVALID_PIN': 'أدخل PIN من ستة أرقام.',
            'ROLE_ORDER_BUNDLE_REQUIRED':
                'حزمة تشغيل الطلبات غير مكتملة في هذا النوع. تطلب من المنصة تجهيز القبول والرفض وتحديث الحالات معًا.',
            'STAFF_POLICY_UNAVAILABLE':
                'تعذر تحميل سياسة الصلاحيات. أعد المحاولة دون تغيير المنح.',
            'POLICY_VERSION_CONFLICT':
                'تغيرت سياسة الصلاحيات. أعد فتح الاختيار وراجع المنح قبل الحفظ.',
            'ROLE_UNAVAILABLE':
                'نوع الموظف غير متاح حاليًا. اختر نوعًا متاحًا من المنصة.',
            'PERMISSION_UNAVAILABLE':
                'إحدى الصلاحيات غير متاحة للتفويض حاليًا.',
            'DEPENDENCY_REQUIRED':
                'تحتاج الصلاحية إلى أذونات القراءة المرتبطة بها.',
            'BRANCH_READ_REQUIRED': 'اختر قراءة بيانات الفرع قبل اعتماد المنح.',
            'EXPLICIT_STAFF_GRANT_REQUIRED':
                'افتح محرّر الدور والصلاحيات لتعديل المنح المحددة لهذا الموظف.',
            'ROLE_ORDER_BUNDLE_REQUIRED':
                'اختر القبول والرفض معًا، أو التحضير والجاهزية معًا، حسب المهام المطلوبة.',
            'AMBIGUOUS_STAFF_GRANT':
                'اختر مسار تخصيص المنح دون خلطه بالدور القديم.',
            'INVALID_STAFF_ROLE': 'اختر دورًا وصلاحيات مدعومة.',
            'SELF_MEMBERSHIP_FORBIDDEN':
                'لا يمكن إنشاء أو تعديل عضوية للمالك بهذا المسار.',
            'INVITATION_ALREADY_PENDING':
                'يوجد تعيين معلق لهذا الرقم في الفرع. يمكنك تعديله من قائمة التعيينات.',
            'INVITATION_UNAVAILABLE': 'الدعوة غير متاحة لهويتك أو لهذا الفرع.',
            'INVITATION_EXPIRED_OR_CHANGED':
                'انتهت الدعوة أو تغيرت حالتها. حدّث القائمة.',
            'MEMBERSHIP_ALREADY_ACTIVE':
                'للشخص عضوية فعالة في الفرع. عدّل صلاحياتها بدل دعوته مجددًا.',
            'OWNER_REQUIRED': 'هذا الإجراء متاح لمالك الفرع فقط.',
            'BRANCH_APPROVAL_REQUIRED':
                'تعتمد دعوات الموظفين بعد اعتماد الفرع.',
            'MEMBERSHIP_UNAVAILABLE': 'العضوية غير متاحة. حدّث القائمة.',
            'INVALID_CODE': 'رمز التحقق غير صحيح.',
            'PERSON_PROFILE_REQUIRED': 'أكمل ملفك الشخصي أولًا.',
            'PHONE_CHANGE_EXPIRED':
                'انتهت صلاحية التحقق أو المحاولات. ابدأ محاولة جديدة.',
            'PHONE_CHANGE_FAILED': 'لم يكتمل تغيير الرقم. ابدأ محاولة جديدة.',
            'PHONE_UNAVAILABLE': 'لا يمكن استخدام هذا الرقم لهذا الحساب.',
            'PHONE_UNCHANGED': 'أدخل رقمًا مختلفًا عن الرقم الحالي.',
            'PHONE_CHANGE_STALE':
                'تغير رقم الهاتف أثناء التحقق. أعد تحميل البيانات.',
            'PHONE_CHANGE_IN_PROGRESS':
                'يتم إكمال تغيير سابق. أعد تحميل حالة التحقق.',
            'PHONE_CHANGE_RATE_LIMIT':
                'انتظر دقيقة بين المحاولات. الحد الأقصى خمس محاولات إرسال في الساعة.',
            'PHONE_CODE_SEND_FAILED':
                'تعذر إرسال الرمز. انتظر دقيقة ثم ابدأ محاولة جديدة.',
            'CHANGE_BASE_CONFLICT':
                'تغيرت بيانات الفرع. أعد تحميلها ثم قدم الطلب.',
            'REQUEST_ID_CONFLICT':
                'تغيرت بيانات محاولة الإرسال. أعد فتح الشاشة.',
            'INVALID_TEXT': 'أكمل الاسم وسبب التعديل.',
            'BUSINESS_UNAVAILABLE': 'النشاط غير متاح لهذا الحساب.',
            'SETTLEMENT_SCHEDULE_ADMIN_DISABLED':
                'إدارة جداول التسوية لم تُفعّل بعد.',
            'SCHEDULE_OWNER_REQUIRED': 'موافقة مالك المتجر مطلوبة لهذا الجدول.',
            'SCHEDULE_PROPOSAL_CONFLICT':
                'تغيّر الاقتراح. حدّث الصفحة وراجع البيانات.',
            'SCHEDULE_FUTURE_BOUNDARY_REQUIRED':
                'انقضى تاريخ بداية الاقتراح. يلزم اقتراح جديد.',
            'SCHEDULE_BASE_VERSION_CONFLICT':
                'تغيّر الجدول المعتمد. حدّث الصفحة.',
            'SCHEDULE_CONFLICT_OR_UNKNOWN_OUTCOME_RETRY_SAME_PROPOSAL':
                'تعذر التحقق من النتيجة. أعد المحاولة على الطلب نفسه.',
            'COMMERCIAL_MANAGEMENT_DISABLED':
                'إدارة الاتفاقيات التجارية لم تُفتح بعد على هذه البيئة.',
            'COMMERCIAL_RECENT_SIGN_IN_REQUIRED':
                'أعد تسجيل الدخول لتأكيد موافقتك على الاتفاقية التجارية.',
            'FUNDING_TERMS_CHANGED':
                'تغيرت شروط تمويل الخصم. اطلب مراجعة النسخة الجديدة قبل الموافقة.',
            'FUNDING_OWNER_SIGNATURE_REQUIRED':
                'تتطلب هذه النسخة موافقة مالك النشاط.',
            'INVALID_PHONE': 'أدخل رقم هاتف عراقيًا صحيحًا.',
            'REGION_PATH_REQUIRED': 'اختر البلد والمحافظة والقضاء والمنطقة.',
            'REGION_UNAVAILABLE':
                'منطقة العمل غير متاحة أو لا تتبع المناطق المختارة. أعد تحميل المناطق.',
            'REGION_NOT_FOUND':
                'نقطة الموقع غير مشمولة بالخدمة. صحح موقع النشاط على الخريطة ثم اختر المنطقة المطابقة.',
            'LOCATION_NOT_COVERED':
                'نقطة الموقع غير مشمولة بالخدمة. صحح موقع النشاط على الخريطة ثم اختر المنطقة المطابقة.',
            'LOCATION_OUTSIDE_REGION':
                'الموقع خارج المنطقة المختارة. صحح الدبوس أو اختيار المنطقة.',
            'INVALID_HOURS':
                'تحقق من ساعات العمل: وقت الإغلاق بعد الفتح والفترات لا تتداخل.',
            'REGISTRATION_CLOSED':
                'التسجيل غير متاح لهذا النوع أو المنطقة حاليًا. تبقى المسودة محفوظة.',
            'ADDRESS_SEARCH_UNAVAILABLE':
                'تعذّر تحميل نتائج البحث. أعد المحاولة.',
            'INVALID_ADDRESS_SEARCH': 'تحقّق من اسم العنوان ثم أعد البحث.',
            'PLACE_NOT_FOUND': 'لم أجد هذا العنوان. اختر نتيجة أخرى.',
            'ASSET_UNAVAILABLE': 'المرفق غير متاح. أعد رفعه ثم حاول مجددًا.',
            'ASSET_SIZE_LIMIT': 'الحد الأقصى للمرفق 3 ميغابايت.',
            'UNSUPPORTED_ASSET_FORMAT':
                'اختر صورة JPEG أو PNG أو شهادة PDF مدعومة.',
            'PARTNERSHIP_AGREEMENT_REQUIRED':
                'تحتاج الاتفاقية إلى تحديث أو موافقة قبل التقديم.',
            'BRANCH_DETAILS_REQUIRED':
                'أكمل عنوان الفرع والموقع وساعات العمل قبل التقديم.',
            'INVALID_EMAIL': 'تحقق من البريد الإلكتروني.',
            'ACCOUNT_CLOSING': 'الحساب قيد الحذف.',
            'ACKNOWLEDGEMENT_REQUIRED': 'يجب تأكيد الموافقة أولًا.',
            'PERSONAL_DETAILS_REQUIRED': 'تحقق من الاسم والموافقة.',
            'VERSION_OR_STATE_CONFLICT':
                'تغيرت البيانات أو حالة الطلب. أعد تحميل الشاشة.'
          }[data['code']] ??
          'تعذر إكمال العملية. حاول مجددًا.');
    }
    return data;
  }
}
