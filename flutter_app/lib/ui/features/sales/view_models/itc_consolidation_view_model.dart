import 'package:flutter/foundation.dart';

import 'package:crackers_erp/data/services/api_client.dart';
import 'package:crackers_erp/domain/models/company_profile.dart';

class ItcConsolidationViewModel extends ChangeNotifier {
  ItcConsolidationViewModel({required ApiClient apiClient})
    : _apiClient = apiClient {
    final now = DateTime.now();
    _month = '${now.year}-${now.month.toString().padLeft(2, '0')}';
  }

  final ApiClient _apiClient;

  late String _month;
  bool _loading = false;
  bool _submitting = false;
  String? _errorMessage;
  String? _successMessage;

  List<CompanyProfile> _profiles = const [];
  List<Map<String, dynamic>> _movements = const [];
  Map<String, dynamic> _preview = const {};
  Map<String, dynamic> _reconciliation = const {};

  String get month => _month;
  bool get isLoading => _loading;
  bool get isSubmitting => _submitting;
  String? get errorMessage => _errorMessage;
  String? get successMessage => _successMessage;

  List<CompanyProfile> get profiles => List.unmodifiable(_profiles);
  List<Map<String, dynamic>> get movements => List.unmodifiable(_movements);
  Map<String, dynamic> get preview => _preview;
  Map<String, dynamic> get reconciliation => _reconciliation;

  void clearMessages() {
    _errorMessage = null;
    _successMessage = null;
    notifyListeners();
  }

  void setMonth(String month) {
    if (month == _month) return;
    _month = month;
    loadAll();
  }

  Future<void> loadAll() async {
    _loading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final results = await Future.wait<dynamic>([
        _apiClient.getCompanyProfiles(),
        _apiClient.getDummyMovements(month: _month),
        _apiClient.getItcPreview(month: _month),
        _apiClient.getItcReconciliation(month: _month),
      ]);
      _profiles = (results[0] as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .map(CompanyProfile.fromJson)
          .where((p) => p.isActive)
          .toList();
      _movements = (results[1] as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .toList();
      _preview = results[2] as Map<String, dynamic>;
      _reconciliation = results[3] as Map<String, dynamic>;
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<bool> createDummyMovement({
    required int companyProfileId,
    required String fromEntity,
    required String toEntity,
    required String dispatchAddress,
    required String shipToAddress,
    required String itemSummary,
    required double estimatedValue,
    String? ewbPartANo,
  }) async {
    _submitting = true;
    _errorMessage = null;
    _successMessage = null;
    notifyListeners();
    try {
      final created = await _apiClient.createDummyMovement({
        'companyProfileId': companyProfileId,
        'fromEntity': fromEntity,
        'toEntity': toEntity,
        'dispatchAddress': dispatchAddress,
        'shipToAddress': shipToAddress,
        'itemSummary': itemSummary,
        'estimatedValue': estimatedValue,
        if (ewbPartANo != null && ewbPartANo.trim().isNotEmpty)
          'ewbPartANo': ewbPartANo.trim(),
      });
      _successMessage =
          'Created Dummy Transit ${created['seriesNo'] ?? ''} (24h Part-A tracking active)';
      await loadAll();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  Future<bool> cancelAndSoftDelete(int id, String seriesNo) async {
    _submitting = true;
    _errorMessage = null;
    _successMessage = null;
    notifyListeners();
    try {
      await _apiClient.cancelSoftDeleteDummyMovement(id);
      _successMessage =
          '$seriesNo marked CANCELLED_24H and soft-deleted into Deleted Dummy Log.';
      await loadAll();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  Future<bool> cancelOnNicPortalAndSoftDelete({
    required int id,
    required String seriesNo,
    required String ewbNo,
  }) async {
    _submitting = true;
    _errorMessage = null;
    _successMessage = null;
    notifyListeners();
    try {
      await _apiClient.cancelEwayBill({
        'ewbNo': ewbNo,
        'cancelRsnCode': 2,
        'cancelRmrk': 'Dummy transit $seriesNo cancelled within 24h',
        'dummyMovementId': id,
      });
      _successMessage =
          'E-Way Bill $ewbNo cancelled on NIC Portal and $seriesNo soft-deleted.';
      await loadAll();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  Future<bool> generatePartAEwayBill({
    required int id,
    required String seriesNo,
  }) async {
    _submitting = true;
    _errorMessage = null;
    _successMessage = null;
    notifyListeners();
    try {
      final res = await _apiClient.generateDummyMovementEwayBill(id);
      _successMessage =
          'Generated Part-A EWB ${res['ewbNo'] ?? ''} for $seriesNo.';
      await loadAll();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>?> fetchGstExport({int? companyProfileId}) async {
    _submitting = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final res = await _apiClient.getGstReturnExport(
        month: _month,
        companyProfileId: companyProfileId,
      );
      _successMessage =
          'Exported ${res['outwardCount'] ?? 0} Outward (${res['companyName']}) & ${res['purchaseCount'] ?? 0} Purchases.';
      return res;
    } catch (e) {
      _errorMessage = e.toString();
      return null;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  Future<bool> generateConsolidation({
    double? keTaxable,
    double? keGst,
    double? aaTaxable,
    double? aaGst,
    String? sfDispatchAddress,
  }) async {
    _submitting = true;
    _errorMessage = null;
    _successMessage = null;
    notifyListeners();
    try {
      final res = await _apiClient.generateItcConsolidation({
        'month': _month,
        'keTaxableOverride': ?keTaxable,
        'keGstOverride': ?keGst,
        'aaTaxableOverride': ?aaTaxable,
        'aaGstOverride': ?aaGst,
        if (sfDispatchAddress != null && sfDispatchAddress.isNotEmpty)
          'sfDispatchAddress': sfDispatchAddress,
      });
      _successMessage =
          'Generated ${res['batchId'] ?? 'Month-End Batch'} • Linked ${res['linkedDummyCount'] ?? 0} DM records • Net GST in Sreeha: ₹0.00';
      await loadAll();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }
}
