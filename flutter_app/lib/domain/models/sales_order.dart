import 'dart:convert';

import 'customer.dart';
import 'json_helpers.dart';

class SalesOrderLeadCustomer {
  const SalesOrderLeadCustomer({
    required this.name,
    this.mobile = '',
    this.city = '',
    this.state = '',
    this.pincode = '',
    this.idNumber = '',
    this.gstin = '',
    this.type = 'UNREGISTERED',
  });

  final String name;
  final String mobile;
  final String city;
  final String state;
  final String pincode;
  final String idNumber;
  final String gstin;
  final String type; // 'GST' | 'UNREGISTERED'

  factory SalesOrderLeadCustomer.fromJson(Map<String, dynamic> json) {
    return SalesOrderLeadCustomer(
      name: (json['name'] ?? '').toString(),
      mobile: (json['mobile'] ?? '').toString(),
      city: (json['city'] ?? '').toString(),
      state: (json['state'] ?? '').toString(),
      pincode: (json['pincode'] ?? '').toString(),
      idNumber: (json['id_number'] ?? '').toString(),
      gstin: (json['gstin'] ?? '').toString(),
      type: (json['type'] ?? 'UNREGISTERED').toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'mobile': mobile,
      'city': city,
      'state': state,
      'pincode': pincode,
      'id_number': idNumber,
      'gstin': gstin,
      'type': type,
    };
  }
}

class SalesOrderItem {
  const SalesOrderItem({
    this.id,
    this.productId,
    required this.product,
    required this.qty,
    this.dispatchedQty = 0,
    required this.rate,
    required this.total,
  });

  final int? id;
  final int? productId;
  final String product;
  final int qty; // Cases
  final int dispatchedQty;
  final double rate;
  final double total;

  int get pendingQty => (qty - dispatchedQty).clamp(0, qty);

  factory SalesOrderItem.fromJson(Map<String, dynamic> json) {
    return SalesOrderItem(
      id: json['id'] == null ? null : parseInt(json['id']),
      productId: json['productId'] == null ? null : parseInt(json['productId']),
      product: (json['product'] ?? '').toString(),
      qty: parseInt(json['qty'], fallback: 1),
      dispatchedQty: parseInt(json['dispatchedQty']),
      rate: parseDouble(json['rate']),
      total: parseDouble(json['total']),
    );
  }

  Map<String, dynamic> toPayload() {
    return {
      'productId': productId,
      'product': product,
      'qty': qty,
      'rate': rate,
      'total': total,
    };
  }
}

class SalesOrder {
  const SalesOrder({
    required this.id,
    this.orderNo,
    required this.repId,
    this.repUsername,
    this.customerId,
    this.customer,
    this.newCustomerData,
    required this.status,
    required this.subtotal,
    this.discountPct = 0,
    this.discountAmt = 0,
    this.packingCharge = 0,
    this.netTotal = 0,
    this.notes,
    this.sentToFactory = false,
    required this.items,
    required this.createdAt,
    required this.updatedAt,
  });

  final int id;
  final String? orderNo;
  final int repId;
  final String? repUsername;
  final int? customerId;
  final Customer? customer;
  final SalesOrderLeadCustomer? newCustomerData;
  final String status; // 'PROFORMA' | 'PENDING' | 'APPROVED' | 'REJECTED'
  final double subtotal;
  final double discountPct;
  final double discountAmt;
  final double packingCharge;
  final double netTotal;
  final String? notes;
  final bool sentToFactory;
  final List<SalesOrderItem> items;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isNewLead => customerId == null && newCustomerData != null;
  bool get isProforma => status.toUpperCase() == 'PROFORMA';
  String get displayOrderNo => (orderNo != null && orderNo!.trim().isNotEmpty)
      ? orderNo!.trim()
      : 'SO-${id.toString().padLeft(4, '0')}';
  double get effectiveTotal => netTotal > 0 ? netTotal : subtotal;
  int get totalCases => items.fold(0, (s, i) => s + i.qty);

