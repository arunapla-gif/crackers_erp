import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:crackers_erp/data/models/api_exceptions.dart';
import 'package:crackers_erp/data/repositories/inventory_repository.dart';
import 'package:crackers_erp/data/repositories/master_repository.dart';
import 'package:crackers_erp/domain/models/godown.dart';
import 'package:crackers_erp/domain/models/json_helpers.dart';
import 'package:crackers_erp/domain/models/product.dart';
import 'package:crackers_erp/domain/models/purchase.dart';
import 'package:crackers_erp/domain/models/vehicle.dart';

class TransferLineDraft {
  TransferLineDraft({
    required this.localId,
    this.fromGodownId,
    this.fromGodownName = '',
    this.toGodownId,
    this.toGodownName = '',
    this.productId,
    this.productCode = '',
    this.productName = '',
    this.packs = 1,
    this.looseQty = 0,
    this.qtyPerPack = 1,
    this.packUnit = 'Pack',
    this.baseUnit = 'Qty',
    this.isBundledRm = false,
    this.qty = 1,
    this.rate = 0,
    this.value = 0,
  });

  final int localId;
  int? fromGodownId;
  String fromGodownName;
  int? toGodownId;
  String toGodownName;
  int? productId;
  String productCode;
  String productName;
  int packs;
  int looseQty;
  int qtyPerPack;
  String packUnit;
  String baseUnit;
  bool isBundledRm;
  int qty;
  double rate;
  double value;

  void recalculateFromPackLoose() {
    final safePacks = packs < 0 ? 0 : packs;
    final safePerPack = qtyPerPack < 1 ? 1 : qtyPerPack;
    if (isBundledRm && safePerPack > 1) {
      final safeLoose = looseQty < 0 ? 0 : looseQty;
      qty = (safePacks * safePerPack) + safeLoose;
    } else {
      looseQty = 0;
      qty = safePacks;
    }
    recalculateValue();
  }

  void syncPacksFromQty() {
    final safeQty = qty < 0 ? 0 : qty;
    final safePerPack = qtyPerPack < 1 ? 1 : qtyPerPack;
    if (isBundledRm && safePerPack > 1) {
      packs = safeQty ~/ safePerPack;
      looseQty = safeQty % safePerPack;
    } else {
      packs = safeQty;
      looseQty = 0;
    }
  }

  String formatBreakdown(int amount) {
    final unitLabel = baseUnit.trim().isNotEmpty ? baseUnit.trim() : 'Qty';
    if (!isBundledRm || qtyPerPack <= 1) {
      return '$amount $unitLabel';
    }
    if (amount <= 0) {
      return '0 $unitLabel';
    }
    final b = amount ~/ qtyPerPack;
    final l = amount % qtyPerPack;
    final pLabel = packUnit.trim().isNotEmpty ? packUnit.trim() : 'Pack';
    if (b > 0 && l > 0) {
      return '$amount $unitLabel ($b $pLabel + $l Loose)';
    }
    if (b > 0) {
      return '$amount $unitLabel ($b $pLabel)';
    }
    return '$amount $unitLabel ($l Loose)';
  }

  void recalculateValue() {
    value = double.parse((qty * rate).toStringAsFixed(2));
  }

  Map<String, dynamic> toPayload() {
    return {
      'fromGodownId': fromGodownId,
      'toGodownId': toGodownId,
      'productId': productId,
      'product': productName.trim(),
      'qty': qty,
      'rate': rate,
      'value': value,
    };
  }
}

class TransferViewModel extends ChangeNotifier {
  TransferViewModel({
    required InventoryRepository inventoryRepository,
    required MasterRepository masterRepository,
  }) : _inventoryRepository = inventoryRepository,
       _masterRepository = masterRepository;

  final InventoryRepository _inventoryRepository;
  final MasterRepository _masterRepository;

  List<Product> _products = const [];
  List<Godown> _godowns = const [];
  List<Vehicle> _vehicles = const [];
  List<StockLedgerEntry> _stockLedger = const [];

