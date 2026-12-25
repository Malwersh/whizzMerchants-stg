import '../utils/store_order_reference.dart';
import 'delivery_address.dart';
import '../core/utils/app_logger.dart';

enum OrderStatus {
  pending,
  confirmed,
  preparing,
  ready, // deprecated - استخدم readyForPickup بدلاً منها
  readyForPickup, // ✅ الحالة الصحيحة لنظام الموجات
  reassigning, // 🔄 جاري البحث عن سائق بديل (بعد unassignment)
  // 🚗 حالات السائق - Driver delivery states
  assigned, // تم تعيين سائق
  headingToStore, // السائق في الطريق للمطعم
  arrivedAtStore, // السائق وصل للمطعم
  pickedUp, // تم استلام الطلب من المطعم
  headingToCustomer, // في الطريق للعميل
  arrivedAtCustomer, // وصل إلى الزبون
  // حالات إتمام الطلب
  completed,
  cancelled,
  expired,
  onTheWay, // deprecated - استخدم headingToCustomer
  delivered,
  returned,
  returning,
  returnArrived,
}

class OrderItem {
  String id;
  String name;
  double price;
  int quantity;
  String? notes;
  final List<String> modifiers;
  final Map<String, int> optionChargesMinor;
  final bool isMerchantGift;

  OrderItem({
    required this.id,
    required this.name,
    required this.price,
    required this.quantity,
    this.notes,
    this.modifiers = const [],
    this.optionChargesMinor = const {},
    this.isMerchantGift = false,
  });

  // Getter for dishId (alias for id for backward compatibility)
  String get dishId => id;
  String get dishName => name;
  String get fulfillmentName => isMerchantGift ? '$name · هدية' : name;

  factory OrderItem.fromJson(Map<String, dynamic> json) {
    return OrderItem(
      id: json['id'] ?? json['itemId'] ?? json['skuId'] ?? json['dishId'] ?? '',
      name: json['name'] ??
          json['dishName'] ??
          json['productName'] ??
          'عنصر غير محدد',
      price: json['price'] != null
          ? _parsePrice(json['price'])
          : _parsePrice(json['unitPrice']) / 1000,
      quantity: json['quantity'] ?? 1,
      isMerchantGift: json['benefitKind'] == 'MERCHANT_GIFT',
      notes: json['notes'] ?? json['specialInstructions'],
      optionChargesMinor: _parseOptionCharges(json['optionPrices']),
      modifiers: [
        ...(json['optionSummary'] as List? ?? []).whereType<String>(),
        ...(json['modifiers'] as List? ?? [])
            .whereType<Map>()
            .map((m) => m['name']?.toString() ?? '')
            .where((s) => s.isNotEmpty),
      ].where((label) => label.trim().isNotEmpty).toSet().toList(),
    );
  }

  static Map<String, int> _parseOptionCharges(dynamic value) {
    if (value is! List) return const {};
    final charges = <String, int>{};
    for (final entry in value.whereType<Map>()) {
      final label = entry['label'];
      final charge = entry['unitChargeMinor'];
      if (label is String && charge is int && charge >= 0) {
        charges.update(label, (previous) => previous + charge,
            ifAbsent: () => charge);
      }
    }
    return Map.unmodifiable(charges);
  }

  static double _parsePrice(dynamic price) {
    if (price == null) return 0.0;

    double amount = 0.0;
    if (price is double) {
      amount = price;
    } else if (price is int) {
      amount = price.toDouble();
    } else if (price is String) {
      amount = double.tryParse(price) ?? 0.0;
    }

    // No conversion needed - prices are already in IQD format
    // The database stores prices as IQD (e.g., 5000 IQD)
    return amount;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'price': price,
      'quantity': quantity,
      if (isMerchantGift) 'benefitKind': 'MERCHANT_GIFT',
      'notes': notes,
      'modifiers': modifiers.map((name) => {'name': name}).toList(),
      if (optionChargesMinor.isNotEmpty)
        'optionPrices': [
          for (final entry in optionChargesMinor.entries)
            {'label': entry.key, 'unitChargeMinor': entry.value},
        ],
    };
  }

  double get totalPrice => price * quantity;
}

