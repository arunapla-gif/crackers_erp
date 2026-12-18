import 'package:flutter/foundation.dart';

import 'package:crackers_erp/data/repositories/sales_order_repository.dart';
import 'package:crackers_erp/domain/models/factory_order.dart';
import 'package:crackers_erp/domain/models/packing_dispatch.dart';
import 'package:crackers_erp/domain/models/sales_order.dart';

class PendingOrdersViewModel extends ChangeNotifier {
  PendingOrdersViewModel({required SalesOrderRepository salesOrderRepository})
    : _orderRepo = salesOrderRepository;

  final SalesOrderRepository _orderRepo;

  String _activeTab = 'PENDING'; // 'PENDING' | 'PROFORMA' | 'APPROVED'
  List<SalesOrder> _orders = const [];
  bool _isLoading = false;
  bool _isBusyAction = false;
  String? _errorMessage;
  String? _successMessage;

  String get activeTab => _activeTab;
  List<SalesOrder> get orders => List.unmodifiable(_orders);
  bool get isLoading => _isLoading;
  bool get isBusyAction => _isBusyAction;
  String? get errorMessage => _errorMessage;
  String? get successMessage => _successMessage;

  Future<void> setTab(String tab) async {
    _activeTab = tab;
    notifyListeners();
    await fetchOrders();
  }

  Future<void> fetchOrders() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      _orders = _activeTab == 'PENDING'
          ? await _orderRepo.fetchPendingOrders()
          : _activeTab == 'PROFORMA'
          ? await _orderRepo.fetchProformaOrders()
          : await _orderRepo.fetchApprovedOrders();
    } catch (e) {
      _errorMessage = 'Failed to load orders: $e';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> approveLeadCustomer(int orderId) async {
    _isBusyAction = true;
    _errorMessage = null;
    notifyListeners();
    try {
      await _orderRepo.approveCustomer(orderId);
      _successMessage = 'Lead approved and added to Customer Master.';
      await fetchOrders();
      return true;
    } catch (e) {
      _errorMessage = 'Error approving lead customer: $e';
      return false;
    } finally {
      _isBusyAction = false;
      notifyListeners();
    }
  }

  Future<bool> approveOrderForPerforma(SalesOrder order) async {
    if (order.customerId == null) {
      _errorMessage =
          'Please approve or verify the new customer lead before approving the order.';
      notifyListeners();
      return false;
    }
    _isBusyAction = true;
    _errorMessage = null;
    notifyListeners();
    try {
      await _orderRepo.updateOrderStatus(order.id, 'APPROVED');
      return true;
    } catch (e) {
      _errorMessage = 'Error approving order: $e';
      return false;
    } finally {
      _isBusyAction = false;
      notifyListeners();
    }
  }

  Future<bool> confirmProformaOrder(int orderId) async {
    _isBusyAction = true;
    _errorMessage = null;
    notifyListeners();
    try {
      await _orderRepo.confirmProformaOrder(orderId);
      _successMessage = 'Proforma #$orderId confirmed to Confirmed Orders.';
      await fetchOrders();
      return true;
    } catch (e) {
      _errorMessage = 'Error confirming proforma: $e';
      return false;
    } finally {
      _isBusyAction = false;
      notifyListeners();
    }
  }

  Future<bool> rejectOrder(int orderId) async {
    _isBusyAction = true;
    _errorMessage = null;
    notifyListeners();
    try {
      await _orderRepo.updateOrderStatus(orderId, 'REJECTED');
      _successMessage = 'Order #$orderId rejected.';
      await fetchOrders();
      return true;
    } catch (e) {
      _errorMessage = 'Error rejecting order: $e';
      return false;
    } finally {
      _isBusyAction = false;
      notifyListeners();
    }
  }

  Future<FactoryOrder?> fetchFactorySlip(int orderId) async {
    try {
      return await _orderRepo.fetchFactoryViewOrder(orderId);
    } catch (e) {
      _errorMessage = 'Error loading factory slip: $e';
      notifyListeners();
      return null;
    }
  }

  Future<OrderFulfillmentOverview?> fetchFulfillment(int orderId) async {
    try {
      return await _orderRepo.fetchOrderFulfillment(orderId);
    } catch (e) {
      _errorMessage = 'Error loading stock availability: $e';
      notifyListeners();
      return null;
    }
  }

  Future<bool> sendOrderToFactory(int orderId) async {
    _isBusyAction = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final updated = await _orderRepo.sendOrderToFactory(orderId);
      _successMessage =
          '${updated.displayOrderNo} sent to Factory Orders for production & packing.';
      await fetchOrders();
      return true;
    } catch (e) {
      _errorMessage = 'Error sending to factory: $e';
      return false;
    } finally {
      _isBusyAction = false;
      notifyListeners();
    }
  }

  Future<FactoryDispatchRecord?> dispatchOrderFromGodown({
    required int salesOrderId,
    required int fromGodownId,
    int? customerId,
    String? customerName,
    int? transporterId,
    String? transporterName,
    String? lrNumber,
    String? vehicleNo,
    double discountPct = 0,
    double packingCharge = 0,
    double lorryCharge = 0,
    required List<Map<String, dynamic>> items,
  }) async {
    _isBusyAction = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final raw = await _orderRepo.createOrderDispatch({
        'destinationType': 'TRANSPORTER',
        'salesOrderId': salesOrderId,
        'fromGodownId': fromGodownId,
        'customerId': ?customerId,
        'customerName': ?customerName,
        'transporterId': ?transporterId,
        'transporterName': ?transporterName,
        if (lrNumber != null && lrNumber.trim().isNotEmpty) 'lrNumber': lrNumber.trim(),
        if (vehicleNo != null && vehicleNo.trim().isNotEmpty) 'vehicleNo': vehicleNo.trim(),
        'discountPct': discountPct,
        'packingCharge': packingCharge,
        'lorryCharge': lorryCharge,
        'items': items,
      });
      final record = FactoryDispatchRecord.fromJson(raw);
      _successMessage =
          'Dispatched ${record.totalCartons} cases (${record.displayEstimateNo} / ${record.challanNo}).';
      await fetchOrders();
      return record;
    } catch (e) {
      _errorMessage = 'Error dispatching from godown: $e';
      return null;
    } finally {
      _isBusyAction = false;
      notifyListeners();
    }
  }

  void clearMessages() {
    _errorMessage = null;
    _successMessage = null;
    notifyListeners();
  }

  void reset() {
    _activeTab = 'PENDING';
    _orders = const [];
    _errorMessage = null;
    _successMessage = null;
    notifyListeners();
  }
}

