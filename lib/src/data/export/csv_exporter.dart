// CSV export. RFC 4180 quoting, an explicit header, and one row per entry.
//
// The header is the contract: Date,Type,Category,Note,Expression,Amount,Currency
// Amount is written as a plain decimal string in the app's currency units, with
// two decimals and no currency symbol, so a spreadsheet parses it as a number.
//
// This file builds content and a suggested name; where the file lands is
// [ExportStorage]'s job, so Android can route it through MediaStore.
import 'dart:convert';
import 'dart:typed_data';

import 'package:intl/intl.dart';

import '../../domain/money.dart';
import '../models.dart';

class CsvExporter {
  CsvExporter._();

  static const String header = 'Date,Type,Category,Note,Expression,Amount,Currency';

  static String build(
    List<LedgerEntry> entries, {
    required String currencySymbol,
    required Map<String, String> categoryNames,
  }) {
    final date = DateFormat('yyyy-MM-dd HH:mm');
    // A byte-order mark, so Excel on Windows reads ₹ and accented notes as
    // UTF-8 instead of mojibake. Spreadsheets ignore it; parsers cope.
    final b = StringBuffer('\uFEFF')..writeln(header);
    for (final e in entries) {
      final when = DateTime.fromMillisecondsSinceEpoch(e.occurredAt);
      // Money is cents; format it as a decimal string without going through a
      // double, so 0.1 + 0.2 style drift can never reach the file.
      final amount = formatCentsPlain(e.amountCents.abs());
      b.writeln([
        _q(date.format(when)),
        _q(e.type.name),
        _q(categoryNames[e.categoryId ?? ''] ?? ''),
        _q(e.note),
        _q(e.expression),
        _q(amount),
        _q(currencySymbol),
      ].join(','));
    }
    return b.toString();
  }

  static Uint8List bytes(
    List<LedgerEntry> entries, {
    required String currencySymbol,
    required Map<String, String> categoryNames,
  }) =>
      Uint8List.fromList(utf8.encode(build(
        entries,
        currencySymbol: currencySymbol,
        categoryNames: categoryNames,
      )));

  /// "LedgerCalc-Personal-20261212-1015.csv" — sortable, no spaces to break a
  /// share intent, and specific enough to tell two months apart at a glance.
  static String fileNameFor(String groupName, {DateTime? at}) {
    final stamp = DateFormat('yyyyMMdd-HHmm').format(at ?? DateTime.now());
    return 'LedgerCalc-${_slug(groupName)}-$stamp.csv';
  }

  static String _slug(String raw) {
    final s = raw
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return s.isEmpty ? 'Ledger' : (s.length > 28 ? s.substring(0, 28) : s);
  }

  /// RFC 4180: wrap in quotes when the value holds a comma, quote, newline or
  /// leading/trailing space, and double any inner quote.
  static String _q(String v) {
    final needsQuotes = v.contains(',') ||
        v.contains('"') ||
        v.contains('\n') ||
        v.contains('\r') ||
        v != v.trim();
    final escaped = v.replaceAll('"', '""');
    return needsQuotes ? '"$escaped"' : escaped;
  }
}
