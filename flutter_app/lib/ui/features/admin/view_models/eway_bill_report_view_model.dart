import 'package:flutter/foundation.dart';

import 'package:crackers_erp/data/models/api_exceptions.dart';
import 'package:crackers_erp/data/repositories/billing_repository.dart';
import 'package:crackers_erp/domain/models/eway_bill.dart';

class EwayBillReportViewModel extends ChangeNotifier {
  EwayBillReportViewModel({required BillingRepository billingRepository})
    : _billingRepository = billingRepository;

  final BillingRepository _billingRepository;

  static const List<int> availableDayRanges = [3, 5, 7, 15];

  int _days = 15;
  int? _selectedCompanyId;
  int _selectedBucket = 0;
  EwayBillReportResponse? _report;
  Map<String, dynamic> _monitor = const {};
  bool _initialized = false;
  bool _isLoading = false;
  String? _errorMessage;
  String? _successMessage;

  int get days => _days;
  int? get selectedCompanyId => _selectedCompanyId;
  int get selectedBucket => _selectedBucket;
  EwayBillReportResponse? get report => _report;
  Map<String, dynamic> get monitor => _monitor;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  String? get successMessage => _successMessage;

  Map<String, dynamic> get buckets =>
      (_monitor['buckets'] as Map<String, dynamic>?) ?? const {};

  List<dynamic> get companies =>
      (_monitor['companies'] as List<dynamic>?) ?? const [];

  String get portalSyncNote =>
      (_monitor['portalSyncNote'] ?? '').toString();

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    await fetchReport();
  }

  Future<void> setDays(int days) async {
    if (_days == days) return;
    _days = days;
    notifyListeners();
    await fetchReport();
  }

  Future<void> setCompanyFilter(int? companyProfileId) async {
    if (_selectedCompanyId == companyProfileId) return;
    _selectedCompanyId = companyProfileId;
    notifyListeners();
    await fetchReport();
  }

  void setSelectedBucket(int bucketIndex) {
    if (_selectedBucket == bucketIndex) return;
    _selectedBucket = bucketIndex;
    notifyListeners();
  }

  Future<void> fetchReport() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final results = await Future.wait<dynamic>([
        _billingRepository.fetchEwayBillMonitor(
          days: _days,
          companyProfileId: _selectedCompanyId,
        ),
        _billingRepository.fetchRecentEwayBills(days: _days),
      ]);
      _monitor = results[0] as Map<String, dynamic>;
      _report = results[1] as EwayBillReportResponse;
    } catch (e) {
      // If Whitebooks session fails, still try loading ERP-side monitor
      try {
        _monitor = await _billingRepository.fetchEwayBillMonitor(
          days: _days,
          companyProfileId: _selectedCompanyId,
        );
      } catch (_) {}
      _errorMessage = e is ApiException
          ? e.message
          : 'Failed to fetch from government portal: $e';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> cancelEwayBillOnPortal({
    required String ewbNo,
    int cancelRsnCode = 2,
    String cancelRmrk = 'Cancelled via Crackers ERP',
    int? dummyMovementId,
    String? invoiceNo,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    _successMessage = null;
    notifyListeners();
    try {
      final res = await _billingRepository.cancelEwayBill(
        ewbNo: ewbNo,
        cancelRsnCode: cancelRsnCode,
        cancelRmrk: cancelRmrk,
        dummyMovementId: dummyMovementId,
        invoiceNo: invoiceNo,
      );
      _successMessage =
          (res['message'] ?? 'E-Way Bill $ewbNo cancelled on NIC Portal.')
              .toString();
      await fetchReport();
      return true;
    } catch (e) {
      _errorMessage = e is ApiException
          ? e.message
          : 'Failed to cancel E-Way Bill on NIC Portal: $e';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> updatePartBVehicle({
    required String ewbNo,
    required String vehicleNo,
    String fromPlace = 'Sivakasi',
    String? invoiceNo,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    _successMessage = null;
    notifyListeners();
    try {
      final res = await _billingRepository.updateEwayBillVehicle(
        ewbNo: ewbNo,
        vehicleNo: vehicleNo,
        fromPlace: fromPlace,
        invoiceNo: invoiceNo,
      );
      _successMessage =
          (res['message'] ?? 'Part-B vehicle $vehicleNo updated for $ewbNo.')
              .toString();
      await fetchReport();
      return true;
    } catch (e) {
      _errorMessage = e is ApiException
          ? e.message
          : 'Failed to update Part-B vehicle: $e';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  void reset() {
    _days = 15;
    _selectedCompanyId = null;
    _selectedBucket = 0;
    _report = null;
    _monitor = const {};
    _initialized = false;
    _isLoading = false;
    _errorMessage = null;
    notifyListeners();
  }
}
