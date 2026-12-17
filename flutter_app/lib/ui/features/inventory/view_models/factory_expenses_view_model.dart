import 'package:flutter/foundation.dart';

import 'package:crackers_erp/data/models/api_exceptions.dart';
import 'package:crackers_erp/data/repositories/inventory_repository.dart';
import 'package:crackers_erp/data/repositories/master_repository.dart';
import 'package:crackers_erp/domain/models/factory_expense.dart';
import 'package:crackers_erp/domain/models/json_helpers.dart';
import 'package:crackers_erp/domain/models/vehicle.dart';

class FactoryExpensesViewModel extends ChangeNotifier {
  FactoryExpensesViewModel({
    required InventoryRepository inventoryRepository,
    required MasterRepository masterRepository,
  }) : _inventoryRepository = inventoryRepository,
       _masterRepository = masterRepository;

  static const List<String> categories = [
    'Vehicle & Diesel',
    'Officer & Office Expense',
    'Electricity & Generator',
    'Factory Maintenance',
    'Misc / Other',
  ];

  static const List<String> paymentModes = [
    'Cash',
    'Bunk Credit',
    'Bank / UPI',
  ];

  static const List<String> tripPurposes = [
    'Worker Pickup / Drop',
    'Raw Material',
    'Dispatch',
    'Maintenance',
  ];

  final InventoryRepository _inventoryRepository;
  final MasterRepository _masterRepository;

  DateTime _selectedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  String _selectedCategoryFilter = 'All';

  List<Vehicle> _vehicles = const [];
  List<FactoryExpenseRecord> _expenses = const [];
  MonthlyExpenseSummary _summary = const MonthlyExpenseSummary();

  // Form state
  int? _editingId;
  DateTime _date = DateTime.now();
  String _category = 'Vehicle & Diesel';
  double _amount = 0.0;
  String _paymentMode = 'Cash';
  String _paidTo = '';
  Vehicle? _selectedVehicle;
  String _vehicleLabel = '';
  String _driverName = '';
  String _litres = '';
  String _odometerKm = '';
  String _tripPurpose = 'Worker Pickup / Drop';
  String _notes = '';

  bool _isLoading = false;
  bool _isSaving = false;
  int? _deletingId;
  String? _errorMessage;
  String? _statusMessage;
  bool _disposed = false;

  DateTime get selectedMonth => _selectedMonth;
  String get monthKey =>
      '${_selectedMonth.year}-${_selectedMonth.month.toString().padLeft(2, '0')}';
  String get selectedCategoryFilter => _selectedCategoryFilter;

  List<Vehicle> get vehicles => _vehicles;
  List<FactoryExpenseRecord> get expenses => _expenses;
  MonthlyExpenseSummary get summary => _summary;

  int? get editingId => _editingId;
  bool get isEditing => _editingId != null;
  DateTime get date => _date;
  String get isoDate => toIsoCalendarDate(_date);
  String get category => _category;
  bool get isVehicleCategory => _category == 'Vehicle & Diesel';
  double get amount => _amount;
  String get paymentMode => _paymentMode;
  String get paidTo => _paidTo;
  Vehicle? get selectedVehicle => _selectedVehicle;
  String get vehicleLabel => _vehicleLabel;
  String get driverName => _driverName;
  String get litres => _litres;
  String get odometerKm => _odometerKm;
  String get tripPurpose => _tripPurpose;
  String get notes => _notes;

  bool get isLoading => _isLoading;
  bool get isSaving => _isSaving;
  int? get deletingId => _deletingId;
  String? get errorMessage => _errorMessage;
  String? get statusMessage => _statusMessage;

  Future<void> loadAll() async {
    _isLoading = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final results = await Future.wait<dynamic>([
        _inventoryRepository.fetchFactoryExpenses(
          month: monthKey,
          category: _selectedCategoryFilter,
        ),
        _masterRepository.fetchVehicles(),
      ]);
      final overview = results[0] as FactoryExpensesOverview;
      _expenses = overview.expenses;
      _summary = overview.summary;
      _vehicles = results[1] as List<Vehicle>;
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (_) {
      _errorMessage = 'Failed to load factory expenses.';
    } finally {
      _isLoading = false;
      _safeNotify();
    }
  }

  Future<void> changeMonth(int deltaMonths) async {
    _selectedMonth = DateTime(
      _selectedMonth.year,
      _selectedMonth.month + deltaMonths,
    );
    await loadAll();
  }

  Future<void> setCategoryFilter(String cat) async {
    if (_selectedCategoryFilter == cat) return;
    _selectedCategoryFilter = cat;
    await loadAll();
  }

  void setDate(DateTime d) {
    _date = DateTime(d.year, d.month, d.day);
    _safeNotify();
  }

  void setCategory(String value) {
    _category = value;
    _safeNotify();
  }

