import 'package:flutter/material.dart';

import 'package:crackers_erp/core/theme/erp_theme.dart';
import 'package:crackers_erp/core/utils/inr_formatter.dart';
import 'package:crackers_erp/domain/models/trip_preview.dart';

const _warnSoft = Color(0xFFFEF3C7);
const _warnDark = Color(0xFF92400E);

/// Lists, for each trip line, the godowns its freight goes to.
class TripFreightBreakdown extends StatelessWidget {
  const TripFreightBreakdown({required this.preview, super.key});

  final InwardTripPreview preview;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final line in preview.lines) ...[
          Container(
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            color: ErpTheme.slate50,
            child: Text(
              '${line.number} • ${line.product} • share ${formatInr(line.share)}',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
            ),
          ),
          for (final part in line.parts)
            _row(
              title: part.godownName,
              detail: part.movedBy == null
                  ? '${formatIndianCount(part.qty)} still here'
                  : '${formatIndianCount(part.qty)} moved by ${part.movedBy}',
              amount: '+${formatInr(part.added)}',
              rate:
                  'Rate ${formatInr(part.rateBefore)} → ${formatInr(part.rateAfter)}',
              color: ErpTheme.ordersEmerald,
            ),
          if (line.notAdded > 0)
            _row(
              title: 'Not added',
              detail: '${formatIndianCount(line.notAddedQty)} not in stock',
              amount: formatInr(line.notAdded),
              rate: '',
              color: _warnDark,
            ),
        ],
        if (preview.notAdded > 0)
          Container(
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _warnSoft,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '${formatInr(preview.notAdded)} will not go into stock value: '
              'those goods are no longer in stock. You can still save.',
              style: const TextStyle(fontSize: 13, color: _warnDark),
            ),
          ),
      ],
    );
  }

  Widget _row({
    required String title,
    required String detail,
    required String amount,
    required String rate,
    required Color color,
  }) {
    const small = TextStyle(fontSize: 12, color: ErpTheme.slate500);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 13)),
                Text(detail, style: small),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                amount,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
              if (rate.isNotEmpty) Text(rate, style: small),
            ],
          ),
        ],
      ),
    );
  }
}
