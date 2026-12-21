import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';

import 'package:crackers_erp/domain/models/company_profile.dart';
import 'package:crackers_erp/ui/features/sales/view_models/itc_consolidation_view_model.dart';

class ItcConsolidationScreen extends StatefulWidget {
  const ItcConsolidationScreen({super.key, required this.viewModel});

  final ItcConsolidationViewModel viewModel;

  @override
  State<ItcConsolidationScreen> createState() => _ItcConsolidationScreenState();
}

class _ItcConsolidationScreenState extends State<ItcConsolidationScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  // Daily DM form controllers
  int? _selectedCompanyId;
  String _selectedDispatchAddress = '';
  final _toEntityCtrl = TextEditingController(text: 'AA');
  final _shipToCtrl = TextEditingController(
    text: '17, THATTU METTU STREET, SATTUR ROAD, SIVAKASI - 626123',
  );
  final _itemSummaryCtrl = TextEditingController();
  final _estValueCtrl = TextEditingController();
  final _ewbPartACtrl = TextEditingController();

  // Month-End override controllers
  final _keTaxableCtrl = TextEditingController();
  final _keGstCtrl = TextEditingController();
  final _aaTaxableCtrl = TextEditingController();
  final _aaGstCtrl = TextEditingController();
  int? _exportCompanyId;
  bool _overridesSeeded = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    widget.viewModel.loadAll().then((_) {
      if (mounted) _seedDefaultsFromProfiles();
    });
  }

  void _seedDefaultsFromProfiles() {
    final profiles = widget.viewModel.profiles;
    if (profiles.isEmpty) return;
    if (_selectedCompanyId == null) {
      final sf = profiles.firstWhere(
        (p) => p.gstin.toUpperCase() == '33AEZFS6488M1ZR',
        orElse: () => profiles.first,
      );
      _selectedCompanyId = sf.id;
      final opts = sf.allDispatchAddresses;
      _selectedDispatchAddress = opts.length > 1
          ? opts.last.address
          : (opts.isNotEmpty ? opts.first.address : sf.fullDispatchAddress);
    }
    if (!_overridesSeeded) {
      final pool =
          (widget.viewModel.preview['pool'] as Map<String, dynamic>?) ??
          const {};
      _keTaxableCtrl.text = (pool['keTaxable'] ?? 0).toString();
      _keGstCtrl.text = (pool['keGst'] ?? 0).toString();
      _aaTaxableCtrl.text = (pool['aaTaxable'] ?? 0).toString();
      _aaGstCtrl.text = (pool['aaGst'] ?? 0).toString();
      _overridesSeeded = true;
    }
    setState(() {});
  }

  @override
  void dispose() {
    _tabController.dispose();
    _toEntityCtrl.dispose();
    _shipToCtrl.dispose();
    _itemSummaryCtrl.dispose();
    _estValueCtrl.dispose();
    _ewbPartACtrl.dispose();
    _keTaxableCtrl.dispose();
    _keGstCtrl.dispose();
    _aaTaxableCtrl.dispose();
    _aaGstCtrl.dispose();
    super.dispose();
  }

  String _inferFromEntity(CompanyProfile? p) {
    if (p == null) return 'SF';
    final g = p.gstin.toUpperCase();
    if (g == '33BIQPA6659A1ZF') return 'KE';
    if (g == '33AAUFA0456C1ZR') return 'AA';
    return 'SF';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.viewModel,
      builder: (context, _) {
        final vm = widget.viewModel;
        final profiles = vm.profiles;
        CompanyProfile? activeProf;
        if (_selectedCompanyId != null) {
          for (final p in profiles) {
            if (p.id == _selectedCompanyId) {
              activeProf = p;
              break;
            }
          }
        }
        activeProf ??= profiles.isNotEmpty ? profiles.first : null;

        return Column(
          children: [
            _buildHeaderBar(vm),
            if (vm.errorMessage != null)
              _BannerBox(
                message: vm.errorMessage!,
                isError: true,
                onDismiss: vm.clearMessages,
              ),
            if (vm.successMessage != null)
              _BannerBox(
                message: vm.successMessage!,
                isError: false,
                onDismiss: vm.clearMessages,
              ),
            TabBar(
              controller: _tabController,
              tabs: const [
                Tab(text: '1. Daily Dummy Transit (DM)'),
                Tab(text: '2. Month-End ITC Pool (RG)'),
                Tab(text: '3. Reconciliation & Deleted Log'),
              ],
            ),
            Expanded(
              child: vm.isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : TabBarView(
                      controller: _tabController,
                      children: [
                        _buildDummyTab(vm, profiles, activeProf),
                        _buildMonthEndTab(vm, activeProf),
                        _buildReconciliationTab(vm),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHeaderBar(ItcConsolidationViewModel vm) {
    final now = DateTime.now();
    final months = List.generate(6, (i) {
      final d = DateTime(now.year, now.month - i, 1);
      return '${d.year}-${d.month.toString().padLeft(2, '0')}';
    });
    if (!months.contains(vm.month)) months.insert(0, vm.month);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
      ),
      child: Row(
        children: [
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Three-Entity ITC Transfer & Dummy Transit',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                Text(
                  'KE / SF / AA • Isolated DM (24h Soft-Delete) • Month-End RG Pass-Through',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 145,
            child: DropdownButtonFormField<String>(
              initialValue: vm.month,
              decoration: const InputDecoration(
                labelText: 'Billing Month',
                isDense: true,
              ),
              items: months
                  .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                  .toList(),
              onChanged: (v) {
                if (v != null) {
                  _overridesSeeded = false;
                  vm.setMonth(v);
                }
              },
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Refresh',
            onPressed: () {
              _overridesSeeded = false;
              vm.loadAll().then((_) {
                if (mounted) _seedDefaultsFromProfiles();
              });
            },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
    );
  }

  Widget _buildDummyTab(
    ItcConsolidationViewModel vm,
    List<CompanyProfile> profiles,
    CompanyProfile? activeProf,
  ) {
    final addrOptions = activeProf?.allDispatchAddresses ?? const [];
    final activeMovements = vm.movements
        .where((m) => m['isDeleted'] != true)
        .toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Create Daily Dummy Transit (DM Series — Part-A EWB)',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      SizedBox(
                        width: 280,
                        child: DropdownButtonFormField<int>(
                          initialValue: activeProf?.id,
                          decoration: const InputDecoration(
                            labelText: 'From Company (DM Series)',
                            isDense: true,
                          ),
                          items: profiles
                              .map(
                                (p) => DropdownMenuItem(
                                  value: p.id,
                                  child: Text(
                                    '${p.name} (${_inferFromEntity(p)}/DM)',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (id) {
                            if (id == null) return;
                            final found = profiles.firstWhere(
                              (p) => p.id == id,
                            );
                            final opts = found.allDispatchAddresses;
                            setState(() {
                              _selectedCompanyId = id;
                              _selectedDispatchAddress = opts.length > 1
                                  ? opts.last.address
                                  : (opts.isNotEmpty
                                        ? opts.first.address
                                        : found.fullDispatchAddress);
                            });
                          },
                        ),
                      ),
                      if (addrOptions.isNotEmpty)
                        SizedBox(
                          width: 360,
                          child: DropdownButtonFormField<String>(
                            initialValue: addrOptions.any(
                                    (o) =>
                                        o.address == _selectedDispatchAddress)
                                ? _selectedDispatchAddress
                                : addrOptions.first.address,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Dispatch From Address',
                              isDense: true,
                            ),
                            items: addrOptions
                                .map(
                                  (o) => DropdownMenuItem(
                                    value: o.address,
                                    child: Text(
                                      '${o.label}: ${o.address}',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (val) {
                              if (val != null) {
                                setState(() => _selectedDispatchAddress = val);
                              }
                            },
                          ),
                        ),
                      SizedBox(
                        width: 110,
                        child: TextField(
                          controller: _toEntityCtrl,
                          decoration: const InputDecoration(
                            labelText: 'To Entity',
                            isDense: true,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 320,
                        child: TextField(
                          controller: _shipToCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Ship To Address',
                            isDense: true,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 260,
                        child: TextField(
                          controller: _itemSummaryCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Item Summary (e.g. 45 Cases Crackers)',
                            isDense: true,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 150,
                        child: TextField(
                          controller: _estValueCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Est. Value (₹)',
                            isDense: true,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 190,
                        child: TextField(
                          controller: _ewbPartACtrl,
                          decoration: const InputDecoration(
                            labelText: 'Part-A EWB No (Optional)',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    onPressed: vm.isSubmitting || activeProf == null
                        ? null
                        : () async {
                            if (_itemSummaryCtrl.text.trim().isEmpty) return;
                            final ok = await vm.createDummyMovement(
                              companyProfileId: activeProf.id,
                              fromEntity: _inferFromEntity(activeProf),
                              toEntity: _toEntityCtrl.text.trim(),
                              dispatchAddress: _selectedDispatchAddress,
                              shipToAddress: _shipToCtrl.text.trim(),
                              itemSummary: _itemSummaryCtrl.text.trim(),
                              estimatedValue:
                                  double.tryParse(_estValueCtrl.text.trim()) ??
                                  0,
                              ewbPartANo: _ewbPartACtrl.text.trim(),
                            );
                            if (ok) {
                              _itemSummaryCtrl.clear();
                              _estValueCtrl.clear();
                              _ewbPartACtrl.clear();
                            }
                          },
                    icon: const Icon(Icons.add_road),
                    label: const Text('Create Dummy Transit (DM)'),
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
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Active Dummy Movements — 24h Part-A Watchlist (${activeMovements.length})',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (activeMovements.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        'No active DM movements for this month.',
                        style: TextStyle(color: Colors.black54),
                      ),
                    )
                  else
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columns: const [
                          DataColumn(label: Text('Series No')),
                          DataColumn(label: Text('Route')),
                          DataColumn(label: Text('Item Summary')),
                          DataColumn(label: Text('Part-A EWB')),
                          DataColumn(label: Text('24h Timer')),
                          DataColumn(label: Text('Action')),
                        ],
                        rows: activeMovements.map((m) {
                          final exp = m['expiringSoon'] == true;
                          final hrs = m['hoursRemaining24h'] ?? 0;
                          return DataRow(
                            cells: [
                              DataCell(
                                Text(
                                  (m['seriesNo'] ?? '').toString(),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              DataCell(
                                Text('${m['fromEntity']} → ${m['toEntity']}'),
                              ),
                              DataCell(Text('${m['itemSummary'] ?? ''}')),
                              DataCell(Text('${m['ewbPartANo'] ?? 'Manual'}')),
                              DataCell(
                                Chip(
                                  backgroundColor: exp
                                      ? const Color(0xFFFEE2E2)
                                      : const Color(0xFFFEF3C7),
                                  label: Text(
                                    'ACTIVE (${hrs}h left)',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: exp
                                          ? const Color(0xFFB91C1C)
                                          : const Color(0xFF92400E),
                                    ),
                                  ),
                                ),
                              ),
                              DataCell(
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    if (!RegExp(
                                      r'^\d{10,15}$',
                                    ).hasMatch('${m['ewbPartANo'] ?? ''}'))
                                      FilledButton.tonal(
                                        onPressed: vm.isSubmitting
                                            ? null
                                            : () => vm.generatePartAEwayBill(
                                                id: (m['id'] as num).toInt(),
                                                seriesNo: '${m['seriesNo']}',
                                              ),
                                        child: const Text('Generate Part-A EWB'),
                                      ),
                                    if (RegExp(
                                      r'^\d{10,15}$',
                                    ).hasMatch('${m['ewbPartANo'] ?? ''}'))
                                      FilledButton.tonal(
                                        onPressed: vm.isSubmitting
                                            ? null
                                            : () => vm
                                                  .cancelOnNicPortalAndSoftDelete(
                                                    id: (m['id'] as num)
                                                        .toInt(),
                                                    seriesNo:
                                                        '${m['seriesNo']}',
                                                    ewbNo:
                                                        '${m['ewbPartANo']}',
                                                  ),
                                        child: const Text(
                                          'Delete on NIC Portal',
                                        ),
                                      ),
                                    OutlinedButton(
                                      onPressed: vm.isSubmitting
                                          ? null
                                          : () => vm.cancelAndSoftDelete(
                                              (m['id'] as num).toInt(),
                                              '${m['seriesNo']}',
                                            ),
                                      child: const Text(
                                        'Soft-Delete Only (ERP)',
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          );
                        }).toList(),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMonthEndTab(
    ItcConsolidationViewModel vm,
    CompanyProfile? activeProf,
  ) {
    final keTaxable = double.tryParse(_keTaxableCtrl.text.trim()) ?? 0;
    final keGst = double.tryParse(_keGstCtrl.text.trim()) ?? 0;
    final aaTaxable = double.tryParse(_aaTaxableCtrl.text.trim()) ?? 0;
    final aaGst = double.tryParse(_aaGstCtrl.text.trim()) ?? 0;
    final poolTaxable = keTaxable + aaTaxable;
    final poolItc = keGst + aaGst;
    final poolGross = poolTaxable + poolItc;

    final sfSummary =
        (vm.preview['sreehaDummySummary'] as Map<String, dynamic>?) ?? const {};

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Month-End ITC Pool (KE Raw Chemicals + AA Allocated Packing)',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      SizedBox(
                        width: 190,
                        child: TextField(
                          controller: _keTaxableCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'KE Taxable (₹)',
                            isDense: true,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 170,
                        child: TextField(
                          controller: _keGstCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'KE Input GST (₹)',
                            isDense: true,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 190,
                        child: TextField(
                          controller: _aaTaxableCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'AA Packing Taxable (₹)',
                            isDense: true,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 170,
                        child: TextField(
                          controller: _aaGstCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'AA Packing GST (₹)',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      _KpiCard(
                        label: 'Pool Taxable Value',
                        value: '₹${poolTaxable.toStringAsFixed(2)}',
                      ),
                      _KpiCard(
                        label: 'Pool ITC (SF Input = Output)',
                        value: '₹${poolItc.toStringAsFixed(2)}',
                      ),
                      _KpiCard(
                        label: 'Consolidated SF → AA Gross',
                        value: '₹${poolGross.toStringAsFixed(2)}',
                      ),
                      const _KpiCard(
                        label: 'Net Cash GST in Sreeha',
                        value: '₹0.00 ✓',
                        highlightGreen: true,
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Unlinked SF/DM records this month: ${sfSummary['unlinkedCount'] ?? 0}'
                    '${sfSummary['unlinkedRange'] != null ? ' (${sfSummary['unlinkedRange']})' : ''}',
                    style: const TextStyle(fontSize: 13, color: Colors.black87),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    onPressed: vm.isSubmitting || poolGross <= 0
                        ? null
                        : () => vm.generateConsolidation(
                            keTaxable: keTaxable,
                            keGst: keGst,
                            aaTaxable: aaTaxable,
                            aaGst: aaGst,
                            sfDispatchAddress: _selectedDispatchAddress,
                          ),
                    icon: const Icon(Icons.receipt_long),
                    label: const Text(
                      'Generate 3-Way Consolidated RG Bills & Link DM Records',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReconciliationTab(ItcConsolidationViewModel vm) {
    final rec =
        (vm.reconciliation['reconciliation'] as Map<String, dynamic>?) ??
        const {};
    final sfSummary =
        (vm.reconciliation['sreehaDummySummary'] as Map<String, dynamic>?) ??
        const {};
    final invoices =
        (vm.reconciliation['monthEndInvoices'] as List<dynamic>?) ?? const [];
    final movements = vm.movements;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _KpiCard(
                label: 'SF/DM Total (Soft-Deleted)',
                value:
                    '${sfSummary['totalCount'] ?? 0} (${sfSummary['softDeletedCount'] ?? 0} deleted)',
              ),
              _KpiCard(
                label: 'SF/DM Unlinked',
                value: '${sfSummary['unlinkedCount'] ?? 0}',
              ),
              _KpiCard(
                label: 'SF Input ITC vs Output GST',
                value:
                    '₹${rec['consolidatedInputItcToSreeha'] ?? 0} / ₹${rec['transferredOutputGstFromSreeha'] ?? 0}',
              ),
              _KpiCard(
                label: 'Net GST Impact in Sreeha',
                value: '₹${rec['netGstImpactInSreeha'] ?? 0}',
                highlightGreen: true,
              ),
            ],
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'CA Handover — One-Click GSTR-1 & ITC Export (CSV)',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Exports RG + TRANS outward supplies and Active Input Purchases for the selected month (DM dummy transit excluded).',
                    style: TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 260,
                        child: DropdownButtonFormField<int?>(
                          initialValue: _exportCompanyId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Export Company',
                            isDense: true,
                          ),
                          items: [
                            const DropdownMenuItem<int?>(
                              value: null,
                              child: Text('All Companies (AA + KE + SF)'),
                            ),
                            ...vm.profiles.map(
                              (p) => DropdownMenuItem<int?>(
                                value: p.id,
                                child: Text(p.name, overflow: TextOverflow.ellipsis),
                              ),
                            ),
                          ],
                          onChanged: (v) => setState(() => _exportCompanyId = v),
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: vm.isSubmitting
                            ? null
                            : () async {
                                final res = await vm.fetchGstExport(
                                  companyProfileId: _exportCompanyId,
                                );
                                if (res == null || !mounted) return;
                                final csv = (res['csvContent'] ?? '').toString();
                                if (csv.isEmpty) return;
                                await Clipboard.setData(ClipboardData(text: csv));
                                await Printing.sharePdf(
                                  bytes: Uint8List.fromList(utf8.encode(csv)),
                                  filename: 'gstr1_itc_${vm.month}.csv',
                                );
                              },
                        icon: const Icon(Icons.download_rounded),
                        label: const Text('Export GSTR-1 & ITC CSV'),
                      ),
                    ],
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
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Generated Month-End Regular Bills (${invoices.length})',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (invoices.isEmpty)
                    const Text(
                      'No month-end consolidated RG bills generated yet.',
                      style: TextStyle(color: Colors.black54),
                    )
                  else
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columns: const [
                          DataColumn(label: Text('Invoice No')),
                          DataColumn(label: Text('From')),
                          DataColumn(label: Text('To')),
                          DataColumn(label: Text('Taxable')),
                          DataColumn(label: Text('GST')),
                          DataColumn(label: Text('Total')),
                          DataColumn(label: Text('Notes / Covered DM')),
                        ],
                        rows: invoices.map((raw) {
                          final inv = raw as Map<String, dynamic>;
                          final prof =
                              inv['companyProfile'] as Map<String, dynamic>?;
                          return DataRow(
                            cells: [
                              DataCell(Text('${inv['number']}')),
                              DataCell(Text('${prof?['name'] ?? ''}')),
                              DataCell(Text('${inv['customer'] ?? ''}')),
                              DataCell(Text('₹${inv['subtotal']}')),
                              DataCell(Text('₹${inv['tax']}')),
                              DataCell(Text('₹${inv['grand_total']}')),
                              DataCell(Text('${inv['notes'] ?? ''}')),
                            ],
                          );
                        }).toList(),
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
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Internal Deleted / Linked Dummy Log (${movements.length})',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (movements.isEmpty)
                    const Text(
                      'No DM records for this month.',
                      style: TextStyle(color: Colors.black54),
                    )
                  else
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columns: const [
                          DataColumn(label: Text('Series No')),
                          DataColumn(label: Text('Route')),
                          DataColumn(label: Text('EWB Status')),
                          DataColumn(label: Text('Soft-Deleted')),
                          DataColumn(label: Text('Linked RG Invoice')),
                        ],
                        rows: movements.map((m) {
                          final linked =
                              m['linkedMonthEndInvoice']
                                  as Map<String, dynamic>?;
                          return DataRow(
                            cells: [
                              DataCell(Text('${m['seriesNo']}')),
                              DataCell(
                                Text('${m['fromEntity']} → ${m['toEntity']}'),
                              ),
                              DataCell(Text('${m['ewbStatus']}')),
                              DataCell(
                                Text(m['isDeleted'] == true ? 'Yes' : 'No'),
                              ),
                              DataCell(
                                Text('${linked?['number'] ?? 'Unlinked'}'),
                              ),
                            ],
                          );
                        }).toList(),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({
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
      width: 220,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: highlightGreen
            ? const Color(0xFFDCFCE7)
            : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: highlightGreen
              ? const Color(0xFF86EFAC)
              : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: highlightGreen ? const Color(0xFF15803D) : Colors.black54,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: highlightGreen ? const Color(0xFF15803D) : Colors.black87,
            ),
          ),
        ],
      ),
    );
  }
}

class _BannerBox extends StatelessWidget {
  const _BannerBox({
    required this.message,
    required this.isError,
    required this.onDismiss,
  });

  final String message;
  final bool isError;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: isError ? const Color(0xFFFEE2E2) : const Color(0xFFDCFCE7),
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 13,
                color: isError
                    ? const Color(0xFFB91C1C)
                    : const Color(0xFF166534),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}