  String get displayCustomerName {
    if (customer != null && customer!.name.isNotEmpty) return customer!.name;
    if (newCustomerData != null && newCustomerData!.name.isNotEmpty) {
      return newCustomerData!.name;
    }
    return 'New Customer';
  }

  factory SalesOrder.fromJson(Map<String, dynamic> json) {
    final repRaw = json['rep'];
    final custRaw = json['customer'];
    final rawLead = json['newCustomerData'];

    SalesOrderLeadCustomer? lead;
    if (rawLead is Map<String, dynamic>) {
      lead = SalesOrderLeadCustomer.fromJson(rawLead);
    } else if (rawLead is String && rawLead.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawLead);
        if (decoded is Map<String, dynamic>) {
          lead = SalesOrderLeadCustomer.fromJson(decoded);
        }
      } catch (_) {}
    }

    final rawItems = json['items'];
    final items = rawItems is List
        ? rawItems
              .whereType<Map<String, dynamic>>()
              .map(SalesOrderItem.fromJson)
              .toList()
        : const <SalesOrderItem>[];

    return SalesOrder(
      id: parseInt(json['id']),
      orderNo: parseOptionalString(json['orderNo']),
      repId: parseInt(json['repId']),
      repUsername: repRaw is Map<String, dynamic>
          ? parseOptionalString(repRaw['username'])
          : null,
      customerId: json['customerId'] == null ? null : parseInt(json['customerId']),
      customer: custRaw is Map<String, dynamic>
          ? Customer.fromJson(custRaw)
          : null,
      newCustomerData: lead,
      status: (json['status'] ?? 'PENDING').toString(),
      subtotal: parseDouble(json['subtotal']),
      discountPct: parseDouble(json['discountPct']),
      discountAmt: parseDouble(json['discountAmt']),
      packingCharge: parseDouble(json['packingCharge']),
      netTotal: parseDouble(json['netTotal']),
      notes: parseOptionalString(json['notes']),
      sentToFactory: json['sentToFactory'] == true,
      items: items,
      createdAt: parseDateTime(json['createdAt']),
      updatedAt: parseDateTime(json['updatedAt']),
    );
  }
}

class RepRecentOrder {
  const RepRecentOrder({
    required this.id,
    this.orderNo,
    required this.customerName,
    required this.status,
    required this.subtotal,
    required this.date,
  });

  final int id;
  final String? orderNo;
  final String customerName;
  final String status;
  final double subtotal;
  final DateTime date;

  String get displayOrderNo => (orderNo != null && orderNo!.trim().isNotEmpty)
      ? orderNo!.trim()
      : 'SO-${id.toString().padLeft(4, '0')}';

  factory RepRecentOrder.fromJson(Map<String, dynamic> json) {
    return RepRecentOrder(
      id: parseInt(json['id']),
      orderNo: parseOptionalString(json['orderNo']),
      customerName: (json['customerName'] ?? 'New Customer').toString(),
      status: (json['status'] ?? 'PENDING').toString(),
      subtotal: parseDouble(json['subtotal']),
      date: parseDateTime(json['date']),
    );
  }
}

class RepDashboardStats {
  const RepDashboardStats({
    required this.totalSales,
    required this.pendingOrdersCount,
    required this.totalCustomers,
    required this.recentOrders,
  });

  final double totalSales;
  final int pendingOrdersCount;
  final int totalCustomers;
  final List<RepRecentOrder> recentOrders;

  factory RepDashboardStats.fromJson(Map<String, dynamic> json) {
    final rawRecent = json['recentOrders'];
    final recent = rawRecent is List
        ? rawRecent
              .whereType<Map<String, dynamic>>()
              .map(RepRecentOrder.fromJson)
              .toList()
        : const <RepRecentOrder>[];
    return RepDashboardStats(
      totalSales: parseDouble(json['totalSales']),
      pendingOrdersCount: parseInt(json['pendingOrdersCount']),
      totalCustomers: parseInt(json['totalCustomers']),
      recentOrders: recent,
    );
  }
}

class VerifyCustomerLeadArgs {
  const VerifyCustomerLeadArgs({
    required this.orderId,
    required this.leadData,
  });

