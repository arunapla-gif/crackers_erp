import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';

import 'package:crackers_erp/core/theme/erp_theme.dart';
import 'package:crackers_erp/core/utils/inr_formatter.dart';
import 'package:crackers_erp/domain/models/sales_order.dart';
import 'package:crackers_erp/ui/core/adaptive_shell.dart';
import 'package:crackers_erp/ui/core/erp_crud_widgets.dart';
import 'package:crackers_erp/ui/core/erp_status_widgets.dart';
import 'package:crackers_erp/ui/features/factory_orders/views/factory_order_pdf.dart';
import 'package:crackers_erp/ui/features/production/views/estimate_slip_pdf.dart';
import 'package:crackers_erp/ui/features/sales/view_models/billing_view_model.dart';
import 'package:crackers_erp/ui/features/sales/view_models/pending_orders_view_model.dart';
import 'package:crackers_erp/ui/features/sales/views/proforma_pdf.dart';

class PendingOrdersScreen extends StatefulWidget {
  const PendingOrdersScreen({
    required this.viewModel,
    required this.billingViewModel,
    super.key,
  });

  final PendingOrdersViewModel viewModel;
  final BillingViewModel billingViewModel;

  @override
  State<PendingOrdersScreen> createState() => _PendingOrdersScreenState();
}