class Order {
  final Map<String, num> receiptAmounts;
  final Map<String, DateTime> monitoringMilestones;
  final String? cancellationReason, returnReason, reportedPaymentMethod;
  final String? postDeliveryReturnStatus;
  final bool postDeliveryCashRefundRecorded;
  final bool driverReplacementSearch;
  final bool driverSearchUnavailable;
  final Map<String, dynamic>? financialAssignment;
  final Map<String, dynamic>? merchantHandover;
  final Map<String, dynamic>? exceptionCancellation;
  final String? exceptionPolicyVersion;
  DateTime? merchantAcceptanceDeadlineAt;
  int? estimatedPreparationTime;
  String id;
  String businessId;
  String customerId;
  String customerName;
  String? customerPhone;
  String? customerAddress;
  DeliveryAddress? deliveryAddress;
  List<OrderItem> items;
  double totalAmount;
  OrderStatus status;
  DateTime createdAt;
  DateTime? updatedAt;
  String? notes;
  String? orderNumber; // Add order number
  final String? storeOrderNumber;
  final String? storeOrderBusinessDate;
  double deliveryFee; // Add delivery fee
  final String paymentMethod;
  final String? paymentStatus;
  final DateTime? confirmedAt, estimatedReadyAt, inKitchenAt;
  final bool scheduled;
  final DateTime? scheduledAt;
  final String? deliveryInstructions;

  // 🚗 معلومات السائق (عند التعيين)
  String? driverId; // معرف السائق
  String? driverPhotoUrl;
  String? driverName; // اسم السائق
  String? driverPhone; // رقم هاتف السائق
  String? vehicleType; // نوع المركبة
  String? vehiclePlate; // رقم اللوحة
  DateTime? driverAssignedAt; // وقت تعيين السائق
  DateTime? pickedUpAt; // وقت استلام السائق للطلب

  Order({
    this.receiptAmounts = const {},
    this.monitoringMilestones = const {},
    this.cancellationReason,
    this.returnReason,
    this.postDeliveryReturnStatus,
    this.postDeliveryCashRefundRecorded = false,
    this.reportedPaymentMethod,
    this.driverReplacementSearch = false,
    this.driverSearchUnavailable = false,
    this.financialAssignment,
    this.exceptionCancellation,
    this.merchantHandover,
    this.exceptionPolicyVersion,
    this.merchantAcceptanceDeadlineAt,
    this.estimatedPreparationTime,
    required this.id,
    required this.businessId,
    required this.customerId,
    required this.customerName,
    this.customerPhone,
    this.customerAddress,
    this.deliveryAddress,
    required this.items,
    required this.totalAmount,
    required this.status,
    required this.createdAt,
    this.updatedAt,
    this.notes,
    this.orderNumber,
    this.storeOrderNumber,
    this.storeOrderBusinessDate,
    this.deliveryFee = 0.0,
    this.paymentMethod = 'cash',
    this.paymentStatus,
    this.confirmedAt,
    this.inKitchenAt,
    this.scheduled = false,
    this.scheduledAt,
    this.estimatedReadyAt,
    this.deliveryInstructions,
    // Driver information
    this.driverId,
    this.driverName,
    this.driverPhotoUrl,
    this.driverPhone,
    this.vehicleType,
    this.vehiclePlate,
    this.driverAssignedAt,
    this.pickedUpAt,
  });

  // Add getter for display order number
  String get displayOrderNumber {
    if (orderNumber != null && orderNumber!.isNotEmpty) {
      return orderNumber!;
    }
    // Fallback to a shorter version of the ID
    if (id.length > 8) {
      return 'ORD${id.substring(0, 8).toUpperCase()}';
    }
    return 'ORD$id';
  }

  String get queueOrderNumber =>
      storeOrderNumber ?? storeOrderReference(displayOrderNumber);

