import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:crackers_erp/domain/models/sales_order.dart';

String _fmtInr(double value) => 'Rs. ${value.toStringAsFixed(2)}';

Future<Uint8List> buildProformaOrderPdf(SalesOrder order) async {
  final doc = pw.Document();
  final dateStr = DateFormat('dd MMM yyyy, hh:mm a').format(order.updatedAt);
  final custCity =
      order.customer?.city ?? order.newCustomerData?.city ?? '';
  final custMobile =
      order.customer?.mobile ?? order.newCustomerData?.mobile ?? '';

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
                      order.isProforma
                          ? 'PROFORMA ORDER'
                          : 'CONFIRMED ORDER PROFORMA',
                      style: pw.TextStyle(
                        fontSize: 18,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      'Order No: ${order.displayOrderNo}   •   Status: ${order.status}',
                      style: const pw.TextStyle(
                        fontSize: 11,
                        color: PdfColors.grey700,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      'Date: $dateStr',
                      style: const pw.TextStyle(
                        fontSize: 10,
                        color: PdfColors.grey700,
                      ),
                    ),
                    if (order.repUsername != null &&
                        order.repUsername!.isNotEmpty)
                      pw.Text(
                        'Sales Rep: ${order.repUsername}',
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
                      'CUSTOMER',
                      style: pw.TextStyle(
                        fontSize: 9,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.grey600,
                      ),
                    ),
                    pw.Text(
                      order.displayCustomerName,
                      style: pw.TextStyle(
                        fontSize: 13,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    if (custCity.isNotEmpty)
                      pw.Text(
                        custCity,
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                    if (custMobile.isNotEmpty)
                      pw.Text(
                        'Ph: $custMobile',
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 16),
          pw.TableHelper.fromTextArray(
            headers: ['#', 'Product', 'Cases', 'Rate / Box', 'Amount'],
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              fontSize: 10,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.blue800),
            cellStyle: const pw.TextStyle(fontSize: 10),
            cellPadding: const pw.EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 6,
            ),
            columnWidths: {
              0: const pw.FixedColumnWidth(28),
              1: const pw.FlexColumnWidth(4),
              2: const pw.FixedColumnWidth(55),
              3: const pw.FixedColumnWidth(80),
              4: const pw.FixedColumnWidth(90),
            },
            cellAlignments: {
              0: pw.Alignment.center,
              1: pw.Alignment.centerLeft,
              2: pw.Alignment.centerRight,
              3: pw.Alignment.centerRight,
              4: pw.Alignment.centerRight,
            },
            data: [
              for (int i = 0; i < order.items.length; i++)
                [
                  '${i + 1}',
                  order.items[i].product,
                  '${order.items[i].qty}',
                  _fmtInr(order.items[i].rate),
                  _fmtInr(order.items[i].total),
                ],
            ],
          ),
          pw.SizedBox(height: 14),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: order.notes != null && order.notes!.trim().isNotEmpty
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
                              'NOTES / TERMS',
                              style: pw.TextStyle(
                                fontSize: 9,
                                fontWeight: pw.FontWeight.bold,
                                color: PdfColors.grey700,
                              ),
                            ),
                            pw.SizedBox(height: 4),
                            pw.Text(
                              order.notes!,
                              style: const pw.TextStyle(fontSize: 10),
                            ),
                          ],
                        ),
                      )
                    : pw.SizedBox(),
              ),
              pw.SizedBox(width: 24),
              pw.Container(
                width: 220,
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey300),
                  borderRadius: pw.BorderRadius.circular(6),
                ),
                child: pw.Column(
                  children: [
                    _summaryRow('Total Cases', '${order.totalCases}'),
                    _summaryRow('Subtotal', _fmtInr(order.subtotal)),
                    if (order.discountAmt > 0)
                      _summaryRow(
                        order.discountPct > 0
                            ? 'Discount (${order.discountPct.toStringAsFixed(1)}%)'
                            : 'Discount',
                        '- ${_fmtInr(order.discountAmt)}',
                      ),
                    if (order.packingCharge > 0)
                      _summaryRow(
                        'Packing / Handling',
                        '+ ${_fmtInr(order.packingCharge)}',
                      ),
                    pw.Divider(color: PdfColors.grey400),
                    _summaryRow(
                      'Net Proforma Total',
                      _fmtInr(order.effectiveTotal),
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

pw.Widget _summaryRow(String label, String value, {bool bold = false}) {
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

