import 'package:flutter/material.dart';

import 'package:crackers_erp/domain/models/json_helpers.dart';
import 'package:crackers_erp/ui/features/inventory/views/qty_input.dart';
import 'package:intl/intl.dart';

import 'package:crackers_erp/core/theme/erp_theme.dart';
import 'package:crackers_erp/core/utils/inr_formatter.dart';
import 'package:crackers_erp/domain/models/godown.dart';
import 'package:crackers_erp/domain/models/product.dart';
import 'package:crackers_erp/domain/models/purchase.dart';
import 'package:crackers_erp/domain/models/supplier.dart';
import 'package:crackers_erp/domain/models/vehicle.dart';
import 'package:crackers_erp/ui/core/adaptive_shell.dart';
import 'package:crackers_erp/ui/core/erp_crud_widgets.dart';
import 'package:crackers_erp/ui/core/erp_status_widgets.dart';
import 'package:crackers_erp/ui/core/searchable_picker.dart';
import 'package:crackers_erp/ui/features/inventory/view_models/purchase_view_model.dart';
import 'package:crackers_erp/ui/features/inventory/views/purchase_layout_widgets.dart';

class PurchaseEntryScreen extends StatefulWidget {
  const PurchaseEntryScreen({required this.viewModel, super.key});

  final PurchaseViewModel viewModel;

  @override
  State<PurchaseEntryScreen> createState() => _PurchaseEntryScreenState();
}

