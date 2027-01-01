import 'package:flutter_test/flutter_test.dart';

import 'package:crackers_erp/data/repositories/admin_repository.dart';
import 'package:crackers_erp/data/repositories/billing_repository.dart';
import 'package:crackers_erp/data/repositories/master_repository.dart';
import 'package:crackers_erp/domain/models/json_helpers.dart';
import 'package:crackers_erp/ui/features/sales/view_models/billing_view_model.dart';

import '../../support/fakes.dart';

void main() {
  late FakeApiClient api;
  late InMemoryLocalStorageService storage;
  late DateTime now;

  BillingViewModel open() => BillingViewModel(
    billingRepository: BillingRepository(apiClient: api, storage: storage),
    masterRepository: MasterRepository(apiClient: api),
    adminRepository: AdminRepository(apiClient: api),
    clock: () => now,
  );

  setUp(() {
    api = FakeApiClient();
    storage = InMemoryLocalStorageService();
    now = DateTime(2026, 12, 30, 10);
  });

  test('an empty bill from an earlier day takes today\'s date', () async {
    open().updateHeader(date: '2026-12-30');
    await pumpEventQueue(); // the draft is saved in the background
    now = DateTime(2027, 1, 1, 9);
    final vm = open();
    expect(vm.header.date, '2027-01-01');
    expect(vm.isDateNotToday, isFalse);
  });

  test('a half-typed bill keeps its date, warns, and can use today', () async {
    final first = open();
    first.updateRow(first.rows.first.id, product: 'Sparklers', rate: 10);
    await pumpEventQueue(); // the draft is saved in the background
    now = DateTime(2027, 1, 1, 9);
    final vm = open();
    expect(vm.header.date, '2026-12-30');
    expect(vm.isDateNotToday, isTrue);
    expect(vm.billDateAgeInDays, 2);
    vm.useTodayDate();
    expect(vm.header.date, '2027-01-01');
    expect(vm.isDateNotToday, isFalse);
  });

  test('a back date picked today stays for the rest of today', () async {
    open().updateHeader(date: '2026-12-25');
    await pumpEventQueue(); // the draft is saved in the background
    final vm = open();
    expect(vm.header.date, '2026-12-25');
    expect(vm.isDateNotToday, isTrue);
  });

  test('an app left open overnight moves an empty bill to today', () async {
    final vm = open();
    now = DateTime(2026, 12, 31, 8);
    await vm.initialize();
    expect(vm.header.date, '2026-12-31');
  });

  test('screen dates read day, month, year', () {
    expect(displayIsoDate('2027-01-01'), '01 Jan 2027');
    expect(displayIsoDate('not a date'), 'not a date');
  });
}
