import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:crackers_erp/core/theme/erp_theme.dart';
import 'package:crackers_erp/core/utils/inr_formatter.dart';
import 'package:crackers_erp/domain/models/customer_ledger.dart';
import 'package:crackers_erp/ui/core/adaptive_shell.dart';
import 'package:crackers_erp/ui/core/erp_crud_widgets.dart';
import 'package:crackers_erp/ui/core/erp_status_widgets.dart';
import 'package:crackers_erp/ui/features/sales/view_models/customer_ledger_view_model.dart';

class CustomerLedgerScreen extends StatefulWidget {
  const CustomerLedgerScreen({required this.viewModel, super.key});

  final CustomerLedgerViewModel viewModel;

  @override
  State<CustomerLedgerScreen> createState() => _CustomerLedgerScreenState();
}

class _CustomerLedgerScreenState extends State<CustomerLedgerScreen> {
  final _searchCtrl = TextEditingController();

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

  Future<void> _openRecordPaymentDialog(CustomerLedgerRow row) async {
    DateTime payDate = DateTime.now();
    String mode = CustomerLedgerViewModel.paymentModes.first;
    final amtCtrl = TextEditingController(
      text: row.pendingBalance > 0 ? row.pendingBalance.toStringAsFixed(2) : '',
    );
    final refCtrl = TextEditingController();
    final notesCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('Record Payment • ${row.name}'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Current Pending Balance: ${formatInr(row.pendingBalance)}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      color: ErpTheme.purchasesOrangeDark,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                InkWell(
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: payDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(DateTime.now().year + 2),
                    );
                    if (picked != null) {
                      setDialogState(() => payDate = picked);
                    }
                  },
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: 'Receipt Date',
                      prefixIcon: Icon(Icons.calendar_today_outlined, size: 18),
                    ),
                    child: Text(DateFormat('dd MMM yyyy').format(payDate)),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: amtCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Amount Received (₹) *',
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: mode,
                  decoration: const InputDecoration(labelText: 'Payment Mode'),
                  items: [
                    for (final m in CustomerLedgerViewModel.paymentModes)
                      DropdownMenuItem(value: m, child: Text(m)),
                  ],
                  onChanged: (v) {
                    if (v != null) setDialogState(() => mode = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: refCtrl,
                  decoration: const InputDecoration(
                    labelText: 'UTR / Cheque / Reference No (Optional)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: notesCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Notes (Optional)',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: ErpTheme.salesBlue,
              ),
              child: const Text('Save Receipt'),
            ),
          ],
        ),
      ),
    );

    if (ok == true && mounted) {
      final amount = double.tryParse(amtCtrl.text.trim()) ?? 0;
      await widget.viewModel.recordPayment(
        customerId: row.id,
        date: payDate,
        amount: amount,
        paymentMode: mode,
        referenceNo: refCtrl.text,
        notes: notesCtrl.text,
      );
    }
  }

  Future<void> _openStatementDialog(CustomerLedgerRow row) async {
    final detail = await widget.viewModel.fetchDetail(row.id);
    if (!mounted || detail == null) return;
    final dateFmt = DateFormat('dd MMM yyyy');

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          '${detail.customerName}${detail.customerCity != null && detail.customerCity!.isNotEmpty ? ' (${detail.customerCity})' : ''} — Ledger',
        ),
        content: SizedBox(
          width: 720,
          height: 460,
          child: detail.entries.isEmpty
              ? const Center(
                  child: Text('No Estimates or Payments recorded yet.'),
                )
              : ListView.separated(
                  itemCount: detail.entries.length,
                  separatorBuilder: (_, _) => const Divider(height: 12),
                  itemBuilder: (_, idx) {
                    final e = detail.entries[idx];
                    return Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${e.refNo} • ${e.isEstimate ? 'Estimate Dispatch' : 'Payment (${e.mode})'}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                '${dateFmt.format(e.date)}${e.notes != null && e.notes!.isNotEmpty ? ' • ${e.notes}' : ''}',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: ErpTheme.slate500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Text(
                            e.debit > 0 ? '+ ${formatInr(e.debit)}' : '-',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: ErpTheme.slate900,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            e.credit > 0 ? '- ${formatInr(e.credit)}' : '-',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: ErpTheme.ordersEmerald,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            formatInr(e.balanceAfter),
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              color: e.balanceAfter > 0
                                  ? ErpTheme.purchasesOrangeDark
                                  : ErpTheme.ordersEmerald,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
        ),
        actions: [
          Text(
            'Closing Balance: ${formatInr(detail.currentBalance)}',
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
          FilledButton.icon(
            onPressed: detail.entries.isEmpty
                ? null
                : () => _printCustomerStatementPdf(detail),
            icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
            label: const Text('Print / Share PDF'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ErpScreenScaffold(
      title: 'Customer Ledger & Payments',
      body: ListenableBuilder(
        listenable: widget.viewModel,
        builder: (context, _) {
          final vm = widget.viewModel;
          if (vm.isLoading && vm.customers.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }
          final t = vm.totals;
          final list = vm.filteredCustomers;

          return DefaultTabController(
            length: 2,
            child: Column(
              children: [
                Material(
                  color: Colors.white,
                  child: TabBar(
                    labelColor: ErpTheme.salesBlue,
                    unselectedLabelColor: ErpTheme.slate500,
                    indicatorColor: ErpTheme.salesBlue,
                    labelStyle: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                    tabs: [
                      Tab(
                        icon: const Icon(
                          Icons.account_balance_wallet_outlined,
                          size: 18,
                        ),
                        // The longer name is cut off on a phone.
                        text: MediaQuery.sizeOf(context).width < 600
                            ? 'Estimate Ledger'
                            : 'Estimate Ledger (P&L Base)',
                      ),
                      Tab(
                        icon: const Icon(Icons.local_shipping_outlined, size: 18),
                        text: 'TRANS Tax-Only (${vm.transInvoices.length})',
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      RefreshIndicator(
                        onRefresh: vm.loadAll,
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                          children: [
                ErpSectionHeaderBar(
                  title: 'Customer Estimate Ledger & Payments',
                  subtitle:
                      'Tracks real Estimate receivables vs customer receipts (Cash, Bank/UPI, NEFT, Cheque).',
                  accentColor: ErpTheme.salesBlue,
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
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    ErpStatTile(
                      label: 'Total Estimate Sales',
                      value: formatInr(t.totalReceivable),
                      accentColor: ErpTheme.salesBlue,
                      icon: Icons.receipt_long_outlined,
                    ),
                    ErpStatTile(
                      label: 'Total Collected',
                      value: formatInr(t.totalCollected),
                      accentColor: ErpTheme.ordersEmerald,
                      icon: Icons.payments_outlined,
                    ),
                    ErpStatTile(
                      label: 'Total Pending Balance',
                      value: formatInr(t.totalPending),
                      accentColor: t.totalPending > 0
                          ? ErpTheme.purchasesOrangeDark
                          : ErpTheme.ordersEmerald,
                      icon: Icons.account_balance_wallet_outlined,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: vm.setSearchQuery,
                        decoration: const InputDecoration(
                          labelText: 'Search Customer / City / Mobile',
                          prefixIcon: Icon(Icons.search_rounded),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilterChip(
                      label: const Text('Pending Only'),
                      selected: vm.onlyPending,
                      onSelected: vm.setOnlyPending,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (list.isEmpty)
                  const ErpEmptyState(
                    icon: Icons.people_outline,
                    title: 'No Matching Customers',
                    subtitle: 'Try clearing the search or filter.',
                  )
                else
                  for (final c in list) ...[
                    Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${c.name}${c.city != null && c.city!.isNotEmpty ? ' • ${c.city}' : ''}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w900,
                                      fontSize: 15,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Estimates: ${formatInr(c.totalEstimates)} (${c.dispatchCount} dispatches)  •  Paid: ${formatInr(c.totalPaid)}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: ErpTheme.slate700,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  formatInr(c.pendingBalance),
                                  style: TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 16,
                                    color: c.pendingBalance > 0
                                        ? ErpTheme.purchasesOrangeDark
                                        : ErpTheme.ordersEmerald,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    OutlinedButton(
                                      onPressed: () =>
                                          _openStatementDialog(c),
                                      child: const Text('Ledger'),
                                    ),
                                    FilledButton(
                                      onPressed: vm.isSaving
                                          ? null
                                          : () => _openRecordPaymentDialog(c),
                                      style: FilledButton.styleFrom(
                                        backgroundColor: ErpTheme.salesBlue,
                                      ),
                                      child: const Text('Record Payment'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                if (vm.recentPayments.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const Text(
                    'RECENT PAYMENT RECEIPTS',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.8,
                      color: ErpTheme.slate700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final p in vm.recentPayments.take(15))
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        title: Text(
                          '${p.receiptNo} • ${p.customerName ?? 'Customer'}',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        subtitle: Text(
                          '${DateFormat('dd MMM yyyy').format(p.date)} • ${p.paymentMode}${p.referenceNo != null && p.referenceNo!.isNotEmpty ? ' • ${p.referenceNo}' : ''}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              formatInr(p.amount),
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                color: ErpTheme.ordersEmerald,
                                fontSize: 14,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Delete Receipt',
                              onPressed: vm.isSaving
                                  ? null
                                  : () async {
                                      final ok = await showErpConfirmDialog(
                                        context: context,
                                        title: 'Delete ${p.receiptNo}?',
                                        message:
                                            'Remove this payment receipt of ${formatInr(p.amount)}?',
                                        confirmLabel: 'Delete',
                                        destructive: true,
                                      );
                                      if (ok && mounted) {
                                        await vm.deletePayment(p.id);
                                      }
                                    },
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                color: ErpTheme.dangerRose,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
                      _buildTransTaxOnlyTab(vm),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildTransTaxOnlyTab(CustomerLedgerViewModel vm) {
    final dateFmt = DateFormat('dd MMM yyyy');
    return RefreshIndicator(
      onRefresh: vm.loadAll,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          ErpSectionHeaderBar(
            title: 'TRANS Tax-Only Register (Separate from P&L)',
            subtitle:
                'Transport customers billed on TRANS/26-27/ who pay GST only. Excluded from Estimate Ledger & P&L.',
            accentColor: ErpTheme.salesBlue,
            actions: [
              IconButton(
                tooltip: 'Refresh',
                onPressed: vm.isLoading ? null : vm.loadAll,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Total TRANS GST Payable',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: ErpTheme.slate500,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          formatInr(vm.transTotalTax),
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            color: ErpTheme.purchasesOrangeDark,
                          ),
                        ),
                      ],
                    ),
                  ),
                  ErpBadge(
                    label: '${vm.transInvoices.length} TRANS Bills',
                    backgroundColor: ErpTheme.purchasesOrangeSoft,
                    foregroundColor: ErpTheme.purchasesOrangeDark,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: vm.transInvoices.isEmpty
                  ? const ErpEmptyState(
                      icon: Icons.local_shipping_outlined,
                      title: 'No TRANS Bills Yet',
                      subtitle:
                          'Invoices created with TRANS/26-27/ appear here separately.',
                    )
                  : SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columns: const [
                          DataColumn(label: Text('Invoice No')),
                          DataColumn(label: Text('Date')),
                          DataColumn(label: Text('Customer')),
                          DataColumn(label: Text('Taxable'), numeric: true),
                          DataColumn(label: Text('GST Payable'), numeric: true),
                          DataColumn(label: Text('E-Way Bill')),
                          DataColumn(label: Text('Vehicle')),
                        ],
                        rows: vm.transInvoices.map((inv) {
                          final rawDate = inv['date']?.toString();
                          final dt = rawDate != null
                              ? DateTime.tryParse(rawDate)
                              : null;
                          final tax =
                              double.tryParse('${inv['tax'] ?? 0}') ?? 0;
                          final sub =
                              double.tryParse('${inv['subtotal'] ?? 0}') ?? 0;
                          return DataRow(
                            cells: [
                              DataCell(
                                Text(
                                  '${inv['number'] ?? ''}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              DataCell(
                                Text(dt != null ? dateFmt.format(dt) : '-'),
                              ),
                              DataCell(Text('${inv['customer'] ?? ''}')),
                              DataCell(Text(formatInr(sub))),
                              DataCell(
                                Text(
                                  formatInr(tax),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    color: ErpTheme.purchasesOrangeDark,
                                  ),
                                ),
                              ),
                              DataCell(Text('${inv['ewayBillNo'] ?? '-'}')),
                              DataCell(Text('${inv['vehicleNo'] ?? '-'}')),
                            ],
                          );
                        }).toList(),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _printCustomerStatementPdf(CustomerLedgerDetail detail) async {
  final doc = pw.Document();
  final dateFmt = DateFormat('dd MMM yyyy');
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(24),
      build: (ctx) => [
        pw.Text(
          'CUSTOMER ESTIMATE LEDGER STATEMENT',
          style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 4),
        pw.Text(
          'Customer: ${detail.customerName}'
          '${(detail.customerCity ?? '').isNotEmpty ? ' (${detail.customerCity})' : ''}',
          style: const pw.TextStyle(fontSize: 11),
        ),
        pw.Text(
          'Generated: ${dateFmt.format(DateTime.now())}',
          style: const pw.TextStyle(fontSize: 10),
        ),
        pw.SizedBox(height: 12),
        pw.TableHelper.fromTextArray(
          headers: const ['Date', 'Ref No', 'Type / Mode', 'Debit', 'Credit', 'Balance'],
          headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9.5),
          cellStyle: const pw.TextStyle(fontSize: 9),
          cellAlignments: {
            3: pw.Alignment.centerRight,
            4: pw.Alignment.centerRight,
            5: pw.Alignment.centerRight,
          },
          data: detail.entries
              .map(
                (e) => [
                  dateFmt.format(e.date),
                  e.refNo,
                  e.isEstimate ? 'Estimate Dispatch' : 'Payment (${e.mode})',
                  e.debit > 0 ? e.debit.toStringAsFixed(2) : '-',
                  e.credit > 0 ? e.credit.toStringAsFixed(2) : '-',
                  e.balanceAfter.toStringAsFixed(2),
                ],
              )
              .toList(),
        ),
        pw.SizedBox(height: 12),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Closing Pending Balance: INR ${detail.currentBalance.toStringAsFixed(2)}',
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
          ),
        ),
      ],
    ),
  );
  await Printing.layoutPdf(onLayout: (_) async => doc.save());
}

