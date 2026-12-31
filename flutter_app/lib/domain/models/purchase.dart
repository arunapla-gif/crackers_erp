import 'godown.dart';
import 'json_helpers.dart';
import 'vehicle.dart';

class PurchaseItemEntry {
  const PurchaseItemEntry({
    required this.id,
    required this.godownId,
    this.godownName,
    this.productId,
    required this.product,
    this.packs = 0,
    this.packUnit,
    this.pricingUnit,
    required this.qty,
    required this.rate,
    required this.amount,
    this.discount = 0,
    this.taxRate = 18,
    this.taxAmt = 0,
    this.netAmount = 0,
  });

  final int id;
  final int godownId;
  final String? godownName;
  final int? productId;
  final String product;
  final int packs;
  final String? packUnit;
  final String? pricingUnit;
  final num qty;
  final double rate;
  final double amount;
  final double discount;
  final double taxRate;
  final double taxAmt;
  final double netAmount;

  String formatQtyWithBreakdown({int? unitQty}) {
    final bUnit = (pricingUnit != null && pricingUnit!.trim().isNotEmpty)
        ? pricingUnit!.trim()
        : 'Pcs';
    final pUnit = (packUnit != null && packUnit!.trim().isNotEmpty)
        ? packUnit!.trim()
        : 'Pack';
    if (unitQty != null && unitQty > 1 && qty > 0) {
      final usedPacks = (packs >= 0 && packs * unitQty <= qty)
          ? packs
          : (qty ~/ unitQty);
      final loose = roundQty(qty - (usedPacks * unitQty));
      final String breakdown;
      if (usedPacks > 0 && loose > 0) {
        breakdown = '$usedPacks $pUnit + $loose Loose';
      } else if (usedPacks > 0) {
        breakdown = '$usedPacks $pUnit';
      } else {
        breakdown = '$loose Loose';
      }
      return '$qty $bUnit ($breakdown)';
    }
    return '$qty $bUnit';
  }

  PurchaseItemEntry copyWith({
    int? id,
    int? godownId,
    String? godownName,
    int? productId,
    String? product,
    int? packs,
    String? packUnit,
    String? pricingUnit,
    num? qty,
    double? rate,
    double? amount,
    double? discount,
    double? taxRate,
    double? taxAmt,
    double? netAmount,
  }) {
    return PurchaseItemEntry(
      id: id ?? this.id,
      godownId: godownId ?? this.godownId,
      godownName: godownName ?? this.godownName,
      productId: productId ?? this.productId,
      product: product ?? this.product,
      packs: packs ?? this.packs,
      packUnit: packUnit ?? this.packUnit,
      pricingUnit: pricingUnit ?? this.pricingUnit,
      qty: qty ?? this.qty,
      rate: rate ?? this.rate,
      amount: amount ?? this.amount,
      discount: discount ?? this.discount,
      taxRate: taxRate ?? this.taxRate,
      taxAmt: taxAmt ?? this.taxAmt,
      netAmount: netAmount ?? this.netAmount,
    );
  }

  factory PurchaseItemEntry.fromJson(Map<String, dynamic> json) {
    final gRaw = json['godown'];
    return PurchaseItemEntry(
      id: parseInt(json['id']),
      godownId: parseInt(json['godownId']),
      godownName: gRaw is Map<String, dynamic>
          ? parseOptionalString(gRaw['name'])
          : null,
      productId: json['productId'] == null ? null : parseInt(json['productId']),
      product: (json['product'] ?? '').toString(),
      packs: parseInt(json['packs']),
      packUnit: parseOptionalString(json['pack_unit']),
      pricingUnit: parseOptionalString(json['pricing_unit']),
      qty: parseQty(json['qty']),
      rate: parseDouble(json['rate']),
      amount: parseDouble(json['amount']),
      discount: parseDouble(json['discount']),
      taxRate: parseDouble(json['tax_rate'], fallback: 18),
      taxAmt: parseDouble(json['tax_amt']),
      netAmount: parseDouble(json['net_amount']),
    );
  }

