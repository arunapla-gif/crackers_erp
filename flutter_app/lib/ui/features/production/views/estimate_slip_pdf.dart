import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:crackers_erp/domain/models/packing_dispatch.dart';

String _fmtInr(double value) => 'Rs. ${value.toStringAsFixed(2)}';

Future<Uint8List> buildDispatchEstimateSlipPdf(
  FactoryDispatchRecord dispatch,
) async {
  final doc = pw.Document();
  final dateStr = DateFormat('dd MMM yyyy').format(dispatch.date);

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      build: (context) {
        return [
          pw.Container(
            padding: const pw.EdgeInsets.all(14),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.grey400),
              borderRadius: pw.BorderRadius.circular(8),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'FINAL ESTIMATE SLIP',
                      style: pw.TextStyle(
                        fontSize: 18,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      'Estimate No: ${dispatch.displayEstimateNo}   •   Challan: ${dispatch.challanNo}',
                      style: const pw.TextStyle(
                        fontSize: 11,
                        color: PdfColors.grey700,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      'Date: $dateStr   •   From: ${dispatch.fromGodownName}',
                      style: const pw.TextStyle(
                        fontSize: 10,
                        color: PdfColors.grey700,
                      ),
                    ),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      'CONSIGNEE / TRANSPORT',
                      style: pw.TextStyle(
                        fontSize: 9,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.grey600,
                      ),
                    ),
                    pw.Text(
                      dispatch.customerName ?? 'Customer',
                      style: pw.TextStyle(
                        fontSize: 13,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    if (dispatch.transporterName != null &&
                        dispatch.transporterName!.isNotEmpty)
                      pw.Text(
                        'Via: ${dispatch.transporterName}',
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                    if (dispatch.lrNumber != null &&
                        dispatch.lrNumber!.isNotEmpty)
                      pw.Text(
                        'LR No: ${dispatch.lrNumber}',
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                    if (dispatch.vehicleNo != null &&
                        dispatch.vehicleNo!.isNotEmpty)
                      pw.Text(
                        'Vehicle: ${dispatch.vehicleNo}',
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 16),
          pw.TableHelper.fromTextArray(
            headers: ['#', 'Product', 'Cases', 'Boxes', 'Rate / Box', 'Amount'],
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              fontSize: 10,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey800),
            cellStyle: const pw.TextStyle(fontSize: 10),
            cellPadding: const pw.EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 6,
            ),
            columnWidths: {
              0: const pw.FixedColumnWidth(26),
              1: const pw.FlexColumnWidth(4),
              2: const pw.FixedColumnWidth(50),
              3: const pw.FixedColumnWidth(55),
              4: const pw.FixedColumnWidth(75),
              5: const pw.FixedColumnWidth(85),
            },
            cellAlignments: {
              0: pw.Alignment.center,
              1: pw.Alignment.centerLeft,
              2: pw.Alignment.centerRight,
              3: pw.Alignment.centerRight,
              4: pw.Alignment.centerRight,
              5: pw.Alignment.centerRight,
            },
            data: [
              for (int i = 0; i < dispatch.items.length; i++)
                [
                  '${i + 1}',
                  dispatch.items[i].productName,
                  '${dispatch.items[i].cartons}',
                  '${dispatch.items[i].totalBoxes}',
                  _fmtInr(dispatch.items[i].rate),
                  _fmtInr(dispatch.items[i].amount),
                ],
            ],
          ),
          pw.SizedBox(height: 14),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: dispatch.remarks != null &&
                        dispatch.remarks!.trim().isNotEmpty
                    ? pw.Container(
                        padding: const pw.EdgeInsets.all(10),
                        decoration: pw.BoxDecoration(
                          color: PdfColors.grey100,
                          borderRadius: pw.BorderRadius.circular(6),
                        ),
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Text(
                              'REMARKS',
                              style: pw.TextStyle(
                                fontSize: 9,
                                fontWeight: pw.FontWeight.bold,
                                color: PdfColors.grey700,
                              ),
                            ),
                            pw.SizedBox(height: 4),
                            pw.Text(
                              dispatch.remarks!,
                              style: const pw.TextStyle(fontSize: 10),
                            ),
                          ],
                        ),
                      )
                    : pw.SizedBox(),
              ),
              pw.SizedBox(width: 24),
              pw.Container(
                width: 230,
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey300),
                  borderRadius: pw.BorderRadius.circular(6),
                ),
                child: pw.Column(
                  children: [
                    _row('Total Dispatched', '${dispatch.totalCartons} cs (${dispatch.totalBoxes} bxs)'),
                    _row('Goods Subtotal', _fmtInr(dispatch.estimateSubtotal)),
                    if (dispatch.discountAmt > 0)
                      _row(
                        dispatch.discountPct > 0
                            ? 'Discount (${dispatch.discountPct.toStringAsFixed(1)}%)'
                            : 'Discount',
                        '- ${_fmtInr(dispatch.discountAmt)}',
                      ),
                    if (dispatch.packingCharge > 0)
                      _row('Packing Charge', '+ ${_fmtInr(dispatch.packingCharge)}'),
                    if (dispatch.lorryCharge > 0)
                      _row('Lorry / Freight', '+ ${_fmtInr(dispatch.lorryCharge)}'),
                    pw.Divider(color: PdfColors.grey400),
                    _row(
                      'Net Estimate Total',
                      _fmtInr(dispatch.estimateTotal),
                      bold: true,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ];
      },
    ),
  );

  return doc.save();
}

pw.Widget _row(String label, String value, {bool bold = false}) {
  final style = pw.TextStyle(
    fontSize: bold ? 11 : 10,
    fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
  );
  return pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 2),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(label, style: style),
        pw.Text(value, style: style),
      ],
    ),
  );
}

