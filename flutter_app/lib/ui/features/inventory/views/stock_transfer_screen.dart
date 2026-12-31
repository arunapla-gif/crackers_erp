import 'package:flutter/material.dart';

import 'package:crackers_erp/domain/models/json_helpers.dart';
import 'package:crackers_erp/ui/features/inventory/views/qty_input.dart';
import 'package:intl/intl.dart';

import 'package:crackers_erp/core/theme/erp_theme.dart';
import 'package:crackers_erp/core/utils/inr_formatter.dart';
import 'package:crackers_erp/domain/models/godown.dart';
import 'package:crackers_erp/domain/models/product.dart';
import 'package:crackers_erp/domain/models/vehicle.dart';
import 'package:crackers_erp/ui/core/adaptive_shell.dart';
import 'package:crackers_erp/ui/core/erp_crud_widgets.dart';
import 'package:crackers_erp/ui/core/erp_status_widgets.dart';
import 'package:crackers_erp/ui/core/searchable_picker.dart';
import 'package:crackers_erp/ui/features/inventory/view_models/transfer_view_model.dart';
import 'package:crackers_erp/ui/features/inventory/views/stock_qty_view.dart';

class StockTransferScreen extends StatefulWidget {
  const StockTransferScreen({required this.viewModel, super.key});

  final TransferViewModel viewModel;

  @override
  State<StockTransferScreen> createState() => _StockTransferScreenState();
}

