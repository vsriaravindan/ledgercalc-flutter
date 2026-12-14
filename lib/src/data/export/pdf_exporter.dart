// PDF export: a real A4 statement, not a screenshot.
//
// One page per ~28 rows with a repeated header, a summary block at the top, an
// "Amount" column right-aligned, and a footer with the page number. Money is
// formatted from cents with the app's own formatter so the file matches the UI.
import 'package:intl/intl.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../domain/money.dart';
import '../models.dart';

class PdfExporter {
  PdfExporter._();

  /// Builds the document and returns its bytes. Writing it to Download is
  /// [ExportStorage]'s job, so the same bytes can be saved and shared without
  /// being rendered twice.
  static Future<Uint8List> bytes({
    required String groupName,
    required List<LedgerEntry> entries,
    required Map<String, String> categoryNames,
    required String currencySymbol,
    required int incomeCents,
    required int expenseCents,
    required int fromMs,
    required int toMs,
  }) async {
    // Helvetica, the PDF default, cannot draw the rupee sign or an em dash, so
    // a ₹ statement exported with missing glyphs. Inter carries both and is
    // already bundled with the app.
    final fontData = await rootBundle.load('assets/fonts/Inter-400.ttf');
    final boldData = await rootBundle.load('assets/fonts/Inter-600.ttf');
    final body = pw.Font.ttf(fontData);
    final bold = pw.Font.ttf(boldData);
    final theme = pw.ThemeData.withFont(base: body, bold: bold);

    final doc = pw.Document(title: 'LedgerCalc — $groupName', theme: theme);
    final date = DateFormat('d MMM yyyy');
    final sorted = [...entries]..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    final balance = incomeCents - expenseCents;

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 36, 36, 42),
        header: (ctx) => ctx.pageNumber == 1 ? pw.SizedBox() : _runningHead(groupName, date),
        footer: (ctx) => pw.Container(
          alignment: pw.Alignment.centerRight,
          margin: const pw.EdgeInsets.only(top: 10),
          child: pw.Text(
            'Page ${ctx.pageNumber} of ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
          ),
        ),
        build: (ctx) => [
          _titleBlock(groupName, date, fromMs, toMs),
          pw.SizedBox(height: 14),
          _summary(incomeCents, expenseCents, balance, currencySymbol),
          pw.SizedBox(height: 18),
          if (sorted.isEmpty)
            pw.Text('No entries in this period.',
                style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700))
          else
            _table(sorted, categoryNames, currencySymbol, date),
        ],
      ),
    );

    // Writing the file is ExportStorage's job: on Android a plain File write to
    // Download is refused from API 29, and the old code wrote to the app cache,
    // where nobody could find the statement.
    return doc.save();
  }

  /// "LedgerCalc-Personal-20261212.pdf" — the ledger name and the day, matching
  /// the CSV's naming so the two files sit together.
  static String fileNameFor(String groupName, {DateTime? at}) {
    final stamp = DateFormat('yyyyMMdd').format(at ?? DateTime.now());
    return 'LedgerCalc-${_slug(groupName)}-$stamp.pdf';
  }

  static String _slug(String raw) {
    final s = raw
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return s.isEmpty ? 'Ledger' : (s.length > 28 ? s.substring(0, 28) : s);
  }

  static pw.Widget _runningHead(String groupName, DateFormat date) => pw.Container(
        alignment: pw.Alignment.centerLeft,
        margin: const pw.EdgeInsets.only(bottom: 8),
        child: pw.Text(
          '$groupName · ${date.format(DateTime.now())}',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
        ),
      );

  static pw.Widget _titleBlock(String groupName, DateFormat date, int fromMs, int toMs) {
    final from = DateTime.fromMillisecondsSinceEpoch(fromMs);
    final to = DateTime.fromMillisecondsSinceEpoch(toMs);
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text('LedgerCalc',
            style: pw.TextStyle(fontSize: 9, letterSpacing: 2, color: PdfColors.grey600)),
        pw.SizedBox(height: 4),
        pw.Text(groupName,
            style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 2),
        pw.Text('${date.format(from)} — ${date.format(to)}',
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
      ],
    );
  }

  static pw.Widget _summary(int income, int expense, int balance, String symbol) {
    pw.Widget cell(String label, int cents, PdfColor color) => pw.Expanded(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(label,
                  style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
              pw.SizedBox(height: 3),
              pw.Text(
                formatMoney(cents, symbol: symbol),
                style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: color),
              ),
            ],
          ),
        );
    return pw.Container(
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(
        color: PdfColors.grey100,
        borderRadius: pw.BorderRadius.circular(6),
      ),
      child: pw.Row(children: [
        cell('Income', income, PdfColors.green800),
        cell('Expense', expense, PdfColors.red800),
        cell('Balance', balance, PdfColors.black),
      ]),
    );
  }

  static pw.Widget _table(
    List<LedgerEntry> entries,
    Map<String, String> categoryNames,
    String symbol,
    DateFormat date,
  ) {
    return pw.TableHelper.fromTextArray(
      border: null,
      headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
      headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
      cellStyle: const pw.TextStyle(fontSize: 8.5),
      cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3.5),
      headers: const ['Date', 'Type', 'Category', 'Note', 'Amount'],
      columnWidths: {
        0: const pw.FlexColumnWidth(2.0),
        1: const pw.FlexColumnWidth(1.2),
        2: const pw.FlexColumnWidth(1.6),
        3: const pw.FlexColumnWidth(3.4),
        4: const pw.FlexColumnWidth(1.8),
      },
      cellAlignments: {
        4: pw.Alignment.centerRight,
      },
      data: entries.map((e) {
        final when = DateTime.fromMillisecondsSinceEpoch(e.occurredAt);
        final label = e.note.isNotEmpty ? e.note : e.expression;
        return [
          date.format(when),
          e.type == EntryType.income ? 'Income' : 'Expense',
          categoryNames[e.categoryId ?? ''] ?? 'Other',
          label,
          '${e.type == EntryType.income ? '+' : '−'}${formatMoney(e.amountCents, symbol: symbol)}',
        ];
      }).toList(),
    );
  }
}