  Map<String, dynamic> toPayload() {
    return {
      'godownId': godownId,
      'productId': productId,
      'product': product,
      'packs': packs,
      'pack_unit': packUnit,
      'pricing_unit': pricingUnit,
      'qty': qty,
      'rate': rate,
      'amount': amount,
      'discount': discount,
      'tax_rate': taxRate,
      'tax_amt': taxAmt,
      'net_amount': netAmount,
    };
  }
}

class PurchaseRecord {
  const PurchaseRecord({
    required this.id,
    required this.number,
    required this.date,
    required this.supplier,
    this.supplierAddress,
    required this.billNo,
    required this.qty,
    required this.subtotal,
    required this.tax,
    required this.cgst,
    required this.sgst,
    required this.igst,
    required this.discount,
    this.roundOff = 0,
    required this.value,
    required this.status,
    this.companyProfileId,
    this.itcPoolTag,
    this.inwardTripId,
    this.inwardTripNumber,
    required this.items,
  });

  final int id;
  final String number;
  final DateTime date;
  final String supplier;
  final String? supplierAddress;
  final String billNo;
  final num qty;
  final double subtotal;
  final double tax;
  final double cgst;
  final double sgst;
  final double igst;
  final double discount;
  final double roundOff;
  final double value;
  final String status;
  final int? companyProfileId;
  final String? itcPoolTag;
  final int? inwardTripId;
  final String? inwardTripNumber;
  final List<PurchaseItemEntry> items;

  bool get isActive => status.toLowerCase() != 'inactive';
  bool get isLinkedToTrip => inwardTripId != null && inwardTripId! > 0;
  String get isoDate => toIsoCalendarDate(date);

  factory PurchaseRecord.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = rawItems is List
        ? rawItems
              .whereType<Map<String, dynamic>>()
              .map(PurchaseItemEntry.fromJson)
              .toList()
        : const <PurchaseItemEntry>[];
    final tripRaw = json['inwardTrip'];
    return PurchaseRecord(
      id: parseInt(json['id']),
      number: (json['number'] ?? '').toString(),
      date: parseDateTime(json['date']),
      supplier: (json['supplier'] ?? '').toString(),
      supplierAddress: parseOptionalString(json['supplierAddress']),
      billNo: (json['billNo'] ?? '').toString(),
      qty: parseQty(json['qty']),
      subtotal: parseDouble(json['subtotal']),
      tax: parseDouble(json['tax']),
      cgst: parseDouble(json['cgst']),
      sgst: parseDouble(json['sgst']),
      igst: parseDouble(json['igst']),
      discount: parseDouble(json['discount']),
      roundOff: parseDouble(json['roundOff']),
      value: parseDouble(json['value']),
      status: parseOptionalString(json['status']) ?? 'Active',
      companyProfileId: json['companyProfileId'] == null
          ? null
          : parseInt(json['companyProfileId']),
      itcPoolTag: parseOptionalString(json['itcPoolTag']),
      inwardTripId: json['inwardTripId'] == null
          ? null
          : parseInt(json['inwardTripId']),
      inwardTripNumber: tripRaw is Map<String, dynamic>
          ? parseOptionalString(tripRaw['number'])
          : null,
      items: items,
    );
  }
}

class InwardTripPurchaseSummary {
  const InwardTripPurchaseSummary({
    required this.id,
    required this.number,
    required this.supplier,
    required this.billNo,
    required this.date,
    required this.value,
  });

  final int id;
  final String number;
  final String supplier;
  final String billNo;
  final DateTime date;
  final double value;

  factory InwardTripPurchaseSummary.fromJson(Map<String, dynamic> json) {
    return InwardTripPurchaseSummary(
      id: parseInt(json['id']),
      number: (json['number'] ?? '').toString(),
      supplier: (json['supplier'] ?? '').toString(),
      billNo: (json['billNo'] ?? '').toString(),
      date: parseDateTime(json['date']),
      value: parseDouble(json['value']),
    );
  }
}