class _StockTransferScreenState extends State<StockTransferScreen> {
  final TextEditingController _remarksCtrl = TextEditingController();
  final TextEditingController _freightCtrl = TextEditingController();
  final TextEditingController _unloadingCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.viewModel.loadAll();
    });
  }

  @override
  void dispose() {
    _remarksCtrl.dispose();
    _freightCtrl.dispose();
    _unloadingCtrl.dispose();
    super.dispose();
  }

  void _syncRemarks(String value) {
    if (_remarksCtrl.text != value) {
      _remarksCtrl.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
    }
  }

  void _syncDouble(TextEditingController ctrl, double value) {
    final parsed = double.tryParse(ctrl.text.trim()) ?? 0;
    if ((parsed - value).abs() > 0.001) {
      final next = value == 0 ? '' : value.toStringAsFixed(2);
      ctrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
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

  Future<void> _handleSave() async {
    final ok = await widget.viewModel.saveTransfer();
    if (!mounted) return;
    if (ok && widget.viewModel.statusMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(widget.viewModel.statusMessage!),
          backgroundColor: ErpTheme.ordersEmerald,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ErpScreenScaffold(
      title: 'Stock Transfer',
      body: ListenableBuilder(
        listenable: widget.viewModel,
        builder: (context, _) {
          final vm = widget.viewModel;
          _syncRemarks(vm.remarks);
          _syncDouble(_freightCtrl, vm.freightCharge);
          _syncDouble(_unloadingCtrl, vm.unloadingCharge);

          if (vm.isLoading && vm.godowns.isEmpty && vm.vehicles.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }

          final vehicleOptions = vm.vehicles
              .map(
                (v) => SearchablePickerOption<Vehicle>(
                  value: v,
                  label: v.no,
                  subtitle: [
                    if (v.name != null && v.name!.isNotEmpty) v.name!,
                    '${v.drivers.length} driver(s)',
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
                  title: 'Stock Transfer Entry',
                  subtitle:
                      'Move materials or stock between godowns with live stock validation.',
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
                      minItemWidth: 210,
                      children: [
                        InputDecorator(
                          decoration: const InputDecoration(
                            labelText: 'Transfer No',
                            prefixIcon: Icon(Icons.tag_rounded, size: 18),
                          ),
                          child: Text(
                            vm.transferNumber,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              color: ErpTheme.slate900,
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: _pickDate,
                          borderRadius: BorderRadius.circular(14),
                          child: InputDecorator(
                            decoration: const InputDecoration(
                              labelText: 'Transfer Date',
                              prefixIcon: Icon(
                                Icons.calendar_today_outlined,
                                size: 18,
                              ),
                            ),
                            child: Text(
                              DateFormat('dd MMM yyyy').format(vm.date),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                color: ErpTheme.slate900,
                              ),
                            ),
                          ),
                        ),
                        SearchablePickerField<Vehicle>(
                          label: 'Vehicle *',
                          displayText: vm.selectedVehicle == null
                              ? ''
                              : '${vm.selectedVehicle!.no}${vm.selectedVehicle!.name != null ? ' (${vm.selectedVehicle!.name})' : ''}',
                          value: vm.selectedVehicle,
                          hintText: 'Select vehicle',
                          prefixIcon: Icons.local_shipping_outlined,
                          options: vehicleOptions,
                          onSelected: vm.selectVehicle,
                          onClear: () => vm.selectVehicle(null),
                        ),
                        DropdownButtonFormField<String>(
                          key: ValueKey(
                            'driver-${vm.selectedVehicle?.id ?? 'none'}-${vm.driverName}',
                          ),
                          isExpanded: true,
                          initialValue: vm.availableDrivers.any(
                                (d) => d.name == vm.driverName,
                              )
                              ? vm.driverName
                              : '',
                          decoration: const InputDecoration(
                            labelText: 'Driver',
                            prefixIcon: Icon(Icons.person_outline, size: 18),
                          ),
                          items: [
                            const DropdownMenuItem<String>(
                              value: '',
                              child: Text(
                                'Select Driver',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            ...vm.availableDrivers.map(
                              (d) => DropdownMenuItem<String>(
                                value: d.name,
                                child: Text(
                                  d.phone.isNotEmpty
                                      ? '${d.name} (${d.phone})'
                                      : d.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                          onChanged: (val) => vm.setDriverName(val ?? ''),
                        ),
                        TextField(
                          controller: _remarksCtrl,
                          onChanged: vm.setRemarks,
                          decoration: const InputDecoration(
                            labelText: 'Remarks (Optional)',
                            hintText: 'Transfer notes...',
                            prefixIcon: Icon(Icons.notes_outlined, size: 18),
                          ),
                        ),
                        TextField(
                          controller: _freightCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          onChanged: (val) => vm.setFreightCharge(
                            double.tryParse(val.trim()) ?? 0,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Transfer Freight (₹)',
                            hintText: '0.00',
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
                            labelText: 'Unloading / Loading (₹)',
                            hintText: '0.00',
                            prefixText: '₹',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'Items To Transfer',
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
                              label: const Text('Add Row'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        ...vm.rows.asMap().entries.map((entry) {
                          final idx = entry.key;
                          final row = entry.value;
                          final available = vm.effectiveAvailableForRow(row);
                          final selectableProducts = vm.selectableProductsForRow(
                            row,
                          );
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _TransferLineCard(
                              key: ValueKey(row.localId),
                              index: idx,
                              row: row,
                              availableQty: available,
                              products: selectableProducts,
                              stockQtyLookup: (p) => row.fromGodownId == null
                                  ? null
                                  : vm.stockQtyInGodown(row.fromGodownId!, p),
                              godowns: vm.godowns,
                              onSelectFromGodown: (g) =>
                                  vm.selectFromGodown(row.localId, g),
                              onSelectToGodown: (g) =>
                                  vm.selectToGodown(row.localId, g),
                              onSelectProduct: (p) =>
                                  vm.selectProduct(row.localId, p),
                              onPackLooseChanged: ({int? packs, num? looseQty}) =>
                                  vm.updateRowPackLoose(
                                    row.localId,
                                    packs: packs,
                                    looseQty: looseQty,
                                  ),
                              onQtyChanged: (qty) =>
                                  vm.updateRowQty(row.localId, qty),
                              onTransferAll: () =>
                                  vm.transferAllForRow(row.localId),
                              onRemove: () => vm.removeRow(row.localId),
                            ),
                          );
                        }),
                        OutlinedButton.icon(
                          onPressed: vm.addRow,
                          icon: const Icon(Icons.add_circle_outline),
                          label: const Text('Add Transfer Line'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 780;
                    final summary = Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            ErpStatTile(
                              label: 'Total Transfer Qty',
                              value: formatIndianCount(vm.totalQty),
                              accentColor: ErpTheme.purchasesOrange,
                              icon: Icons.swap_horiz_rounded,
                            ),
                            ErpStatTile(
                              label: 'Line Items',
                              value: '${vm.rows.length}',
                              accentColor: ErpTheme.godownTeal,
                              icon: Icons.list_alt_rounded,
                            ),
                            ErpStatTile(
                              label: 'Est Stock Value',
                              value: formatInr(vm.totalValue),
                              accentColor: ErpTheme.slate700,
                              icon: Icons.currency_rupee_rounded,
                            ),
                            if (vm.totalExtraFreight > 0)
                              ErpStatTile(
                                label: 'Dest Landed (+Freight)',
                                value: formatInr(vm.totalLandedValue),
                                accentColor: ErpTheme.ordersEmerald,
                                icon: Icons.local_shipping_outlined,
                              ),
                          ],
                        ),
                      ),
                    );

                    final action = Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [
                            ErpTheme.purchasesOrangeDark,
                            ErpTheme.purchasesOrange,
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: FilledButton.icon(
                        onPressed: vm.isSaving ? null : _handleSave,
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: ErpTheme.purchasesOrangeDark,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: vm.isSaving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.swap_horiz_rounded),
                        label: const Text(
                          'CONFIRM & TRANSFER',
                          style: TextStyle(fontWeight: FontWeight.w900),
                        ),
                      ),
                    );

                    if (!wide) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          summary,
                          const SizedBox(height: 12),
                          action,
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(flex: 7, child: summary),
                        const SizedBox(width: 12),
                        Expanded(flex: 4, child: action),
                      ],
                    );
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _TransferLineCard extends StatefulWidget {
  const _TransferLineCard({
    required this.index,
    required this.row,
    required this.availableQty,
    required this.products,
    required this.stockQtyLookup,
    required this.godowns,
    required this.onSelectFromGodown,
    required this.onSelectToGodown,
    required this.onSelectProduct,
    required this.onPackLooseChanged,
    required this.onQtyChanged,
    required this.onTransferAll,
    required this.onRemove,
    super.key,
  });

  final int index;
  final TransferLineDraft row;
  final num availableQty;
  final List<Product> products;
  final num? Function(Product product) stockQtyLookup;
  final List<Godown> godowns;
  final ValueChanged<Godown> onSelectFromGodown;
  final ValueChanged<Godown> onSelectToGodown;
  final ValueChanged<Product> onSelectProduct;
  final void Function({int? packs, num? looseQty}) onPackLooseChanged;
  final ValueChanged<num> onQtyChanged;
  final VoidCallback onTransferAll;
  final VoidCallback onRemove;

  @override
  State<_TransferLineCard> createState() => _TransferLineCardState();
}

class _TransferLineCardState extends State<_TransferLineCard> {
  late final TextEditingController _packsCtrl;
  late final TextEditingController _looseCtrl;
  late final TextEditingController _qtyCtrl;

  @override
  void initState() {
    super.initState();
    _packsCtrl = TextEditingController(text: '${widget.row.packs}');
    _looseCtrl = TextEditingController(
      text: widget.row.looseQty > 0 ? '${widget.row.looseQty}' : '',
    );
    _qtyCtrl = TextEditingController(text: '${widget.row.qty}');
  }

  @override
  void didUpdateWidget(covariant _TransferLineCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncInt(_packsCtrl, widget.row.packs);
    _syncInt(_looseCtrl, widget.row.looseQty, emptyWhenZero: true);
    _syncInt(_qtyCtrl, widget.row.qty);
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

  @override
  void dispose() {
    _packsCtrl.dispose();
    _looseCtrl.dispose();
    _qtyCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final hasSourceAndProduct =
        row.fromGodownId != null && row.productName.trim().isNotEmpty;
    final insufficient = hasSourceAndProduct && row.qty > widget.availableQty;

    final productOptions = widget.products.map((p) {
      final godownQty = widget.stockQtyLookup(p);
      final stockSummary = godownQty != null
          ? p.formatPackBreakdown(godownQty)
          : null;
      return SearchablePickerOption<Product>(
        value: p,
        label: p.name,
        subtitle: [
          p.code,
          p.type,
          if (p.isBundledRm) '${p.unitQty} ${p.effectiveBaseUnit}/${p.effectivePackUnit}',
          if (stockSummary != null) 'In Stock: $stockSummary',
        ].join(' • '),
        badge: stockSummary ?? p.code,
        badgeColor: ErpTheme.godownTeal,
      );
    }).toList();

    final selectedProduct = widget.products.cast<Product?>().firstWhere(
      (p) => p?.id == row.productId || p?.name == row.productName,
      orElse: () => null,
    );

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ErpTheme.slate50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: insufficient ? ErpTheme.dangerRose : ErpTheme.slate200,
        ),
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
                label: 'Line #${widget.index + 1}',
                backgroundColor: ErpTheme.purchasesOrangeSoft,
                foregroundColor: ErpTheme.purchasesOrangeDark,
              ),
              if (hasSourceAndProduct)
                ErpBadge(
                  label: 'Avail: ${row.formatBreakdown(widget.availableQty)}',
                  backgroundColor: ErpTheme.godownTealSoft,
                  foregroundColor: ErpTheme.godownTealDark,
                ),
              if (hasSourceAndProduct &&
                  widget.availableQty > 0 &&
                  row.qty != widget.availableQty)
                OutlinedButton(
                  onPressed: widget.onTransferAll,
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                  ),
                  child: Text(
                    'Transfer All (${widget.availableQty})',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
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
          if (row.productName.trim().isNotEmpty && row.qty > 0) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: StockQtyView(
                total: row.qty,
                unit: row.baseUnit,
                perPack: row.isBundledRm ? row.qtyPerPack : 1,
                packUnit: row.packUnit,
                amount: 'Value ${formatInr(row.value)}',
              ),
            ),
          ],
          const SizedBox(height: 10),
          ErpResponsiveFormGrid(
            minItemWidth: 200,
            spacing: 10,
            children: [
              DropdownButtonFormField<int?>(
                key: ValueKey('from-${row.localId}-${row.fromGodownId}'),
                isExpanded: true,
                initialValue: row.fromGodownId,
                decoration: const InputDecoration(
                  labelText: 'From Godown *',
                  prefixIcon: Icon(Icons.logout_rounded, size: 18),
                ),
                items: [
                  const DropdownMenuItem<int?>(
                    value: null,
                    child: Text(
                      'Select Source',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ...widget.godowns.map(
                    (g) => DropdownMenuItem<int?>(
                      value: g.id,
                      child: Text(g.name, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ],
                onChanged: (id) {
                  if (id == null) return;
                  final godown = widget.godowns.firstWhere((g) => g.id == id);
                  widget.onSelectFromGodown(godown);
                },
              ),
              DropdownButtonFormField<int?>(
                key: ValueKey('to-${row.localId}-${row.toGodownId}'),
                isExpanded: true,
                initialValue: row.toGodownId,
                decoration: const InputDecoration(
                  labelText: 'To Godown *',
                  prefixIcon: Icon(Icons.login_rounded, size: 18),
                ),
                items: [
                  const DropdownMenuItem<int?>(
                    value: null,
                    child: Text(
                      'Select Destination',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ...widget.godowns.map(
                    (g) => DropdownMenuItem<int?>(
                      value: g.id,
                      child: Text(g.name, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ],
                onChanged: (id) {
                  if (id == null) return;
                  final godown = widget.godowns.firstWhere((g) => g.id == id);
                  widget.onSelectToGodown(godown);
                },
              ),
              SearchablePickerField<Product>(
                label: row.fromGodownId != null
                    ? 'In-Stock Product *'
                    : 'Product *',
                displayText: row.productName,
                value: selectedProduct,
                hintText: row.fromGodownId != null && widget.products.isEmpty
                    ? 'No stock in source godown'
                    : 'Select product',
                prefixIcon: Icons.inventory_2_outlined,
                options: productOptions,
                onSelected: widget.onSelectProduct,
              ),
              if (row.isBundledRm) ...[
                TextField(
                  controller: _packsCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (val) => widget.onPackLooseChanged(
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
                  inputFormatters: qtyFormatters(row.baseUnit),
                  onChanged: (val) => widget.onPackLooseChanged(
                    looseQty: parseQty(val),
                  ),
                  decoration: InputDecoration(
                    labelText: '+ Loose (${row.baseUnit})',
                    hintText: '0',
                    suffixText: row.baseUnit,
                  ),
                ),
                TextField(
                  controller: _qtyCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: qtyFormatters(row.baseUnit),
                  onChanged: (val) =>
                      widget.onQtyChanged(parseQty(val)),
                  decoration: InputDecoration(
                    labelText: '= Transfer Qty (${row.baseUnit}) *',
                    suffixText: row.baseUnit,
                    errorText: insufficient
                        ? 'Avail: ${widget.availableQty} ${row.baseUnit}'
                        : null,
                  ),
                ),
              ] else
                TextField(
                  controller: _qtyCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: qtyFormatters(row.baseUnit),
                  onChanged: (val) =>
                      widget.onQtyChanged(parseQty(val)),
                  decoration: InputDecoration(
                    labelText: 'Transfer Qty (${row.baseUnit}) *',
                    suffixText: row.baseUnit,
                    errorText: insufficient
                        ? 'Available: ${widget.availableQty} ${row.baseUnit}'
                        : null,
                    helperText: hasSourceAndProduct && !insufficient
                        ? 'Stock Available: ${widget.availableQty} ${row.baseUnit}'
                        : null,
                  ),
                ),
              InputDecorator(
                decoration: const InputDecoration(labelText: 'Avg Rate'),
                child: Text(
                  formatInr(row.rate),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: ErpTheme.slate700,
                  ),
                ),
              ),
            ],
          ),
          if (hasSourceAndProduct && row.qty > 0) ...[
            const SizedBox(height: 8),
            Text(
              insufficient
                  ? 'Requested: ${row.formatBreakdown(row.qty)} — Exceeds ${row.fromGodownName} stock (${row.formatBreakdown(widget.availableQty)})'
                  : 'Moving: ${row.formatBreakdown(row.qty)}  •  Remaining in ${row.fromGodownName}: ${row.formatBreakdown(widget.availableQty - row.qty)}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: insufficient ? ErpTheme.dangerRose : ErpTheme.slate700,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
