import 'package:flutter/foundation.dart';

import 'package:crackers_erp/data/models/api_exceptions.dart';
import 'package:crackers_erp/data/repositories/sales_order_repository.dart';
import 'package:crackers_erp/domain/models/customer_ledger.dart';
import 'package:crackers_erp/domain/models/json_helpers.dart';

class CustomerLedgerViewModel extends ChangeNotifier {
  CustomerLedgerViewModel({required SalesOrderRepository salesOrderRepository})
    : _orderRepo = salesOrderRepository;

  static const List<String> paymentModes = [
    'Cash',
    'Bank / UPI',
    'NEFT / RTGS',
    'Cheque',
  ];

  final SalesOrderRepository _orderRepo;

  CustomerLedgerTotals _totals = const CustomerLedgerTotals();
  List<CustomerLedgerRow> _customers = const [];
  List<CustomerPaymentRecord> _recentPayments = const [];
  double _transTotalTax = 0;
  List<Map<String, dynamic>> _transInvoices = const [];
  String _searchQuery = '';
  bool _onlyPending = false;
  bool _isLoading = false;
  bool _isSaving = false;
  String? _errorMessage;
  String? _statusMessage;
  bool _disposed = false;

  CustomerLedgerTotals get totals => _totals;
  List<CustomerLedgerRow> get customers => _customers;
  List<CustomerPaymentRecord> get recentPayments => _recentPayments;
  double get transTotalTax => _transTotalTax;
  List<Map<String, dynamic>> get transInvoices => _transInvoices;
  String get searchQuery => _searchQuery;
  bool get onlyPending => _onlyPending;
  bool get isLoading => _isLoading;
  bool get isSaving => _isSaving;
  String? get errorMessage => _errorMessage;
  String? get statusMessage => _statusMessage;

  List<CustomerLedgerRow> get filteredCustomers {
    final q = _searchQuery.trim().toLowerCase();
    return _customers.where((c) {
      if (_onlyPending && c.pendingBalance <= 0.01) return false;
      if (q.isEmpty) return true;
      return c.name.toLowerCase().contains(q) ||
          (c.city ?? '').toLowerCase().contains(q) ||
          (c.mobile ?? '').toLowerCase().contains(q);
    }).toList();
  }

  Future<void> loadAll() async {
    _isLoading = true;
    _errorMessage = null;
    _safeNotify();
    try {
      final results = await Future.wait<dynamic>([
        _orderRepo.fetchCustomerLedger(),
        _orderRepo.fetchTransLedger(),
      ]);
      final overview = results[0] as CustomerLedgerOverview;
      final trans = results[1] as Map<String, dynamic>;
      _totals = overview.totals;
      _customers = overview.customers;
      _recentPayments = overview.recentPayments;
      _transTotalTax = parseDouble(trans['totalTaxOnly']);
      _transInvoices = (trans['invoices'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (_) {
      _errorMessage = 'Failed to load customer ledger.';
    } finally {
      _isLoading = false;
      _safeNotify();
    }
  }

  void setSearchQuery(String val) {
    _searchQuery = val;
    _safeNotify();
  }

  void setOnlyPending(bool val) {
    _onlyPending = val;
    _safeNotify();
  }

  Future<CustomerLedgerDetail?> fetchDetail(int customerId) async {
    try {
      return await _orderRepo.fetchCustomerLedgerDetail(customerId);
    } on ApiException catch (e) {
      _errorMessage = e.message;
      _safeNotify();
      return null;
    } catch (_) {
      _errorMessage = 'Failed to load customer statement.';
      _safeNotify();
      return null;
    }
  }

  Future<bool> recordPayment({
    required int customerId,
    required DateTime date,
    required double amount,
    required String paymentMode,
    String? referenceNo,
    String? notes,
  }) async {
    if (amount <= 0) {
      _errorMessage = 'Payment amount must be greater than 0.';
      _safeNotify();
      return false;
    }
    _isSaving = true;
    _errorMessage = null;
    _statusMessage = null;
    _safeNotify();
    try {
      final saved = await _orderRepo.recordCustomerPayment({
        'customerId': customerId,
        'date': toIsoCalendarDate(date),
        'amount': amount,
        'paymentMode': paymentMode,
        if (referenceNo != null && referenceNo.trim().isNotEmpty)
          'referenceNo': referenceNo.trim(),
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
      });
      _statusMessage = 'Recorded ${saved.receiptNo} (₹${amount.toStringAsFixed(2)}).';
      await loadAll();
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (_) {
      _errorMessage = 'Failed to record customer payment.';
      return false;
    } finally {
      _isSaving = false;
      _safeNotify();
    }
  }

  Future<bool> deletePayment(int id) async {
    _isSaving = true;
    _errorMessage = null;
    _safeNotify();
    try {
      await _orderRepo.deleteCustomerPayment(id);
      _statusMessage = 'Payment receipt deleted.';
      await loadAll();
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (_) {
      _errorMessage = 'Failed to delete payment receipt.';
      return false;
    } finally {
      _isSaving = false;
      _safeNotify();
    }
  }

  void clearMessages() {
    _errorMessage = null;
    _statusMessage = null;
    _safeNotify();
  }

  void reset() {
    _totals = const CustomerLedgerTotals();
    _customers = const [];
    _recentPayments = const [];
    _searchQuery = '';
    _onlyPending = false;
    _errorMessage = null;
    _statusMessage = null;
    _safeNotify();
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

