import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:crackers_erp/domain/models/json_helpers.dart';
import 'package:crackers_erp/core/theme/erp_theme.dart';
import 'package:crackers_erp/ui/core/adaptive_shell.dart';
import 'package:crackers_erp/ui/core/erp_crud_widgets.dart';
import 'package:crackers_erp/ui/core/erp_status_widgets.dart';
import 'package:crackers_erp/ui/features/admin/view_models/eway_bill_report_view_model.dart';

class EwayBillReportScreen extends StatefulWidget {
  const EwayBillReportScreen({required this.viewModel, super.key});

  final EwayBillReportViewModel viewModel;

  @override
  State<EwayBillReportScreen> createState() => _EwayBillReportScreenState();
}

class _EwayBillReportScreenState extends State<EwayBillReportScreen> {
  static const JsonEncoder _prettyEncoder = JsonEncoder.withIndent('  ');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.viewModel.initialize();
    });
  }

  String _formatPayload(Object? payload) {
    if (payload == null) return 'null';
    if (payload is String) return payload;
    try {
      return _prettyEncoder.convert(payload);
    } catch (_) {
      return payload.toString();
    }
  }

  Future<void> _copyJson(String label, String content) async {
    await Clipboard.setData(ClipboardData(text: content));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('$label copied to clipboard.')));
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.viewModel;
    final embedded = ErpShellScope.isEmbeddedShell(context);

    return ErpScreenScaffold(
      title: 'E-Way Bill Fetcher',
      actions: [
        IconButton(
          onPressed: vm.isLoading ? null : vm.fetchReport,
          icon: const Icon(Icons.refresh_rounded),
          tooltip: 'Refresh',
        ),
      ],
      body: ListenableBuilder(
        listenable: vm,
        builder: (context, _) {
          final report = vm.report;
          return RefreshIndicator(
            onRefresh: vm.fetchReport,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (embedded) ...[
                  ErpSectionHeaderBar(
                    title: 'E-Way Bill Auto-Fetcher',
                    subtitle:
                        'Automatically sync past E-way bills directly from government servers.',
                    accentColor: ErpTheme.adminSlate,
                    actions: const [
                      ErpBadge(
                        label: 'GOV.IN PORTAL',
                        backgroundColor: ErpTheme.ordersEmeraldSoft,
                        foregroundColor: ErpTheme.ordersEmerald,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ] else ...[
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: ErpBadge(
                      label: 'GOV.IN PORTAL',
                      backgroundColor: ErpTheme.ordersEmeraldSoft,
                      foregroundColor: ErpTheme.ordersEmerald,
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              'Timeframe:',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: ErpTheme.slate700,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 175,
                                ),
                                child: DropdownButtonFormField<int>(
                                initialValue: vm.days,
                                isExpanded: true,
                                isDense: true,
                                items: EwayBillReportViewModel
                                    .availableDayRanges
                                    .map(
                                      (d) => DropdownMenuItem(
                                        value: d,
                                        child: Text('Last $d Days'),
                                      ),
                                    )
                                    .toList(),
                                onChanged: vm.isLoading
                                    ? null
                                    : (val) {
                                        if (val != null) vm.setDays(val);
                                      },
                                ),
                              ),
                            ),
                          ],
                        ),
                        FilledButton.icon(
                          onPressed: vm.isLoading ? null : vm.fetchReport,
                          style: FilledButton.styleFrom(
                            backgroundColor: ErpTheme.adminSlate,
                          ),
                          icon: vm.isLoading
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.sync_rounded),
                          label: Text(vm.isLoading ? 'Syncing...' : 'Refresh'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                if (vm.successMessage != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFDCFCE7),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF86EFAC)),
                    ),
                    child: Text(
                      vm.successMessage!,
                      style: const TextStyle(
                        color: Color(0xFF166534),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                _EwayMonitorSection(vm: vm),
                const SizedBox(height: 14),
                if (vm.errorMessage != null) ...[
                  ErpErrorBanner(
                    message:
                        'API Connection Error: ${vm.errorMessage!}\nThe Whitebooks / NIC servers may be experiencing downtime or rate limits. Try again in a few minutes.',
                    onRetry: vm.fetchReport,
                  ),
                  const SizedBox(height: 14),
                ],
                if (vm.isLoading && report == null)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        vertical: 48,
                        horizontal: 20,
                      ),
                      child: Column(
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 16),
                          Text(
                            'Contacting Government Servers',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: ErpTheme.slate900,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Authenticating via Whitebooks and retrieving multi-day ledgers...',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: ErpTheme.slate500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (report != null) ...[
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final cols = constraints.maxWidth >= 700 ? 3 : 1;
                      const spacing = 10.0;
                      final w =
                          (constraints.maxWidth - spacing * (cols - 1)) / cols;
                      return Wrap(
                        spacing: spacing,
                        runSpacing: spacing,
                        children: [
                          SizedBox(
                            width: w,
                            child: ErpStatTile(
                              label: 'TOTAL DAYS SCANNED',
                              value: '${vm.days}',
                              accentColor: ErpTheme.adminSlate,
                              icon: Icons.calendar_today_outlined,
                            ),
                          ),
                          SizedBox(
                            width: w,
                            child: ErpStatTile(
                              label: 'SUCCESSFUL PULLS',
                              value: '${report.totalDaysSuccess}',
                              accentColor: ErpTheme.ordersEmerald,
                              icon: Icons.check_circle_outline_rounded,
                            ),
                          ),
                          SizedBox(
                            width: w,
                            child: ErpStatTile(
                              label: 'FAILED PULLS',
                              value: '${report.totalDaysFailed}',
                              accentColor: ErpTheme.dangerRose,
                              icon: Icons.error_outline_rounded,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  Card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Raw Data Feeds by Date',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: ErpTheme.slate900,
                                ),
                              ),
                              SizedBox(height: 4),
                              Text(
                                'If standard NIC encryption is required by the API, data objects may appear encrypted or throw errors below.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: ErpTheme.slate500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 1, color: ErpTheme.slate200),
                        ...report.results.map((dayObj) {
                          final formatted = _formatPayload(dayObj.data);
                          return Container(
                            padding: const EdgeInsets.all(16),
                            decoration: const BoxDecoration(
                              border: Border(
                                bottom: BorderSide(color: ErpTheme.slate100),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    ErpBadge(
                                      label: 'Date: ${displayIsoDate(dayObj.date)}',
                                      backgroundColor: ErpTheme.adminSlateSoft,
                                      foregroundColor: ErpTheme.adminSlate,
                                    ),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.check_rounded,
                                          size: 16,
                                          color: ErpTheme.ordersEmerald,
                                        ),
                                        const SizedBox(width: 4),
                                        const Text(
                                          'Successful Connection',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: ErpTheme.ordersEmerald,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        IconButton(
                                          onPressed: () => _copyJson(
                                            dayObj.date,
                                            formatted,
                                          ),
                                          icon: const Icon(
                                            Icons.copy,
                                            size: 16,
                                          ),
                                          tooltip: 'Copy JSON',
                                          visualDensity: VisualDensity.compact,
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: ErpTheme.slate900,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: SelectableText(
                                      formatted,
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 11,
                                        color: Color(0xFF34D399),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                        ...report.errors.map((errObj) {
                          final formatted = _formatPayload(errObj.error);
                          return Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: ErpTheme.dangerRoseSoft.withValues(
                                alpha: 0.35,
                              ),
                              border: const Border(
                                bottom: BorderSide(color: ErpTheme.slate100),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    ErpBadge(
                                      label: 'Date: ${displayIsoDate(errObj.date)}',
                                      backgroundColor: ErpTheme.slate100,
                                      foregroundColor: ErpTheme.slate700,
                                    ),
                                    const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.close_rounded,
                                          size: 16,
                                          color: ErpTheme.dangerRose,
                                        ),
                                        SizedBox(width: 4),
                                        Text(
                                          'Fetch Failed',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: ErpTheme.dangerRose,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF881337),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: SelectableText(
                                      formatted,
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 11,
                                        color: Color(0xFFFECDD3),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                        if (report.results.isEmpty && report.errors.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(32),
                            child: Center(
                              child: Text(
                                'No data processed.',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: ErpTheme.slate400,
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
          );
        },
      ),
    );
  }
}

class _EwayMonitorSection extends StatelessWidget {
  const _EwayMonitorSection({required this.vm});

  final EwayBillReportViewModel vm;

  List<Map<String, dynamic>> _list(String key) {
    final raw = vm.buckets[key];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList();
    }
    return const [];
  }

  @override
  Widget build(BuildContext context) {
    final mismatches = _list('mismatchAlerts');
    final dmWatch = _list('dm24hWatch');
    final partAGodown = _list('partAAtGodown');
    final expiredRetaken = _list('expiredAndRetaken');
    final monthly = _list('monthlySummary');

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The server's note goes below the heading when both do not fit on
            // one line, so it can never squeeze the heading on a phone.
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 4,
                children: [
                  const Text(
                    '5-Bucket E-Way Bill Monitor & ERP Cross-Check',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                  if (vm.portalSyncNote.isNotEmpty)
                    Text(
                      vm.portalSyncNote,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.black54,
                      ),
                    ),
                ],
              ),
            ),
            if (vm.companies.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('All Companies'),
                    selected: vm.selectedCompanyId == null,
                    onSelected: (_) => vm.setCompanyFilter(null),
                  ),
                  ...vm.companies.whereType<Map<String, dynamic>>().map((c) {
                    final cid = (c['id'] as num?)?.toInt();
                    final wbOk = c['whitebooksConfigured'] == true;
                    return ChoiceChip(
                      label: Text(
                        '${c['name']} (${wbOk ? 'API ✓' : 'API Pending'})',
                      ),
                      selected: vm.selectedCompanyId == cid,
                      onSelected: (_) => vm.setCompanyFilter(cid),
                    );
                  }),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _MonitorKpiCard(
                  title: '1. Mismatch Alerts',
                  count: '${mismatches.length}',
                  subtitle: 'Deleted in ERP, Active on Portal',
                  color: const Color(0xFFB91C1C),
                  selected: vm.selectedBucket == 0,
                  onTap: () => vm.setSelectedBucket(0),
                ),
                _MonitorKpiCard(
                  title: '2. DM 24h Watch',
                  count: '${dmWatch.length}',
                  subtitle: 'Dummy Transit Active',
                  color: const Color(0xFFB45309),
                  selected: vm.selectedBucket == 1,
                  onTap: () => vm.setSelectedBucket(1),
                ),
                _MonitorKpiCard(
                  title: '3. Part-A at Godown',
                  count: '${partAGodown.length}',
                  subtitle: '15-Day Expiry Watch',
                  color: const Color(0xFF1D4ED8),
                  selected: vm.selectedBucket == 2,
                  onTap: () => vm.setSelectedBucket(2),
                ),
                _MonitorKpiCard(
                  title: '4. Expired & Re-Taken',
                  count: '${expiredRetaken.length}',
                  subtitle: 'Replaced after 15d',
                  color: const Color(0xFF6D28D9),
                  selected: vm.selectedBucket == 3,
                  onTap: () => vm.setSelectedBucket(3),
                ),
                _MonitorKpiCard(
                  title: '5. Monthly Summary',
                  count: '${monthly.length} series',
                  subtitle: 'Alive vs Cancelled',
                  color: const Color(0xFF15803D),
                  selected: vm.selectedBucket == 4,
                  onTap: () => vm.setSelectedBucket(4),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _buildBucketTable(
              context,
              mismatches: mismatches,
              dmWatch: dmWatch,
              partAGodown: partAGodown,
              expiredRetaken: expiredRetaken,
              monthly: monthly,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBucketTable(
    BuildContext context, {
    required List<Map<String, dynamic>> mismatches,
    required List<Map<String, dynamic>> dmWatch,
    required List<Map<String, dynamic>> partAGodown,
    required List<Map<String, dynamic>> expiredRetaken,
    required List<Map<String, dynamic>> monthly,
  }) {
    switch (vm.selectedBucket) {
      case 0:
        if (mismatches.isEmpty) {
          return const Text(
            'No ERP-vs-Portal mismatches found.',
            style: TextStyle(color: Colors.black54),
          );
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columns: const [
              DataColumn(label: Text('Company')),
              DataColumn(label: Text('Series No')),
              DataColumn(label: Text('ERP Status')),
              DataColumn(label: Text('Portal EWB')),
              DataColumn(label: Text('Portal Status')),
              DataColumn(label: Text('Action')),
            ],
            rows: mismatches.map((r) {
              final ewbNo = '${r['portalEwbNo'] ?? ''}'.trim();
              final id = (r['id'] as num?)?.toInt();
              return DataRow(
                cells: [
                  DataCell(Text('${r['companyName'] ?? ''}')),
                  DataCell(Text('${r['seriesNo'] ?? ''}')),
                  DataCell(Text('${r['erpStatus'] ?? ''}')),
                  DataCell(Text(ewbNo)),
                  DataCell(Text('${r['portalStatus'] ?? ''}')),
                  DataCell(
                    OutlinedButton.icon(
                      onPressed: vm.isLoading || ewbNo.isEmpty
                          ? null
                          : () => _confirmAndCancelEwb(
                              context,
                              vm,
                              ewbNo: ewbNo,
                              docLabel: '${r['seriesNo'] ?? ''}',
                              dummyMovementId: id,
                            ),
                      icon: const Icon(Icons.delete_forever, size: 16),
                      label: const Text('Delete on NIC Portal'),
                    ),
                  ),
                ],
              );
            }).toList(),
          ),
        );
      case 1:
        if (dmWatch.isEmpty) {
          return const Text(
            'No active DM movements in the 24h window.',
            style: TextStyle(color: Colors.black54),
          );
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columns: const [
              DataColumn(label: Text('Series No')),
              DataColumn(label: Text('Route')),
              DataColumn(label: Text('Item Summary')),
              DataColumn(label: Text('Part-A EWB')),
              DataColumn(label: Text('Hours Left (24h)')),
              DataColumn(label: Text('Action')),
            ],
            rows: dmWatch.map((r) {
              final ewbNo = '${r['ewbPartANo'] ?? ''}'.trim();
              final isNumericEwb = RegExp(r'^\d{10,15}$').hasMatch(ewbNo);
              final id = (r['id'] as num?)?.toInt();
              return DataRow(
                cells: [
                  DataCell(Text('${r['seriesNo'] ?? ''}')),
                  DataCell(Text('${r['route'] ?? ''}')),
                  DataCell(Text('${r['itemSummary'] ?? ''}')),
                  DataCell(Text(ewbNo)),
                  DataCell(Text('${r['hoursRemaining24h'] ?? 0}h')),
                  DataCell(
                    OutlinedButton.icon(
                      onPressed: vm.isLoading || !isNumericEwb
                          ? null
                          : () => _confirmAndCancelEwb(
                              context,
                              vm,
                              ewbNo: ewbNo,
                              docLabel: '${r['seriesNo'] ?? ''}',
                              dummyMovementId: id,
                            ),
                      icon: const Icon(Icons.delete_forever, size: 16),
                      label: const Text('Delete on NIC Portal'),
                    ),
                  ),
                ],
              );
            }).toList(),
          ),
        );
      case 2:
        if (partAGodown.isEmpty) {
          return const Text(
            'No Part-A-only bills waiting at transport godown.',
            style: TextStyle(color: Colors.black54),
          );
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columns: const [
              DataColumn(label: Text('Invoice No')),
              DataColumn(label: Text('Company')),
              DataColumn(label: Text('Customer')),
              DataColumn(label: Text('EWB No')),
              DataColumn(label: Text('Age / 15d Left')),
              DataColumn(label: Text('Action')),
            ],
            rows: partAGodown.map((r) {
              final ewbNo = '${r['ewbNo'] ?? ''}'.trim();
              final isNumericEwb = RegExp(r'^\d{10,15}$').hasMatch(ewbNo);
              return DataRow(
                cells: [
                  DataCell(Text('${r['invoiceNo'] ?? ''}')),
                  DataCell(Text('${r['companyName'] ?? ''}')),
                  DataCell(Text('${r['customer'] ?? ''}')),
                  DataCell(Text(ewbNo)),
                  DataCell(
                    Text(
                      'Day ${r['daysElapsed'] ?? 0} (${r['daysLeft15'] ?? 0}d left)',
                    ),
                  ),
                  DataCell(
                    Wrap(
                      spacing: 6,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: vm.isLoading || !isNumericEwb
                              ? null
                              : () => _confirmAndUpdateVehicle(
                                  context,
                                  vm,
                                  ewbNo: ewbNo,
                                  invoiceNo: '${r['invoiceNo'] ?? ''}',
                                ),
                          icon: const Icon(Icons.local_shipping, size: 16),
                          label: const Text('Update Part-B'),
                        ),
                        OutlinedButton.icon(
                          onPressed: vm.isLoading || !isNumericEwb
                              ? null
                              : () => _confirmAndCancelEwb(
                                  context,
                                  vm,
                                  ewbNo: ewbNo,
                                  docLabel: '${r['invoiceNo'] ?? ''}',
                                  invoiceNo: '${r['invoiceNo'] ?? ''}',
                                ),
                          icon: const Icon(Icons.delete_forever, size: 16),
                          label: const Text('Delete on NIC Portal'),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            }).toList(),
          ),
        );
      case 3:
        if (expiredRetaken.isEmpty) {
          return const Text(
            'No expired-and-retaken E-Way Bills recorded in this window.',
            style: TextStyle(color: Colors.black54),
          );
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columns: const [
              DataColumn(label: Text('Invoice No')),
              DataColumn(label: Text('Customer')),
              DataColumn(label: Text('Current EWB')),
              DataColumn(label: Text('Previous Expired EWBs')),
            ],
            rows: expiredRetaken.map((r) {
              final prev = (r['previousEwbs'] as List<dynamic>? ?? const [])
                  .whereType<Map<String, dynamic>>()
                  .map((e) => '${e['ewbNo'] ?? ''}')
                  .join(', ');
              return DataRow(
                cells: [
                  DataCell(Text('${r['invoiceNo'] ?? ''}')),
                  DataCell(Text('${r['customer'] ?? ''}')),
                  DataCell(Text('${r['currentEwayBillNo'] ?? ''}')),
                  DataCell(Text(prev)),
                ],
              );
            }).toList(),
          ),
        );
      default:
        if (monthly.isEmpty) {
          return const Text(
            'No documents in this window.',
            style: TextStyle(color: Colors.black54),
          );
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columns: const [
              DataColumn(label: Text('Company')),
              DataColumn(label: Text('Series')),
              DataColumn(label: Text('Total')),
              DataColumn(label: Text('Alive')),
              DataColumn(label: Text('Part-A Only')),
              DataColumn(label: Text('Cancelled / Deleted')),
              DataColumn(label: Text('GSTR-1 Table 13')),
            ],
            rows: monthly
                .map(
                  (r) => DataRow(
                    cells: [
                      DataCell(Text('${r['companyName'] ?? ''}')),
                      DataCell(Text('${r['series'] ?? ''}')),
                      DataCell(Text('${r['totalDocs'] ?? 0}')),
                      DataCell(Text('${r['aliveCount'] ?? 0}')),
                      DataCell(Text('${r['partAOnlyCount'] ?? 0}')),
                      DataCell(Text('${r['cancelledOrDeletedCount'] ?? 0}')),
                      DataCell(Text('${r['gstr1Table13'] ?? ''}')),
                    ],
                  ),
                )
                .toList(),
          ),
        );
    }
  }
}

class _MonitorKpiCard extends StatelessWidget {
  const _MonitorKpiCard({
    required this.title,
    required this.count,
    required this.subtitle,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String count;
  final String subtitle;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 210,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.08) : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? color : const Color(0xFFE2E8F0),
            width: selected ? 1.8 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              count,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: const TextStyle(fontSize: 11, color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _confirmAndCancelEwb(
  BuildContext context,
  EwayBillReportViewModel vm, {
  required String ewbNo,
  required String docLabel,
  int? dummyMovementId,
  String? invoiceNo,
}) async {
  int reasonCode = 2;
  final remarkCtrl = TextEditingController(text: 'Cancelled within 24h');
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        title: Text('Cancel E-Way Bill $ewbNo on NIC Portal'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Document: $docLabel\nThis calls NIC / Whitebooks (canewb) and cancels the E-Way Bill on the government portal (only valid within 24h of generation).',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: reasonCode,
              decoration: const InputDecoration(
                labelText: 'NIC Reason Code',
                isDense: true,
              ),
              items: const [
                DropdownMenuItem(value: 1, child: Text('1 - Duplicate')),
                DropdownMenuItem(value: 2, child: Text('2 - Order Cancelled')),
                DropdownMenuItem(value: 3, child: Text('3 - Data Entry Mistake')),
                DropdownMenuItem(value: 4, child: Text('4 - Others')),
              ],
              onChanged: (v) {
                if (v != null) setDialogState(() => reasonCode = v);
              },
            ),
            const SizedBox(height: 10),
            TextField(
              controller: remarkCtrl,
              decoration: const InputDecoration(
                labelText: 'Cancellation Remarks',
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep Active'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFB91C1C),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete on NIC Portal'),
          ),
        ],
      ),
    ),
  );
  final remark = remarkCtrl.text.trim();
  remarkCtrl.dispose();
  if (confirmed == true) {
    await vm.cancelEwayBillOnPortal(
      ewbNo: ewbNo,
      cancelRsnCode: reasonCode,
      cancelRmrk: remark.isEmpty ? 'Cancelled via Crackers ERP' : remark,
      dummyMovementId: dummyMovementId,
      invoiceNo: invoiceNo,
    );
  }
}

Future<void> _confirmAndUpdateVehicle(
  BuildContext context,
  EwayBillReportViewModel vm, {
  required String ewbNo,
  required String invoiceNo,
}) async {
  final vehCtrl = TextEditingController();
  final placeCtrl = TextEditingController(text: 'Sivakasi');
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Update Part-B Vehicle for EWB $ewbNo'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Invoice: $invoiceNo', style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 10),
          TextField(
            controller: vehCtrl,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: 'Vehicle No (e.g. TN67AB1234)',
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: placeCtrl,
            decoration: const InputDecoration(
              labelText: 'From Place (Godown City)',
              isDense: true,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Update Part-B on NIC'),
        ),
      ],
    ),
  );
  final veh = vehCtrl.text.trim().toUpperCase();
  final place = placeCtrl.text.trim();
  vehCtrl.dispose();
  placeCtrl.dispose();
  if (confirmed == true && veh.isNotEmpty) {
    await vm.updatePartBVehicle(
      ewbNo: ewbNo,
      vehicleNo: veh,
      fromPlace: place.isEmpty ? 'Sivakasi' : place,
      invoiceNo: invoiceNo,
    );
  }
}
