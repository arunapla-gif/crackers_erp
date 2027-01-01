import 'package:flutter_test/flutter_test.dart';

import 'package:crackers_erp/data/repositories/inventory_repository.dart';
import 'package:crackers_erp/data/repositories/master_repository.dart';
import 'package:crackers_erp/ui/features/inventory/view_models/stock_view_model.dart';

import '../../support/fakes.dart';

void main() {
  test('stock is totalled per unit, unknown items last as Other', () async {
    final api = FakeApiClient();
    api.productsData.addAll([
      {'id': 1, 'code': 'RM1', 'name': 'Powder', 'type': 'RM', 'unit': 'Kg'},
      {'id': 2, 'code': 'RM2', 'name': 'Paper', 'type': 'RM', 'unit': 'kg'},
      {'id': 3, 'code': 'FG1', 'name': 'Pots', 'type': 'FG', 'unit': 'Case'},
    ]);
    Map<String, dynamic> stock(int id, String name, num qty) => {
      'id': id,
      'godownId': 1,
      'product': name,
      'qty': qty,
      'avgRate': 1,
    };
    api.stockLedgerData = [
      stock(1, 'Loose item', 7),
      stock(2, 'Powder', 10.25),
      stock(3, 'Paper', 0.5),
      stock(4, 'Pots', 21),
    ];
    final vm = StockViewModel(
      inventoryRepository: InventoryRepository(apiClient: api),
      masterRepository: MasterRepository(apiClient: api),
    );
    await vm.loadAll();

    expect(vm.qtyByUnit.keys.toList(), ['Case', 'Kg', 'Other']);
    expect(vm.qtyByUnit.values.toList(), [21, 10.75, 7]);
  });
}