class _PendingOrdersScreenState extends State<PendingOrdersScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.viewModel.fetchOrders();
    });
  }

  Future<void> _approveLead(SalesOrder order) async {
    final ok = await showErpConfirmDialog(
      context: context,
      title: 'Approve Lead Customer?',
      message:
          'Convert "${order.displayCustomerName}" from a lead into a Master Customer?',
      confirmLabel: 'Approve Lead',
    );
    if (ok && mounted) {
      await widget.viewModel.approveLeadCustomer(order.id);
    }
  }

  Future<void> _approveAndCreatePerforma(SalesOrder order) async {
    final ok = await showErpConfirmDialog(
      context: context,
      title: 'Approve & Create Performa?',
      message:
          'Approve Order #${order.id} for ${order.displayCustomerName} and preload into Performa Billing?',
      confirmLabel: 'Approve & Load',
    );
    if (!ok || !mounted) return;
    final success = await widget.viewModel.approveOrderForPerforma(order);
    if (!success || !mounted) return;
    await widget.billingViewModel.initialize();
    widget.billingViewModel.loadSalesOrder(order);
    if (mounted) context.go('/billing');
  }

  Future<void> _rejectOrder(SalesOrder order) async {
    final ok = await showErpConfirmDialog(
      context: context,
      title: 'Reject Order #${order.id}?',
      message: 'This sales order will be marked as REJECTED.',
      confirmLabel: 'Reject Order',
      destructive: true,
    );
    if (ok && mounted) {
      await widget.viewModel.rejectOrder(order.id);
    }
  }

  Future<void> _printFactorySlip(SalesOrder order) async {
    final factoryOrder = await widget.viewModel.fetchFactorySlip(order.id);
    if (!mounted || factoryOrder == null) return;
    await Printing.layoutPdf(
      name: 'Factory_Order_${order.id}.pdf',
      onLayout: (_) => buildFactoryOrderPackingPdf(factoryOrder),
    );
  }

  Future<void> _printProforma(SalesOrder order) async {
    await Printing.layoutPdf(
      name: 'Proforma_${order.displayOrderNo}.pdf',
      onLayout: (_) => buildProformaOrderPdf(order),
    );
  }

  Future<void> _confirmProforma(SalesOrder order) async {
    final ok = await showErpConfirmDialog(
      context: context,
      title: 'Confirm Proforma ${order.displayOrderNo}?',
      message:
          'Move ${order.displayCustomerName} from Proforma Orders to Confirmed Orders?',
      confirmLabel: 'Confirm',
    );
    if (ok && mounted) {
      await widget.viewModel.confirmProformaOrder(order.id);
    }
  }

  Future<void> _openFulfillmentSplit(SalesOrder order) async {
    if (order.customerId == null) {
      await showErpConfirmDialog(
        context: context,
        title: 'Verify Customer First',
        message:
            'Please verify/approve the new customer lead before splitting or dispatching.',
        confirmLabel: 'OK',
      );
      return;
    }
    final overview = await widget.viewModel.fetchFulfillment(order.id);
    if (!mounted || overview == null) return;
    if (overview.godowns.isEmpty) return;

    int selectedGodownId = overview.godowns.first.id;
    int? selectedTransporterId = overview.transporters.isNotEmpty
        ? overview.transporters.first.id
        : null;
    final lrCtrl = TextEditingController();
    final vehCtrl = TextEditingController();
    final packCtrl = TextEditingController(
      text: order.packingCharge > 0
          ? order.packingCharge.toStringAsFixed(0)
          : '',
    );
    final lorryCtrl = TextEditingController();
    final qtyCtrls = <int, TextEditingController>{};

    void prefillForGodown(int gid) {
      for (final item in overview.items) {
        final avail = item.stockInGodown(gid);
        final suggested = item.pendingQty < avail ? item.pendingQty : avail;
        final ctrl = qtyCtrls.putIfAbsent(
          item.id,
          () => TextEditingController(),
        );
        ctrl.text = suggested > 0 ? '$suggested' : '0';
      }
    }

    prefillForGodown(selectedGodownId);

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            title: Text(
              'Fulfillment Split • ${order.displayOrderNo}',
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
            content: SizedBox(
              width: 680,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Customer: ${order.displayCustomerName}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: ErpTheme.slate700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            initialValue: selectedGodownId,
                            decoration: const InputDecoration(
                              labelText: 'Dispatch From Godown',
                            ),
                            items: [
                              for (final g in overview.godowns)
                                DropdownMenuItem(
                                  value: g.id,
                                  child: Text(g.name),
                                ),
                            ],
                            onChanged: (v) {
                              if (v == null) return;
                              setDialogState(() {
                                selectedGodownId = v;
                                prefillForGodown(v);
                              });
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            initialValue: selectedTransporterId,
                            decoration: const InputDecoration(
                              labelText: 'Transporter',
                            ),
                            items: [
                              for (final t in overview.transporters)
                                DropdownMenuItem(
                                  value: t.id,
                                  child: Text(
                                    t.city != null && t.city!.isNotEmpty
                                        ? '${t.name} (${t.city})'
                                        : t.name,
                                  ),
                                ),
                            ],
                            onChanged: (v) => setDialogState(() {
                              selectedTransporterId = v;
                            }),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: lrCtrl,
                            decoration: const InputDecoration(
                              labelText: 'LR No (Optional)',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: vehCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Vehicle No (Optional)',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: packCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Packing (₹)',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: lorryCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Lorry (₹)',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'ITEMS & LIVE GODOWN STOCK (CASES)',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: ErpTheme.slate500,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final item in overview.items) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: ErpTheme.slate50,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: ErpTheme.slate200),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.product,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Ord: ${item.orderedQty} • Disp: ${item.dispatchedQty} • Pend: ${item.pendingQty} • Stock here: ${item.stockInGodown(selectedGodownId)}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: ErpTheme.slate500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            SizedBox(
                              width: 90,
                              child: TextField(
                                controller: qtyCtrls[item.id],
                                keyboardType: TextInputType.number,
                                textAlign: TextAlign.center,
                                decoration: const InputDecoration(
                                  labelText: 'Dispatch',
                                  contentPadding: EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 8,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(null),
                child: const Text('Cancel'),
              ),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(ctx).pop('FACTORY'),
                icon: const Icon(Icons.factory_outlined, size: 18),
                label: const Text('Send Balance to Factory'),
              ),
              FilledButton.icon(
                onPressed: () => Navigator.of(ctx).pop('DISPATCH'),
                style: FilledButton.styleFrom(
                  backgroundColor: ErpTheme.ordersEmerald,
                ),
                icon: const Icon(Icons.local_shipping_outlined, size: 18),
                label: const Text('Dispatch & Estimate Slip'),
              ),
            ],
          );
        },
      ),
    );

    if (!mounted) return;
    if (action == 'FACTORY') {
      await widget.viewModel.sendOrderToFactory(order.id);
    } else if (action == 'DISPATCH') {
      final dispatchItems = <Map<String, dynamic>>[];
      for (final item in overview.items) {
        final q = int.tryParse(qtyCtrls[item.id]?.text.trim() ?? '0') ?? 0;
        if (q > 0 && item.productId != null) {
          dispatchItems.add({
            'productId': item.productId,
            'cartons': q,
            'rate': item.rate,
          });
        }
      }
      if (dispatchItems.isEmpty) return;
      final record = await widget.viewModel.dispatchOrderFromGodown(
        salesOrderId: order.id,
        fromGodownId: selectedGodownId,
        customerId: order.customerId,
        customerName: order.displayCustomerName,
        transporterId: selectedTransporterId,
        lrNumber: lrCtrl.text,
        vehicleNo: vehCtrl.text,
        discountPct: order.discountPct,
        packingCharge: double.tryParse(packCtrl.text.trim()) ?? 0,
        lorryCharge: double.tryParse(lorryCtrl.text.trim()) ?? 0,
        items: dispatchItems,
      );
      if (record != null && mounted) {
        await Printing.layoutPdf(
          name: 'Estimate_${record.displayEstimateNo}.pdf',
          onLayout: (_) => buildDispatchEstimateSlipPdf(record),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.viewModel,
      builder: (context, _) {
        final vm = widget.viewModel;
        return ErpScreenScaffold(
          title: 'Pending Sales Orders',
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1120),
                    child: ErpSectionHeaderBar(
                      accentColor: ErpTheme.salesBlue,
                      title: 'Pending & Approved Orders',
                      subtitle:
                          'Review Sales Representative orders, verify leads, or open Performa Billing.',
                      actions: [
                        SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(
                              value: 'PENDING',
                              label: Text('CONFIRMED'),
                            ),
                            ButtonSegment(
                              value: 'PROFORMA',
                              label: Text('PROFORMAS'),
                            ),
                            ButtonSegment(
                              value: 'APPROVED',
                              label: Text('APPROVED'),
                            ),
                          ],
                          selected: {vm.activeTab},
                          onSelectionChanged: (sel) {
                            if (sel.isNotEmpty) vm.setTab(sel.first);
                          },
                        ),
                        OutlinedButton.icon(
                          onPressed: vm.isLoading ? null : vm.fetchOrders,
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: const Text('Refresh'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (vm.errorMessage != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1120),
                    child: ErpErrorBanner(
                      message: vm.errorMessage!,
                      onRetry: vm.fetchOrders,
                    ),
                  ),
                ),
              if (vm.successMessage != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1120),
                    child: ErpSuccessBanner(
                      message: vm.successMessage!,
                      onDismiss: vm.clearMessages,
                    ),
                  ),
                ),
              Expanded(
                child: vm.isLoading && vm.orders.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : vm.orders.isEmpty
                    ? Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 600),
                          child: const ErpEmptyState(
                            icon: Icons.thumb_up_alt_outlined,
                            title: 'All Caught Up!',
                            subtitle:
                                'There are no orders in this queue right now.',
                          ),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: vm.fetchOrders,
                        child: ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                          itemCount: vm.orders.length,
                          itemBuilder: (context, index) {
                            final order = vm.orders[index];
                            return Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 1120),
                                child: Padding(
                                  padding: const EdgeInsets.only(bottom: 14),
                                  child: _OrderCard(
                                    order: order,
                                    activeTab: vm.activeTab,
                                    isBusy: vm.isBusyAction,
                                    onApproveLead: () => _approveLead(order),
                                    onVerifyLeadInMaster: () {
                                      if (order.newCustomerData != null) {
                                        context.go(
                                          '/customers',
                                          extra: VerifyCustomerLeadArgs(
                                            orderId: order.id,
                                            leadData: order.newCustomerData!,
                                          ),
                                        );
                                      }
                                    },
                                    onApproveAndCreatePerforma: () =>
                                        _approveAndCreatePerforma(order),
                                    onConfirmProforma: () =>
                                        _confirmProforma(order),
                                    onReject: () => _rejectOrder(order),
                                    onPrintFactory: () =>
                                        _printFactorySlip(order),
                                    onPrintProforma: () =>
                                        _printProforma(order),
                                    onFulfillmentSplit: () =>
                                        _openFulfillmentSplit(order),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({
    required this.order,
    required this.activeTab,
    required this.isBusy,
    required this.onApproveLead,
    required this.onVerifyLeadInMaster,
    required this.onApproveAndCreatePerforma,
    required this.onConfirmProforma,
    required this.onReject,
    required this.onPrintFactory,
    required this.onPrintProforma,
    required this.onFulfillmentSplit,
  });

  final SalesOrder order;
  final String activeTab;
  final bool isBusy;
  final VoidCallback onApproveLead;
  final VoidCallback onVerifyLeadInMaster;
  final VoidCallback onApproveAndCreatePerforma;
  final VoidCallback onConfirmProforma;
  final VoidCallback onReject;
  final VoidCallback onPrintFactory;
  final VoidCallback onPrintProforma;
  final VoidCallback onFulfillmentSplit;

  @override
  Widget build(BuildContext context) {
    final lead = order.newCustomerData;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            color: ErpTheme.slate50,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          ErpBadge(
                            label: activeTab == 'PENDING'
                                ? 'CONFIRMED ORDER'
                                : activeTab == 'PROFORMA'
                                ? 'PROFORMA (CUSTOMER REVIEW)'
                                : 'APPROVED',
                            backgroundColor: activeTab == 'PENDING'
                                ? ErpTheme.salesBlueSoft
                                : activeTab == 'PROFORMA'
                                ? ErpTheme.productionAmberSoft
                                : ErpTheme.ordersEmeraldSoft,
                            foregroundColor: activeTab == 'PENDING'
                                ? ErpTheme.salesBlueDark
                                : activeTab == 'PROFORMA'
                                ? ErpTheme.productionAmber
                                : ErpTheme.ordersEmerald,
                          ),
                          ErpBadge(
                            label: order.displayOrderNo,
                            backgroundColor: ErpTheme.slate200,
                            foregroundColor: ErpTheme.slate800,
                          ),
                          if (order.isNewLead)
                            const ErpBadge(
                              label: 'NEW LEAD',
                              backgroundColor: ErpTheme.salesBlueSoft,
                              foregroundColor: ErpTheme.salesBlueDark,
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        order.displayCustomerName,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                          color: ErpTheme.slate900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Submitted by ${order.repUsername ?? 'Rep'} • ${DateFormat('dd MMM yyyy').format(order.createdAt)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: ErpTheme.slate500,
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text(
                      'ORDER SUBTOTAL',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        color: ErpTheme.slate400,
                      ),
                    ),
                    Text(
                      formatInr(order.effectiveTotal),
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: ErpTheme.slate900,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (order.isNewLead && lead != null) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: ErpTheme.salesBlueSoft.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: ErpTheme.salesBlue.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'LEAD INFORMATION',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.8,
                            color: ErpTheme.salesBlueDark,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 20,
                          runSpacing: 8,
                          children: [
                            _kv('Mobile', lead.mobile),
                            _kv('GSTIN', lead.gstin.toUpperCase()),
                            _kv('Aadhaar/PAN', lead.idNumber),
                            _kv('City', lead.city),
                            _kv('Pincode', lead.pincode),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton(
                            onPressed: isBusy ? null : onApproveLead,
                            style: FilledButton.styleFrom(
                              backgroundColor: ErpTheme.salesBlue,
                            ),
                            child: const Text('Approve Lead & Add to Master'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                const Text(
                  'REQUESTED ITEMS',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.8,
                    color: ErpTheme.slate400,
                  ),
                ),
                const SizedBox(height: 8),
                for (final item in order.items)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.product,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: ErpTheme.slate800,
                            ),
                          ),
                        ),
                        Text(
                          '${item.qty} cs  ×  ${formatInr(item.rate)}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: ErpTheme.slate500,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Text(
                          formatInr(item.total),
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            color: ErpTheme.slate900,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            color: ErpTheme.slate50,
            child: activeTab == 'PENDING'
                ? Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    runSpacing: 8,
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Wrap(
                        spacing: 8,
                        children: [
                          TextButton(
                            onPressed: isBusy ? null : onReject,
                            style: TextButton.styleFrom(
                              foregroundColor: ErpTheme.dangerRose,
                            ),
                            child: const Text(
                              'REJECT ORDER',
                              style: TextStyle(fontWeight: FontWeight.w900),
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: onPrintProforma,
                            icon: const Icon(
                              Icons.picture_as_pdf_outlined,
                              size: 16,
                            ),
                            label: const Text('Proforma PDF'),
                          ),
                        ],
                      ),
                      if (order.isNewLead)
                        FilledButton.icon(
                          onPressed: isBusy ? null : onVerifyLeadInMaster,
                          style: FilledButton.styleFrom(
                            backgroundColor: ErpTheme.productionAmber,
                          ),
                          icon: const Icon(Icons.warning_amber_rounded, size: 18),
                          label: const Text('Verify Lead in Master'),
                        )
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: isBusy ? null : onFulfillmentSplit,
                              icon: const Icon(
                                Icons.call_split_rounded,
                                size: 18,
                              ),
                              label: const Text('Check Stock & Split'),
                            ),
                            FilledButton(
                              onPressed:
                                  isBusy ? null : onApproveAndCreatePerforma,
                              style: FilledButton.styleFrom(
                                backgroundColor: ErpTheme.salesBlueDark,
                              ),
                              child: const Text('Approve & Create Performa'),
                            ),
                          ],
                        ),
                    ],
                  )
                : activeTab == 'PROFORMA'
                ? Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    runSpacing: 8,
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Wrap(
                        spacing: 8,
                        children: [
                          TextButton(
                            onPressed: isBusy ? null : onReject,
                            style: TextButton.styleFrom(
                              foregroundColor: ErpTheme.dangerRose,
                            ),
                            child: const Text(
                              'REJECT',
                              style: TextStyle(fontWeight: FontWeight.w900),
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: onPrintProforma,
                            icon: const Icon(
                              Icons.picture_as_pdf_outlined,
                              size: 16,
                            ),
                            label: const Text('Proforma PDF'),
                          ),
                        ],
                      ),
                      FilledButton.icon(
                        onPressed: isBusy ? null : onConfirmProforma,
                        style: FilledButton.styleFrom(
                          backgroundColor: ErpTheme.ordersEmerald,
                        ),
                        icon: const Icon(
                          Icons.check_circle_outline_rounded,
                          size: 18,
                        ),
                        label: const Text('Confirm to Admin'),
                      ),
                    ],
                  )
                : Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: isBusy ? null : onFulfillmentSplit,
                        icon: const Icon(Icons.call_split_rounded, size: 18),
                        label: const Text('Dispatch / Split'),
                      ),
                      OutlinedButton.icon(
                        onPressed: onPrintProforma,
                        icon: const Icon(
                          Icons.picture_as_pdf_outlined,
                          size: 18,
                        ),
                        label: const Text('Proforma PDF'),
                      ),
                      FilledButton.icon(
                        onPressed: onPrintFactory,
                        style: FilledButton.styleFrom(
                          backgroundColor: ErpTheme.ordersEmerald,
                        ),
                        icon: const Icon(Icons.print_rounded, size: 18),
                        label: const Text('Print Factory Order'),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _kv(String label, String val) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: ErpTheme.slate500,
          ),
        ),
        Text(
          val.trim().isEmpty ? '-' : val,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w800,
            color: ErpTheme.slate900,
          ),
        ),
      ],
    );
  }
}