  void setAmount(double value) {
    _amount = value < 0 ? 0 : value;
    _safeNotify();
  }

  void setPaymentMode(String value) {
    _paymentMode = value;
    _safeNotify();
  }

  void setPaidTo(String value) {
    _paidTo = value;
    _safeNotify();
  }

  void selectVehicle(Vehicle? vehicle) {
    _selectedVehicle = vehicle;
    if (vehicle != null) {
      _vehicleLabel = vehicle.no;
      _driverName = vehicle.drivers.length == 1
          ? vehicle.drivers.first.name
          : '';
    }
    _safeNotify();
  }

  void setVehicleLabel(String value) {
    _vehicleLabel = value;
    if (value.trim() != (_selectedVehicle?.no ?? '')) {
      _selectedVehicle = null;
    }
    _safeNotify();
  }

  void setDriverName(String value) {
    _driverName = value;
    _safeNotify();
  }

  void setLitres(String value) {
    _litres = value;
    _safeNotify();
  }

  void setOdometerKm(String value) {
    _odometerKm = value;
    _safeNotify();
  }

  void setTripPurpose(String value) {
    _tripPurpose = value;
    _safeNotify();
  }

  void setNotes(String value) {
    _notes = value;
    _safeNotify();
  }

  void editExpense(FactoryExpenseRecord record) {
    _editingId = record.id;
    _date = record.date;
    _category = record.category;
    _amount = record.amount;
    _paymentMode = record.paymentMode;
    _paidTo = record.paidTo ?? '';
    _vehicleLabel = record.vehicleLabel ?? '';
    _selectedVehicle = _vehicles.cast<Vehicle?>().firstWhere(
      (v) => v?.id == record.vehicleId,
      orElse: () => null,
    );
    _driverName = record.driverName ?? '';
    _litres = record.litres != null ? record.litres!.toStringAsFixed(2) : '';
    _odometerKm = record.odometerKm != null ? '${record.odometerKm}' : '';
    _tripPurpose = record.tripPurpose ?? 'Worker Pickup / Drop';
    _notes = record.notes ?? '';
    _errorMessage = null;
    _statusMessage = 'Editing ${record.number}.';
    _safeNotify();
  }

  void cancelEdit() {
    _editingId = null;
    _date = DateTime.now();
    _amount = 0.0;
    _paidTo = '';
    _selectedVehicle = null;
    _vehicleLabel = '';
    _driverName = '';
    _litres = '';
    _odometerKm = '';
    _notes = '';
    _errorMessage = null;
    _statusMessage = null;
    _safeNotify();
  }

  Future<bool> saveExpense() async {
    if (_amount <= 0) {
      _errorMessage = 'Enter a valid expense amount greater than 0.';
      _safeNotify();
      return false;
    }

    _isSaving = true;
    _errorMessage = null;
    _statusMessage = null;
    _safeNotify();

    final wasEditing = isEditing;
    try {
      final saved = await _inventoryRepository.saveFactoryExpense({
        if (_editingId != null) 'id': _editingId,
        'date': isoDate,
        'category': _category,
        'amount': double.parse(_amount.toStringAsFixed(2)),
        'paymentMode': _paymentMode,
        'paidTo': _paidTo.trim(),
        if (isVehicleCategory) ...{
          'vehicleId': _selectedVehicle?.id,
          'vehicleLabel': _vehicleLabel.trim(),
          'driverName': _driverName.trim(),
          'litres': double.tryParse(_litres.trim()),
          'odometerKm': int.tryParse(_odometerKm.trim()),
          'tripPurpose': _tripPurpose,
        },
        'notes': _notes.trim(),
      });

      cancelEdit();
      await loadAll();
      _statusMessage =
          '${saved.number} (${saved.category}) ${wasEditing ? 'updated' : 'saved'}!';
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (_) {
      _errorMessage = 'Failed to save factory expense.';
      return false;
    } finally {
      _isSaving = false;
      _safeNotify();
    }
  }

  Future<bool> deleteExpense(FactoryExpenseRecord record) async {
    _deletingId = record.id;
    _errorMessage = null;
    _statusMessage = null;
    _safeNotify();

    try {
      await _inventoryRepository.deleteFactoryExpense(record.id);
      if (_editingId == record.id) cancelEdit();
      await loadAll();
      _statusMessage = 'Deleted ${record.number}.';
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (_) {
      _errorMessage = 'Failed to delete expense.';
      return false;
    } finally {
      _deletingId = null;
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
    _selectedMonth = DateTime(DateTime.now().year, DateTime.now().month);
    _selectedCategoryFilter = 'All';
    _vehicles = const [];
    _expenses = const [];
    _summary = const MonthlyExpenseSummary();
    cancelEdit();
    _isLoading = false;
    _isSaving = false;
    _deletingId = null;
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

