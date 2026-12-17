import 'package:flutter/material.dart';

import 'package:crackers_erp/core/theme/erp_theme.dart';
import 'package:crackers_erp/ui/core/adaptive_shell.dart';
import 'package:crackers_erp/ui/core/erp_crud_widgets.dart';
import 'package:crackers_erp/ui/core/erp_status_widgets.dart';
import 'package:crackers_erp/ui/features/masters/view_models/godown_master_view_model.dart';
import 'package:crackers_erp/ui/features/masters/views/master_shared_widgets.dart';

class GodownMasterScreen extends StatefulWidget {
  const GodownMasterScreen({required this.viewModel, super.key});

  final GodownMasterViewModel viewModel;

  @override
  State<GodownMasterScreen> createState() => _GodownMasterScreenState();
}

class _GodownMasterScreenState extends State<GodownMasterScreen> {
  final _nameCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _syncControllers();
    widget.viewModel.addListener(_syncControllers);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.viewModel.initialize();
    });
  }

  @override
  void dispose() {
    widget.viewModel.removeListener(_syncControllers);
    _nameCtrl.dispose();
    super.dispose();
  }

  void _syncControllers() {
    syncMasterController(_nameCtrl, widget.viewModel.name);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.viewModel,
      builder: (context, _) {
        final vm = widget.viewModel;
        return ErpScreenScaffold(
          title: 'Godown Master',
          body: RefreshIndicator(
            onRefresh: vm.initialize,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 900),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ErpSectionHeaderBar(
                          accentColor: ErpTheme.godownTeal,
                          title: 'Godown Master',
                          subtitle:
                              'Create and maintain godown / storage location details.',
                          actions: [
                            OutlinedButton.icon(
                              onPressed: vm.isLoading ? null : vm.initialize,
                              icon: const Icon(Icons.refresh_rounded, size: 18),
                              label: const Text('Refresh'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        if (vm.errorMessage != null) ...[
                          ErpErrorBanner(
                            message: vm.errorMessage!,
                            onDismiss: vm.clearMessages,
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (vm.successMessage != null) ...[
                          ErpSuccessBanner(
                            message: vm.successMessage!,
                            onDismiss: vm.clearMessages,
                          ),
                          const SizedBox(height: 12),
                        ],
                        MasterFormCard(
                          title: vm.isEditing
                              ? 'Editing: ${vm.editingOriginalName ?? ''}'
                              : 'Create Godown',
                          accentColor: ErpTheme.godownTeal,
                          child: ErpResponsiveFormGrid(
                            minItemWidth: 260,
                            children: [
                              TextField(
                                controller: _nameCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Godown Name *',
                                  hintText:
                                      'Eg: Main Godown / Factory RM Store',
                                ),
                                onChanged: vm.setName,
                              ),
                              Wrap(
                                spacing: 10,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (vm.isEditing)
                                    OutlinedButton(
                                      onPressed:
                                          vm.isSaving ? null : vm.clearForm,
                                      child: const Text('Cancel'),
                                    ),
                                  FilledButton.icon(
                                    onPressed:
                                        vm.isSaving ? null : vm.saveGodown,
                                    style: FilledButton.styleFrom(
                                      backgroundColor: ErpTheme.godownTeal,
                                    ),
                                    icon: vm.isSaving
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          )
                                        : const Icon(Icons.save_rounded),
                                    label: Text(
                                      vm.isEditing
                                          ? 'Update Godown'
                                          : 'Save Godown',
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        MasterFormCard(
                          title: 'Saved Godowns (${vm.godowns.length})',
                          accentColor: ErpTheme.godownTeal,
                          child: vm.godowns.isEmpty
                              ? const ErpEmptyState(
                                  icon: Icons.warehouse_outlined,
                                  title: 'No godowns added yet',
                                  subtitle:
                                      'Create storage godowns to receive purchases and transfer stock.',
                                )
                              : Column(
                                  children: vm.godowns.map((g) {
                                    final isEditingThis = vm.editingId == g.id;
                                    final stockText = g.stockLines > 0
                                        ? '${g.stockLines} item${g.stockLines == 1 ? '' : 's'} • ${g.totalQty} qty'
                                        : 'Empty';
                                    return Container(
                                      margin: const EdgeInsets.only(bottom: 8),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 10,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isEditingThis
                                            ? ErpTheme.godownTealSoft
                                            : ErpTheme.slate50,
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: isEditingThis
                                              ? ErpTheme.godownTeal
                                              : ErpTheme.slate200,
                                        ),
                                      ),
                                      child: Wrap(
                                        spacing: 10,
                                        runSpacing: 8,
                                        alignment:
                                            WrapAlignment.spaceBetween,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.warehouse_rounded,
                                                color: g.isActive
                                                    ? ErpTheme.godownTeal
                                                    : ErpTheme.slate400,
                                                size: 20,
                                              ),
                                              const SizedBox(width: 10),
                                              Flexible(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      g.name,
                                                      style: TextStyle(
                                                        fontSize: 15,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color: g.isActive
                                                            ? ErpTheme.slate800
                                                            : ErpTheme.slate500,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 3),
                                                    Wrap(
                                                      spacing: 6,
                                                      runSpacing: 4,
                                                      children: [
                                                        ErpBadge(
                                                          label: g.isActive
                                                              ? 'Active'
                                                              : 'Inactive',
                                                          backgroundColor: g
                                                                  .isActive
                                                              ? ErpTheme
                                                                  .ordersEmeraldSoft
                                                              : ErpTheme
                                                                  .slate100,
                                                          foregroundColor: g
                                                                  .isActive
                                                              ? ErpTheme
                                                                  .ordersEmerald
                                                              : ErpTheme
                                                                  .slate500,
                                                        ),
                                                        ErpBadge(
                                                          label: stockText,
                                                          backgroundColor:
                                                              ErpTheme.slate100,
                                                          foregroundColor:
                                                              ErpTheme.slate700,
                                                        ),
                                                        if (g.isSystemProtected)
                                                          const ErpBadge(
                                                            label:
                                                                'System Default',
                                                            backgroundColor:
                                                                ErpTheme
                                                                    .godownTealSoft,
                                                            foregroundColor:
                                                                ErpTheme
                                                                    .godownTealDark,
                                                          ),
                                                      ],
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 6,
                                            children: [
                                              if (!g.isSystemProtected)
                                                OutlinedButton(
                                                  onPressed: vm.isSaving
                                                      ? null
                                                      : () => vm.editGodown(g),
                                                  child: const Text('Edit'),
                                                ),
                                              if (!g.isSystemProtected)
                                                OutlinedButton(
                                                  onPressed: vm.isSaving
                                                      ? null
                                                      : () =>
                                                          vm.toggleStatus(g),
                                                  child: Text(
                                                    g.isActive
                                                        ? 'Deactivate'
                                                        : 'Activate',
                                                  ),
                                                ),
                                              if (g.canDelete)
                                                IconButton(
                                                  tooltip:
                                                      'Delete unused godown',
                                                  onPressed: vm.isSaving
                                                      ? null
                                                      : () async {
                                                          final ok =
                                                              await showErpConfirmDialog(
                                                            context: context,
                                                            title:
                                                                'Delete Godown?',
                                                            message:
                                                                'Delete unused godown "${g.name}" permanently?',
                                                            confirmLabel:
                                                                'Delete',
                                                            destructive: true,
                                                          );
                                                          if (ok && mounted) {
                                                            await vm
                                                                .deleteGodown(
                                                              g,
                                                            );
                                                          }
                                                        },
                                                  icon: const Icon(
                                                    Icons
                                                        .delete_outline_rounded,
                                                    color: ErpTheme.dangerRose,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ],
                                      ),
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
          ),
        );
      },
    );
  }
}

