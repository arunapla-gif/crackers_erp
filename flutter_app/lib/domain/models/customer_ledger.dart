import 'json_helpers.dart';

class CustomerLedgerTotals {
  const CustomerLedgerTotals({
    this.totalReceivable = 0,
    this.totalCollected = 0,
    this.totalPending = 0,
  });

  final double totalReceivable;
  final double totalCollected;
  final double totalPending;

  factory CustomerLedgerTotals.fromJson(Map<String, dynamic> json) {
    return CustomerLedgerTotals(
      totalReceivable: parseDouble(json['totalReceivable']),
      totalCollected: parseDouble(json['totalCollected']),
      totalPending: parseDouble(json['totalPending']),
    );
  }
}

class CustomerLedgerRow {
  const CustomerLedgerRow({
    required this.id,
    required this.name,
    this.city,
    this.mobile,
    this.totalEstimates = 0,
    this.totalPaid = 0,
    this.pendingBalance = 0,
    this.dispatchCount = 0,
    this.lastDispatchDate,
    this.lastPaymentDate,
  });

  final int id;
  final String name;
  final String? city;
  final String? mobile;
  final double totalEstimates;
  final double totalPaid;
  final double pendingBalance;
  final int dispatchCount;
  final DateTime? lastDispatchDate;
  final DateTime? lastPaymentDate;

  factory CustomerLedgerRow.fromJson(Map<String, dynamic> json) {
    return CustomerLedgerRow(
      id: parseInt(json['id']),
      name: (json['name'] ?? '').toString(),
      city: parseOptionalString(json['city']),
      mobile: parseOptionalString(json['mobile']),
      totalEstimates: parseDouble(json['totalEstimates']),
      totalPaid: parseDouble(json['totalPaid']),
      pendingBalance: parseDouble(json['pendingBalance']),
      dispatchCount: parseInt(json['dispatchCount']),
      lastDispatchDate: json['lastDispatchDate'] != null
          ? parseDateTime(json['lastDispatchDate'])
          : null,
      lastPaymentDate: json['lastPaymentDate'] != null
          ? parseDateTime(json['lastPaymentDate'])
          : null,
    );
  }
}

class CustomerPaymentRecord {
  const CustomerPaymentRecord({
    required this.id,
    required this.receiptNo,
    required this.date,
    required this.customerId,
    this.customerName,
    required this.amount,
    required this.paymentMode,
    this.referenceNo,
    this.notes,
    this.createdBy,
  });

  final int id;
  final String receiptNo;
  final DateTime date;
  final int customerId;
  final String? customerName;
  final double amount;
  final String paymentMode;
  final String? referenceNo;
  final String? notes;
  final String? createdBy;

  factory CustomerPaymentRecord.fromJson(Map<String, dynamic> json) {
    final custRaw = json['customer'];
    return CustomerPaymentRecord(
      id: parseInt(json['id']),
      receiptNo: (json['receiptNo'] ?? '').toString(),
      date: parseDateTime(json['date']),
      customerId: parseInt(json['customerId']),
      customerName: custRaw is Map<String, dynamic>
          ? parseOptionalString(custRaw['name'])
          : parseOptionalString(json['customerName']),
      amount: parseDouble(json['amount']),
      paymentMode: parseOptionalString(json['paymentMode']) ?? 'Cash',
      referenceNo: parseOptionalString(json['referenceNo']),
      notes: parseOptionalString(json['notes']),
      createdBy: parseOptionalString(json['createdBy']),
    );
  }
}

class CustomerLedgerOverview {
  const CustomerLedgerOverview({
    this.totals = const CustomerLedgerTotals(),
    this.customers = const [],
    this.recentPayments = const [],
  });

  final CustomerLedgerTotals totals;
  final List<CustomerLedgerRow> customers;
  final List<CustomerPaymentRecord> recentPayments;

  factory CustomerLedgerOverview.fromJson(Map<String, dynamic> json) {
    final rawTotals = json['totals'];
    final rawCusts = json['customers'];
    final rawPays = json['recentPayments'];
    return CustomerLedgerOverview(
      totals: rawTotals is Map<String, dynamic>
          ? CustomerLedgerTotals.fromJson(rawTotals)
          : const CustomerLedgerTotals(),
      customers: rawCusts is List
          ? rawCusts
              .whereType<Map<String, dynamic>>()
              .map(CustomerLedgerRow.fromJson)
              .toList()
          : const [],
      recentPayments: rawPays is List
          ? rawPays
              .whereType<Map<String, dynamic>>()
              .map(CustomerPaymentRecord.fromJson)
              .toList()
          : const [],
    );
  }
}

class CustomerLedgerTimelineEntry {
  const CustomerLedgerTimelineEntry({
    required this.entryType,
    required this.id,
    required this.refNo,
    this.challanNo,
    required this.date,
    required this.debit,
    required this.credit,
    required this.mode,
    this.notes,
    required this.balanceAfter,
  });

  final String entryType; // 'ESTIMATE' | 'PAYMENT'
  final int id;
  final String refNo;
  final String? challanNo;
  final DateTime date;
  final double debit;
  final double credit;
  final String mode;
  final String? notes;
  final double balanceAfter;

  bool get isEstimate => entryType == 'ESTIMATE';

  factory CustomerLedgerTimelineEntry.fromJson(Map<String, dynamic> json) {
    return CustomerLedgerTimelineEntry(
      entryType: (json['entryType'] ?? 'ESTIMATE').toString(),
      id: parseInt(json['id']),
      refNo: (json['refNo'] ?? '').toString(),
      challanNo: parseOptionalString(json['challanNo']),
      date: parseDateTime(json['date']),
      debit: parseDouble(json['debit']),
      credit: parseDouble(json['credit']),
      mode: (json['mode'] ?? '').toString(),
      notes: parseOptionalString(json['notes']),
      balanceAfter: parseDouble(json['balanceAfter']),
    );
  }
}

class CustomerLedgerDetail {
  const CustomerLedgerDetail({
    required this.customerName,
    this.customerCity,
    this.currentBalance = 0,
    this.entries = const [],
  });

  final String customerName;
  final String? customerCity;
  final double currentBalance;
  final List<CustomerLedgerTimelineEntry> entries;

  factory CustomerLedgerDetail.fromJson(Map<String, dynamic> json) {
    final cust = json['customer'] is Map<String, dynamic>
        ? json['customer'] as Map<String, dynamic>
        : <String, dynamic>{};
    final rawEntries = json['entries'];
    return CustomerLedgerDetail(
      customerName: (cust['name'] ?? '').toString(),
      customerCity: parseOptionalString(cust['city']),
      currentBalance: parseDouble(json['currentBalance']),
      entries: rawEntries is List
          ? rawEntries
              .whereType<Map<String, dynamic>>()
              .map(CustomerLedgerTimelineEntry.fromJson)
              .toList()
          : const [],
    );
  }
}