  final int orderId;
  final SalesOrderLeadCustomer leadData;
}

class OrderFulfillmentGodown {
  const OrderFulfillmentGodown({required this.id, required this.name});

  final int id;
  final String name;

  factory OrderFulfillmentGodown.fromJson(Map<String, dynamic> json) {
    return OrderFulfillmentGodown(
      id: parseInt(json['id']),
      name: (json['name'] ?? '').toString(),
    );
  }
}

class OrderFulfillmentTransporter {
  const OrderFulfillmentTransporter({
    required this.id,
    required this.name,
    this.city,
  });

  final int id;
  final String name;
  final String? city;

  factory OrderFulfillmentTransporter.fromJson(Map<String, dynamic> json) {
    return OrderFulfillmentTransporter(
      id: parseInt(json['id']),
      name: (json['name'] ?? '').toString(),
      city: parseOptionalString(json['city']),
    );
  }
}

class OrderFulfillmentItem {
  const OrderFulfillmentItem({
    required this.id,
    this.productId,
    required this.product,
    required this.boxesPerCase,
    required this.orderedQty,
    required this.dispatchedQty,
    required this.pendingQty,
    required this.rate,
    required this.godownStock,
  });

  final int id;
  final int? productId;
  final String product;
  final int boxesPerCase;
  final int orderedQty;
  final int dispatchedQty;
  final int pendingQty;
  final double rate;
  final Map<int, int> godownStock;

  int stockInGodown(int godownId) => godownStock[godownId] ?? 0;

  factory OrderFulfillmentItem.fromJson(Map<String, dynamic> json) {
    final rawStock = json['godownStock'];
    final stockMap = <int, int>{};
    if (rawStock is Map) {
      rawStock.forEach((k, v) {
        final gid = int.tryParse(k.toString());
        if (gid != null) stockMap[gid] = parseInt(v);
      });
    }
    return OrderFulfillmentItem(
      id: parseInt(json['id']),
      productId: json['productId'] == null ? null : parseInt(json['productId']),
      product: (json['product'] ?? '').toString(),
      boxesPerCase: parseInt(json['boxesPerCase'], fallback: 1),
      orderedQty: parseInt(json['orderedQty'], fallback: parseInt(json['qty'])),
      dispatchedQty: parseInt(json['dispatchedQty']),
      pendingQty: parseInt(json['pendingQty']),
      rate: parseDouble(json['rate']),
      godownStock: stockMap,
    );
  }
}

class OrderFulfillmentOverview {
  const OrderFulfillmentOverview({
    required this.order,
    required this.items,
    required this.godowns,
    required this.transporters,
  });

  final SalesOrder order;
  final List<OrderFulfillmentItem> items;
  final List<OrderFulfillmentGodown> godowns;
  final List<OrderFulfillmentTransporter> transporters;

  factory OrderFulfillmentOverview.fromJson(Map<String, dynamic> json) {
    final orderJson = json['order'] is Map<String, dynamic>
        ? json['order'] as Map<String, dynamic>
        : <String, dynamic>{};
    final rawItems = orderJson['items'] is List
        ? orderJson['items'] as List<dynamic>
        : const <dynamic>[];
    final rawGodowns = json['godowns'] is List
        ? json['godowns'] as List<dynamic>
        : const <dynamic>[];
    final rawTrans = json['transporters'] is List
        ? json['transporters'] as List<dynamic>
        : const <dynamic>[];
    return OrderFulfillmentOverview(
      order: SalesOrder.fromJson(orderJson),
      items: rawItems
          .whereType<Map<String, dynamic>>()
          .map(OrderFulfillmentItem.fromJson)
          .toList(),
      godowns: rawGodowns
          .whereType<Map<String, dynamic>>()
          .map(OrderFulfillmentGodown.fromJson)
          .toList(),
      transporters: rawTrans
          .whereType<Map<String, dynamic>>()
          .map(OrderFulfillmentTransporter.fromJson)
          .toList(),
    );
  }
}
