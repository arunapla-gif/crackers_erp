import 'package:flutter/material.dart';

import 'package:crackers_erp/core/theme/erp_theme.dart';
import 'package:crackers_erp/core/utils/inr_formatter.dart';
import 'package:crackers_erp/domain/models/json_helpers.dart';

/// Fields side by side in the given proportions.
class PurchaseFieldRow extends StatelessWidget {
  const PurchaseFieldRow(this.fields, {super.key});

  final List<(int, Widget)> fields;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < fields.length; i++) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(flex: fields[i].$1, child: fields[i].$2),
        ],
      ],
    );
  }
}

/// A labelled number. Quantity and bill amount both use it, so they match.
class PurchaseFigure extends StatelessWidget {
  const PurchaseFigure({
    required this.label,
    required this.value,
    this.detail,
    this.alignEnd = true,
    super.key,
  });

  final String label;
  final String value;
  final String? detail;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    final align = alignEnd ? TextAlign.right : TextAlign.left;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: alignEnd
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        Text(
          label,
          textAlign: align,
          style: const TextStyle(fontSize: 11, color: ErpTheme.slate500),
        ),
        Text(
          value,
          textAlign: align,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: ErpTheme.slate900,
          ),
        ),
        if (detail != null)
          Text(
            detail!,
            textAlign: align,
            style: const TextStyle(fontSize: 12, color: ErpTheme.slate700),
          ),
      ],
    );
  }
}

/// Adds quantities unit by unit, so Kg and Pcs are never mixed into one number.
String quantityByUnit(Iterable<(num, String)> lines) {
  final totals = <String, num>{};
  for (final (qty, unit) in lines) {
    totals.update(unit.trim(), (sum) => sum + qty, ifAbsent: () => qty);
  }
  if (totals.isEmpty) return '0';
  return totals.entries
      .map((e) => '${formatIndianCount(roundQty(e.value))} ${e.key}'.trim())
      .join(' + ');
}

/// "5 Drum × 20 each", with any loose quantity after it.
String? bundleDetail(num qty, int perPack, String packUnit) {
  if (perPack <= 1 || qty <= 0) return null;
  final packs = qty ~/ perPack;
  final loose = roundQty(qty % perPack);
  return [
    if (packs > 0) '${formatIndianCount(packs)} $packUnit × $perPack each',
    if (loose > 0) '$loose loose',
  ].join(' + ');
}
