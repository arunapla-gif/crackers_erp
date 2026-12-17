import 'package:flutter/foundation.dart';

import 'package:crackers_erp/data/models/api_exceptions.dart';
import 'package:crackers_erp/data/repositories/inventory_repository.dart';
import 'package:crackers_erp/data/repositories/master_repository.dart';
import 'package:crackers_erp/domain/models/product.dart';
import 'package:crackers_erp/domain/models/purchase.dart';

enum InventoryHistoryTab { purchases, transfers }

class InventoryHistoryViewModel extends ChangeNotifier {
  InventoryHistoryViewModel({
    required InventoryRepository inventoryRepository,
    MasterRepository? masterRepository,
  }) : _inventoryRepository = inventoryRepository,
       _masterRepository = masterRepository;

  final InventoryRepository _inventoryRepository;
  final MasterRepository? _masterRepository;

  InventoryHistoryTab _activeTab = InventoryHistoryTab.purchases;
  String _searchQuery = '';
  List<PurchaseRecord> _purchases = const [];
  List<StockTransferRecord> _transfers = const [];
  List<Product> _products = const [];

  bool _isLoading = false;
  int? _reversingTransferId;
  String? _errorMessage;
  String? _statusMessage;
  bool _disposed = false;

  InventoryHistoryTab get activeTab => _activeTab;
  String get searchQuery => _searchQuery;
  List<PurchaseRecord> get purchases => _purchases;
  List<StockTransferRecord> get transfers => _transfers;
  List<Product> get products => _products;
  bool get isLoading => _isLoading;
  int? get reversingTransferId => _reversingTransferId;
  String? get errorMessage => _errorMessage;
  String? get statusMessage => _statusMessage;

  Product? findProduct({int? productId, required String productName}) {
    final lowerName = productName.trim().toLowerCase();
    for (final p in _products) {
      if ((productId != null && p.id == productId) ||
          p.name.trim().toLowerCase() == lowerName) {
        return p;
      }
    }
    return null;
  }

  String formatPurchaseItemQty(PurchaseItemEntry item) {
    final prod = findProduct(productId: item.productId, productName: item.product);
    return item.formatQtyWithBreakdown(unitQty: prod?.unitQty);
  }

  String formatTransferItemQty(StockTransferItemRecord item) {
    final prod = findProduct(productId: item.productId, productName: item.product);
    if (prod != null) {
      return prod.formatPackBreakdown(item.qty);
    }
    return '${item.qty} Qty';
  }

  List<PurchaseRecord> get filteredPurchases {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return _purchases;
    return _purchases.where((p) {
      return p.number.toLowerCase().contains(q) ||
          p.supplier.toLowerCase().contains(q) ||
          p.billNo.toLowerCase().contains(q);
    }).toList();
  }

  List<StockTransferRecord> get filteredTransfers {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return _transfers;
    return _transfers.where((t) {
      return t.number.toLowerCase().contains(q) ||
          (t.driverName ?? '').toLowerCase().contains(q) ||
          (t.vehicle?.no ?? '').toLowerCase().contains(q);
    }).toList();
  }

  Future<void> loadAll() async {
    _isLoading = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final futures = <Future<dynamic>>[
        _inventoryRepository.fetchPurchaseHistory(),
        _inventoryRepository.fetchTransferHistory(),
        if (_masterRepository != null) _masterRepository.fetchProducts(),
      ];
      final results = await Future.wait<dynamic>(futures);
      _purchases = results[0] as List<PurchaseRecord>;
      _transfers = results[1] as List<StockTransferRecord>;
      if (results.length > 2) {
        _products = results[2] as List<Product>;
      }
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (_) {
      _errorMessage = 'Failed to load inventory history.';
    } finally {
      _isLoading = false;
      _safeNotify();
    }
  }

  void setTab(InventoryHistoryTab tab) {
    if (_activeTab == tab) return;
    _activeTab = tab;
    _searchQuery = '';
    _safeNotify();
  }

  void setSearchQuery(String query) {
    _searchQuery = query;
    _safeNotify();
  }

  Future<bool> reverseTransfer(StockTransferRecord transfer) async {
    _reversingTransferId = transfer.id;
    _errorMessage = null;
    _statusMessage = null;
    _safeNotify();

    try {
      await _inventoryRepository.reverseTransfer(transfer.id);
      _transfers = await _inventoryRepository.fetchTransferHistory();
      _statusMessage =
          'Reversed transfer ${transfer.number}. Stock restored to source godown.';
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (_) {
      _errorMessage = 'Failed to reverse stock transfer.';
      return false;
    } finally {
      _reversingTransferId = null;
      _safeNotify();
    }
  }

  void clearMessages() {
    if (_errorMessage != null || _statusMessage != null) {
      _errorMessage = null;
      _statusMessage = null;
      _safeNotify();
    }
  }

  void reset() {
    _activeTab = InventoryHistoryTab.purchases;
    _searchQuery = '';
    _purchases = const [];
    _transfers = const [];
    _products = const [];
    _isLoading = false;
    _reversingTransferId = null;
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

