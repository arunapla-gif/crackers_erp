import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:crackers_erp/data/models/api_exceptions.dart';
import 'package:crackers_erp/data/repositories/inventory_repository.dart';
import 'package:crackers_erp/data/repositories/master_repository.dart';
import 'package:crackers_erp/domain/models/trip_preview.dart';
import 'package:crackers_erp/domain/models/godown.dart';
import 'package:crackers_erp/domain/models/json_helpers.dart';
import 'package:crackers_erp/domain/models/product.dart';
import 'package:crackers_erp/domain/models/purchase.dart';
import 'package:crackers_erp/domain/models/supplier.dart';
import 'package:crackers_erp/domain/models/vehicle.dart';

class LastPurchaseRateHint {
  const LastPurchaseRateHint({
    required this.rate,
    required this.supplier,
    required this.date,
    required this.sameSupplier,
  });

  final double rate;
  final String supplier;
  final DateTime date;
  final bool sameSupplier;
}

class PurchaseLineDraft {
  PurchaseLineDraft({
    required this.localId,
    this.godownId,
    this.godownName = '',
    this.productId,
    this.productCode = '',
    this.productName = '',
    this.packs = 1,
    this.looseQty = 0,
    this.qtyPerPack = 1,
    this.packUnit = 'Pack',
    this.pricingUnit = 'Kg',
    this.qty = 1,
    this.rate = 0,
    this.amount = 0,
    this.discount = 0,
    this.taxRate = 18,
    this.taxAmt = 0,
    this.netAmt = 0,
  });

  final int localId;
  int? godownId;
  String godownName;
  int? productId;
  String productCode;
  String productName;
  num packs;
  num looseQty;
  int qtyPerPack;
  String packUnit;
  String pricingUnit;
  num qty;
  double rate;
  double amount;
  double discount;
  double taxRate;
  double taxAmt;
  double netAmt;

  bool get isBundled => qtyPerPack > 1;

  void recalculate() {
    final safePacks = packs < 0 ? 0 : packs;
    final safePerPack = qtyPerPack < 1 ? 1 : qtyPerPack;
    final safeLoose = (safePerPack > 1 && looseQty > 0) ? looseQty : 0;
    qty = roundQty((safePacks * safePerPack) + safeLoose);
    amount = double.parse((qty * rate).toStringAsFixed(2));
    final taxable = math.max(0.0, amount - discount);
    taxAmt = double.parse((taxable * taxRate / 100.0).toStringAsFixed(2));
    netAmt = double.parse((taxable + taxAmt).toStringAsFixed(2));
  }

  Map<String, dynamic> toPayload() {
    return {
      'godownId': godownId,
      'productId': productId,
      'product': productName.trim(),
      'packs': packs.floor(),
      'looseQty': isBundled ? looseQty : 0,
      'qtyPerPack': qtyPerPack,
      'pack_unit': packUnit,
      'pricing_unit': pricingUnit,
      'qty': qty,
      'rate': rate,
      'amount': amount,
      'discount': discount,
      'tax_rate': taxRate,
      'tax_amt': taxAmt,
      'net_amount': netAmt,
    };
  }
}

class PurchaseViewModel extends ChangeNotifier {
  PurchaseViewModel({
    required InventoryRepository inventoryRepository,
    required MasterRepository masterRepository,
  }) : _inventoryRepository = inventoryRepository,
       _masterRepository = masterRepository;

  static const String companyState = 'Tamil Nadu';

  final InventoryRepository _inventoryRepository;
  final MasterRepository _masterRepository;

  List<Product> _rawMaterials = const [];
  List<Godown> _godowns = const [];
  List<Supplier> _suppliers = const [];
  List<Vehicle> _vehicles = const [];
  List<PurchaseRecord> _history = const [];
  List<InwardTripRecord> _inwardTrips = const [];

  int? _editingId;
  String _purchaseNumber = _generateNumber();
  DateTime _date = DateTime.now();
  String _supplierName = '';
  String _supplierAddress = '';
  String _supplierState = companyState;
  String _billNo = '';
  double _roundOff = 0.0;
  int? _companyProfileId;
  String? _itcPoolTag;
  int? _defaultGodownId;
  int? _lastSavedPurchaseId;

  int _nextLocalRowId = 1;
  late List<PurchaseLineDraft> _rows = [_createDefaultRow()];

