import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:crackers_erp/core/theme/erp_theme.dart';
import 'package:crackers_erp/core/utils/inr_formatter.dart';
import 'package:crackers_erp/domain/models/vehicle.dart';
import 'package:crackers_erp/ui/core/adaptive_shell.dart';
import 'package:crackers_erp/ui/core/erp_crud_widgets.dart';
import 'package:crackers_erp/ui/core/erp_status_widgets.dart';
import 'package:crackers_erp/ui/core/searchable_picker.dart';
import 'package:crackers_erp/ui/features/inventory/view_models/factory_expenses_view_model.dart';

class FactoryExpensesScreen extends StatefulWidget {
  const FactoryExpensesScreen({required this.viewModel, super.key});

  final FactoryExpensesViewModel viewModel;

  @override
  State<FactoryExpensesScreen> createState() => _FactoryExpensesScreenState();
}

class _FactoryExpensesScreenState extends State<FactoryExpensesScreen> {
  final _amountCtrl = TextEditingController();
  final _paidToCtrl = TextEditingController();
  final _driverCtrl = TextEditingController();
  final _litresCtrl = TextEditingController();
  final _odoCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.viewModel.loadAll();
    });
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _paidToCtrl.dispose();
    _driverCtrl.dispose();
    _litresCtrl.dispose();
    _odoCtrl.dispose();
    _notesCtrl.dispose();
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

  @override
  Widget build(BuildContext context) {
    return ErpScreenScaffold(
      title: 'Factory Expenses',
      body: ListenableBuilder(
        listenable: widget.viewModel,
        builder: (context, _) {
          final vm = widget.viewModel;
          _syncDouble(_amountCtrl, vm.amount);
          _syncText(_paidToCtrl, vm.paidTo);
          _syncText(_driverCtrl, vm.driverName);
          _syncText(_litresCtrl, vm.litres);
          _syncText(_odoCtrl, vm.odometerKm);
          _syncText(_notesCtrl, vm.notes);

          if (vm.isLoading && vm.expenses.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }

          final s = vm.summary;
          final vehicleOptions = vm.vehicles
              .map(
                (v) => SearchablePickerOption<Vehicle>(
                  value: v,
                  label: v.no,
                  subtitle: v.name ?? '',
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
                  title: 'Factory Expenses & Monthly P&L',
                  subtitle:
                      'Track worker pickup diesel, officer & office expenses, EB & maintenance alongside Payroll and Sales.',
                  accentColor: ErpTheme.purchasesOrange,
                  actions: [
                    IconButton(
                      tooltip: 'Previous Month',
                      onPressed: () => vm.changeMonth(-1),
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Text(
                        DateFormat('MMM yyyy').format(vm.selectedMonth),
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Next Month',
                      onPressed: () => vm.changeMonth(1),
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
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
                // Monthly Overall P&L Summary
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    ErpStatTile(
                      label: 'RM + Freight',
                      value: formatInr(s.totalMaterialAndFreight),
                      accentColor: ErpTheme.slate700,
                      icon: Icons.inventory_2_outlined,
                    ),
                    ErpStatTile(
                      label: 'Payroll (incl. Monthly)',
                      value: formatInr(s.totalPayroll),
                      accentColor: ErpTheme.godownTeal,
                      icon: Icons.groups_outlined,
                    ),
                    ErpStatTile(
                      label: 'Diesel + Officer + Overheads',
                      value: formatInr(s.totalIndirectExpenses),
                      accentColor: ErpTheme.purchasesOrange,
                      icon: Icons.local_gas_station_outlined,
                    ),
                    ErpStatTile(
                      label: 'Overhead / Case (${s.casesPacked} cs)',
                      value: formatInr(s.overheadPerCase),
                      accentColor: ErpTheme.purchasesOrangeDark,
                      icon: Icons.pie_chart_outline_rounded,
                    ),
                    ErpStatTile(
                      label: 'Est. Sales (${formatInr(s.totalSales)}) Net',
                      value: formatInr(s.netMargin),
                      accentColor: s.netMargin >= 0
                          ? ErpTheme.ordersEmerald
                          : ErpTheme.dangerRose,
                      icon: Icons.trending_up_rounded,
                    ),
                    ErpStatTile(
                      label: 'GST Billed (Ref)',
                      value: formatInr(s.gstBilledTotal),
                      accentColor: ErpTheme.salesBlue,
                      icon: Icons.receipt_outlined,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // Add / Edit Expense Card
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                vm.isEditing
                                    ? 'Edit Expense'
                                    : 'Record Factory Expense',
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: ErpTheme.slate900,
                                ),
                              ),
                            ),
                            if (vm.isEditing)
                              OutlinedButton(
                                onPressed: vm.cancelEdit,
                                child: const Text('Cancel Edit'),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        ErpResponsiveFormGrid(
                          minItemWidth: 210,
                          children: [
                            InkWell(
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
                                  DateFormat('dd MMM yyyy').format(vm.date),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                            DropdownButtonFormField<String>(
                              key: ValueKey('exp-cat-${vm.category}'),
                              isExpanded: true,
                              initialValue: vm.category,
                              decoration: const InputDecoration(
                                labelText: 'Category *',
                              ),
                              items: FactoryExpensesViewModel.categories
                                  .map(
                                    (c) => DropdownMenuItem<String>(
                                      value: c,
                                      child: Text(
                                        c,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (val) {
                                if (val != null) vm.setCategory(val);
                              },
                            ),
                            TextField(
                              controller: _amountCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              onChanged: (val) =>
                                  vm.setAmount(double.tryParse(val.trim()) ?? 0),
                              decoration: const InputDecoration(
                                labelText: 'Amount (₹) *',
                                prefixText: '₹',
                              ),
                            ),
                            DropdownButtonFormField<String>(
                              key: ValueKey('exp-pay-${vm.paymentMode}'),
                              isExpanded: true,
                              initialValue: vm.paymentMode,
                              decoration: const InputDecoration(
                                labelText: 'Payment Mode',
                              ),
                              items: FactoryExpensesViewModel.paymentModes
                                  .map(
                                    (m) => DropdownMenuItem<String>(
                                      value: m,
                                      child: Text(m),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (val) {
                                if (val != null) vm.setPaymentMode(val);
                              },
                            ),
                            TextField(
                              controller: _paidToCtrl,
                              onChanged: vm.setPaidTo,
                              decoration: const InputDecoration(
                                labelText: 'Paid To / Bunk Name',
                                hintText: 'Optional',
                              ),
                            ),
                            if (vm.isVehicleCategory) ...[
                              SearchablePickerField<Vehicle>(
                                label: 'Vehicle',
                                displayText: vm.vehicleLabel,
                                value: vm.selectedVehicle,
                                hintText: 'Select vehicle or type custom',
                                prefixIcon: Icons.local_shipping_outlined,
                                options: vehicleOptions,
                                customActionLabel: 'Use custom vehicle',
                                onCustomAction: (custom) =>
                                    Vehicle(id: -1, no: custom),
                                onSelected: (v) {
                                  if (v.id == -1) {
                                    vm.setVehicleLabel(v.no);
                                  } else {
                                    vm.selectVehicle(v);
                                  }
                                },
                                onClear: () {
                                  vm.selectVehicle(null);
                                  vm.setVehicleLabel('');
                                },
                              ),
                              DropdownButtonFormField<String>(
                                key: ValueKey('exp-purp-${vm.tripPurpose}'),
                                isExpanded: true,
                                initialValue: vm.tripPurpose,
                                decoration: const InputDecoration(
                                  labelText: 'Trip Purpose',
                                ),
                                items: FactoryExpensesViewModel.tripPurposes
                                    .map(
                                      (p) => DropdownMenuItem<String>(
                                        value: p,
                                        child: Text(
                                          p,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (val) {
                                  if (val != null) vm.setTripPurpose(val);
                                },
                              ),
                              TextField(
                                controller: _litresCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                onChanged: vm.setLitres,
                                decoration: const InputDecoration(
                                  labelText: 'Diesel (Litres)',
                                  suffixText: 'L',
                                ),
                              ),
                              TextField(
                                controller: _odoCtrl,
                                keyboardType: TextInputType.number,
                                onChanged: vm.setOdometerKm,
                                decoration: const InputDecoration(
                                  labelText: 'Odometer (KM)',
                                  suffixText: 'km',
                                ),
                              ),
                              TextField(
                                controller: _driverCtrl,
                                onChanged: vm.setDriverName,
                                decoration: const InputDecoration(
                                  labelText: 'Driver',
                                ),
                              ),
                            ],
                            TextField(
                              controller: _notesCtrl,
                              onChanged: vm.setNotes,
                              decoration: const InputDecoration(
                                labelText: 'Notes / Details',
                                hintText: 'e.g. Worker pickup diesel / EB bill',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          onPressed: vm.isSaving
                              ? null
                              : () async {
                                  final messenger = ScaffoldMessenger.of(
                                    context,
                                  );
                                  final ok = await vm.saveExpense();
                                  if (ok &&
                                      mounted &&
                                      vm.statusMessage != null) {
                                    messenger.showSnackBar(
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
                          icon: vm.isSaving
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.save_rounded),
                          label: Text(
                            vm.isEditing ? 'UPDATE EXPENSE' : 'SAVE EXPENSE',
                            style: const TextStyle(fontWeight: FontWeight.w900),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                // Category Filter + Expense List
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final cat in [
                        'All',
                        ...FactoryExpensesViewModel.categories,
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(cat),
                            selected: vm.selectedCategoryFilter == cat,
                            onSelected: (_) => vm.setCategoryFilter(cat),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                if (vm.expenses.isEmpty)
                  const ErpEmptyState(
                    icon: Icons.account_balance_wallet_outlined,
                    title: 'No Expenses Recorded',
                    subtitle:
                        'Add diesel, officer, EB, or maintenance expenses for this month.',
                  )
                else
                  ...vm.expenses.map((exp) {
                    final busyDel = vm.deletingId == exp.id;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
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
                                  label: exp.number,
                                  backgroundColor: ErpTheme.purchasesOrangeSoft,
                                  foregroundColor: ErpTheme.purchasesOrangeDark,
                                ),
                                ErpBadge(
                                  label: exp.category,
                                  backgroundColor: ErpTheme.godownTealSoft,
                                  foregroundColor: ErpTheme.godownTealDark,
                                ),
                                Text(
                                  formatInr(exp.amount),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 16,
                                    color: ErpTheme.slate900,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              [
                                DateFormat('dd MMM yyyy').format(exp.date),
                                exp.paymentMode,
                                if (exp.paidTo != null) exp.paidTo!,
                                if (exp.vehicleLabel != null)
                                  exp.vehicleLabel!,
                                if (exp.litres != null)
                                  '${exp.litres!.toStringAsFixed(1)} L',
                                if (exp.odometerKm != null)
                                  '${exp.odometerKm} km',
                                if (exp.tripPurpose != null) exp.tripPurpose!,
                              ].join(' • '),
                              style: const TextStyle(
                                fontSize: 12,
                                color: ErpTheme.slate500,
                              ),
                            ),
                            if (exp.notes != null && exp.notes!.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                exp.notes!,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: ErpTheme.slate700,
                                ),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: () => vm.editExpense(exp),
                                  icon: const Icon(
                                    Icons.edit_outlined,
                                    size: 16,
                                  ),
                                  label: const Text('Edit'),
                                ),
                                const SizedBox(width: 8),
                                OutlinedButton.icon(
                                  onPressed: busyDel
                                      ? null
                                      : () async {
                                          final ok = await showErpConfirmDialog(
                                            context: context,
                                            title: 'Delete Expense?',
                                            message:
                                                'Delete ${exp.number} (${formatInr(exp.amount)})?',
                                            confirmLabel: 'Delete',
                                            destructive: true,
                                          );
                                          if (ok && mounted) {
                                            await vm.deleteExpense(exp);
                                          }
                                        },
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: ErpTheme.dangerRose,
                                  ),
                                  icon: busyDel
                                      ? const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.delete_outline_rounded,
                                          size: 16,
                                        ),
                                  label: const Text('Delete'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
              ],
            ),
          );
        },
      ),
    );
  }
}