  factory Order.fromJson(Map<String, dynamic> json) {
    AppLogger.debug('Order.fromJson - Full JSON: ${json.keys.join(', ')}');

    AppLogger.debug('Order.fromJson - id field: ${json['id']}');

    AppLogger.debug('Order.fromJson - orderId field: ${json['orderId']}');

    final orderId = json['orderId'] ?? json['id'] ?? '';
    AppLogger.debug('Order.fromJson - Final orderId: $orderId');

    if (orderId.isEmpty) {
      AppLogger.warning('WARNING: Order ID is empty! Full JSON: $json');
    }

    return Order(
      id: orderId,
      receiptAmounts: _receiptAmounts(json),
      driverReplacementSearch: (json['driverReplacementSearch'] == true ||
              json['financialRelease'] is Map) &&
          (json['driverId'] ?? json['assignedDriverId']) == null &&
          ['ready_for_pickup', 'ready', 'reassigning'].contains(json['status']),
      driverSearchUnavailable: json['driverSearchUnavailable'] == true &&
          json['driverId'] == null &&
          json['assignedDriverId'] == null &&
          ['ready', 'ready_for_pickup', 'reassigning'].contains(json['status']),
      exceptionPolicyVersion: json['exceptionPolicyVersion']?.toString(),
      merchantHandover: json['merchantHandover'] is Map
          ? Map<String, dynamic>.unmodifiable(json['merchantHandover'])
          : null,
      exceptionCancellation: json['exceptionCancellation'] is Map
          ? Map<String, dynamic>.unmodifiable(json['exceptionCancellation'])
          : null,
      financialAssignment: json['financialAssignment'] is Map
          ? Map<String, dynamic>.unmodifiable(json['financialAssignment'])
          : null,
      merchantAcceptanceDeadlineAt:
          _parseDateTime(json['merchantAcceptanceDeadlineAt']),
      estimatedPreparationTime:
          (json['estimatedPreparationTime'] as num?)?.toInt(),
      businessId: json['businessId'] ?? json['storeId'] ?? '',
      customerId: json['customerId'] ??
          json['userId'] ??
          json['customer_id'] ??
          'unknown',
      customerName: json['customerName'] ?? 'عميل غير محدد',
      customerPhone: json['customerPhone'],
      customerAddress: json['customerAddress'],
      deliveryAddress: json['deliveryAddress'] != null
          ? DeliveryAddress.fromJson(json['deliveryAddress'])
          : null,
      items: _parseItems(json['items']),
      totalAmount: _parseTotalAmount(json),
      monitoringMilestones: {
        for (final key in const [
          'createdAt',
          'confirmedAt',
          'inKitchenAt',
          'readyAt',
          'driverAssignedAt',
          'startHeadingToStoreAt',
          'arrivedAtStoreAt',
          'pickedUpAt',
          'startHeadingToCustomerAt',
          'arrivedAtCustomerAt',
          'deliveredAt',
          'canceledAt',
          'returnedAt',
        ])
          if (_parseDateTime(json[key]) case final time?) key: time,
      },
      cancellationReason: json['cancelReason']?.toString(),
      returnReason: json['returnReason']?.toString(),
      postDeliveryReturnStatus: switch (json['postDeliveryReturn']) {
        {'status': final String status} => status,
        _ => null,
      },
      postDeliveryCashRefundRecorded: switch (json['postDeliveryReturn']) {
        {'cashRefundRecorded': true} => true,
        _ => false,
      },
      reportedPaymentMethod: json['paymentMethod']?.toString(),
      status: _parseOrderStatus(json['status'] ?? 'pending'),
      createdAt: _parseDateTime(json['createdAt']) ?? DateTime.now(),
      updatedAt:
          json['updatedAt'] != null ? _parseDateTime(json['updatedAt']) : null,
      notes: json['notes'],
      orderNumber: json['orderNumber'] ?? json['orderNumber_gsi'],
      storeOrderNumber: switch (json['storeOrderNumber']) {
        final String number when RegExp(r'^[0-9]{4,16}$').hasMatch(number) =>
          number,
        _ => null,
      },
      storeOrderBusinessDate: json['storeOrderBusinessDate']?.toString(),
      deliveryFee: _parseDeliveryFee(json),
      paymentMethod: json['paymentMethod']?.toString() ?? 'cash',
      paymentStatus: json['paymentStatus']?.toString(),
      confirmedAt: _parseDateTime(json['confirmedAt']),
      inKitchenAt: _parseDateTime(json['inKitchenAt']),
      scheduledAt: _parseDateTime(json['scheduledAt'] ?? json['scheduledTime']),
      scheduled: json['scheduled'] == true ||
          [
            'scheduledAt',
            'scheduledDate_gsi',
            'scheduledTime',
            'scheduledSlotId'
          ].any((key) =>
              json[key] is String && (json[key] as String).trim().isNotEmpty),
      estimatedReadyAt: _parseDateTime(json['estimatedReadyAt']),
      deliveryInstructions: json['deliveryInstructions']?.toString(),
      // Parse driver information
      driverId: json['driverId'],
      driverPhotoUrl: json['driverPhotoUrl'] as String?,
      driverName: json['driverName'] ?? json['driver_name'],
      driverPhone: json['driverPhone'] ?? json['driver_phone'],
      vehicleType: json['vehicleType'] ?? json['vehicle_type'],
      vehiclePlate: json['vehiclePlate'] ??
          json['vehicle_plate'] ??
          json['licenseNumber'] ??
          json['license_number'],
      driverAssignedAt: json['driverAssignedAt'] != null
          ? _parseDateTime(json['driverAssignedAt'])
          : null,
      pickedUpAt: json['pickedUpAt'] != null
          ? _parseDateTime(json['pickedUpAt'])
          : null,
    )..logDriverInfo(); // Add logging after creation
  }