  // Inward Trip / Freight state
  DateTime _tripDate = DateTime.now();
  Vehicle? _selectedTripVehicle;
  String _customVehicleLabel = '';
  String _tripDriverName = '';
  double _vehicleRent = 0.0;
  double _unloadingCharge = 0.0;
  String _tripRemarks = '';
  final Set<int> _selectedTripPurchaseIds = <int>{};
  final Set<int> _selectedTripTransferIds = <int>{};
  List<StockTransferRecord> _transfers = const [];
  bool _isSavingTrip = false;
  InwardTripPreview? _tripPreview;
  bool _tripPreviewFailed = false;
  int _tripPreviewRequest = 0;
  int? _reversingTripId;

  bool _isLoading = false;
  bool _isSaving = false;
  int? _togglingPurchaseId;
  String _historySearchQuery = '';
  int? _historyCompanyFilterId;
  String? _errorMessage;
  String? _statusMessage;
  bool _disposed = false;

  List<Product> get rawMaterials => _rawMaterials;
  List<Godown> get godowns => _godowns;
  List<Supplier> get suppliers => _suppliers;
  List<Vehicle> get vehicles => _vehicles;
  List<PurchaseRecord> get history => _history;
  List<InwardTripRecord> get inwardTrips => _inwardTrips;
  String get historySearchQuery => _historySearchQuery;
  int? get historyCompanyFilterId => _historyCompanyFilterId;

  void setHistoryCompanyFilter(int? companyId) {
    if (_historyCompanyFilterId == companyId) return;
    _historyCompanyFilterId = companyId;
    _safeNotify();
  }

  DateTime get tripDate => _tripDate;
  String get tripIsoDate => toIsoCalendarDate(_tripDate);
  Vehicle? get selectedTripVehicle => _selectedTripVehicle;
  String get customVehicleLabel => _customVehicleLabel;
  String get tripDriverName => _tripDriverName;
  double get vehicleRent => _vehicleRent;
  double get unloadingCharge => _unloadingCharge;
  double get totalTripCharge =>
      double.parse((_vehicleRent + _unloadingCharge).toStringAsFixed(2));
  String get tripRemarks => _tripRemarks;
  Set<int> get selectedTripPurchaseIds =>
      Set.unmodifiable(_selectedTripPurchaseIds);
  Set<int> get selectedTripTransferIds =>
      Set.unmodifiable(_selectedTripTransferIds);
  bool get isSavingTrip => _isSavingTrip;
  InwardTripPreview? get tripPreview => _tripPreview;
  bool get tripPreviewFailed => _tripPreviewFailed;
  int? get reversingTripId => _reversingTripId;
  List<VehicleDriver> get tripDrivers =>
      _selectedTripVehicle?.drivers ?? const [];

  List<PurchaseRecord> get unlinkedActivePurchases =>
      _history.where((p) => p.isActive && !p.isLinkedToTrip).toList();

  List<StockTransferRecord> get unlinkedTransfers =>
      _transfers.where((t) => !t.isLinkedToTrip).toList();

  double get selectedTripBillsNetTotal {
    double sum = 0;
    for (final p in unlinkedActivePurchases) {
      if (_selectedTripPurchaseIds.contains(p.id)) {
        sum += (p.subtotal - p.discount);
      }
    }
    return sum;
  }

  double get selectedTripTransfersTotalValue {
    double sum = 0;
    for (final t in unlinkedTransfers) {
      if (_selectedTripTransferIds.contains(t.id)) {
        sum += t.totalValue;
      }
    }
    return sum;
  }

  double get combinedSelectedLoadValue =>
      selectedTripBillsNetTotal + selectedTripTransfersTotalValue;

  LastPurchaseRateHint? lastPurchaseRateFor(Product product) {
    final cleanSup = _supplierName.trim().toLowerCase();
    final cleanProd = product.name.trim().toLowerCase();
    LastPurchaseRateHint? fallbackAny;

    for (final p in _history) {
      if (!p.isActive) continue;
      for (final item in p.items) {
        final match =
            (item.productId != null && item.productId == product.id) ||
            item.product.trim().toLowerCase() == cleanProd;
        if (!match) continue;

        final sameSup =
            cleanSup.isNotEmpty && p.supplier.trim().toLowerCase() == cleanSup;
        if (sameSup) {
          return LastPurchaseRateHint(
            rate: item.rate,
            supplier: p.supplier,
            date: p.date,
            sameSupplier: true,
          );
        }
        fallbackAny ??= LastPurchaseRateHint(
          rate: item.rate,
          supplier: p.supplier,
          date: p.date,
          sameSupplier: false,
        );
      }
    }
    return fallbackAny;
  }