class InwardTripAllocationRecord {
  const InwardTripAllocationRecord({
    required this.id,
    required this.purchaseId,
    required this.godownId,
    this.productId,
    required this.product,
    required this.allocatedValue,
  });

  final int id;
  final int purchaseId;
  final int godownId;
  final int? productId;
  final String product;
  final double allocatedValue;

  factory InwardTripAllocationRecord.fromJson(Map<String, dynamic> json) {
    return InwardTripAllocationRecord(
      id: parseInt(json['id']),
      purchaseId: parseInt(json['purchaseId']),
      godownId: parseInt(json['godownId']),
      productId: json['productId'] == null
          ? null
          : parseInt(json['productId']),
      product: (json['product'] ?? '').toString(),
      allocatedValue: parseDouble(json['allocatedValue']),
    );
  }
}

class InwardTripRecord {
  const InwardTripRecord({
    required this.id,
    required this.number,
    required this.date,
    this.vehicleId,
    this.vehicleLabel,
    this.driverName,
    required this.vehicleRent,
    required this.unloadingCharge,
    required this.totalCharge,
    this.remarks,
    this.purchases = const [],
    this.transfers = const [],
    this.allocations = const [],
  });

  final int id;
  final String number;
  final DateTime date;
  final int? vehicleId;
  final String? vehicleLabel;
  final String? driverName;
  final double vehicleRent;
  final double unloadingCharge;
  final double totalCharge;
  final String? remarks;
  final List<InwardTripPurchaseSummary> purchases;
  final List<StockTransferRecord> transfers;
  final List<InwardTripAllocationRecord> allocations;

  factory InwardTripRecord.fromJson(Map<String, dynamic> json) {
    final vehRaw = json['vehicle'];
    final rawPurchases = json['purchases'];
    final rawTransfers = json['transfers'];
    final rawAllocations = json['allocations'];
    return InwardTripRecord(
      id: parseInt(json['id']),
      number: (json['number'] ?? '').toString(),
      date: parseDateTime(json['date']),
      vehicleId: json['vehicleId'] == null ? null : parseInt(json['vehicleId']),
      vehicleLabel:
          parseOptionalString(json['vehicleLabel']) ??
          (vehRaw is Map<String, dynamic>
              ? parseOptionalString(vehRaw['no'])
              : null),
      driverName: parseOptionalString(json['driverName']),
      vehicleRent: parseDouble(json['vehicleRent']),
      unloadingCharge: parseDouble(json['unloadingCharge']),
      totalCharge: parseDouble(json['totalCharge']),
      remarks: parseOptionalString(json['remarks']),
      purchases: rawPurchases is List
          ? rawPurchases
                .whereType<Map<String, dynamic>>()
                .map(InwardTripPurchaseSummary.fromJson)
                .toList()
          : const [],
      transfers: rawTransfers is List
          ? rawTransfers
                .whereType<Map<String, dynamic>>()
                .map(StockTransferRecord.fromJson)
                .toList()
          : const [],
      allocations: rawAllocations is List
          ? rawAllocations
                .whereType<Map<String, dynamic>>()
                .map(InwardTripAllocationRecord.fromJson)
                .toList()
          : const [],
    );
  }
}

class StockLedgerEntry {
  const StockLedgerEntry({
    required this.id,
    required this.godownId,
    this.godown,
    this.productId,
    required this.product,
    required this.qty,
    required this.value,
    required this.avgRate,
  });

  final int id;
  final int godownId;
  final Godown? godown;
  final int? productId;
  final String product;
  final num qty;
  final double value;
  final double avgRate;

  factory StockLedgerEntry.fromJson(Map<String, dynamic> json) {
    final gRaw = json['godown'];
    return StockLedgerEntry(
      id: parseInt(json['id']),
      godownId: parseInt(json['godownId']),
      godown: gRaw is Map<String, dynamic> ? Godown.fromJson(gRaw) : null,
      productId: json['productId'] == null ? null : parseInt(json['productId']),
      product: (json['product'] ?? '').toString(),
      qty: parseQty(json['qty']),
      value: parseDouble(json['value']),
      avgRate: parseDouble(json['avgRate']),
    );
  }
}