  // WizzOrders pricing uses thousandths of IQD; API display fields use IQD.
  static double? _minorToIqd(dynamic value) {
    final amount = value is num ? value.toDouble() : double.tryParse('$value');
    return amount != null && amount.isFinite ? amount / 1000 : null;
  }

  static Map<String, num> _receiptAmounts(Map<String, dynamic> json) {
    final saved = json['receiptAmounts'];
    // Pricing fields in the canonical order are minor units; legacy fields are IQD.
    const fields = {
      'subtotal': 'goodsSubtotal',
      'serviceFee_legacy': 'serviceFee',
      'discount_legacy': 'discount',
      'tip_legacy': 'tip',
      'packagingFee_legacy': 'packagingFee',
      'tax_legacy': 'tax',
      'rounding': 'rounding',
    };
    final pricing = json['pricing'];
    final amounts = <String, num>{};
    for (final e in fields.entries) {
      final canonical = pricing is Map ? pricing[e.value] : null;
      final legacy = (e.key == 'rounding' ? null : json[e.key]) ??
          (saved is Map ? saved[e.key] : null);
      if (canonical is num && canonical.isFinite) {
        amounts[e.key] = canonical / 1000;
      } else if (legacy is num && legacy.isFinite) {
        amounts[e.key] = legacy;
      }
    }
    // Delivery completion persists the cash collection in whole IQD.
    final cashCollected = json['cashCollectedAmount'] ??
        (saved is Map ? saved['cashCollectedAmount'] : null);
    if (cashCollected is int && cashCollected >= 0) {
      amounts['cashCollectedAmount'] = cashCollected;
    }
    return Map<String, num>.unmodifiable(amounts);
  }

  static double _parseDeliveryFee(Map<String, dynamic> json) {
    // Try different possible field names for delivery fee
    final candidates = [
      json['deliveryFee'],
      json['delivery_fee'],
      _minorToIqd(json['pricing']?['deliveryFee']),
      _minorToIqd(json['pricing']?['delivery_fee']),
    ];

    for (final candidate in candidates) {
      if (candidate != null) {
        if (candidate is double) return candidate;
        if (candidate is int) return candidate.toDouble();
        if (candidate is String) {
          final parsed = double.tryParse(candidate);
          if (parsed != null) return parsed;
        }
      }
    }
    return 0.0;
  }

  static List<OrderItem> _parseItems(dynamic itemsData) {
    if (itemsData == null) return [];
    if (itemsData is! List) return [];

    try {
      return itemsData
          .map((item) => OrderItem.fromJson(item as Map<String, dynamic>))
          .toList();
    } catch (e) {
      AppLogger.error('Error parsing order items: $e');

      return [];
    }
  }

  static double _parseTotalAmount(Map<String, dynamic> json) {
    // Try different possible field names for total amount
    final candidates = [
      json['totalAmount'],
      json['total'],
      _minorToIqd(json['pricing']?['total']),
      json['amount'],
    ];

    for (final candidate in candidates) {
      if (candidate != null) {
        double amount = 0.0;
        if (candidate is double) {
          amount = candidate;
        } else if (candidate is int) {
          amount = candidate.toDouble();
        } else if (candidate is String) {
          final parsed = double.tryParse(candidate);
          amount = parsed ?? 0.0;
        }

        // No conversion needed - amounts are already in IQD format
        // Direct API fields and the converted pricing fallback are IQD.
        return amount;
      }
    }
    return 0.0;
  }

  static DateTime? _parseDateTime(dynamic dateTime) {
    if (dateTime == null) return null;
    if (dateTime is DateTime) return dateTime;
    if (dateTime is String) {
      try {
        return DateTime.parse(dateTime);
      } catch (e) {
        AppLogger.error('Error parsing datetime: $dateTime');

        return null;
      }
    }
    return null;
  }