  List<PurchaseRecord> get filteredHistory {
    final q = _historySearchQuery.trim().toLowerCase();
    return _history.where((p) {
      if (_historyCompanyFilterId != null &&
          p.companyProfileId != _historyCompanyFilterId) {
        return false;
      }
      if (q.isEmpty) return true;
      return p.number.toLowerCase().contains(q) ||
          p.supplier.toLowerCase().contains(q) ||
          p.billNo.toLowerCase().contains(q);
    }).toList();
  }

  PurchaseRecord? get duplicateBillMatch {
    final sup = _supplierName.trim().toLowerCase();
    final bill = _billNo.trim().toLowerCase();
    if (sup.isEmpty || bill.isEmpty) return null;
    for (final p in _history) {
      if (!p.isActive || p.id == _editingId) continue;
      if (p.supplier.trim().toLowerCase() == sup &&
          p.billNo.trim().toLowerCase() == bill) {
        return p;
      }
    }
    return null;
  }

  int? get editingId => _editingId;
  bool get isEditing => _editingId != null;
  String get purchaseNumber => _purchaseNumber;
  DateTime get date => _date;
  String get isoDate => toIsoCalendarDate(_date);
  String get supplierName => _supplierName;
  String get supplierAddress => _supplierAddress;
  String get supplierState => _supplierState;

  Supplier? get selectedSupplier {
    final clean = _supplierName.trim().toLowerCase();
    if (clean.isEmpty) return null;
    for (final s in _suppliers) {
      if (s.name.trim().toLowerCase() == clean) return s;
    }
    return null;
  }
  String get billNo => _billNo;
  double get roundOff => _roundOff;
  int? get companyProfileId => _companyProfileId;
  String? get itcPoolTag => _itcPoolTag;
  int? get defaultGodownId => _defaultGodownId;
  int? get lastSavedPurchaseId => _lastSavedPurchaseId;
  List<PurchaseLineDraft> get rows => List.unmodifiable(_rows);

  bool get isLoading => _isLoading;
  bool get isSaving => _isSaving;
  int? get togglingPurchaseId => _togglingPurchaseId;
  String? get errorMessage => _errorMessage;
  String? get statusMessage => _statusMessage;

  num get totalQty =>
      roundQty(_rows.fold<num>(0, (sum, r) => sum + r.qty));
  double get subtotal => _rows.fold(0.0, (sum, r) => sum + r.amount);
  double get totalDiscount => _rows.fold(0.0, (sum, r) => sum + r.discount);
  double get totalTax => _rows.fold(0.0, (sum, r) => sum + r.taxAmt);
  double get preRoundTotal => _rows.fold(0.0, (sum, r) => sum + r.netAmt);
  double get grandTotal =>
      double.parse((preRoundTotal + _roundOff).toStringAsFixed(2));

  bool get isIntraState =>
      _supplierState.trim().isEmpty ||
      _supplierState.trim().toLowerCase() == companyState.toLowerCase();

  double get cgst => isIntraState ? totalTax / 2.0 : 0.0;
  double get sgst => isIntraState ? totalTax / 2.0 : 0.0;
  double get igst => isIntraState ? 0.0 : totalTax;

  static String _generateNumber() {
    return 'Auto (Next PUR)';
  }

  String _nextSequentialPurchaseNumber() {
    if (_history.isEmpty) return 'Auto (Next PUR)';
    var maxId = 0;
    for (final p in _history) {
      if (p.id > maxId) maxId = p.id;
    }
    return 'PUR-${(maxId + 1).toString().padLeft(4, '0')}';
  }

  PurchaseLineDraft _createDefaultRow() {
    final row = PurchaseLineDraft(
      localId: _nextLocalRowId++,
      godownId: _defaultGodownId,
    );
    row.recalculate();
    return row;
  }