  String _transferNumber = _generateNumber();
  DateTime _date = DateTime.now();
  Vehicle? _selectedVehicle;
  String _driverName = '';
  String _remarks = '';
  double _freightCharge = 0.0;
  double _unloadingCharge = 0.0;

  int _nextLocalId = 1;
  late List<TransferLineDraft> _rows = [_createDefaultRow()];

  bool _isLoading = false;
  bool _isSaving = false;
  String? _errorMessage;
  String? _statusMessage;
  bool _disposed = false;

  List<Product> get products => _products;
  List<Godown> get godowns => _godowns;
  List<Vehicle> get vehicles => _vehicles;
  List<StockLedgerEntry> get stockLedger => _stockLedger;

  String get transferNumber => _transferNumber;
  DateTime get date => _date;
  String get isoDate => toIsoCalendarDate(_date);
  Vehicle? get selectedVehicle => _selectedVehicle;
  String get driverName => _driverName;
  String get remarks => _remarks;
  double get freightCharge => _freightCharge;
  double get unloadingCharge => _unloadingCharge;
  double get totalExtraFreight =>
      double.parse((_freightCharge + _unloadingCharge).toStringAsFixed(2));
  double get totalLandedValue =>
      double.parse((totalValue + totalExtraFreight).toStringAsFixed(2));
  List<VehicleDriver> get availableDrivers =>
      _selectedVehicle?.drivers ?? const [];
  List<TransferLineDraft> get rows => List.unmodifiable(_rows);

  bool get isLoading => _isLoading;
  bool get isSaving => _isSaving;
  String? get errorMessage => _errorMessage;
  String? get statusMessage => _statusMessage;

  int get totalQty => _rows.fold(0, (sum, r) => sum + r.qty);
  double get totalValue => _rows.fold(0.0, (sum, r) => sum + r.value);

  static String _generateNumber() {
    final millis = DateTime.now().millisecondsSinceEpoch.toString();
    return 'TRF-${millis.substring(millis.length - 4)}';
  }

  TransferLineDraft _createDefaultRow() {
    return TransferLineDraft(localId: _nextLocalId++);
  }

  StockLedgerEntry? sourceStockForRow(TransferLineDraft row) {
    if (row.fromGodownId == null || row.productName.trim().isEmpty) {
      return null;
    }
    final lowerName = row.productName.trim().toLowerCase();
    for (final s in _stockLedger) {
      if (s.godownId == row.fromGodownId &&
          (row.productId != null && s.productId == row.productId ||
              s.product.trim().toLowerCase() == lowerName)) {
        return s;
      }
    }
    return null;
  }

  int stockQtyInGodown(int godownId, Product product) {
    final lowerName = product.name.trim().toLowerCase();
    for (final s in _stockLedger) {
      if (s.godownId == godownId &&
          (s.productId == product.id ||
              s.product.trim().toLowerCase() == lowerName)) {
        return s.qty;
      }
    }
    return 0;
  }

  int availableQtyForRow(TransferLineDraft row) =>
      sourceStockForRow(row)?.qty ?? 0;

  int otherRowsCommittedQty(TransferLineDraft row) {
    if (row.fromGodownId == null || row.productName.trim().isEmpty) {
      return 0;
    }
    final lowerName = row.productName.trim().toLowerCase();
    int total = 0;
    for (final other in _rows) {
      if (other.localId == row.localId) continue;
      if (other.fromGodownId == row.fromGodownId &&
          other.productName.trim().toLowerCase() == lowerName) {
        total += math.max(0, other.qty);
      }
    }
    return total;
  }

  int effectiveAvailableForRow(TransferLineDraft row) =>
      math.max(0, availableQtyForRow(row) - otherRowsCommittedQty(row));