  static OrderStatus _parseOrderStatus(String status) {
    switch (status.toLowerCase()) {
      case 'pending':
        return OrderStatus.pending;
      case 'confirmed':
        return OrderStatus.confirmed;
      case 'preparing':
      case 'in_kitchen':
        return OrderStatus.preparing;
      case 'ready':
        return OrderStatus.ready; // backward compatibility
      case 'ready_for_pickup':
      case 'readyforpickup':
        return OrderStatus.readyForPickup; // ✅ الحالة الصحيحة
      case 'reassigning': // 🔄 جاري البحث عن سائق بديل
        return OrderStatus.reassigning;
      // 🚗 حالات السائق - Driver states
      case 'driver_assigned':
      case 'assigned': // تم تعيين سائق
        return OrderStatus.assigned;
      case 'heading_to_store': // السائق في طريقه للمطعم
        return OrderStatus.headingToStore;
      case 'arrived_at_store': // السائق وصل للمطعم
      case 'arrive_at_store':
        return OrderStatus.arrivedAtStore;
      case 'picked_up': // السائق استلم الطلب
      case 'pickup_order':
        return OrderStatus.pickedUp;
      case 'heading_to_customer': // في طريقه للعميل
      case 'start_heading_to_customer':
      case 'ontheway':
      case 'on_the_way':
        return OrderStatus.headingToCustomer;
      case 'arrived_at_customer': // وصل للزبون
      case 'arrive_at_customer':
        return OrderStatus.arrivedAtCustomer;
      case 'delivered':
        return OrderStatus.delivered;
      case 'completed':
        return OrderStatus.completed;
      case 'cancelled':
      case 'canceled':
      case 'canceled_by_user':
      case 'canceled_by_customer': // ✅ من OrderService
      case 'canceled_by_restaurant': // ✅ من OrderService
      case 'canceled_by_merchant':
      case 'canceled_by_store':
      case 'canceled_by_system':
        return OrderStatus.cancelled;
      case 'returning':
        return OrderStatus.returning;
      case 'return_arrived':
        return OrderStatus.returnArrived;
      case 'returned':
        return OrderStatus.returned;
      case 'expired':
        return OrderStatus.expired;
      default:
        return OrderStatus.pending;
    }
  }

  Map<String, dynamic> toJson() {
    // تحويل readyForPickup إلى ready_for_pickup للـ Backend
    String statusString = status.name;
    if (status == OrderStatus.readyForPickup) {
      statusString = 'ready_for_pickup';
    }

    return {
      'id': id,
      'receiptAmounts': receiptAmounts,
      'driverReplacementSearch': driverReplacementSearch,
      'driverSearchUnavailable': driverSearchUnavailable,
      if (financialAssignment != null)
        'financialAssignment': financialAssignment,
      if (merchantHandover != null) 'merchantHandover': merchantHandover,
      if (exceptionCancellation != null)
        'exceptionCancellation': exceptionCancellation,
      if (exceptionPolicyVersion != null)
        'exceptionPolicyVersion': exceptionPolicyVersion,
      'merchantAcceptanceDeadlineAt':
          merchantAcceptanceDeadlineAt?.toIso8601String(),
      'estimatedPreparationTime': estimatedPreparationTime,
      'paymentMethod': paymentMethod,
      if (paymentStatus != null) 'paymentStatus': paymentStatus,
      if (confirmedAt != null) 'confirmedAt': confirmedAt!.toIso8601String(),
      if (inKitchenAt != null) 'inKitchenAt': inKitchenAt!.toIso8601String(),
      if (scheduled) 'scheduled': true,
      if (scheduledAt != null)
        'scheduledAt': scheduledAt!.toUtc().toIso8601String(),
      if (estimatedReadyAt != null)
        'estimatedReadyAt': estimatedReadyAt!.toIso8601String(),
      'deliveryInstructions': deliveryInstructions,
      'businessId': businessId,
      'customerName': customerName,
      'customerPhone': customerPhone,
      'customerAddress': customerAddress,
      'items': items.map((item) => item.toJson()).toList(),
      'totalAmount': totalAmount,
      'deliveryFee': deliveryFee,
      'status': statusString, // ✅ استخدام statusString المحول
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt?.toIso8601String(),
      'notes': notes,
    };
  }