  Future<void> loadAll() async {
    _isLoading = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final results = await Future.wait<dynamic>([
        _masterRepository.fetchProducts(),
        _masterRepository.fetchGodowns(),
        _masterRepository.fetchSuppliers(),
        _inventoryRepository.fetchPurchaseHistory(),
        _masterRepository.fetchVehicles(),
        _inventoryRepository.fetchInwardTrips(),
        _inventoryRepository.fetchTransferHistory(),
      ]);

      final allProducts = results[0] as List<Product>;
      _rawMaterials = allProducts.where((p) => p.isRm).toList();
      _godowns = (results[1] as List<Godown>).where((g) => g.isActive).toList();
      _suppliers = results[2] as List<Supplier>;
      _history = results[3] as List<PurchaseRecord>;
      _vehicles = results[4] as List<Vehicle>;
      _inwardTrips = results[5] as List<InwardTripRecord>;
      _transfers = results[6] as List<StockTransferRecord>;
      if (!isEditing) {
        _purchaseNumber = _nextSequentialPurchaseNumber();
      }
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (_) {
      _errorMessage = 'Failed to load purchase entry data.';
    } finally {
      _isLoading = false;
      _safeNotify();
    }
  }

  void setDate(DateTime value) {
    _date = DateTime(value.year, value.month, value.day);
    _safeNotify();
  }

  void setBillNo(String value) {
    _billNo = value;
    _safeNotify();
  }

  void setRoundOff(double value) {
    _roundOff = value;
    _safeNotify();
  }

  void setCompanyProfileId(int? value) {
    _companyProfileId = value;
    if (value == 2) {
      _itcPoolTag = 'KE_RAW_CHEMICAL';
    } else if (value == 3) {
      _itcPoolTag = null;
    }
    _safeNotify();
  }

  void setItcPoolTag(String? value) {
    _itcPoolTag = value;
    _safeNotify();
  }

  void setDefaultGodown(int? godownId) {
    _defaultGodownId = godownId;
    if (godownId != null) {
      for (final r in _rows) {
        r.godownId = godownId;
      }
    }
    _safeNotify();
  }

  void autoRoundOffToNearestRupee() {
    final rounded = preRoundTotal.roundToDouble();
    _roundOff = double.parse((rounded - preRoundTotal).toStringAsFixed(2));
    _safeNotify();
  }

  void selectSupplier(Supplier supplier) {
    _supplierName = supplier.name;
    final opts = supplier.allDispatchAddresses;
    if (opts.isNotEmpty) {
      _supplierAddress = opts.first.address;
      _supplierState = opts.first.state.isNotEmpty
          ? opts.first.state
          : (supplier.state?.trim().isNotEmpty ?? false)
              ? supplier.state!.trim()
              : companyState;
    } else {
      _supplierAddress = '';
      final state = supplier.state?.trim() ?? '';
      _supplierState = state.isNotEmpty ? state : companyState;
    }
    _safeNotify();
  }

  void selectSupplierAddress(String address, {String? state}) {
    _supplierAddress = address;
    if (state != null && state.trim().isNotEmpty) {
      _supplierState = state.trim();
    }
    _safeNotify();
  }

  void setCustomSupplierName(String name) {
    _supplierName = name.trim();
    Supplier? matched;
    for (final s in _suppliers) {
      if (s.name.toLowerCase() == _supplierName.toLowerCase()) {
        matched = s;
        break;
      }
    }
    if (matched != null) {
      final opts = matched.allDispatchAddresses;
      _supplierAddress = opts.isNotEmpty ? opts.first.address : '';
    } else {
      _supplierAddress = '';
    }
    _supplierState = (matched?.state?.trim().isNotEmpty ?? false)
        ? matched!.state!.trim()
        : companyState;
    _safeNotify();
  }

  void addRow() {
    final row = _createDefaultRow();
    for (final existing in _rows.reversed) {
      if (existing.godownId != null && existing.godownId! > 0) {
        row.godownId = existing.godownId;
        row.godownName = existing.godownName;
        break;
      }
    }
    _rows.add(row);
    _safeNotify();
  }

  void setHistorySearchQuery(String query) {
    _historySearchQuery = query;
    _safeNotify();
  }

  void removeRow(int localId) {
    _rows.removeWhere((r) => r.localId == localId);
    if (_rows.isEmpty) {
      _rows.add(_createDefaultRow());
    }
    _safeNotify();
  }