class StockTransferItemRecord {
  const StockTransferItemRecord({
    required this.id,
    required this.fromGodownId,
    required this.toGodownId,
    this.fromGodownName,
    this.toGodownName,
    this.productId,
    required this.product,
    required this.qty,
    required this.rate,
    required this.value,
  });

  final int id;
  final int fromGodownId;
  final int toGodownId;
  final String? fromGodownName;
  final String? toGodownName;
  final int? productId;
  final String product;
  final num qty;
  final double rate;
  final double value;

  factory StockTransferItemRecord.fromJson(Map<String, dynamic> json) {
    final fromG = json['fromGodown'];
    final toG = json['toGodown'];
    return StockTransferItemRecord(
      id: parseInt(json['id']),
      fromGodownId: parseInt(json['fromGodownId']),
      toGodownId: parseInt(json['toGodownId']),
      fromGodownName: fromG is Map<String, dynamic>
          ? parseOptionalString(fromG['name'])
          : null,
      toGodownName: toG is Map<String, dynamic>
          ? parseOptionalString(toG['name'])
          : null,
      productId: json['productId'] == null ? null : parseInt(json['productId']),
      product: (json['product'] ?? '').toString(),
      qty: parseQty(json['qty']),
      rate: parseDouble(json['rate']),
      value: parseDouble(json['value']),
    );
  }

  Map<String, dynamic> toPayload() {
    return {
      'fromGodownId': fromGodownId,
      'toGodownId': toGodownId,
      'productId': productId,
      'product': product,
      'qty': qty,
      'rate': rate,
      'value': value,
    };
  }
}

class StockTransferRecord {
  const StockTransferRecord({
    required this.id,
    required this.number,
    required this.date,
    this.vehicleId,
    this.vehicle,
    this.driverName,
    this.remarks,
    required this.qty,
    this.freightCharge = 0,
    this.unloadingCharge = 0,
    this.inwardTripId,
    required this.items,
  });

  final int id;
  final String number;
  final DateTime date;
  final int? vehicleId;
  final Vehicle? vehicle;
  final String? driverName;
  final String? remarks;
  final num qty;
  final double freightCharge;
  final double unloadingCharge;
  final int? inwardTripId;
  final List<StockTransferItemRecord> items;

  double get totalFreight => freightCharge + unloadingCharge;
  double get totalValue => items.fold(0.0, (sum, i) => sum + i.value);
  bool get isLinkedToTrip => inwardTripId != null && inwardTripId! > 0;
  String get isoDate => toIsoCalendarDate(date);

  factory StockTransferRecord.fromJson(Map<String, dynamic> json) {
    final vRaw = json['vehicle'];
    final rawItems = json['items'];
    final items = rawItems is List
        ? rawItems
              .whereType<Map<String, dynamic>>()
              .map(StockTransferItemRecord.fromJson)
              .toList()
        : const <StockTransferItemRecord>[];
    return StockTransferRecord(
      id: parseInt(json['id']),
      number: (json['number'] ?? '').toString(),
      date: parseDateTime(json['date']),
      vehicleId: json['vehicleId'] == null ? null : parseInt(json['vehicleId']),
      vehicle: vRaw is Map<String, dynamic> ? Vehicle.fromJson(vRaw) : null,
      driverName: parseOptionalString(json['driverName']),
      remarks: parseOptionalString(json['remarks']),
      inwardTripId: json['inwardTripId'] == null
          ? null
          : parseInt(json['inwardTripId']),
      qty: parseQty(json['qty']),
      freightCharge: parseDouble(json['freightCharge']),
      unloadingCharge: parseDouble(json['unloadingCharge']),
      items: items,
    );
  }
}

