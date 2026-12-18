import 'json_helpers.dart';

class FactoryExpenseRecord {
  const FactoryExpenseRecord({
    required this.id,
    required this.number,
    required this.date,
    required this.category,
    required this.amount,
    required this.paymentMode,
    this.paidTo,
    this.vehicleId,
    this.vehicleLabel,
    this.driverName,
    this.litres,
    this.odometerKm,
    this.tripPurpose,
    this.notes,
    this.createdBy,
  });

  final int id;
  final String number;
  final DateTime date;
  final String category;
  final double amount;
  final String paymentMode;
  final String? paidTo;
  final int? vehicleId;
  final String? vehicleLabel;
  final String? driverName;
  final double? litres;
  final int? odometerKm;
  final String? tripPurpose;
  final String? notes;
  final String? createdBy;

  bool get isVehicleDiesel => category == 'Vehicle & Diesel';

  factory FactoryExpenseRecord.fromJson(Map<String, dynamic> json) {
    final vRaw = json['vehicle'];
    return FactoryExpenseRecord(
      id: parseInt(json['id']),
      number: (json['number'] ?? '').toString(),
      date: parseDateTime(json['date']),
      category: (json['category'] ?? '').toString(),
      amount: parseDouble(json['amount']),
      paymentMode: parseOptionalString(json['paymentMode']) ?? 'Cash',
      paidTo: parseOptionalString(json['paidTo']),
      vehicleId: json['vehicleId'] == null ? null : parseInt(json['vehicleId']),
      vehicleLabel:
          parseOptionalString(json['vehicleLabel']) ??
          (vRaw is Map<String, dynamic>
              ? parseOptionalString(vRaw['no'])
              : null),
      driverName: parseOptionalString(json['driverName']),
      litres: json['litres'] == null ? null : parseDouble(json['litres']),
      odometerKm: json['odometerKm'] == null
          ? null
          : parseInt(json['odometerKm']),
      tripPurpose: parseOptionalString(json['tripPurpose']),
      notes: parseOptionalString(json['notes']),
      createdBy: parseOptionalString(json['createdBy']),
    );
  }
}

class MonthlyExpenseSummary {
  const MonthlyExpenseSummary({
    this.purchasesTotal = 0,
    this.inwardTripFreight = 0,
    this.transferFreight = 0,
    this.payrollContractual = 0,
    this.payrollMonthly = 0,
    this.totalIndirectExpenses = 0,
    this.indirectExpensesByCategory = const {},
    this.totalOverheads = 0,
    this.casesPacked = 0,
    this.overheadPerCase = 0,
    this.totalSales = 0,
    this.gstBilledTotal = 0,
    this.totalCost = 0,
    this.netMargin = 0,
  });

  final double purchasesTotal;
  final double inwardTripFreight;
  final double transferFreight;
  final double payrollContractual;
  final double payrollMonthly;
  final double totalIndirectExpenses;
  final Map<String, double> indirectExpensesByCategory;
  final double totalOverheads;
  final int casesPacked;
  final double overheadPerCase;
  final double totalSales;
  final double gstBilledTotal;
  final double totalCost;
  final double netMargin;

  double get totalMaterialAndFreight =>
      purchasesTotal + inwardTripFreight + transferFreight;

  double get totalPayroll => payrollContractual + payrollMonthly;

  factory MonthlyExpenseSummary.fromJson(Map<String, dynamic> json) {
    final rawByCat = json['indirectExpensesByCategory'];
    final byCat = <String, double>{};
    if (rawByCat is Map) {
      for (final entry in rawByCat.entries) {
        byCat[entry.key.toString()] = parseDouble(entry.value);
      }
    }
    return MonthlyExpenseSummary(
      purchasesTotal: parseDouble(json['purchasesTotal']),
      inwardTripFreight: parseDouble(json['inwardTripFreight']),
      transferFreight: parseDouble(json['transferFreight']),
      payrollContractual: parseDouble(json['payrollContractual']),
      payrollMonthly: parseDouble(json['payrollMonthly']),
      totalIndirectExpenses: parseDouble(json['totalIndirectExpenses']),
      indirectExpensesByCategory: byCat,
      totalOverheads: parseDouble(json['totalOverheads']),
      casesPacked: parseInt(json['casesPacked']),
      overheadPerCase: parseDouble(json['overheadPerCase']),
      totalSales: parseDouble(json['totalSales']),
      gstBilledTotal: parseDouble(json['gstBilledTotal']),
      totalCost: parseDouble(json['totalCost']),
      netMargin: parseDouble(json['netMargin']),
    );
  }
}

class FactoryExpensesOverview {
  const FactoryExpensesOverview({
    required this.month,
    required this.expenses,
    required this.summary,
  });

  final String month;
  final List<FactoryExpenseRecord> expenses;
  final MonthlyExpenseSummary summary;

  factory FactoryExpensesOverview.fromJson(Map<String, dynamic> json) {
    final rawExp = json['expenses'];
    final rawSummary = json['summary'];
    return FactoryExpensesOverview(
      month: (json['month'] ?? '').toString(),
      expenses: rawExp is List
          ? rawExp
                .whereType<Map<String, dynamic>>()
                .map(FactoryExpenseRecord.fromJson)
                .toList()
          : const [],
      summary: rawSummary is Map<String, dynamic>
          ? MonthlyExpenseSummary.fromJson(rawSummary)
          : const MonthlyExpenseSummary(),
    );
  }
}
