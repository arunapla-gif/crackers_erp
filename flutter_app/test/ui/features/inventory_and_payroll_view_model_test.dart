import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crackers_erp/data/repositories/employee_repository.dart';
import 'package:crackers_erp/data/repositories/inventory_repository.dart';
import 'package:crackers_erp/data/repositories/master_repository.dart';
import 'package:crackers_erp/data/repositories/payroll_repository.dart';
import 'package:crackers_erp/domain/models/supplier.dart';
import 'package:crackers_erp/ui/features/hr/view_models/payroll_view_model.dart';
import 'package:crackers_erp/ui/features/inventory/view_models/factory_expenses_view_model.dart';
import 'package:crackers_erp/ui/features/inventory/view_models/inventory_history_view_model.dart';
import 'package:crackers_erp/ui/features/inventory/view_models/purchase_view_model.dart';
import 'package:crackers_erp/ui/features/inventory/view_models/transfer_view_model.dart';
import 'package:crackers_erp/ui/features/inventory/views/factory_expenses_screen.dart';
import 'package:crackers_erp/ui/features/inventory/views/purchase_entry_screen.dart';
import 'package:crackers_erp/ui/features/inventory/views/stock_transfer_screen.dart';

import '../../support/fakes.dart';

void main() {
  group('PurchaseViewModel', () {
    late FakeApiClient api;
    late PurchaseViewModel vm;

    setUp(() {
      api = FakeApiClient();
      api.productsData.add({
        'id': 30,
        'code': 'RM001',
        'name': 'Aluminium Powder Grade A',
        'type': 'RM',
        'category': 'Chemicals',
        'tax': 18,
        'rate': 400.0,
        'unit_qty': 25,
        'unit': 'Kg',
        'pack_unit': 'Bag',
        'status': 'Active',
      });
      api.suppliersData.add({
        'id': 2,
        'name': 'Bangalore Chemical Traders',
        'type': 'Raw Material',
        'state': 'Karnataka',
        'status': 'Active',
      });
      vm = PurchaseViewModel(
        inventoryRepository: InventoryRepository(apiClient: api),
        masterRepository: MasterRepository(apiClient: api),
      );
    });

    tearDown(() => vm.dispose());

    test('computes pack quantity, discount, intra vs inter-state GST and saves', () async {
      await vm.loadAll();

      expect(vm.rawMaterials.length, equals(1));
      expect(vm.rawMaterials.first.code, equals('RM001'));

      final rowId = vm.rows.first.localId;
      vm.selectRowGodown(rowId, vm.godowns.first);
      vm.selectRowProduct(rowId, vm.rawMaterials.first);
      // 2 bags * 25 kg = 50 kg * 400 = 20000 - 1000 disc = 19000 taxable; 18% GST = 3420 -> 22420
      vm.updateRowNumbers(rowId, packs: 2, discount: 1000);

      expect(vm.rows.first.qty, equals(50));
      expect(vm.rows.first.amount, closeTo(20000.0, 0.01));
      expect(vm.totalTax, closeTo(3420.0, 0.01));
      expect(vm.grandTotal, closeTo(22420.0, 0.01));

      // Tamil Nadu supplier -> intra-state CGST + SGST
      vm.selectSupplier(Supplier.fromJson(api.suppliersData.first));
      expect(vm.isIntraState, isTrue);
      expect(vm.cgst, closeTo(1710.0, 0.01));
      expect(vm.sgst, closeTo(1710.0, 0.01));
      expect(vm.igst, equals(0.0));

      // Karnataka supplier -> inter-state IGST
      vm.selectSupplier(Supplier.fromJson(api.suppliersData[1]));
      expect(vm.isIntraState, isFalse);
      expect(vm.cgst, equals(0.0));
      expect(vm.sgst, equals(0.0));
      expect(vm.igst, closeTo(3420.0, 0.01));

      final ok = await vm.savePurchase();
      expect(ok, isTrue);
      expect(api.lastSavedPurchasePayload?['igst'], closeTo(3420.0, 0.01));
      expect(api.lastSavedPurchasePayload?['qty'], equals(50));
      expect(api.purchasesData.length, equals(1));
    });

    test('rejects invalid purchase missing supplier or godown', () async {
      await vm.loadAll();
      expect(await vm.savePurchase(), isFalse);
      expect(vm.errorMessage, contains('Supplier name is required'));

      vm.selectSupplier(Supplier.fromJson(api.suppliersData.first));
      vm.selectRowProduct(vm.rows.first.localId, vm.rawMaterials.first);
      expect(await vm.savePurchase(), isFalse);
      expect(vm.errorMessage, contains('Destination Godown'));
    });

    test('handles Bundles + Loose Pieces, two-way Total Qty auto-split, and lossless edit reload for 1K_PC_BOX_SK', () async {
      api.productsData.add({
        'id': 31,
        'code': 'RM002',
        'name': '1K_PC_BOX_SK',
        'type': 'RM',
        'category': 'Packing Boxes',
        'tax': 18,
        'rate': 3.20,
        'unit_qty': 50,
        'unit': 'Pcs',
        'pack_unit': 'Bundle',
        'status': 'Active',
      });
      await vm.loadAll();

      final boxProduct = vm.rawMaterials.firstWhere((p) => p.name == '1K_PC_BOX_SK');
      expect(boxProduct.formatPackBreakdown(518), equals('518 Pcs (10 Bundle + 18 Loose)'));
      expect(boxProduct.formatPackBreakdown(500), equals('500 Pcs (10 Bundle)'));
      expect(boxProduct.formatPackBreakdown(18), equals('18 Pcs (18 Loose)'));

      final rowId = vm.rows.first.localId;
      vm.selectSupplier(Supplier.fromJson(api.suppliersData.first));
      vm.selectRowGodown(rowId, vm.godowns.first);
      vm.selectRowProduct(rowId, boxProduct);

      // 10 Bundles (x50) + 18 Loose = 518 Pcs * 3.20 = 1657.60 + 298.37 GST = 1955.97
      vm.updateRowNumbers(rowId, packs: 10, looseQty: 18);
      expect(vm.rows.first.qty, equals(518));
      expect(vm.rows.first.amount, closeTo(1657.60, 0.01));
      expect(vm.rows.first.taxAmt, closeTo(298.37, 0.01));
      expect(vm.rows.first.netAmt, closeTo(1955.97, 0.01));

      // Direct Total Qty override auto-splits into Bundles + Loose
      vm.updateRowTotalQty(rowId, 18);
      expect(vm.rows.first.packs, equals(0));
      expect(vm.rows.first.looseQty, equals(18));
      expect(vm.rows.first.qty, equals(18));

      vm.updateRowTotalQty(rowId, 518);
      expect(vm.rows.first.packs, equals(10));
      expect(vm.rows.first.looseQty, equals(18));
      expect(vm.rows.first.qty, equals(518));

      expect(await vm.savePurchase(), isTrue);
      expect(api.purchasesData.length, equals(1));

      // Edit saved purchase reloads exact 10 Bundles + 18 Loose = 518 Pcs
      final savedRecord = vm.history.first;
      vm.editPurchase(savedRecord);
      expect(vm.rows.first.packs, equals(10));
      expect(vm.rows.first.looseQty, equals(18));
      expect(vm.rows.first.qtyPerPack, equals(50));
      expect(vm.rows.first.qty, equals(518));
      vm.cancelEdit();

      // Auto-fill godown on addRow + duplicate bill detection + history search
      vm.selectSupplier(Supplier.fromJson(api.suppliersData.first));
      vm.setBillNo('INV-999');
      api.purchasesData.add({
        'id': 99,
        'number': 'PUR-0099',
        'date': '2026-12-17',
        'supplier': api.suppliersData.first['name'],
        'billNo': 'INV-999',
        'qty': 10,
        'value': 100.0,
        'status': 'Active',
        'items': <Map<String, dynamic>>[],
      });
      await vm.loadAll();
      expect(vm.duplicateBillMatch?.number, equals('PUR-0099'));

      vm.setHistorySearchQuery('INV-999');
      expect(vm.filteredHistory.length, equals(1));
      expect(vm.filteredHistory.first.number, equals('PUR-0099'));

      vm.selectRowGodown(vm.rows.first.localId, vm.godowns.first);
      vm.addRow();
      expect(vm.rows.last.godownId, equals(vm.godowns.first.id));

      // Round-Off & Last Purchase Rate hint
      vm.selectRowProduct(vm.rows.first.localId, boxProduct);
      vm.updateRowNumbers(vm.rows.first.localId, packs: 1, looseQty: 1, rate: 3.33);
      vm.autoRoundOffToNearestRupee();
      expect(vm.grandTotal % 1, closeTo(0.0, 0.001));

      // Inward Trip linking 2 purchases + Reversal
      api.purchasesData.add({
        'id': 100,
        'number': 'PUR-0100',
        'date': '2026-12-17',
        'supplier': 'Sivakasi Offset Printers',
        'billNo': 'INV-100',
        'qty': 100,
        'subtotal': 20000.0,
        'discount': 0.0,
        'value': 23600.0,
        'status': 'Active',
        'items': <Map<String, dynamic>>[
          {
            'id': 1,
            'godownId': 1,
            'productId': 31,
            'product': '1K_PC_BOX_SK',
            'qty': 100,
            'rate': 3.20,
            'amount': 20000.0,
          }
        ],
      });
      await vm.loadAll();
      final rateHint = vm.lastPurchaseRateFor(boxProduct);
      expect(rateHint?.rate, closeTo(3.20, 0.01));

      vm.selectTripVehicle(vm.vehicles.first);
      vm.setVehicleRent(1500);
      vm.setUnloadingCharge(300);
      vm.toggleTripPurchase(100);
      expect(vm.totalTripCharge, closeTo(1800.0, 0.01));
      expect(await vm.saveInwardTrip(), isTrue);
      expect(vm.inwardTrips.length, equals(1));
      expect(vm.inwardTrips.first.number, equals('TRIP-0001'));
      expect(vm.unlinkedActivePurchases.any((p) => p.id == 100), isFalse);

      expect(await vm.reverseInwardTrip(vm.inwardTrips.first), isTrue);
      expect(vm.inwardTrips, isEmpty);
      expect(vm.unlinkedActivePurchases.any((p) => p.id == 100), isTrue);
    });
  });

  group('TransferViewModel', () {
    late FakeApiClient api;
    late TransferViewModel vm;

    setUp(() {
      api = FakeApiClient();
      api.stockLedgerData = [
        {
          'id': 1,
          'godownId': 1,
          'godownName': 'Main RM Godown',
          'product': 'Finished Sparklers Box',
          'qty': 40,
          'avgRate': 1200.0,
          'value': 48000.0,
        },
      ];
      vm = TransferViewModel(
        inventoryRepository: InventoryRepository(apiClient: api),
        masterRepository: MasterRepository(apiClient: api),
      );
    });

    tearDown(() => vm.dispose());

    test('validates same godown and available stock before saving transfer', () async {
      await vm.loadAll();

      final rowId = vm.rows.first.localId;
      final prod = vm.products.firstWhere((p) => p.name == 'Finished Sparklers Box');
      final g1 = vm.godowns[0];
      final g2 = vm.godowns[1];

      vm.selectVehicle(vm.vehicles.first);
      vm.selectFromGodown(rowId, g1);
      vm.selectProduct(rowId, prod);

      expect(vm.availableQtyForRow(vm.rows.first), equals(40));
      expect(vm.rows.first.rate, closeTo(1200.0, 0.01));

      // Same From & To godown blocked
      vm.selectToGodown(rowId, g1);
      expect(await vm.saveTransfer(), isFalse);
      expect(vm.errorMessage, contains('cannot be the same'));

      // Qty exceeding stock blocked
      vm.selectToGodown(rowId, g2);
      vm.updateRowQty(rowId, 55);
      expect(await vm.saveTransfer(), isFalse);
      expect(vm.errorMessage, contains('Insufficient stock'));

      // Valid transfer succeeds
      vm.updateRowQty(rowId, 15);
      expect(vm.totalValue, closeTo(18000.0, 0.01));
      expect(await vm.saveTransfer(), isTrue);
      expect(api.lastSavedTransferPayload?['qty'], equals(15));
      expect(api.transfersData.length, equals(1));
    });

    test('filters to in-stock non-WIP items, supports Bundles + Loose transfer, and validates cumulative multi-row stock', () async {
      api.productsData.addAll([
        {
          'id': 31,
          'code': 'RM002',
          'name': '1K_PC_BOX_SK',
          'type': 'RM',
          'category': 'Packing Boxes',
          'tax': 18,
          'rate': 3.20,
          'unit_qty': 50,
          'unit': 'Pcs',
          'pack_unit': 'Bundle',
          'status': 'Active',
        },
        {
          'id': 91,
          'code': 'WIP018',
          'name': '1000 (400)',
          'type': 'WIP',
          'category': 'BOX PACKING',
          'unit': 'Box',
          'status': 'Active',
        },
      ]);
      api.stockLedgerData.add({
        'id': 2,
        'godownId': 1,
        'godownName': 'Main RM Godown',
        'productId': 31,
        'product': '1K_PC_BOX_SK',
        'qty': 518,
        'avgRate': 3.20,
        'value': 1657.60,
      });

      await vm.loadAll();
      vm.selectVehicle(vm.vehicles.first);

      final row1Id = vm.rows.first.localId;
      vm.selectFromGodown(row1Id, vm.godowns[0]);
      vm.selectToGodown(row1Id, vm.godowns[1]);

      // Selectable products in godown 1 exclude WIP and exclude 0-stock items
      final selectable = vm.selectableProductsForRow(vm.rows.first);
      expect(selectable.any((p) => p.isWip), isFalse);
      expect(selectable.map((p) => p.name), containsAll(['Finished Sparklers Box', '1K_PC_BOX_SK']));

      final boxRm = selectable.firstWhere((p) => p.name == '1K_PC_BOX_SK');
      vm.selectProduct(row1Id, boxRm);
      expect(vm.rows.first.isBundledRm, isTrue);

      // 7 Bundles + 10 Loose = 360 Pcs
      vm.updateRowPackLoose(row1Id, packs: 7, looseQty: 10);
      expect(vm.rows.first.qty, equals(360));
      expect(vm.rows.first.value, closeTo(1152.00, 0.01));

      // Add second row pulling same product from same From Godown
      vm.addRow();
      final row2Id = vm.rows[1].localId;
      vm.selectFromGodown(row2Id, vm.godowns[0]);
      vm.selectToGodown(row2Id, vm.godowns[1]);
      vm.selectProduct(row2Id, boxRm);

      // Effective available for row 2 is 518 - 360 = 158 Pcs (3 Bundle + 8 Loose)
      expect(vm.effectiveAvailableForRow(vm.rows[1]), equals(158));

      // Trying 200 Pcs on row 2 exceeds cumulative 518 Pcs and is blocked
      vm.updateRowQty(row2Id, 200);
      expect(await vm.saveTransfer(), isFalse);
      expect(vm.errorMessage, contains('Insufficient stock'));

      // Transfer All on row 2 sets exact remaining 158 Pcs (3 Bundle + 8 Loose)
      vm.transferAllForRow(row2Id);
      expect(vm.rows[1].qty, equals(158));
      expect(vm.rows[1].packs, equals(3));
      expect(vm.rows[1].looseQty, equals(8));

      vm.setFreightCharge(200);
      vm.setUnloadingCharge(50);
      expect(vm.totalExtraFreight, closeTo(250.0, 0.01));
      expect(await vm.saveTransfer(), isTrue);
      expect(api.lastSavedTransferPayload?['qty'], equals(518));
      expect(api.lastSavedTransferPayload?['freightCharge'], closeTo(200.0, 0.01));
      expect(api.lastSavedTransferPayload?['unloadingCharge'], closeTo(50.0, 0.01));

      // Reverse transfer from InventoryHistoryViewModel removes transfer
      final histVm = InventoryHistoryViewModel(
        inventoryRepository: InventoryRepository(apiClient: api),
        masterRepository: MasterRepository(apiClient: api),
      );
      addTearDown(histVm.dispose);
      await histVm.loadAll();
      expect(histVm.transfers.length, equals(1));
      expect(await histVm.reverseTransfer(histVm.transfers.first), isTrue);
      expect(histVm.transfers, isEmpty);
      expect(histVm.statusMessage, contains('Reversed transfer'));
    });
  });

  group('PayrollViewModel', () {
    late FakeApiClient api;
    late PayrollViewModel vm;

    setUp(() {
      api = FakeApiClient();
      api.employeesData[2]['salary'] = '15000.00'; // Ramesh S (Monthly)
      api.aggregateProductionByEmployee[11] = {
        'totalAmount': 2450.0,
        'details': [
          {
            'date': '2026-04-28T00:00:00.000Z',
            'totalAmount': 1250.0,
            'items': [
              {'itemName': '12cm Electric Sparklers (WIP)', 'quantity': 100},
              {'itemName': '8cm Electric Sparklers (WIP)', 'quantity': 80},
            ],
          },
          {
            'date': '2026-04-29T00:00:00.000Z',
            'totalAmount': 1200.0,
            'items': [
              {'itemName': '10cm Colour Sparklers (WIP)', 'quantity': 90},
              {'itemName': '12cm Electric Sparklers (WIP)', 'quantity': 50},
            ],
          },
        ],
      };
      vm = PayrollViewModel(
        employeeRepository: EmployeeRepository(apiClient: api),
        payrollRepository: PayrollRepository(apiClient: api),
      );
    });

    tearDown(() => vm.dispose());

    test('computes Friday-Thursday period across month boundaries', () {
      // Saturday May 2, 2026 -> Friday Apr 24 to Thursday Apr 30
      vm.setPayoutDate(DateTime(2026, 5, 2));
      expect(vm.isPayoutSaturday, isTrue);
      expect(vm.isoStartDate, equals('2026-04-24'));
      expect(vm.isoEndDate, equals('2026-04-30'));

      // Saturday Mar 7, 2026 -> Friday Feb 27 to Thursday Mar 5
      vm.setPayoutDate(DateTime(2026, 3, 7));
      expect(vm.isPayoutSaturday, isTrue);
      expect(vm.isoStartDate, equals('2026-02-27'));
      expect(vm.isoEndDate, equals('2026-03-05'));

      // Non-Saturday check
      vm.setPayoutDate(DateTime(2026, 5, 4));
      expect(vm.isPayoutSaturday, isFalse);
    });

    test('aggregates contractual wages, natural sorts products & saves payroll', () async {
      await vm.loadAll();
      vm.setPayoutDate(DateTime(2026, 5, 2));

      final calcOk = await vm.calculateContractualWages();
      expect(calcOk, isTrue);

      // Natural sort puts 8cm before 10cm before 12cm
      expect(
        vm.uniqueProducts,
        equals([
          '8cm Electric Sparklers (WIP)',
          '10cm Colour Sparklers (WIP)',
          '12cm Electric Sparklers (WIP)',
        ]),
      );

      final mariRow = vm.rowFor(11)!;
      expect(mariRow.basicSalary, closeTo(2450.0, 0.01));
      expect(mariRow.productQuantities['12cm Electric Sparklers (WIP)'], equals(150));
      expect(mariRow.dailyLogs.length, equals(2));

      // Add allowance & advance deduction
      vm.updateRow(11, allowance: 300, deduction: 500);
      expect(vm.rowFor(11)!.netSalary, closeTo(2250.0, 0.01));

      // Monthly employee Ramesh S has 15000 basic + Mariappan 2250 = 17250 grand net
      expect(vm.grandTotals.net, closeTo(17250.0, 0.01));

      final saveOk = await vm.saveBulkPayroll();
      expect(saveOk, isTrue);
      expect(api.payrollsData.length, equals(2));
      expect(api.lastSavedPayrollPayload?['periodStr'], equals('24/04/2026 to 30/04/2026'));
    });
  });

  group('Purchase & Stock Transfer 390x844 mobile UI', () {
    testWidgets('renders Bundles + Loose fields cleanly without overflow on phone viewport', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final api = FakeApiClient();
      api.productsData.add({
        'id': 31,
        'code': 'RM002',
        'name': '1K_PC_BOX_SK',
        'type': 'RM',
        'category': 'Packing Boxes',
        'tax': 18,
        'rate': 3.20,
        'unit_qty': 50,
        'unit': 'Pcs',
        'pack_unit': 'Bundle',
        'status': 'Active',
      });
      api.stockLedgerData = [
        {
          'id': 2,
          'godownId': 1,
          'godownName': 'Main RM Godown',
          'productId': 31,
          'product': '1K_PC_BOX_SK',
          'qty': 518,
          'avgRate': 3.20,
          'value': 1657.60,
        },
      ];

      final purchaseVm = PurchaseViewModel(
        inventoryRepository: InventoryRepository(apiClient: api),
        masterRepository: MasterRepository(apiClient: api),
      );
      addTearDown(purchaseVm.dispose);

      await tester.pumpWidget(
        MaterialApp(home: PurchaseEntryScreen(viewModel: purchaseVm)),
      );
      await tester.pumpAndSettle();

      final boxRm = purchaseVm.rawMaterials.firstWhere((p) => p.name == '1K_PC_BOX_SK');
      purchaseVm.selectRowProduct(purchaseVm.rows.first.localId, boxRm);
      purchaseVm.updateRowNumbers(purchaseVm.rows.first.localId, packs: 10, looseQty: 18);
      await tester.pumpAndSettle();

      expect(find.textContaining('Bundle (×50)'), findsOneWidget);
      expect(find.textContaining('+ Loose (Pcs)'), findsOneWidget);
      expect(find.textContaining('= Total Qty (Pcs)'), findsOneWidget);
      expect(find.textContaining('518 Pcs'), findsWidgets);
      expect(tester.takeException(), isNull);

      final transferVm = TransferViewModel(
        inventoryRepository: InventoryRepository(apiClient: api),
        masterRepository: MasterRepository(apiClient: api),
      );
      addTearDown(transferVm.dispose);

      await tester.pumpWidget(
        MaterialApp(home: StockTransferScreen(viewModel: transferVm)),
      );
      await tester.pumpAndSettle();

      final tRowId = transferVm.rows.first.localId;
      transferVm.selectFromGodown(tRowId, transferVm.godowns[0]);
      transferVm.selectToGodown(tRowId, transferVm.godowns[1]);
      transferVm.selectProduct(tRowId, boxRm);
      transferVm.updateRowPackLoose(tRowId, packs: 7, looseQty: 10);
      await tester.pumpAndSettle();

      expect(find.textContaining('Avail: Total 518 Pcs = 10 Bundle × 50 + 18 loose'), findsOneWidget);
      expect(find.textContaining('Transfer All (518)'), findsOneWidget);
      expect(find.textContaining('Remaining in'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('FactoryExpensesViewModel & Screen records Vehicle & Diesel, computes Overhead/Case, and renders cleanly at 390x844', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final api = FakeApiClient();
      final expVm = FactoryExpensesViewModel(
        inventoryRepository: InventoryRepository(apiClient: api),
        masterRepository: MasterRepository(apiClient: api),
      );
      addTearDown(expVm.dispose);

      await tester.pumpWidget(
        MaterialApp(home: FactoryExpensesScreen(viewModel: expVm)),
      );
      await tester.pumpAndSettle();

      expVm.selectVehicle(expVm.vehicles.first);
      expVm.setAmount(1800);
      expVm.setLitres('20');
      expVm.setOdometerKm('48210');
      expVm.setNotes('Worker pickup diesel');
      expect(await expVm.saveExpense(), isTrue);
      await tester.pumpAndSettle();

      expect(expVm.expenses.length, equals(1));
      expect(expVm.expenses.first.number, equals('EXP-0001'));
      expect(expVm.summary.totalIndirectExpenses, closeTo(1800.0, 0.01));
      expect(expVm.summary.overheadPerCase, closeTo(298.0, 0.01));
      await tester.scrollUntilVisible(
        find.text('EXP-0001'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('EXP-0001'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

