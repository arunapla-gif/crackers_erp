import 'package:flutter/material.dart';

import 'package:crackers_erp/core/theme/erp_theme.dart';
import 'package:crackers_erp/core/utils/inr_formatter.dart';
import 'package:crackers_erp/domain/models/json_helpers.dart';

/// Stock quantity shown big, with the amount small under it. Phones read it as
/// a sum; wider screens show one labelled box per number.
class StockQtyView extends StatelessWidget {
  const StockQtyView({
    required this.total,
    required this.unit,
    required this.amount,
    this.perPack = 1,
    this.packUnit = 'Pack',
    super.key,
  });

  final num total;
  final String unit;
  final String amount;

  /// Pieces in one bundle. 1 means the item is not bundled.
  final int perPack;
  final String packUnit;

  static const _wideFrom = 720.0;

  @override
  Widget build(BuildContext context) {
    final bundled = perPack > 1;
    final bundles = bundled && total > 0 ? total ~/ perPack : 0;
    final loose = bundled && total > 0 ? roundQty(total % perPack) : 0;
    final wide = MediaQuery.sizeOf(context).width >= _wideFrom;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (wide)
          Wrap(
            spacing: 6,
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              if (bundled) ...[
                _box('$packUnit of $perPack', formatIndianCount(bundles)),
                _box('Loose $unit', formatIndianCount(loose)),
              ],
              _box('Total $unit', formatIndianCount(total), strong: true),
            ],
          )
        else ...[
          Text(
            'Total ${formatIndianCount(total)} $unit',
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: ErpTheme.slate900,
            ),
          ),
          if (bundled && total > 0)
            Text(
              [
                if (bundles > 0)
                  '${formatIndianCount(bundles)} $packUnit × $perPack each',
                if (loose > 0) '$loose loose',
              ].join(' + '),
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: 13, color: ErpTheme.slate700),
            ),
        ],
        const SizedBox(height: 2),
        Text(
          amount,
          style: const TextStyle(fontSize: 12, color: ErpTheme.slate500),
        ),
      ],
    );
  }

  Widget _box(String label, String value, {bool strong = false}) {
    return Container(
      constraints: const BoxConstraints(minWidth: 72),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: strong ? ErpTheme.godownTealSoft : null,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 11, color: ErpTheme.slate500),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: strong ? 22 : 17,
              fontWeight: FontWeight.w800,
              color: ErpTheme.slate900,
            ),
          ),
        ],
      ),
    );
  }
}