class _PurchaseEntryScreenState extends State<PurchaseEntryScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _billNoCtrl = TextEditingController();
  final TextEditingController _roundOffCtrl = TextEditingController();
  final TextEditingController _historySearchCtrl = TextEditingController();
  final TextEditingController _vehicleLabelCtrl = TextEditingController();
  final TextEditingController _driverNameCtrl = TextEditingController();
  final TextEditingController _vehicleRentCtrl = TextEditingController();
  final TextEditingController _unloadingCtrl = TextEditingController();
  final TextEditingController _tripRemarksCtrl = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.viewModel.loadAll();
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _billNoCtrl.dispose();
    _roundOffCtrl.dispose();
    _historySearchCtrl.dispose();
    _vehicleLabelCtrl.dispose();
    _driverNameCtrl.dispose();
    _vehicleRentCtrl.dispose();
    _unloadingCtrl.dispose();
    _tripRemarksCtrl.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _syncText(TextEditingController ctrl, String value) {
    if (ctrl.text != value) {
      ctrl.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
    }
  }

  void _syncDoubleCtrl(TextEditingController ctrl, double value) {
    final parsed = double.tryParse(ctrl.text.trim()) ?? 0;
    if ((parsed - value).abs() > 0.001) {
      final next = value == 0 ? '' : value.toStringAsFixed(2);
      ctrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    }
  }

  void _syncBillNo(String value) => _syncText(_billNoCtrl, value);

  Future<void> _pickTripDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: widget.viewModel.tripDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 2),
    );
    if (picked != null && mounted) {
      widget.viewModel.setTripDate(picked);
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: widget.viewModel.date,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 2),
    );
    if (picked != null && mounted) {
      widget.viewModel.setDate(picked);
    }
  }

  Future<void> _handleSave({bool jumpToTrip = false}) async {
    final ok = await widget.viewModel.savePurchase();
    if (!mounted) return;
    if (ok) {
      if (jumpToTrip) {
        final savedId = widget.viewModel.lastSavedPurchaseId;
        if (savedId != null &&
            !widget.viewModel.selectedTripPurchaseIds.contains(savedId)) {
          widget.viewModel.toggleTripPurchase(savedId);
        }
        _tabController.animateTo(1);
      }
      if (widget.viewModel.statusMessage != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(widget.viewModel.statusMessage!),
            backgroundColor: ErpTheme.ordersEmerald,
          ),
        );
      }
    }
  }

  Future<void> _confirmToggleStatus(PurchaseRecord purchase) async {
    final actionVerb = purchase.isActive ? 'disable' : 'enable';
    final stockEffect = purchase.isActive ? 'decrease' : 'increase';
    final confirmed = await showErpConfirmDialog(
      context: context,
      title: '${purchase.isActive ? 'Disable' : 'Enable'} Purchase?',
      message:
          'Are you sure you want to $actionVerb ${purchase.number}? This will $stockEffect godown stock.',
      confirmLabel: purchase.isActive ? 'Disable' : 'Enable',
      destructive: purchase.isActive,
    );
    if (!confirmed || !mounted) return;
    final ok = await widget.viewModel.togglePurchaseStatus(purchase);
    if (ok && mounted && widget.viewModel.statusMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(widget.viewModel.statusMessage!),
          backgroundColor: ErpTheme.ordersEmerald,
        ),
      );
    }
  }

  void _startEdit(PurchaseRecord purchase) {
    widget.viewModel.editPurchase(purchase);
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ErpScreenScaffold(
      title: 'Purchase Entry',
      body: ListenableBuilder(
        listenable: widget.viewModel,
        builder: (context, _) {
          final vm = widget.viewModel;
          _syncBillNo(vm.billNo);
          _syncDoubleCtrl(_roundOffCtrl, vm.roundOff);
          _syncText(_vehicleLabelCtrl, vm.customVehicleLabel);
          _syncText(_driverNameCtrl, vm.tripDriverName);
          _syncDoubleCtrl(_vehicleRentCtrl, vm.vehicleRent);
          _syncDoubleCtrl(_unloadingCtrl, vm.unloadingCharge);
          _syncText(_tripRemarksCtrl, vm.tripRemarks);

          if (vm.isLoading && vm.rawMaterials.isEmpty && vm.history.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }

          final supplierOptions = vm.suppliers
              .where((s) => s.isActive)
              .map(
                (s) => SearchablePickerOption<Supplier>(
                  value: s,
                  label: s.name,
                  subtitle: [
                    s.type,
                    if (s.state != null && s.state!.isNotEmpty) s.state!,
                    if (s.gstin != null && s.gstin!.isNotEmpty) s.gstin!,
                  ].join(' • '),
                  badge: s.type == 'Raw Material' ? 'RM' : s.type,
                  badgeColor: ErpTheme.purchasesOrange,
                  searchTerms: '${s.city ?? ''} ${s.mobile ?? ''}',
                ),
              )
              .toList();

          final matchedSupplier = vm.suppliers.cast<Supplier?>().firstWhere(
            (s) => s?.name.toLowerCase() == vm.supplierName.toLowerCase(),
            orElse: () => null,
          );

          return Column(
            children: [
              Material(
                color: Colors.white,
                child: TabBar(
                  controller: _tabController,
                  labelColor: ErpTheme.purchasesOrangeDark,
                  unselectedLabelColor: ErpTheme.slate500,
                  indicatorColor: ErpTheme.purchasesOrange,
                  labelStyle: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                  tabs: [
                    const Tab(
                      icon: Icon(Icons.receipt_long_outlined, size: 18),
                      text: 'Purchase Bill',
                    ),
                    Tab(
                      icon: const Icon(
                        Icons.local_shipping_outlined,
                        size: 18,
                      ),
                      text: 'Inward Trip (${vm.inwardTrips.length})',
                    ),
                  ],
                ),
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    RefreshIndicator(
                      onRefresh: vm.loadAll,
                      child: ListView(
                        controller: _scrollController,
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  vm.isEditing
                                      ? 'Editing ${vm.purchaseNumber}'
                                      : 'New Purchase (${vm.purchaseNumber})',
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: ErpTheme.slate700,
                                  ),
                                ),
                              ),
                              if (vm.isEditing)
                                OutlinedButton.icon(
                                  onPressed: vm.cancelEdit,
                                  icon: const Icon(Icons.close, size: 16),
                                  label: const Text('Cancel Edit'),
                                ),
                              const SizedBox(width: 6),
                              IconButton(
                                tooltip: 'Refresh',
                                onPressed: vm.isLoading ? null : vm.loadAll,
                                icon: const Icon(Icons.refresh_rounded),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                            if (vm.duplicateBillMatch != null) ...[
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: ErpTheme.purchasesOrangeSoft,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: ErpTheme.purchasesOrange.withValues(
                                      alpha: 0.4,
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.warning_amber_rounded,
                                      color: ErpTheme.purchasesOrangeDark,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        'Bill "${vm.duplicateBillMatch!.billNo}" from ${vm.duplicateBillMatch!.supplier} already exists (${vm.duplicateBillMatch!.number}).',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: ErpTheme.purchasesOrangeDark,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 10),
                            ],
                            if (vm.errorMessage != null) ...[
                              ErpErrorBanner(
                                message: vm.errorMessage!,
                                onDismiss: vm.clearMessages,
                              ),
                              const SizedBox(height: 10),
                            ],
                            if (vm.statusMessage != null) ...[
                              ErpSuccessBanner(
                                message: vm.statusMessage!,
                                onDismiss: vm.clearMessages,
                              ),
                              const SizedBox(height: 10),
                            ],
                            Card(
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: LayoutBuilder(
                                  builder: (context, box) {
                                    final Widget numberField = InputDecorator(
                                      decoration: const InputDecoration(
                                        labelText: 'Purchase No',
                                        prefixIcon: Icon(
                                          Icons.tag_rounded,
                                          size: 18,
                                        ),
                                      ),
                                      child: Text(
                                        vm.purchaseNumber,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          color: ErpTheme.slate900,
                                        ),
                                      ),
                                    );
                                    final Widget dateField = InkWell(
                                      onTap: _pickDate,
                                      borderRadius: BorderRadius.circular(14),
                                      child: InputDecorator(
                                        decoration: const InputDecoration(
                                          labelText: 'Date',
                                          prefixIcon: Icon(
                                            Icons.calendar_today_outlined,
                                            size: 18,
                                          ),
                                        ),
                                        child: Text(
                                          DateFormat(
                                            'dd MMM yyyy',
                                          ).format(vm.date),
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            color: ErpTheme.slate900,
                                          ),
                                        ),
                                      ),
                                    );
                                    final Widget supplierField = SearchablePickerField<Supplier>(
                                      label: 'Supplier *',
                                      displayText: vm.supplierName,
                                      value: matchedSupplier,
                                      hintText: 'Select supplier',
                                      prefixIcon: Icons.factory_outlined,
                                      options: supplierOptions,
                                      customActionLabel: 'Use custom supplier',
                                      onCustomAction: (custom) => Supplier(
                                        id: -1,
                                        name: custom,
                                        type: 'Raw Material',
                                        status: 'Active',
                                      ),
                                      onSelected: (sup) {
                                        if (sup.id == -1) {
                                          vm.setCustomSupplierName(sup.name);
                                        } else {
                                          vm.selectSupplier(sup);
                                        }
                                      },
                                      onClear: () =>
                                          vm.setCustomSupplierName(''),
                                    );
                                    final Widget billField = TextField(
                                      controller: _billNoCtrl,
                                      onChanged: vm.setBillNo,
                                      decoration: const InputDecoration(
                                        labelText: 'Bill No',
                                        hintText: 'e.g. INV-442',
                                      ),
                                    );
                                    final Widget entityField = DropdownButtonFormField<int?>(
                                            initialValue: vm.companyProfileId,
                                            isExpanded: true,
                                            decoration: const InputDecoration(
                                              labelText: 'Purchased By Entity',
                                              isDense: true,
                                            ),
                                            items: const [
                                              DropdownMenuItem<int?>(
                                                value: null,
                                                child: Text('General / Unspecified', overflow: TextOverflow.ellipsis),
                                              ),
                                              DropdownMenuItem<int?>(
                                                value: 1,
                                                child: Text('ARUNACHALAM AGENCY (AA)', overflow: TextOverflow.ellipsis),
                                              ),
                                              DropdownMenuItem<int?>(
                                                value: 2,
                                                child: Text('Kaleeswari Enterprises (KE)', overflow: TextOverflow.ellipsis),
                                              ),
                                              DropdownMenuItem<int?>(
                                                value: 3,
                                                child: Text('SREEHA FIRE WORKS (SF)', overflow: TextOverflow.ellipsis),
                                              ),
                                            ],
                                            onChanged: vm.setCompanyProfileId,
                                          );
                                    final Widget tagField = DropdownButtonFormField<String?>(
                                            initialValue: vm.itcPoolTag,
                                            isExpanded: true,
                                            decoration: const InputDecoration(
                                              labelText: 'Month-End ITC Pool Tag',
                                              isDense: true,
                                            ),
                                            items: const [
                                              DropdownMenuItem<String?>(
                                                value: null,
                                                child: Text('None (Standard Purchase)', overflow: TextOverflow.ellipsis),
                                              ),
                                              DropdownMenuItem<String?>(
                                                value: 'KE_RAW_CHEMICAL',
                                                child: Text('KE Raw Chemical (ITC Pool)', overflow: TextOverflow.ellipsis),
                                              ),
                                              DropdownMenuItem<String?>(
                                                value: 'AA_PACKING_SREEHA',
                                                child: Text('AA Packing for Sreeha (ITC Pool)', overflow: TextOverflow.ellipsis),
                                              ),
                                            ],
                                            onChanged: vm.setItcPoolTag,
                                          );
                                    final Widget godownField = DropdownButtonFormField<int?>(
                                            initialValue: vm.defaultGodownId,
                                            isExpanded: true,
                                            decoration: const InputDecoration(
                                              labelText: 'Default Godown (All Rows)',
                                              isDense: true,
                                            ),
                                            items: [
                                              const DropdownMenuItem<int?>(
                                                value: null,
                                                child: Text('Choose per row'),
                                              ),
                                              ...vm.godowns.map(
                                                (g) => DropdownMenuItem<int?>(
                                                  value: g.id,
                                                  child: Text(g.name, overflow: TextOverflow.ellipsis),
                                                ),
                                              ),
                                            ],
                                            onChanged: vm.setDefaultGodown,
                                          );
                                    final Widget? addressField =
                                        matchedSupplier != null &&
                                            matchedSupplier
                                                    .allDispatchAddresses
                                                    .length >
                                                1
                                        ? DropdownButtonFormField<String>(
                                        initialValue: matchedSupplier
                                                .allDispatchAddresses
                                                .any(
                                                  (o) =>
                                                      o.address ==
                                                      vm.supplierAddress,
                                                )
                                            ? vm.supplierAddress
                                            : matchedSupplier
                                                  .allDispatchAddresses
                                                  .first
                                                  .address,
                                        isExpanded: true,
                                        decoration: const InputDecoration(
                                          labelText:
                                              'Goods Coming From (Supplier Address)',
                                          isDense: true,
                                        ),
                                        items: matchedSupplier
                                            .allDispatchAddresses
                                            .map(
                                              (opt) => DropdownMenuItem<String>(
                                                value: opt.address,
                                                child: Text(
                                                  '${opt.label}: ${opt.address}',
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                            )
                                            .toList(),
                                        onChanged: (val) {
                                          if (val == null) return;
                                          final opt = matchedSupplier
                                              .allDispatchAddresses
                                              .firstWhere(
                                                (o) => o.address == val,
                                              );
                                          vm.selectSupplierAddress(
                                            opt.address,
                                            state: opt.state,
                                          );
                                        },
                                      )
                                        : null;
                                    final wide = box.maxWidth >= 720;
                                    final rows = <Widget>[
                                      if (wide)
                                        PurchaseFieldRow([
                                          (4, supplierField),
                                          (2, billField),
                                          (2, dateField),
                                          (2, numberField),
                                        ])
                                      else ...[
                                        supplierField,
                                        PurchaseFieldRow([
                                          (1, billField),
                                          (1, dateField),
                                        ]),
                                      ],
                                      ?addressField,
                                      if (wide)
                                        PurchaseFieldRow([
                                          (1, entityField),
                                          (1, tagField),
                                          (1, godownField),
                                        ])
                                      else ...[
                                        entityField,
                                        tagField,
                                        godownField,
                                      ],
                                    ];
                                    return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        for (var i = 0; i < rows.length; i++) ...[
                                          if (i > 0) const SizedBox(height: 10),
                                          rows[i],
                                        ],
                                      ],
                                    );
                                  },
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Card(
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Row(
                                      children: [
                                        const Expanded(
                                          child: Text(
                                            'Raw Material Line Items',
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w800,
                                              color: ErpTheme.slate900,
                                            ),
                                          ),
                                        ),
                                        FilledButton.tonalIcon(
                                          onPressed: vm.addRow,
                                          icon: const Icon(Icons.add, size: 18),
                                          label: const Text('Add Item'),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    ...vm.rows.asMap().entries.map((entry) {
                                      final idx = entry.key;
                                      final row = entry.value;
                                      return Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 12,
                                        ),
                                        child: _PurchaseLineCard(
                                          key: ValueKey(row.localId),
                                          index: idx,
                                          row: row,
                                          rawMaterials: vm.rawMaterials,
                                          godowns: vm.godowns,
                                          lastRateLookup:
                                              vm.lastPurchaseRateFor,
                                          onSelectProduct: (p) =>
                                              vm.selectRowProduct(
                                                row.localId,
                                                p,
                                              ),
                                          onSelectGodown: (g) =>
                                              vm.selectRowGodown(
                                                row.localId,
                                                g,
                                              ),
                                          onUpdateNumbers: ({
                                            int? packs,
                                            num? looseQty,
                                            double? rate,
                                            double? discount,
                                            double? taxRate,
                                          }) => vm.updateRowNumbers(
                                            row.localId,
                                            packs: packs,
                                            looseQty: looseQty,
                                            rate: rate,
                                            discount: discount,
                                            taxRate: taxRate,
                                          ),
                                          onUpdateTotalQty: (totalQty) =>
                                              vm.updateRowTotalQty(
                                                row.localId,
                                                totalQty,
                                              ),
                                          onRemove: () =>
                                              vm.removeRow(row.localId),
                                        ),
                                      );
                                    }),
                                    OutlinedButton.icon(
                                      onPressed: vm.addRow,
                                      icon: const Icon(
                                        Icons.add_circle_outline,
                                      ),
                                      label: const Text('Add Material Row'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            _buildTotalBar(vm),
                            const SizedBox(height: 20),
                            _buildHistorySection(vm),
                          ],
                        ),
                      ),
                      _buildInwardTripTab(vm),
                    ],
                  ),
                ),
              ],
            );
        },
      ),
    );
  }

  Widget _buildTotalBar(PurchaseViewModel vm) {
    Widget line(String label, String value) => Text(
      '$label $value',
      style: const TextStyle(fontSize: 12, color: ErpTheme.slate700),
    );
    final only = vm.rows.length == 1 ? vm.rows.first : null;

    final breakup = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ErpBadge(
          label: vm.isIntraState
              ? 'Intra-State (${PurchaseViewModel.companyState})'
              : 'Inter-State (${vm.supplierState})',
          backgroundColor: ErpTheme.purchasesOrangeSoft,
          foregroundColor: ErpTheme.purchasesOrangeDark,
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 14,
          runSpacing: 4,
          children: [
            line('Subtotal', formatInr(vm.subtotal)),
            line('Discount', '-${formatInr(vm.totalDiscount)}'),
            if (vm.isIntraState) ...[
              line('CGST', formatInr(vm.cgst)),
              line('SGST', formatInr(vm.sgst)),
            ] else
              line('IGST', formatInr(vm.igst)),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 150,
              child: TextField(
                controller: _roundOffCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                onChanged: (val) =>
                    vm.setRoundOff(double.tryParse(val.trim()) ?? 0),
                decoration: const InputDecoration(
                  labelText: 'Round-Off (₹)',
                  prefixText: '₹',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: vm.autoRoundOffToNearestRupee,
              child: const Text('Auto Round'),
            ),
          ],
        ),
      ],
    );

    final quantity = PurchaseFigure(
      label: 'Total quantity',
      value: quantityByUnit(vm.rows.map((r) => (r.qty, r.pricingUnit))),
      detail: only == null
          ? null
          : bundleDetail(only.qty, only.qtyPerPack, only.packUnit),
      alignEnd: false,
    );
    final amount = PurchaseFigure(
      label: 'Bill amount',
      value: formatInr(vm.grandTotal),
    );

    final save = FilledButton.icon(
      onPressed: vm.isSaving ? null : () => _handleSave(),
      style: FilledButton.styleFrom(
        backgroundColor: ErpTheme.purchasesOrangeDark,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      ),
      icon: vm.isSaving
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.save_rounded),
      label: Text(
        vm.isEditing ? 'UPDATE PURCHASE' : 'SAVE & ADD STOCK',
        style: const TextStyle(fontWeight: FontWeight.w900),
      ),
    );
    final trip = vm.isEditing
        ? null
        : OutlinedButton.icon(
            onPressed: vm.isSaving
                ? null
                : () => _handleSave(jumpToTrip: true),
            style: OutlinedButton.styleFrom(
              foregroundColor: ErpTheme.purchasesOrangeDark,
              padding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 16,
              ),
            ),
            icon: const Icon(Icons.local_shipping_outlined),
            label: const Text(
              'SAVE & ADD TO TRIP',
              style: TextStyle(fontWeight: FontWeight.w900),
            ),
          );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, box) {
            if (box.maxWidth >= 900) {
              return Row(
                children: [
                  Expanded(child: breakup),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [quantity, const SizedBox(width: 24), amount],
                  ),
                  const SizedBox(width: 20),
                  save,
                  if (trip != null) ...[const SizedBox(width: 8), trip],
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                breakup,
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: quantity),
                    const SizedBox(width: 8),
                    Flexible(child: amount),
                  ],
                ),
                const SizedBox(height: 12),
                save,
                if (trip != null) ...[const SizedBox(height: 8), trip],
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildHistorySection(PurchaseViewModel vm) {
    final visibleHistory = vm.filteredHistory;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.history_rounded,
                  color: ErpTheme.purchasesOrange,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Recent Purchases Log',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: ErpTheme.slate900,
                    ),
                  ),
                ),
                Text(
                  '${visibleHistory.length} / ${vm.history.length}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: ErpTheme.slate500,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: const Text('All'),
                  selected: vm.historyCompanyFilterId == null,
                  onSelected: (_) => vm.setHistoryCompanyFilter(null),
                ),
                ChoiceChip(
                  label: const Text('AA (Arunachalam)'),
                  selected: vm.historyCompanyFilterId == 1,
                  onSelected: (_) => vm.setHistoryCompanyFilter(1),
                ),
                ChoiceChip(
                  label: const Text('KE (Kaleeswari)'),
                  selected: vm.historyCompanyFilterId == 2,
                  onSelected: (_) => vm.setHistoryCompanyFilter(2),
                ),
                ChoiceChip(
                  label: const Text('SF (Sreeha)'),
                  selected: vm.historyCompanyFilterId == 3,
                  onSelected: (_) => vm.setHistoryCompanyFilter(3),
                ),
              ],
            ),
            if (vm.history.isNotEmpty) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _historySearchCtrl,
                onChanged: vm.setHistorySearchQuery,
                decoration: InputDecoration(
                  hintText: 'Search by Purchase No, Supplier, or Bill No...',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  suffixIcon: _historySearchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            _historySearchCtrl.clear();
                            vm.setHistorySearchQuery('');
                          },
                        )
                      : null,
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (visibleHistory.isEmpty)
              ErpEmptyState(
                icon: Icons.shopping_cart_outlined,
                title: vm.history.isEmpty
                    ? 'No Purchases Recorded Yet'
                    : 'No Matching Purchases',
                subtitle: vm.history.isEmpty
                    ? 'Saved inward purchases will appear here.'
                    : 'Try another Purchase No, Supplier, or Bill No.',
              )
            else
              ...visibleHistory.map((purchase) {
                final taxLabel = purchase.igst > 0
                    ? 'IGST: ${formatInr(purchase.igst)}'
                    : 'C+S: ${formatInr(purchase.cgst + purchase.sgst)}';
                final busyToggle = vm.togglingPurchaseId == purchase.id;

                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: ErpTheme.slate50,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: ErpTheme.slate200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          ErpBadge(
                            label: purchase.number,
                            backgroundColor: ErpTheme.purchasesOrangeSoft,
                            foregroundColor: ErpTheme.purchasesOrangeDark,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              purchase.supplier,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14,
                                color: ErpTheme.slate900,
                              ),
                            ),
                          ),
                          if (purchase.inwardTripNumber != null) ...[
                            const SizedBox(width: 6),
                            ErpBadge(
                              label: purchase.inwardTripNumber!,
                              backgroundColor: ErpTheme.godownTealSoft,
                              foregroundColor: ErpTheme.godownTealDark,
                            ),
                          ],
                          const SizedBox(width: 6),
                          ErpBadge(
                            label: purchase.status,
                            backgroundColor: purchase.isActive
                                ? ErpTheme.ordersEmeraldSoft
                                : ErpTheme.dangerRose.withValues(alpha: 0.12),
                            foregroundColor: purchase.isActive
                                ? ErpTheme.ordersEmerald
                                : ErpTheme.dangerRose,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 12,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            DateFormat('dd MMM yyyy').format(purchase.date),
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: ErpTheme.slate500,
                            ),
                          ),
                          if (purchase.billNo.isNotEmpty)
                            Text(
                              'Bill: ${purchase.billNo}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: ErpTheme.slate700,
                              ),
                            ),
                          Text(
                            taxLabel,
                            style: const TextStyle(
                              fontSize: 12,
                              color: ErpTheme.slate500,
                            ),
                          ),
                        ],
                      ),
                      if (purchase.items.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: purchase.items.map((item) {
                            final breakdown = item.formatQtyWithBreakdown(
                              unitQty: vm.unitQtyForItem(item),
                            );
                            return ErpBadge(
                              label: '${item.product}: $breakdown',
                              backgroundColor: ErpTheme.slate100,
                              foregroundColor: ErpTheme.slate800,
                            );
                          }).toList(),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Builder(
                        builder: (context) {
                          final only = purchase.items.length == 1
                              ? purchase.items.first
                              : null;
                          String unitOf(PurchaseItemEntry item) =>
                              item.pricingUnit ??
                              vm
                                  .findRawMaterial(
                                    productId: item.productId,
                                    productName: item.product,
                                  )
                                  ?.effectiveBaseUnit ??
                              '';
                          return Wrap(
                            spacing: 28,
                            runSpacing: 8,
                            children: [
                              PurchaseFigure(
                                label: 'Total quantity',
                                value: purchase.items.isEmpty
                                    ? formatIndianCount(purchase.qty)
                                    : quantityByUnit(
                                        purchase.items.map(
                                          (i) => (i.qty, unitOf(i)),
                                        ),
                                      ),
                                detail: only == null
                                    ? null
                                    : bundleDetail(
                                        only.qty,
                                        vm.unitQtyForItem(only) ?? 1,
                                        only.packUnit ?? 'Pack',
                                      ),
                                alignEnd: false,
                              ),
                              PurchaseFigure(
                                label: 'Bill amount',
                                value: formatInr(purchase.value),
                                alignEnd: false,
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          const Spacer(),
                          if (purchase.isActive && !purchase.isLinkedToTrip)
                            OutlinedButton.icon(
                              onPressed: () => _startEdit(purchase),
                              icon: const Icon(Icons.edit_outlined, size: 16),
                              label: const Text('Edit'),
                            ),
                          if (!purchase.isLinkedToTrip) ...[
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              onPressed: busyToggle
                                  ? null
                                  : () => _confirmToggleStatus(purchase),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: purchase.isActive
                                  ? ErpTheme.dangerRose
                                  : ErpTheme.ordersEmerald,
                            ),
                            icon: busyToggle
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Icon(
                                    purchase.isActive
                                        ? Icons.power_settings_new_rounded
                                        : Icons.check_circle_outline_rounded,
                                    size: 16,
                                  ),
                            label: Text(
                              purchase.isActive ? 'Disable' : 'Enable',
                            ),
                          ),
                          ],
                        ],
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _buildInwardTripTab(PurchaseViewModel vm) {
    final unlinked = vm.unlinkedActivePurchases;
    final unlinkedTransfers = vm.unlinkedTransfers;
    final totalTrip = vm.totalTripCharge;
    final totalNetSelected = vm.combinedSelectedLoadValue;

    final selectedPreviewRows = <({
      String label,
      double value,
      double share,
    })>[
      for (final p in unlinked)
        if (vm.selectedTripPurchaseIds.contains(p.id))
          (() {
            final net = p.subtotal - p.discount;
            final share = (totalNetSelected > 0 && totalTrip > 0)
                ? (totalTrip * net / totalNetSelected)
                : 0.0;
            return (
              label: '${p.number} (${p.supplier})',
              value: net,
              share: share,
            );
          })(),
      for (final t in unlinkedTransfers)
        if (vm.selectedTripTransferIds.contains(t.id))
          (() {
            final val = t.totalValue;
            final share = (totalNetSelected > 0 && totalTrip > 0)
                ? (totalTrip * val / totalNetSelected)
                : 0.0;
            return (
              label: '${t.number} (Stock Transfer)',
              value: val,
              share: share,
            );
          })(),
    ];

    final vehicleOptions = vm.vehicles
        .map(
          (v) => SearchablePickerOption<Vehicle>(
            value: v,
            label: v.no,
            subtitle: [
              if (v.name != null && v.name!.isNotEmpty) v.name!,
              if (v.drivers.isNotEmpty) v.drivers.first.name,
            ].join(' • '),
            badge: v.no,
            badgeColor: ErpTheme.purchasesOrange,
          ),
        )
        .toList();

    return RefreshIndicator(
      onRefresh: vm.loadAll,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          ErpSectionHeaderBar(
            title: 'Inward Trip & Landed Freight',
            subtitle:
                'Log vehicle rent & unloading once per trip; pro-rates into Stock Ledger while keeping bill rates pure.',
            accentColor: ErpTheme.purchasesOrange,
            actions: [
              IconButton(
                tooltip: 'Refresh',
                onPressed: vm.isLoading ? null : vm.loadAll,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (vm.errorMessage != null) ...[
            ErpErrorBanner(
              message: vm.errorMessage!,
              onDismiss: vm.clearMessages,
            ),
            const SizedBox(height: 10),
          ],
          if (vm.statusMessage != null) ...[
            ErpSuccessBanner(
              message: vm.statusMessage!,
              onDismiss: vm.clearMessages,
            ),
            const SizedBox(height: 10),
          ],
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: ErpResponsiveFormGrid(
                minItemWidth: 220,
                children: [
                  InkWell(
                    onTap: _pickTripDate,
                    borderRadius: BorderRadius.circular(14),
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Trip Date',
                        prefixIcon: Icon(
                          Icons.calendar_today_outlined,
                          size: 18,
                        ),
                      ),
                      child: Text(
                        DateFormat('dd MMM yyyy').format(vm.tripDate),
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: ErpTheme.slate900,
                        ),
                      ),
                    ),
                  ),
                  SearchablePickerField<Vehicle>(
                    label: 'Vehicle / Auto',
                    displayText: vm.customVehicleLabel,
                    value: vm.selectedTripVehicle,
                    hintText: 'Select vehicle or type custom',
                    prefixIcon: Icons.local_shipping_outlined,
                    options: vehicleOptions,
                    customActionLabel: 'Use custom vehicle',
                    onCustomAction: (custom) => Vehicle(
                      id: -1,
                      no: custom,
                    ),
                    onSelected: (veh) {
                      if (veh.id == -1) {
                        vm.setCustomVehicleLabel(veh.no);
                      } else {
                        vm.selectTripVehicle(veh);
                      }
                    },
                    onClear: () {
                      vm.selectTripVehicle(null);
                      vm.setCustomVehicleLabel('');
                    },
                  ),
                  TextField(
                    controller: _driverNameCtrl,
                    onChanged: vm.setTripDriverName,
                    decoration: const InputDecoration(
                      labelText: 'Driver / Paid To',
                      hintText: 'Optional',
                      prefixIcon: Icon(Icons.person_outline, size: 18),
                    ),
                  ),
                  TextField(
                    controller: _vehicleRentCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (val) =>
                        vm.setVehicleRent(double.tryParse(val.trim()) ?? 0),
                    decoration: const InputDecoration(
                      labelText: 'Vehicle Rent (₹)',
                      prefixText: '₹',
                    ),
                  ),
                  TextField(
                    controller: _unloadingCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (val) => vm.setUnloadingCharge(
                      double.tryParse(val.trim()) ?? 0,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Unloading / Hamali (₹)',
                      prefixText: '₹',
                    ),
                  ),
                  TextField(
                    controller: _tripRemarksCtrl,
                    onChanged: vm.setTripRemarks,
                    decoration: const InputDecoration(
                      labelText: 'Remarks',
                      hintText: 'e.g. Sivakasi pickup',
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final sideBySide = constraints.maxWidth >= 860;
              final purchaseCard = Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              '2A. Way-Side Purchases',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: ErpTheme.slate900,
                              ),
                            ),
                          ),
                          ErpBadge(
                            label: '${vm.selectedTripPurchaseIds.length} Selected',
                            backgroundColor: ErpTheme.purchasesOrangeSoft,
                            foregroundColor: ErpTheme.purchasesOrangeDark,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (unlinked.isEmpty)
                        const ErpEmptyState(
                          icon: Icons.receipt_long_outlined,
                          title: 'No Unlinked Purchases',
                          subtitle:
                              'Save a Purchase Bill first, or link a Stock Transfer.',
                        )
                      else
                        ...unlinked.map((p) {
                          final checked = vm.selectedTripPurchaseIds.contains(p.id);
                          final billNet = p.subtotal - p.discount;
                          return CheckboxListTile(
                            value: checked,
                            onChanged: (_) => vm.toggleTripPurchase(p.id),
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              '${p.number} • ${p.supplier}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13,
                              ),
                            ),
                            subtitle: Text(
                              [
                                DateFormat('dd MMM yyyy').format(p.date),
                                if (p.billNo.isNotEmpty) 'Bill: ${p.billNo}',
                                'Net: ${formatInr(billNet)}',
                              ].join(' • '),
                              style: const TextStyle(fontSize: 12),
                            ),
                          );
                        }),
                    ],
                  ),
                ),
              );

              final transferCard = Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              '2B. Stock Transfers (Sivakasi → Factory)',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: ErpTheme.slate900,
                              ),
                            ),
                          ),
                          ErpBadge(
                            label: '${vm.selectedTripTransferIds.length} Selected',
                            backgroundColor: ErpTheme.godownTealSoft,
                            foregroundColor: ErpTheme.godownTealDark,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (unlinkedTransfers.isEmpty)
                        const ErpEmptyState(
                          icon: Icons.swap_horiz_rounded,
                          title: 'No Unlinked Stock Transfers',
                          subtitle:
                              'Transfers with ₹0 freight appear here for combined trips.',
                        )
                      else
                        ...unlinkedTransfers.map((t) {
                          final checked = vm.selectedTripTransferIds.contains(t.id);
                          final route = t.items.isNotEmpty
                              ? '${t.items.first.fromGodownName ?? 'Source'} → ${t.items.first.toGodownName ?? 'Dest'}'
                              : 'Transfer';
                          return CheckboxListTile(
                            value: checked,
                            onChanged: (_) => vm.toggleTripTransfer(t.id),
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              '${t.number} • $route',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13,
                              ),
                            ),
                            subtitle: Text(
                              '${DateFormat('dd MMM yyyy').format(t.date)} • ${t.qty} qty • Value: ${formatInr(t.totalValue)}',
                              style: const TextStyle(fontSize: 12),
                            ),
                          );
                        }),
                    ],
                  ),
                ),
              );

              if (sideBySide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: purchaseCard),
                    const SizedBox(width: 12),
                    Expanded(child: transferCard),
                  ],
                );
              }
              return Column(
                children: [
                  purchaseCard,
                  const SizedBox(height: 12),
                  transferCard,
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    '3. Pro-Rata Landed Cost Preview & Save',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: ErpTheme.slate900,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    children: [
                      _TripKpiTile(
                        label: 'Total Trip Freight',
                        value: formatInr(totalTrip),
                      ),
                      _TripKpiTile(
                        label: 'Combined Load (PUR + TRF)',
                        value: formatInr(totalNetSelected),
                      ),
                      _TripKpiTile(
                        label: 'Allocated to Stock Ledger',
                        value: totalNetSelected > 0
                            ? '${formatInr(totalTrip)} ✓'
                            : formatInr(0),
                        highlightGreen: totalNetSelected > 0 && totalTrip > 0,
                      ),
                    ],
                  ),
                  if (selectedPreviewRows.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columns: const [
                          DataColumn(label: Text('Document')),
                          DataColumn(label: Text('Goods Value'), numeric: true),
                          DataColumn(label: Text('Share %'), numeric: true),
                          DataColumn(label: Text('Added Freight'), numeric: true),
                          DataColumn(label: Text('New Landed Value'), numeric: true),
                        ],
                        rows: selectedPreviewRows.map((row) {
                          final pct = totalNetSelected > 0
                              ? (row.value / totalNetSelected) * 100
                              : 0.0;
                          return DataRow(
                            cells: [
                              DataCell(Text(row.label)),
                              DataCell(Text(formatInr(row.value))),
                              DataCell(Text('${pct.toStringAsFixed(1)}%')),
                              DataCell(
                                Text(
                                  '+${formatInr(row.share)}',
                                  style: const TextStyle(
                                    color: ErpTheme.ordersEmerald,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              DataCell(
                                Text(
                                  formatInr(row.value + row.share),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: vm.isSavingTrip
                        ? null
                        : () async {
                            final ok = await vm.saveInwardTrip();
                            if (ok && mounted && vm.statusMessage != null) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(vm.statusMessage!),
                                  backgroundColor: ErpTheme.ordersEmerald,
                                ),
                              );
                            }
                          },
                    style: FilledButton.styleFrom(
                      backgroundColor: ErpTheme.purchasesOrange,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    icon: vm.isSavingTrip
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.save_rounded),
                    label: const Text(
                      'SAVE COMBINED TRIP & UPDATE LANDED COST',
                      style: TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Recent Inward Trips (${vm.inwardTrips.length})',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: ErpTheme.slate900,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (vm.inwardTrips.isEmpty)
                    const ErpEmptyState(
                      icon: Icons.local_shipping_outlined,
                      title: 'No Inward Trips Yet',
                      subtitle: 'Saved vehicle rent & unloading trips appear here.',
                    )
                  else
                    ...vm.inwardTrips.map((trip) {
                      final busy = vm.reversingTripId == trip.id;
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: ErpTheme.slate50,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: ErpTheme.slate200),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                ErpBadge(
                                  label: trip.number,
                                  backgroundColor: ErpTheme.godownTealSoft,
                                  foregroundColor: ErpTheme.godownTealDark,
                                ),
                                Text(
                                  trip.vehicleLabel ?? 'Vehicle',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                  ),
                                ),
                                Text(
                                  formatInr(trip.totalCharge),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 15,
                                    color: ErpTheme.purchasesOrangeDark,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              [
                                DateFormat('dd MMM yyyy').format(trip.date),
                                'Rent: ${formatInr(trip.vehicleRent)}',
                                'Unloading: ${formatInr(trip.unloadingCharge)}',
                                if (trip.driverName != null) trip.driverName!,
                              ].join(' • '),
                              style: const TextStyle(
                                fontSize: 12,
                                color: ErpTheme.slate500,
                              ),
                            ),
                            if (trip.purchases.isNotEmpty ||
                                trip.transfers.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  ...trip.purchases.map(
                                    (p) => ErpBadge(
                                      label: '${p.number} (${p.supplier})',
                                      backgroundColor: ErpTheme.slate100,
                                      foregroundColor: ErpTheme.slate800,
                                    ),
                                  ),
                                  ...trip.transfers.map(
                                    (t) => ErpBadge(
                                      label: '${t.number} (Transfer • ${t.qty} qty)',
                                      backgroundColor: ErpTheme.godownTealSoft,
                                      foregroundColor: ErpTheme.godownTealDark,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerRight,
                              child: OutlinedButton.icon(
                                onPressed: busy
                                    ? null
                                    : () async {
                                        final ok = await showErpConfirmDialog(
                                          context: context,
                                          title: 'Reverse Inward Trip?',
                                          message:
                                              'Reverse ${trip.number} (${formatInr(trip.totalCharge)}) and remove its landed freight from Stock Ledger?',
                                          confirmLabel: 'Reverse Trip',
                                          destructive: true,
                                        );
                                        if (ok && mounted) {
                                          await vm.reverseInwardTrip(trip);
                                        }
                                      },
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: ErpTheme.dangerRose,
                                ),
                                icon: busy
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.undo_rounded, size: 16),
                                label: const Text('Reverse Trip'),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PurchaseLineCard extends StatefulWidget {
  const _PurchaseLineCard({
    required this.index,
    required this.row,
    required this.rawMaterials,
    required this.godowns,
    this.lastRateLookup,
    required this.onSelectProduct,
    required this.onSelectGodown,
    required this.onUpdateNumbers,
    required this.onUpdateTotalQty,
    required this.onRemove,
    super.key,
  });

  final int index;
  final PurchaseLineDraft row;
  final List<Product> rawMaterials;
  final List<Godown> godowns;
  final LastPurchaseRateHint? Function(Product product)? lastRateLookup;
  final ValueChanged<Product> onSelectProduct;
  final ValueChanged<Godown> onSelectGodown;
  final void Function({
    int? packs,
    num? looseQty,
    double? rate,
    double? discount,
    double? taxRate,
  }) onUpdateNumbers;
  final ValueChanged<num> onUpdateTotalQty;
  final VoidCallback onRemove;

  @override
  State<_PurchaseLineCard> createState() => _PurchaseLineCardState();
}

class _PurchaseLineCardState extends State<_PurchaseLineCard> {
  late final TextEditingController _packsCtrl;
  late final TextEditingController _looseCtrl;
  late final TextEditingController _totalQtyCtrl;
  late final TextEditingController _rateCtrl;
  late final TextEditingController _discountCtrl;
  late final TextEditingController _taxRateCtrl;

  @override
  void initState() {
    super.initState();
    _packsCtrl = TextEditingController(text: '${widget.row.packs}');
    _looseCtrl = TextEditingController(
      text: widget.row.looseQty > 0 ? '${widget.row.looseQty}' : '',
    );
    _totalQtyCtrl = TextEditingController(text: '${widget.row.qty}');
    _rateCtrl = TextEditingController(
      text: widget.row.rate > 0 ? widget.row.rate.toStringAsFixed(2) : '',
    );
    _discountCtrl = TextEditingController(
      text: widget.row.discount > 0
          ? widget.row.discount.toStringAsFixed(2)
          : '',
    );
    _taxRateCtrl = TextEditingController(
      text: widget.row.taxRate.toStringAsFixed(0),
    );
  }

  @override
  void didUpdateWidget(covariant _PurchaseLineCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncInt(_packsCtrl, widget.row.packs);
    _syncInt(_looseCtrl, widget.row.looseQty, emptyWhenZero: true);
    _syncInt(_totalQtyCtrl, widget.row.qty);
    _syncDouble(_rateCtrl, widget.row.rate);
    _syncDouble(_discountCtrl, widget.row.discount, emptyWhenZero: true);
    _syncDouble(_taxRateCtrl, widget.row.taxRate);
  }

  void _syncInt(
    TextEditingController ctrl,
    num value, {
    bool emptyWhenZero = false,
  }) {
    final text = ctrl.text.trim();
    if (text.isEmpty && value == 0) return;
    final parsed = num.tryParse(text);
    if (parsed != value) {
      final next = (value == 0 && emptyWhenZero) ? '' : '$value';
      ctrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    }
  }

  void _syncDouble(
    TextEditingController ctrl,
    double value, {
    bool emptyWhenZero = false,
  }) {
    final parsed = double.tryParse(ctrl.text.trim()) ?? 0;
    if ((parsed - value).abs() > 0.001) {
      final next = value == 0 && emptyWhenZero
          ? ''
          : (value % 1 == 0 ? value.toStringAsFixed(0) : value.toStringAsFixed(2));
      ctrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    }
  }

  @override
  void dispose() {
    _packsCtrl.dispose();
    _looseCtrl.dispose();
    _totalQtyCtrl.dispose();
    _rateCtrl.dispose();
    _discountCtrl.dispose();
    _taxRateCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;

    final materialOptions = widget.rawMaterials.map((p) {
      final lastHint = widget.lastRateLookup?.call(p);
      final lastText = lastHint != null
          ? 'Last: ${formatInr(lastHint.rate)} (${DateFormat('dd MMM').format(lastHint.date)}${lastHint.sameSupplier ? '' : ' • ${lastHint.supplier}'})'
          : null;
      return SearchablePickerOption<Product>(
        value: p,
        label: p.name,
        subtitle: [
          '${p.code} • ${p.unitQty} ${p.unit}/${p.packUnit ?? 'Pack'} • Tax ${p.tax.toStringAsFixed(0)}%',
          ?lastText,
        ].join(' • '),
        badge: lastHint != null
            ? 'Last ${formatInr(lastHint.rate)}'
            : formatInr(p.rate),
        badgeColor: lastHint != null
            ? ErpTheme.godownTeal
            : ErpTheme.purchasesOrange,
      );
    }).toList();

    final godownOptions = widget.godowns
        .map(
          (g) => SearchablePickerOption<Godown>(
            value: g,
            label: g.name,
            badge: 'GODOWN',
            badgeColor: ErpTheme.godownTeal,
          ),
        )
        .toList();

    final selectedProduct = widget.rawMaterials.cast<Product?>().firstWhere(
      (p) => p?.id == row.productId || p?.name == row.productName,
      orElse: () => null,
    );
    final selectedGodown = widget.godowns.cast<Godown?>().firstWhere(
      (g) => g?.id == row.godownId,
      orElse: () => null,
    );

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ErpTheme.slate50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ErpTheme.slate200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ErpBadge(
                label: 'Item #${widget.index + 1}',
                backgroundColor: ErpTheme.purchasesOrangeSoft,
                foregroundColor: ErpTheme.purchasesOrangeDark,
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      '${formatIndianCount(row.qty)} ${row.pricingUnit}  •  Net: ${formatInr(row.netAmt)}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        color: ErpTheme.ordersEmerald,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Remove Row',
                    onPressed: widget.onRemove,
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      color: ErpTheme.dangerRose,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, box) {
              final fields = <Widget>[
              SearchablePickerField<Product>(
                label: 'Raw Material *',
                displayText: row.productName,
                value: selectedProduct,
                hintText: 'Select RM item',
                prefixIcon: Icons.inventory_2_outlined,
                options: materialOptions,
                onSelected: widget.onSelectProduct,
              ),
              SearchablePickerField<Godown>(
                label: 'Dest Godown *',
                displayText: row.godownName,
                value: selectedGodown,
                hintText: 'Select godown',
                prefixIcon: Icons.warehouse_outlined,
                options: godownOptions,
                onSelected: widget.onSelectGodown,
              ),
              if (row.isBundled) ...[
                TextField(
                  controller: _packsCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (val) => widget.onUpdateNumbers(
                    packs: int.tryParse(val.trim()) ?? 0,
                  ),
                  decoration: InputDecoration(
                    labelText: '${row.packUnit} (×${row.qtyPerPack})',
                    suffixText: row.packUnit,
                  ),
                ),
                TextField(
                  controller: _looseCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: qtyFormatters(row.pricingUnit),
                  onChanged: (val) => widget.onUpdateNumbers(
                    looseQty: parseQty(val),
                  ),
                  decoration: InputDecoration(
                    labelText: '+ Loose (${row.pricingUnit})',
                    hintText: '0',
                    suffixText: row.pricingUnit,
                  ),
                ),
                TextField(
                  controller: _totalQtyCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: qtyFormatters(row.pricingUnit),
                  onChanged: (val) => widget.onUpdateTotalQty(parseQty(val)),
                  decoration: InputDecoration(
                    labelText: '= Total Qty (${row.pricingUnit})',
                    suffixText: row.pricingUnit,
                  ),
                ),
              ] else
                TextField(
                  controller: _totalQtyCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: qtyFormatters(row.pricingUnit),
                  onChanged: (val) => widget.onUpdateTotalQty(parseQty(val)),
                  decoration: InputDecoration(
                    labelText: 'Qty (${row.pricingUnit})',
                    suffixText: row.pricingUnit,
                  ),
                ),
              TextField(
                controller: _rateCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (val) => widget.onUpdateNumbers(
                  rate: double.tryParse(val.trim()) ?? 0,
                ),
                decoration: InputDecoration(
                  labelText: 'Rate/${row.pricingUnit}',
                  prefixText: '₹',
                ),
              ),
              TextField(
                controller: _discountCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (val) => widget.onUpdateNumbers(
                  discount: double.tryParse(val.trim()) ?? 0,
                ),
                decoration: const InputDecoration(
                  labelText: 'Disc.',
                  prefixText: '₹',
                ),
              ),
              TextField(
                controller: _taxRateCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (val) => widget.onUpdateNumbers(
                  taxRate: double.tryParse(val.trim()) ?? 0,
                ),
                decoration: const InputDecoration(
                  labelText: 'Tax %',
                  suffixText: '%',
                ),
              ),
              InputDecorator(
                decoration: const InputDecoration(labelText: 'Amt + Tax'),
                child: Text(
                  '${formatInr(row.amount)} + ${formatInr(row.taxAmt)}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: ErpTheme.slate700,
                  ),
                ),
              ),
              ];
              // Product and godown come first; the amount box is last.
              final product = fields[0];
              final godown = fields[1];
              final numbers = fields.sublist(2);
              // Drum and bundle items have two extra boxes, so use two rows.
              if (box.maxWidth >= 1000 && numbers.length > 5) {
                return Column(
                  children: [
                    PurchaseFieldRow([
                      (5, product),
                      (4, godown),
                      for (final field in numbers.take(3)) (3, field),
                    ]),
                    const SizedBox(height: 10),
                    PurchaseFieldRow([
                      for (final field in numbers.skip(3)) (1, field),
                    ]),
                  ],
                );
              }
              if (box.maxWidth >= 1000) {
                return PurchaseFieldRow([
                  (5, product),
                  (4, godown),
                  for (var i = 0; i < numbers.length; i++)
                    (i == numbers.length - 1 ? 3 : 2, numbers[i]),
                ]);
              }
              if (box.maxWidth >= 600) {
                return ErpResponsiveFormGrid(
                  minItemWidth: 180,
                  spacing: 10,
                  children: fields,
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  product,
                  const SizedBox(height: 10),
                  godown,
                  for (var i = 0; i < numbers.length; i += 2) ...[
                    const SizedBox(height: 10),
                    PurchaseFieldRow([
                      (1, numbers[i]),
                      (
                        1,
                        i + 1 < numbers.length
                            ? numbers[i + 1]
                            : const SizedBox.shrink(),
                      ),
                    ]),
                  ],
                ],
              );
            },
          ),
          if (row.isBundled && row.productName.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '(${row.packs} ${row.packUnit} × ${row.qtyPerPack}) + ${row.looseQty} Loose = ${row.qty} ${row.pricingUnit}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: ErpTheme.slate700,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TripKpiTile extends StatelessWidget {
  const _TripKpiTile({
    required this.label,
    required this.value,
    this.highlightGreen = false,
  });

  final String label;
  final String value;
  final bool highlightGreen;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 210,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: highlightGreen
            ? const Color(0xFFDCFCE7)
            : ErpTheme.slate50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: highlightGreen
              ? const Color(0xFF86EFAC)
              : ErpTheme.slate200,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: highlightGreen
                  ? const Color(0xFF15803D)
                  : ErpTheme.slate500,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              color: highlightGreen
                  ? const Color(0xFF15803D)
                  : ErpTheme.slate900,
            ),
          ),
        ],
      ),
    );
  }
}
