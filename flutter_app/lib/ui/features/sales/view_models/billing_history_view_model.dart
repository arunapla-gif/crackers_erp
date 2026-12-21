import 'package:flutter/foundation.dart';

import 'package:crackers_erp/data/repositories/billing_repository.dart';
import 'package:crackers_erp/domain/models/billing.dart';

class BillingHistoryViewModel extends ChangeNotifier {
  BillingHistoryViewModel({required BillingRepository billingRepository})
    : _billingRepo = billingRepository;

  final BillingRepository _billingRepo;

  List<InvoiceRecord> _records = const [];
  String _searchQuery = '';
  int? _companyFilterId;
  bool _isLoading = false;
  String? _errorMessage;

  String get searchQuery => _searchQuery;
  int? get companyFilterId => _companyFilterId;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  List<InvoiceRecord> get filteredRecords {
    final q = _searchQuery.trim().toLowerCase();
    return _records.where((r) {
      if (_companyFilterId != null) {
        final s = (r.series ?? '').toUpperCase();
        final matchesProfile = r.companyProfileId == _companyFilterId;
        final matchesSeries = switch (_companyFilterId) {
          1 => s.startsWith('AA/') || s.startsWith('TRANS/'),
          2 => s.startsWith('KE/'),
          3 => s.startsWith('SF/'),
          _ => false,
        };
        if (!matchesProfile && !matchesSeries) return false;
      }
      if (q.isEmpty) return true;
      return r.number.toLowerCase().contains(q) ||
          (r.customer ?? '').toLowerCase().contains(q);
    }).toList();
  }

  void setSearchQuery(String query) {
    _searchQuery = query;
    notifyListeners();
  }

  void setCompanyFilter(int? companyId) {
    if (_companyFilterId == companyId) return;
    _companyFilterId = companyId;
    notifyListeners();
  }

  Future<void> loadHistory() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      _records = await _billingRepo.fetchInvoiceHistory();
    } catch (e) {
      _errorMessage = 'Failed to load billing history: $e';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  void reset() {
    _records = const [];
    _searchQuery = '';
    _companyFilterId = null;
    _errorMessage = null;
    notifyListeners();
  }
}