  Order copyWith({
    String? id,
    String? businessId,
    String? customerId,
    String? customerName,
    String? customerPhone,
    String? customerAddress,
    DeliveryAddress? deliveryAddress,
    List<OrderItem>? items,
    double? totalAmount,
    OrderStatus? status,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? notes,
    String? orderNumber,
    double? deliveryFee,
    // 🚗 Driver fields
    String? driverId,
    String? driverName,
    String? driverPhotoUrl,
    String? driverPhone,
    String? vehicleType,
    String? vehiclePlate,
    DateTime? driverAssignedAt,
    DateTime? pickedUpAt,
  }) {
    return Order(
      id: id ?? this.id,
      receiptAmounts: receiptAmounts,
      driverReplacementSearch: driverReplacementSearch &&
          (driverId ?? this.driverId) == null &&
          [
            OrderStatus.ready,
            OrderStatus.readyForPickup,
            OrderStatus.reassigning
          ].contains(status ?? this.status),
      driverSearchUnavailable: driverSearchUnavailable &&
          (driverId ?? this.driverId) == null &&
          [
            OrderStatus.ready,
            OrderStatus.readyForPickup,
            OrderStatus.reassigning
          ].contains(status ?? this.status),
      financialAssignment: financialAssignment,
      exceptionCancellation: exceptionCancellation,
      merchantHandover: merchantHandover,
      exceptionPolicyVersion: exceptionPolicyVersion,
      merchantAcceptanceDeadlineAt: merchantAcceptanceDeadlineAt,
      estimatedPreparationTime: estimatedPreparationTime,
      businessId: businessId ?? this.businessId,
      customerId: customerId ?? this.customerId,
      customerName: customerName ?? this.customerName,
      customerPhone: customerPhone ?? this.customerPhone,
      customerAddress: customerAddress ?? this.customerAddress,
      deliveryAddress: deliveryAddress ?? this.deliveryAddress,
      items: items ?? this.items,
      totalAmount: totalAmount ?? this.totalAmount,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      notes: notes ?? this.notes,
      orderNumber: orderNumber ?? this.orderNumber,
      storeOrderNumber: storeOrderNumber,
      storeOrderBusinessDate: storeOrderBusinessDate,
      deliveryFee: deliveryFee ?? this.deliveryFee,
      paymentMethod: paymentMethod,
      paymentStatus: paymentStatus,
      confirmedAt: confirmedAt,
      inKitchenAt: inKitchenAt,
      scheduled: scheduled,
      scheduledAt: scheduledAt,
      estimatedReadyAt: estimatedReadyAt,
      deliveryInstructions: deliveryInstructions,
      // 🚗 Preserve driver information
      driverId: driverId ?? this.driverId,
      driverName: driverName ?? this.driverName,
      driverPhotoUrl: driverPhotoUrl ?? this.driverPhotoUrl,
      driverPhone: driverPhone ?? this.driverPhone,
      vehicleType: vehicleType ?? this.vehicleType,
      vehiclePlate: vehiclePlate ?? this.vehiclePlate,
      driverAssignedAt: driverAssignedAt ?? this.driverAssignedAt,
      pickedUpAt: pickedUpAt ?? this.pickedUpAt,
    );
  }

  bool shouldAutoReject() {
    // Display helper only. Expiration is decided by the server.
    return !DateTime.now().isBefore(merchantAcceptanceDeadlineAt ??
        createdAt.add(const Duration(minutes: 5)));
  }

  @override
  String toString() {
    return 'Order(id: $id, customerName: $customerName, status: $status, totalAmount: $totalAmount)';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Order && other.id == id;
  }

  @override
  int get hashCode {
    return id.hashCode;
  }

  /// 🚗 Log driver information for debugging
  void logDriverInfo() {
    AppLogger.debug('🚗 Order ${displayOrderNumber} - Driver Info:');
    AppLogger.debug('   driverId: $driverId');
    AppLogger.debug('   driverName: $driverName');
    AppLogger.debug('   driverPhone: $driverPhone');
    AppLogger.debug('   vehicleType: $vehicleType');
    AppLogger.debug('   vehiclePlate: $vehiclePlate');
    AppLogger.debug('   driverAssignedAt: $driverAssignedAt');
    AppLogger.debug('   pickedUpAt: $pickedUpAt');
    AppLogger.debug('   status: $status');
  }
}
