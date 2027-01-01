import 'package:flutter/material.dart';

import 'package:crackers_erp/core/theme/erp_theme.dart';
import 'package:crackers_erp/core/utils/inr_formatter.dart';
import 'package:crackers_erp/ui/core/adaptive_shell.dart';
import 'package:crackers_erp/ui/core/erp_crud_widgets.dart';
import 'package:crackers_erp/ui/core/erp_status_widgets.dart';
import 'package:crackers_erp/ui/features/inventory/view_models/stock_view_model.dart';
import 'package:crackers_erp/ui/features/inventory/views/stock_qty_view.dart';

class GodownStockScreen extends StatefulWidget {
  const GodownStockScreen({required this.viewModel, super.key});

  final StockViewModel viewModel;

  @override
  State<GodownStockScreen> createState() => _GodownStockScreenState();
}

class _GodownStockScreenState extends State<GodownStockScreen> {
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.viewModel.loadAll();
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ErpScreenScaffold(
      title: 'Godown Stock Ledger',
      body: ListenableBuilder(
        listenable: widget.viewModel,
        builder: (context, _) {
          final vm = widget.viewModel;
          final filtered = vm.filteredEntries;

          if (vm.isLoading && vm.entries.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }

          return RefreshIndicator(
            onRefresh: vm.loadAll,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                ErpSectionHeaderBar(
                  title: 'Godown Stock Ledger',
                  subtitle:
                      'Live inventory balances and weighted average valuation per godown.',
                  accentColor: ErpTheme.godownTeal,
                  actions: [
                    IconButton(
                      tooltip: 'Refresh Stock',
                      onPressed: vm.isLoading ? null : vm.loadAll,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (vm.errorMessage != null) ...[
                  ErpErrorBanner(
                    message: vm.errorMessage!,
                    onRetry: vm.loadAll,
                  ),
                  const SizedBox(height: 10),
                ],
                if (vm.factoryRmLowStockCount > 0) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFDE68A)),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.warning_amber_rounded,
                          color: Color(0xFFB45309),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Low-Stock Alert: ${vm.factoryRmLowStockCount} raw material(s) in Factory RM are at or below ${StockViewModel.lowStockThreshold} qty.',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF92400E),
                            ),
                          ),
                        ),
                        FilterChip(
                          label: const Text('Low Stock Only'),
                          selected: vm.onlyLowStock,
                          onSelected: vm.setOnlyLowStock,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    ErpStatTile(
                      label: 'Stock Lines',
                      value: '${filtered.length}',
                      accentColor: ErpTheme.godownTeal,
                      icon: Icons.inventory_2_outlined,
                    ),
                    ErpStatTile(
                      label: 'Total Stock Value',
                      value: formatInr(vm.totalStockValue),
                      accentColor: ErpTheme.ordersEmerald,
                      icon: Icons.currency_rupee_rounded,
                    ),
                  ],
                ),
                if (vm.qtyByUnit.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  _QtyByUnitCard(totals: vm.qtyByUnit),
                ],
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: ErpResponsiveFormGrid(
                      minItemWidth: 250,
                      children: [
                        DropdownButtonFormField<int?>(
                          initialValue: vm.selectedGodownId,
                          decoration: const InputDecoration(
                            labelText: 'Filter Godown',
                            prefixIcon: Icon(Icons.warehouse_outlined),
                          ),
                          items: [
                            const DropdownMenuItem<int?>(
                              value: null,
                              child: Text('All Godowns'),
                            ),
                            ...vm.godowns.map(
                              (g) => DropdownMenuItem<int?>(
                                value: g.id,
                                child: Text(g.name),
                              ),
                            ),
                          ],
                          onChanged: vm.setGodownFilter,
                        ),
                        TextField(
                          controller: _searchCtrl,
                          onChanged: vm.setSearchQuery,
                          decoration: InputDecoration(
                            labelText: 'Search Product / Godown',
                            hintText: 'Type product name...',
                            prefixIcon: const Icon(Icons.search),
                            suffixIcon: _searchCtrl.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      vm.setSearchQuery('');
                                    },
                                  )
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (filtered.isEmpty)
                  const ErpEmptyState(
                    icon: Icons.warehouse_outlined,
                    title: 'No Stock Available',
                    subtitle:
                        'Stock balances appear once purchases or inward transfers are recorded.',
                  )
                else
                  ...filtered.map((item) {
                    final matchedProduct = vm.productForEntry(item);
                    final baseUnitLabel = matchedProduct != null
                        ? matchedProduct.effectiveBaseUnit
                        : '';
                    final bundled =
                        matchedProduct != null && matchedProduct.isBundledRm;
                    final qtyView = StockQtyView(
                      total: item.qty,
                      unit: baseUnitLabel.isNotEmpty ? baseUnitLabel : 'Qty',
                      perPack: bundled ? matchedProduct.unitQty : 1,
                      packUnit: matchedProduct?.effectivePackUnit ?? 'Pack',
                      amount: formatInr(item.value),
                    );
                    final isPhone = MediaQuery.sizeOf(context).width < 720;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              CircleAvatar(
                                backgroundColor: ErpTheme.godownTealSoft,
                                child: const Icon(
                                  Icons.inventory_2_outlined,
                                  color: ErpTheme.godownTeal,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.product,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: ErpTheme.slate900,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 4,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        ErpBadge(
                                          label: item.godown?.name ??
                                              'Godown #${item.godownId}',
                                          backgroundColor: ErpTheme.godownTealSoft,
                                          foregroundColor: ErpTheme.godownTealDark,
                                        ),
                                        if (vm.isLowStockFactoryRm(item))
                                          const ErpBadge(
                                            label: 'LOW STOCK',
                                            backgroundColor: Color(0xFFFEE2E2),
                                            foregroundColor: Color(0xFFB91C1C),
                                          ),
                                        Text(
                                          'Avg Rate: ${formatInr(item.avgRate)}${baseUnitLabel.isNotEmpty ? '/$baseUnitLabel' : ''}',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: ErpTheme.slate500,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              if (!isPhone) ...[
                                const SizedBox(width: 10),
                                qtyView,
                              ],
                            ],
                          ),
                            if (isPhone) ...[
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerRight,
                                child: qtyView,
                              ),
                            ],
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

class _QtyByUnitCard extends StatelessWidget {
  const _QtyByUnitCard({required this.totals});

  final Map<String, num> totals;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ErpTheme.slate200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Total Quantity',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: ErpTheme.slate500,
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 22,
            runSpacing: 4,
            children: [
              for (final entry in totals.entries)
                Text.rich(
                  TextSpan(
                    text: formatIndianCount(entry.value),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: ErpTheme.slate900,
                    ),
                    children: [
                      TextSpan(
                        text: ' ${entry.key}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: ErpTheme.slate500,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
