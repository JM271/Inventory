import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'part.dart';

String _pdfText(String value) => value
    .replaceAll('，', ',')
    .replaceAll('：', ':')
    .replaceAll('（', '(')
    .replaceAll('）', ')');

String _siteStatus(Part p, StockSite site) => p.lowAt(site)
    ? 'Nachbestellen'
    : p.quantityAt(site) == 0
    ? 'Nicht am Lager'
    : 'Am Lager';

String _identifier(String value) => value.isEmpty ? 'nicht hinterlegt' : value;

/// The order list as a PDF: one row per product with the number to order
/// it by (the supplier's, else ours) and the quantity.
Future<Uint8List> buildOrderListPdf(
  List<({Part product, int quantity})> lines,
  DateTime generatedAt,
) async {
  final document = pw.Document(title: 'Order list', author: 'MS ERP');
  final date = generatedAt.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  final stamp = '${two(date.day)}.${two(date.month)}.${date.year}';
  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(30),
      maxPages: 1000,
      theme: pw.ThemeData.withFont(
        base: pw.Font.helvetica(),
        bold: pw.Font.helveticaBold(),
      ),
      header: (_) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 12),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'Molenstraat | Order list',
              style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
            ),
            pw.Text(stamp, style: const pw.TextStyle(fontSize: 9)),
          ],
        ),
      ),
      footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          'Page ${context.pageNumber} / ${context.pagesCount}',
          style: const pw.TextStyle(fontSize: 9),
        ),
      ),
      build: (_) => [
        pw.Text(
          '${lines.length} products  |  ${lines.fold<int>(0, (sum, l) => sum + l.quantity)} pieces',
          style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 14),
        if (lines.isEmpty) pw.Text('No products on the order list.'),
        if (lines.isNotEmpty)
          pw.TableHelper.fromTextArray(
            headers: ['Model', 'Product name', 'Our product ID', 'Quantity'],
            data: [
              for (final (:product, :quantity) in lines)
                [
                  _pdfText(
                    product.supplierOrderNumber.isNotEmpty
                        ? product.supplierOrderNumber
                        : product.productIdentification,
                  ),
                  _pdfText(product.name),
                  _pdfText(product.productIdentification),
                  '$quantity',
                ],
            ],
            columnWidths: {
              0: const pw.FlexColumnWidth(1.6),
              1: const pw.FlexColumnWidth(5),
              2: const pw.FlexColumnWidth(1.8),
              3: const pw.FlexColumnWidth(1.1),
            },
            headerStyle: pw.TextStyle(
              color: PdfColors.white,
              fontWeight: pw.FontWeight.bold,
              fontSize: 9,
            ),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.black),
            cellStyle: const pw.TextStyle(fontSize: 9),
            cellPadding: const pw.EdgeInsets.all(6),
            oddRowDecoration: const pw.BoxDecoration(color: PdfColors.grey100),
            cellAlignments: {3: pw.Alignment.centerRight},
          ),
      ],
    ),
  );
  return document.save();
}

Future<Uint8List> buildInventoryPdf(
  List<Part> parts,
  DateTime generatedAt,
) async {
  final document = pw.Document(
    title: 'Inventory - Lagerbericht',
    author: 'MS ERP',
  );
  final sorted = [...parts]
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  final date = generatedAt.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  final timestamp =
      '${two(date.day)}.${two(date.month)}.${date.year} ${two(date.hour)}:${two(date.minute)}:${two(date.second)}';
  final accent = PdfColors.black;
  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(30),
      maxPages: 1000,
      theme: pw.ThemeData.withFont(
        base: pw.Font.helvetica(),
        bold: pw.Font.helveticaBold(),
      ),
      header: (_) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 12),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'spoke | Lagerbericht',
              style: pw.TextStyle(
                fontSize: 18,
                fontWeight: pw.FontWeight.bold,
                color: accent,
              ),
            ),
            pw.Text(timestamp, style: const pw.TextStyle(fontSize: 9)),
          ],
        ),
      ),
      footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          'Seite ${context.pageNumber} / ${context.pagesCount}',
          style: const pw.TextStyle(fontSize: 9),
        ),
      ),
      build: (_) => [
        pw.Text(
          '${parts.length} Artikel  |  ${parts.fold<int>(0, (sum, p) => sum + p.totalQuantity)} Stück  |  ${parts.where((p) => p.low).length} nachbestellen',
          style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 6),
        pw.Text(
          'Poya: ${parts.fold<int>(0, (sum, p) => sum + p.quantity)} Stück  |  Auto: ${parts.fold<int>(0, (sum, p) => sum + p.carQuantity)} Stück  |  Garage: ${parts.fold<int>(0, (sum, p) => sum + p.garageQuantity)} Stück',
          style: const pw.TextStyle(fontSize: 10),
        ),
        pw.Text(
          'Vollständiger Lagerbestand, unabhängig von Suchfiltern. [TEST] kennzeichnet Testdaten.',
          style: const pw.TextStyle(fontSize: 9),
        ),
        pw.SizedBox(height: 14),
        if (parts.isEmpty) pw.Text('Keine Lagerartikel vorhanden.'),
        if (parts.isNotEmpty)
          pw.TableHelper.fromTextArray(
            headers: [
              'Artikel / Kennungen / Lagerplatz',
              'Poya',
              'Auto',
              'Garage',
              'Gesamt',
            ],
            data: [
              for (final p in sorted)
                [
                  _pdfText(
                    '${p.name}\nUnsere Artikel-Nr.: ${_identifier(p.productIdentification)}\nLieferanten-Bestellnr.: ${_identifier(p.supplierOrderNumber)}\n${p.category} · ${p.location}',
                  ),
                  '${p.quantity} Stück · min. ${p.minimum}\n${_siteStatus(p, StockSite.workshop)}',
                  '${p.carQuantity} Stück · min. ${p.carMinimum}\n${_siteStatus(p, StockSite.car)}',
                  '${p.garageQuantity} Stück · min. ${p.garageMinimum}\n${_siteStatus(p, StockSite.garage)}',
                  '${p.totalQuantity}',
                ],
            ],
            columnWidths: {
              0: const pw.FlexColumnWidth(4),
              1: const pw.FlexColumnWidth(2),
              2: const pw.FlexColumnWidth(2),
              3: const pw.FlexColumnWidth(2),
              4: const pw.FlexColumnWidth(.8),
            },
            headerStyle: pw.TextStyle(
              color: PdfColors.white,
              fontWeight: pw.FontWeight.bold,
              fontSize: 9,
            ),
            headerDecoration: pw.BoxDecoration(color: accent),
            cellStyle: const pw.TextStyle(fontSize: 8),
            cellPadding: const pw.EdgeInsets.all(6),
            oddRowDecoration: const pw.BoxDecoration(color: PdfColors.grey100),
            cellAlignments: {4: pw.Alignment.centerRight},
          ),
      ],
    ),
  );
  return document.save();
}