  List<Product> selectableProductsForRow(TransferLineDraft row) {
    final nonWip = _products.where((p) => !p.isWip && p.isActive).toList();
    final fromId = row.fromGodownId;
    if (fromId == null) {
      return nonWip;
    }
    return nonWip.where((p) {
      final isSelected =
          (row.productId != null && p.id == row.productId) ||
          p.name.trim().toLowerCase() == row.productName.trim().toLowerCase();
      if (isSelected) return true;
      return stockQtyInGodown(fromId, p) > 0;
    }).toList();
  }

  Future<void> loadAll() async {
    _isLoading = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final results = await Future.wait<dynamic>([
        _masterRepository.fetchProducts(),
        _masterRepository.fetchGodowns(),
        _masterRepository.fetchVehicles(),
        _inventoryRepository.fetchStockLedger(),
      ]);
      _products = results[0] as List<Product>;
      _godowns = (results[1] as List<Godown>).where((g) => g.isActive).toList();
      _vehicles = results[2] as List<Vehicle>;
      _stockLedger = results[3] as List<StockLedgerEntry>;
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (_) {
      _errorMessage = 'Failed to load stock transfer resources.';
    } finally {
      _isLoading = false;
      _safeNotify();
    }
  }

  void setDate(DateTime value) {
    _date = DateTime(value.year, value.month, value.day);
    _safeNotify();
  }

  void selectVehicle(Vehicle? vehicle) {
    _selectedVehicle = vehicle;
    final drivers = vehicle?.drivers ?? const <VehicleDriver>[];
    if (!drivers.any((d) => d.name == _driverName)) {
      _driverName = drivers.length == 1 ? drivers.first.name : '';
    }
    _safeNotify();
  }

  void setDriverName(String value) {
    _driverName = value;
    _safeNotify();
  }

  void setRemarks(String value) {
    _remarks = value;
    _safeNotify();
  }

  void setFreightCharge(double value) {
    _freightCharge = value < 0 ? 0 : value;
    _safeNotify();
  }

  void setUnloadingCharge(double value) {
    _unloadingCharge = value < 0 ? 0 : value;
    _safeNotify();
  }

  void addRow() {
    _rows.add(_createDefaultRow());
    _safeNotify();
  }

  void removeRow(int localId) {
    _rows.removeWhere((r) => r.localId == localId);
    if (_rows.isEmpty) {
      _rows.add(_createDefaultRow());
    }
    _safeNotify();
  }

  void selectFromGodown(int localId, Godown godown) {
    final row = _findRow(localId);
    if (row == null) return;
    row.fromGodownId = godown.id;
    row.fromGodownName = godown.name;
    _syncRowStockRate(row);
    _safeNotify();
  }

  void selectToGodown(int localId, Godown godown) {
    final row = _findRow(localId);
    if (row == null) return;
    row.toGodownId = godown.id;
    row.toGodownName = godown.name;
    _safeNotify();
  }

  void selectProduct(int localId, Product product) {
    final row = _findRow(localId);
    if (row == null) return;
    row.productId = product.id;
    row.productCode = product.code;
    row.productName = product.name;
    row.isBundledRm = product.isBundledRm;
    row.qtyPerPack = product.isBundledRm ? product.unitQty : 1;
    row.packUnit = product.effectivePackUnit;
    row.baseUnit = product.effectiveBaseUnit;

    if (row.isBundledRm) {
      final avail = effectiveAvailableForRow(row);
      if (avail > 0 && avail < row.qtyPerPack) {
        row.packs = 0;
        row.looseQty = avail;
      } else {
        row.packs = 1;
        row.looseQty = 0;
      }
      row.recalculateFromPackLoose();
    } else {
      if (row.qty <= 0) row.qty = 1;
      row.syncPacksFromQty();
    }

    _syncRowStockRate(row);
    _safeNotify();
  }

  void updateRowPackLoose(int localId, {int? packs, int? looseQty}) {
    final row = _findRow(localId);
    if (row == null) return;
    if (packs != null) row.packs = packs < 0 ? 0 : packs;
    if (looseQty != null) row.looseQty = looseQty < 0 ? 0 : looseQty;
    row.recalculateFromPackLoose();
    _safeNotify();
  }