  void selectRowGodown(int localId, Godown godown) {
    final row = _findRow(localId);
    if (row == null) return;
    row.godownId = godown.id;
    row.godownName = godown.name;
    _safeNotify();
  }

  void selectRowProduct(int localId, Product product) {
    final row = _findRow(localId);
    if (row == null) return;
    row.productId = product.id;
    row.productCode = product.code;
    row.productName = product.name;
    row.qtyPerPack = product.unitQty > 0 ? product.unitQty : 1;
    row.looseQty = 0;
    row.packUnit = (product.packUnit?.trim().isNotEmpty ?? false)
        ? product.packUnit!.trim()
        : 'Pack';
    row.pricingUnit = product.unit.trim().isNotEmpty ? product.unit.trim() : 'Kg';
    row.rate = product.rate;
    row.taxRate = product.tax;
    row.recalculate();
    _safeNotify();
  }

  void updateRowNumbers(
    int localId, {
    int? packs,
    num? looseQty,
    int? qtyPerPack,
    double? rate,
    double? discount,
    double? taxRate,
  }) {
    final row = _findRow(localId);
    if (row == null) return;
    if (packs != null) row.packs = packs < 0 ? 0 : packs;
    if (looseQty != null) row.looseQty = looseQty < 0 ? 0 : looseQty;
    if (qtyPerPack != null) row.qtyPerPack = qtyPerPack < 1 ? 1 : qtyPerPack;
    if (rate != null) row.rate = rate < 0 ? 0 : rate;
    if (discount != null) row.discount = discount < 0 ? 0 : discount;
    if (taxRate != null) row.taxRate = taxRate < 0 ? 0 : taxRate;
    row.recalculate();
    _safeNotify();
  }

  void updateRowTotalQty(int localId, num totalQty) {
    final row = _findRow(localId);
    if (row == null) return;
    final safeTotal = totalQty < 0 ? 0 : totalQty;
    final perPack = row.qtyPerPack < 1 ? 1 : row.qtyPerPack;
    if (perPack > 1) {
      row.packs = safeTotal ~/ perPack;
      row.looseQty = roundQty(safeTotal % perPack);
    } else {
      row.packs = safeTotal;
      row.looseQty = 0;
    }
    row.recalculate();
    _safeNotify();
  }

  Product? findRawMaterial({int? productId, required String productName}) {
    final cleanName = productName.trim().toLowerCase();
    for (final p in _rawMaterials) {
      if ((productId != null && p.id == productId) ||
          p.name.trim().toLowerCase() == cleanName) {
        return p;
      }
    }
    return null;
  }

  int? unitQtyForItem(PurchaseItemEntry item) {
    final matched = findRawMaterial(
      productId: item.productId,
      productName: item.product,
    );
    return matched?.unitQty;
  }

