import '../../domain/models/customer_ledger.dart';
import '../../domain/models/factory_order.dart';
import '../../domain/models/sales_order.dart';
import '../services/api_client.dart';

class SalesOrderRepository {
  SalesOrderRepository({required ApiClient apiClient}) : _apiClient = apiClient;

  final ApiClient _apiClient;

  Future<RepDashboardStats> fetchRepDashboard() async {
    final raw = await _apiClient.getRepDashboard();
    return RepDashboardStats.fromJson(raw);
  }

  Future<List<SalesOrder>> fetchProformaOrders() async {
    final raw = await _apiClient.getProformaSalesOrders();
    return raw
        .whereType<Map<String, dynamic>>()
        .map(SalesOrder.fromJson)
        .toList();
  }

  Future<List<SalesOrder>> fetchMyOrders({String? status}) async {
    final raw = await _apiClient.getMySalesOrders(status: status);
    return raw
        .whereType<Map<String, dynamic>>()
        .map(SalesOrder.fromJson)
        .toList();
  }

  Future<List<SalesOrder>> fetchPendingOrders() async {
    final raw = await _apiClient.getPendingSalesOrders();
    return raw
        .whereType<Map<String, dynamic>>()
        .map(SalesOrder.fromJson)
        .toList();
  }

  Future<List<SalesOrder>> fetchApprovedOrders({bool factoryView = false}) async {
    final raw = await _apiClient.getApprovedSalesOrders(factoryView: factoryView);
    return raw
        .whereType<Map<String, dynamic>>()
        .map(SalesOrder.fromJson)
        .toList();
  }

  Future<FactoryOrder> fetchFactoryViewOrder(int id) async {
    final raw = await _apiClient.getSalesOrderFactoryView(id);
    return FactoryOrder.fromJson(raw);
  }

  Future<SalesOrder> createSalesOrder({
    int? id,
    int? customerId,
    SalesOrderLeadCustomer? newCustomerData,
    String status = 'PENDING',
    required double subtotal,
    double discountPct = 0,
    double discountAmt = 0,
    double packingCharge = 0,
    double? netTotal,
    String? notes,
    required List<SalesOrderItem> items,
  }) async {
    final payload = <String, dynamic>{
      'id': ?id,
      'customerId': customerId,
      'newCustomerData': newCustomerData?.toJson(),
      'status': status,
      'subtotal': subtotal,
      'discountPct': discountPct,
      'discountAmt': discountAmt,
      'packingCharge': packingCharge,
      'netTotal': netTotal ?? (subtotal - discountAmt + packingCharge),
      if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
      'items': items.map((i) => i.toPayload()).toList(),
    };
    final raw = await _apiClient.createSalesOrder(payload);
    return SalesOrder.fromJson(raw);
  }

  Future<SalesOrder> confirmProformaOrder(int id) async {
    final raw = await _apiClient.confirmSalesOrder(id);
    return SalesOrder.fromJson(raw);
  }

  Future<OrderFulfillmentOverview> fetchOrderFulfillment(int id) async {
    final raw = await _apiClient.getSalesOrderFulfillment(id);
    return OrderFulfillmentOverview.fromJson(raw);
  }

  Future<SalesOrder> sendOrderToFactory(int id) async {
    final raw = await _apiClient.sendSalesOrderToFactory(id);
    return SalesOrder.fromJson(raw);
  }

  Future<Map<String, dynamic>> createOrderDispatch(Map<String, dynamic> payload) {
    return _apiClient.createFactoryDispatch(payload);
  }

  Future<CustomerLedgerOverview> fetchCustomerLedger() async {
    final raw = await _apiClient.getCustomerLedger();
    return CustomerLedgerOverview.fromJson(raw);
  }

  Future<CustomerLedgerDetail> fetchCustomerLedgerDetail(int customerId) async {
    final raw = await _apiClient.getCustomerLedgerDetail(customerId);
    return CustomerLedgerDetail.fromJson(raw);
  }

  Future<CustomerPaymentRecord> recordCustomerPayment(
    Map<String, dynamic> payload,
  ) async {
    final raw = await _apiClient.createCustomerPayment(payload);
    return CustomerPaymentRecord.fromJson(raw);
  }

  Future<void> deleteCustomerPayment(int id) {
    return _apiClient.deleteCustomerPayment(id);
  }

  Future<Map<String, dynamic>> fetchTransLedger() {
    return _apiClient.getTransLedger();
  }

  Future<Map<String, dynamic>> approveCustomer(int orderId) {
    return _apiClient.approveSalesOrderCustomer(orderId);
  }

  Future<SalesOrder> linkCustomerToOrder(int orderId, int customerId) async {
    final raw = await _apiClient.linkCustomerToOrder(orderId, customerId);
    final inner = raw['order'];
    if (inner is Map<String, dynamic>) {
      return SalesOrder.fromJson(inner);
    }
    return SalesOrder.fromJson(raw);
  }

  Future<SalesOrder> updateOrderStatus(int orderId, String status) async {
    final raw = await _apiClient.updateSalesOrderStatus(orderId, status);
    return SalesOrder.fromJson(raw);
  }
}