  void updateRowQty(int localId, int qty) {
    final row = _findRow(localId);
    if (row == null) return;
    row.qty = qty < 0 ? 0 : qty;
    row.syncPacksFromQty();
    row.recalculateValue();
    _safeNotify();
  }

  void transferAllForRow(int localId) {
    final row = _findRow(localId);
    if (row == null) return;
    final avail = effectiveAvailableForRow(row);
    if (avail <= 0) return;
    updateRowQty(localId, avail);
  }

  void _syncRowStockRate(TransferLineDraft row) {
    final stock = sourceStockForRow(row);
    if (stock != null) {
      row.rate = stock.avgRate;
    } else {
      row.rate = 0;
    }
    row.recalculateValue();
  }

  Future<bool> saveTransfer() async {
    if (_selectedVehicle == null) {
      _errorMessage = 'Please select a vehicle.';
      _safeNotify();
      return false;
    }

    final cumulativeBySourceAndProduct = <String, int>{};

    for (final row in _rows) {
      if (row.fromGodownId == null || row.toGodownId == null) {
        _errorMessage =
            'Select both From and To Godowns for ${row.productName.isEmpty ? 'every line' : row.productName}.';
        _safeNotify();
        return false;
      }
      if (row.fromGodownId == row.toGodownId) {
        _errorMessage =
            'Source and Destination godowns cannot be the same for ${row.productName}.';
        _safeNotify();
        return false;
      }
      if (row.productName.trim().isEmpty || row.qty <= 0) {
        _errorMessage = 'Enter a valid product and positive quantity.';
        _safeNotify();
        return false;
      }
      final key =
          '${row.fromGodownId}::${row.productName.trim().toLowerCase()}';
      final cumulativeQty = (cumulativeBySourceAndProduct[key] ?? 0) + row.qty;
      cumulativeBySourceAndProduct[key] = cumulativeQty;

      final available = availableQtyForRow(row);
      if (available < cumulativeQty) {
        _errorMessage =
            'Insufficient stock for ${row.productName} in ${row.fromGodownName}. Available: ${row.formatBreakdown(available)}.';
        _safeNotify();
        return false;
      }
    }

    _isSaving = true;
    _errorMessage = null;
    _statusMessage = null;
    _safeNotify();

    final savedNum = _transferNumber;

    try {
      final saved = await _inventoryRepository.saveTransfer({
        'number': _transferNumber,
        'date': isoDate,
        'vehicleId': _selectedVehicle!.id,
        'driverName': _driverName.trim(),
        'remarks': _remarks.trim(),
        'freightCharge': double.parse(_freightCharge.toStringAsFixed(2)),
        'unloadingCharge': double.parse(_unloadingCharge.toStringAsFixed(2)),
        'qty': totalQty,
        'items': _rows.map((r) => r.toPayload()).toList(),
      });

      final finalNumber = saved.number.isNotEmpty ? saved.number : savedNum;
      _transferNumber = _generateNumber();
      _remarks = '';
      _freightCharge = 0.0;
      _unloadingCharge = 0.0;
      _rows = [_createDefaultRow()];
      _stockLedger = await _inventoryRepository.fetchStockLedger();
      _statusMessage = 'Transfer $finalNumber completed! Stock ledger updated.';
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (_) {
      _errorMessage = 'Failed to complete stock transfer.';
      return false;
    } finally {
      _isSaving = false;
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
    _products = const [];
    _godowns = const [];
    _vehicles = const [];
    _stockLedger = const [];
    _transferNumber = _generateNumber();
    _date = DateTime.now();
    _selectedVehicle = null;
    _driverName = '';
    _remarks = '';
    _freightCharge = 0.0;
    _unloadingCharge = 0.0;
    _rows = [_createDefaultRow()];
    _isLoading = false;
    _isSaving = false;
    _errorMessage = null;
    _statusMessage = null;
    _safeNotify();
  }

  TransferLineDraft? _findRow(int localId) {
    for (final r in _rows) {
      if (r.localId == localId) return r;
    }
    return null;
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