  void editPurchase(PurchaseRecord purchase) {
    _editingId = purchase.id;
    _purchaseNumber = purchase.number;
    _date = purchase.date;
    _supplierName = purchase.supplier;
    _supplierAddress = purchase.supplierAddress ?? '';
    _billNo = purchase.billNo;
    _roundOff = purchase.roundOff;
    _companyProfileId = purchase.companyProfileId;
    _itcPoolTag = purchase.itcPoolTag;

    Supplier? matched;
    for (final s in _suppliers) {
      if (s.name.toLowerCase() == purchase.supplier.toLowerCase()) {
        matched = s;
        break;
      }
    }
    _supplierState = (matched?.state?.trim().isNotEmpty ?? false)
        ? matched!.state!.trim()
        : companyState;

    if (purchase.items.isNotEmpty) {
      _rows = purchase.items.map((item) {
        final matchedRm = findRawMaterial(
          productId: item.productId,
          productName: item.product,
        );
        int perPack = 1;
        num resolvedPacks = item.qty;
        num resolvedLoose = 0;

        if (matchedRm != null && matchedRm.unitQty > 1) {
          perPack = matchedRm.unitQty;
          if (item.packs >= 0 && item.packs * perPack <= item.qty) {
            resolvedPacks = item.packs;
            resolvedLoose = roundQty(item.qty - (item.packs * perPack));
          } else {
            resolvedPacks = item.qty ~/ perPack;
            resolvedLoose = roundQty(item.qty % perPack);
          }
        } else if (item.packs > 0 &&
            item.qty >= item.packs &&
            item.qty % item.packs == 0) {
          perPack = math.max(1, item.qty ~/ item.packs).toInt();
          resolvedPacks = perPack > 1 ? item.packs : item.qty;
          resolvedLoose = 0;
        }

        final line = PurchaseLineDraft(
          localId: _nextLocalRowId++,
          godownId: item.godownId > 0 ? item.godownId : null,
          godownName: item.godownName ?? _godownNameById(item.godownId),
          productId: item.productId ?? matchedRm?.id,
          productCode: matchedRm?.code ?? '',
          productName: item.product,
          packs: resolvedPacks,
          looseQty: resolvedLoose,
          qtyPerPack: perPack,
          packUnit: item.packUnit ?? matchedRm?.effectivePackUnit ?? 'Pack',
          pricingUnit:
              item.pricingUnit ?? matchedRm?.effectiveBaseUnit ?? 'Kg',
          qty: item.qty,
          rate: item.rate,
          amount: item.amount,
          discount: item.discount,
          // Older 0% bills were stored as 18% with no tax amount.
          taxRate: item.taxAmt == 0 && item.amount > item.discount
              ? 0
              : item.taxRate,
          taxAmt: item.taxAmt,
          netAmt: item.netAmount > 0 ? item.netAmount : item.amount,
        );
        return line;
      }).toList();
    } else {
      _rows = [_createDefaultRow()];
    }

    _errorMessage = null;
    _statusMessage = 'Editing purchase ${purchase.number}.';
    _safeNotify();
  }

  void cancelEdit() {
    _editingId = null;
    _purchaseNumber = _generateNumber();
    _date = DateTime.now();
    _supplierName = '';
    _supplierAddress = '';
    _supplierState = companyState;
    _billNo = '';
    _roundOff = 0.0;
    _companyProfileId = null;
    _itcPoolTag = null;
    _rows = [_createDefaultRow()];
    _errorMessage = null;
    _statusMessage = null;
    _safeNotify();
  }

  Future<bool> savePurchase() async {
    final cleanSupplier = _supplierName.trim();
    if (cleanSupplier.isEmpty) {
      _errorMessage = 'Supplier name is required.';
      _safeNotify();
      return false;
    }

    for (final row in _rows) {
      if (row.productName.trim().isEmpty) {
        _errorMessage = 'Raw material product is required for all rows.';
        _safeNotify();
        return false;
      }
      if (row.godownId == null || row.godownId! <= 0) {
        _errorMessage =
            'Please select a valid Destination Godown for ${row.productName}.';
        _safeNotify();
        return false;
      }
      if (row.qty <= 0) {
        _errorMessage = 'Quantity must be greater than 0 for ${row.productName}.';
        _safeNotify();
        return false;
      }
    }

    _isSaving = true;
    _errorMessage = null;
    _statusMessage = null;
    _safeNotify();

    final wasEditing = isEditing;
    final savedNum = _purchaseNumber;

    try {
      final payload = <String, dynamic>{
        if (_editingId != null) 'id': _editingId,
        'number': _purchaseNumber,
        'date': isoDate,
        'supplier': cleanSupplier,
        if (_supplierAddress.trim().isNotEmpty)
          'supplierAddress': _supplierAddress.trim(),
        'billNo': _billNo.trim(),
        'companyProfileId': ?_companyProfileId,
        'itcPoolTag': ?_itcPoolTag,
        'qty': totalQty,
        'subtotal': double.parse(subtotal.toStringAsFixed(2)),
        'discount': double.parse(totalDiscount.toStringAsFixed(2)),
        'tax': double.parse(totalTax.toStringAsFixed(2)),
        'cgst': double.parse(cgst.toStringAsFixed(2)),
        'sgst': double.parse(sgst.toStringAsFixed(2)),
        'igst': double.parse(igst.toStringAsFixed(2)),
        'roundOff': double.parse(_roundOff.toStringAsFixed(2)),
        'value': double.parse(grandTotal.toStringAsFixed(2)),
        'items': _rows.map((r) => r.toPayload()).toList(),
      };

      final saved = await _inventoryRepository.savePurchase(payload);
      final finalNumber = saved.number.isNotEmpty ? saved.number : savedNum;
      _lastSavedPurchaseId = saved.id;
      _history = await _inventoryRepository.fetchPurchaseHistory();
      cancelEdit();
      _purchaseNumber = _nextSequentialPurchaseNumber();
      _statusMessage =
          'Purchase $finalNumber ${wasEditing ? 'updated' : 'saved'}! Stock balances updated.';
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (_) {
      _errorMessage = 'Failed to save purchase entry.';
      return false;
    } finally {
      _isSaving = false;
      _safeNotify();
    }
  }

  Future<bool> togglePurchaseStatus(PurchaseRecord purchase) async {
    final nextStatus = purchase.isActive ? 'Inactive' : 'Active';
    _togglingPurchaseId = purchase.id;
    _errorMessage = null;
    _statusMessage = null;
    _safeNotify();

    try {
      await _inventoryRepository.togglePurchaseStatus(purchase.id, nextStatus);
      _history = await _inventoryRepository.fetchPurchaseHistory();
      _statusMessage =
          'Purchase ${purchase.number} marked $nextStatus. Godown stock adjusted.';
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (_) {
      _errorMessage = 'Failed to update purchase status.';
      return false;
    } finally {
      _togglingPurchaseId = null;
      _safeNotify();
    }
  }

  void setTripDate(DateTime value) {
    _tripDate = DateTime(value.year, value.month, value.day);
    _safeNotify();
  }

  void selectTripVehicle(Vehicle? vehicle) {
    _selectedTripVehicle = vehicle;
    if (vehicle != null) {
      _customVehicleLabel = vehicle.no;
      final drivers = vehicle.drivers;
      _tripDriverName = drivers.length == 1 ? drivers.first.name : '';
    } else {
      _tripDriverName = '';
    }
    _safeNotify();
  }

  void setCustomVehicleLabel(String value) {
    _customVehicleLabel = value;
    if (value.trim() != (_selectedTripVehicle?.no ?? '')) {
      _selectedTripVehicle = null;
    }
    _safeNotify();
  }

  void setTripDriverName(String value) {
    _tripDriverName = value;
    _safeNotify();
  }

  void setVehicleRent(double value) {
    _vehicleRent = value < 0 ? 0 : value;
    _safeNotify();
    _refreshTripPreview();
  }

  void setUnloadingCharge(double value) {
    _unloadingCharge = value < 0 ? 0 : value;
    _safeNotify();
    _refreshTripPreview();
  }

  void setTripRemarks(String value) {
    _tripRemarks = value;
    _safeNotify();
  }

  void toggleTripPurchase(int purchaseId) {
    if (_selectedTripPurchaseIds.contains(purchaseId)) {
      _selectedTripPurchaseIds.remove(purchaseId);
    } else {
      _selectedTripPurchaseIds.add(purchaseId);
    }
    _safeNotify();
    _refreshTripPreview();
  }

  void toggleTripTransfer(int transferId) {
    if (_selectedTripTransferIds.contains(transferId)) {
      _selectedTripTransferIds.remove(transferId);
    } else {
      _selectedTripTransferIds.add(transferId);
    }
    _safeNotify();
    _refreshTripPreview();
  }

  /// Asks the server where the freight would go; late answers are dropped.
  Future<void> _refreshTripPreview() async {
    final request = ++_tripPreviewRequest;
    _tripPreview = null;
    _tripPreviewFailed = false;
    if (totalTripCharge <= 0 ||
        (_selectedTripPurchaseIds.isEmpty &&
            _selectedTripTransferIds.isEmpty)) {
      _safeNotify();
      return;
    }
    InwardTripPreview? preview;
    try {
      preview = await _inventoryRepository.previewInwardTrip({
        'vehicleRent': _vehicleRent,
        'unloadingCharge': _unloadingCharge,
        'purchaseIds': _selectedTripPurchaseIds.toList(),
        'transferIds': _selectedTripTransferIds.toList(),
      });
    } catch (_) {
      preview = null;
    }
    if (request != _tripPreviewRequest) return;
    _tripPreview = preview;
    _tripPreviewFailed = preview == null;
    _safeNotify();
  }

  Future<bool> saveInwardTrip() async {
    if (totalTripCharge <= 0) {
      _errorMessage = 'Enter Vehicle Rent or Unloading Charge greater than 0.';
      _safeNotify();
      return false;
    }

    _isSavingTrip = true;
    _errorMessage = null;
    _statusMessage = null;
    _safeNotify();

    try {
      final saved = await _inventoryRepository.saveInwardTrip({
        'date': tripIsoDate,
        'vehicleId': _selectedTripVehicle?.id,
        'vehicleLabel': _customVehicleLabel.trim(),
        'driverName': _tripDriverName.trim(),
        'vehicleRent': double.parse(_vehicleRent.toStringAsFixed(2)),
        'unloadingCharge': double.parse(_unloadingCharge.toStringAsFixed(2)),
        'remarks': _tripRemarks.trim(),
        'purchaseIds': _selectedTripPurchaseIds.toList(),
        'transferIds': _selectedTripTransferIds.toList(),
      });

      _selectedTripVehicle = null;
      _customVehicleLabel = '';
      _tripDriverName = '';
      _vehicleRent = 0.0;
      _unloadingCharge = 0.0;
      _tripRemarks = '';
      _selectedTripPurchaseIds.clear();
      _selectedTripTransferIds.clear();
      _tripPreviewRequest++;
      _tripPreview = null;

      final refreshed = await Future.wait<dynamic>([
        _inventoryRepository.fetchPurchaseHistory(),
        _inventoryRepository.fetchInwardTrips(),
        _inventoryRepository.fetchTransferHistory(),
      ]);
      _history = refreshed[0] as List<PurchaseRecord>;
      _inwardTrips = refreshed[1] as List<InwardTripRecord>;
      _transfers = refreshed[2] as List<StockTransferRecord>;
      _statusMessage =
          'Saved ${saved.number} (₹${saved.totalCharge.toStringAsFixed(2)}). Stock Ledger updated.';
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (_) {
      _errorMessage = 'Failed to save Inward Trip.';
      return false;
    } finally {
      _isSavingTrip = false;
      _safeNotify();
    }
  }

  Future<bool> reverseInwardTrip(InwardTripRecord trip) async {
    _reversingTripId = trip.id;
    _errorMessage = null;
    _statusMessage = null;
    _safeNotify();

    try {
      await _inventoryRepository.reverseInwardTrip(trip.id);
      final refreshed = await Future.wait<dynamic>([
        _inventoryRepository.fetchPurchaseHistory(),
        _inventoryRepository.fetchInwardTrips(),
        _inventoryRepository.fetchTransferHistory(),
      ]);
      _history = refreshed[0] as List<PurchaseRecord>;
      _inwardTrips = refreshed[1] as List<InwardTripRecord>;
      _transfers = refreshed[2] as List<StockTransferRecord>;
      _statusMessage =
          'Reversed ${trip.number}. Landed freight removed from Stock Ledger.';
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (_) {
      _errorMessage = 'Failed to reverse Inward Trip.';
      return false;
    } finally {
      _reversingTripId = null;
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
    _rawMaterials = const [];
    _godowns = const [];
    _suppliers = const [];
    _vehicles = const [];
    _history = const [];
    _inwardTrips = const [];
    _editingId = null;
    _purchaseNumber = _generateNumber();
    _date = DateTime.now();
    _supplierName = '';
    _supplierAddress = '';
    _supplierState = companyState;
    _billNo = '';
    _roundOff = 0.0;
    _companyProfileId = null;
    _itcPoolTag = null;
    _rows = [_createDefaultRow()];
    _tripDate = DateTime.now();
    _selectedTripVehicle = null;
    _customVehicleLabel = '';
    _tripDriverName = '';
    _vehicleRent = 0.0;
    _unloadingCharge = 0.0;
    _tripRemarks = '';
    _selectedTripPurchaseIds.clear();
    _isSavingTrip = false;
    _reversingTripId = null;
    _isLoading = false;
    _isSaving = false;
    _togglingPurchaseId = null;
    _historySearchQuery = '';
    _errorMessage = null;
    _statusMessage = null;
    _safeNotify();
  }

  PurchaseLineDraft? _findRow(int localId) {
    for (final r in _rows) {
      if (r.localId == localId) return r;
    }
    return null;
  }

  String _godownNameById(int id) {
    for (final g in _godowns) {
      if (g.id == id) return g.name;
    }
    return '';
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

