// Backup and restore: one JSON file that carries everything the app knows.
//
// Why a file and not the database: the person asked for backups in Settings so a
// ledger survives a reinstall, a new phone, or a mistake. Copying the `.db` is
// not safe across app versions (SQLite file formats and our own schema change),
// and it cannot be inspected or emailed. JSON can.
//
// Rules this file exists to obey:
//  * Money is written as integer `amountCents`, never as a decimal string or a
//    double. A backup of 0.1+0.2 is 30 cents, and it comes back 30 cents.
//  * A file from a newer app is refused with a sentence, never half-restored.
//  * Restore is atomic: one transaction, so a bad file leaves the ledger exactly
//    as it was.
//  * A restore never invents an id it can avoid, so restoring the same backup
//    twice updates rows instead of duplicating them.
import 'dart:convert';

/// Bumped only when the shape changes incompatibly. Older files still load,
/// because every reader defaults a missing field.
const int kBackupSchema = 1;

/// Thrown for a file that cannot be restored, with a sentence to show as-is.
class BackupException implements Exception {
  const BackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A whole ledger, in memory, as plain values.
class BackupDocument {
  const BackupDocument({
    required this.schema,
    required this.exportedAt,
    required this.groups,
    required this.entries,
    required this.tape,
    required this.budgets,
    required this.settings,
    this.shares = const [],
  });

  final int schema;
  final int exportedAt;
  final List<BackupGroup> groups;
  final List<BackupEntry> entries;
  final List<BackupTapeRow> tape;
  final List<BackupBudget> budgets;

  /// Only the settings that carry a person's choices. Secrets and this device's
  /// sync mapping stay out: a restore must not adopt another phone's identity or
  /// claim another phone's shared-ledger rows.
  final Map<String, String> settings;

  /// Where each shared ledger lives on the server.
  ///
  /// Without this a restored backup brought every entry back but the ledger
  /// looked private: nothing could be pulled, and pressing Share made a SECOND
  /// server folder with a new code, stranding everyone on the old one. The link
  /// is a server folder id and the code that folder answers to — not a secret
  /// beyond the code the person already hands out — so it travels with the file.
  final List<BackupShare> shares;

  static const Set<String> carryableSettings = {
    'currency_symbol',
    'theme_mode',
    'display_name',
    'export_folder',
  };

  int get entryCount => entries.length;

  Map<String, Object?> toJson() => {
        'app': 'ledgercalc',
        'schema': schema,
        'exportedAt': exportedAt,
        'groups': [for (final g in groups) g.toJson()],
        'entries': [for (final e in entries) e.toJson()],
        'tape': [for (final t in tape) t.toJson()],
        'budgets': [for (final b in budgets) b.toJson()],
        'settings': settings,
        'shares': [for (final s in shares) s.toJson()],
      };

  String toPrettyJson() =>
      const JsonEncoder.withIndent('  ').convert(toJson());

  /// Parses and validates. Throws [BackupException] with a sentence the UI can
  /// show directly; never throws a FormatException or a TypeError at the caller.
  static BackupDocument parse(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw const BackupException('That file is empty.');
    }
    Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException {
      throw const BackupException(
        'That is not a LedgerCalc backup. Pick the .json file the backup made.',
      );
    }
    if (decoded is! Map) {
      throw const BackupException(
        'That is not a LedgerCalc backup. Pick the .json file the backup made.',
      );
    }
    final root = decoded.cast<String, Object?>();
    if (root['app'] != null && root['app'] != 'ledgercalc') {
      throw const BackupException('That backup came from a different app.');
    }
    final schema = _int(root['schema'], 0);
    if (schema > kBackupSchema) {
      throw BackupException(
        'That backup was made by a newer version of LedgerCalc '
        '(file version $schema, this app reads $kBackupSchema). '
        'Update the app, then restore it.',
      );
    }
    if (schema <= 0 && root['groups'] == null && root['entries'] == null) {
      throw const BackupException(
        'That is not a LedgerCalc backup. Pick the .json file the backup made.',
      );
    }

    final groups = <BackupGroup>[];
    for (final raw in _list(root['groups'])) {
      final g = _map(raw);
      final name = _str(g['name']).trim();
      final id = _str(g['id']).trim();
      // A group with no name is still a group; a group with no id cannot be
      // referenced by its entries, so one is derived from its position.
      groups.add(BackupGroup(
        id: id.isEmpty ? 'restored-group-${groups.length}' : id,
        name: name.isEmpty ? 'Restored ledger' : name,
        colorHex: _int(g['colorHex'], 0xFF7C5CFF),
        createdAt: _int(g['createdAt'], 0),
        shareCode: _nullableStr(g['shareCode']),
        sortOrder: _int(g['sortOrder'], groups.length),
      ));
    }

    final entries = <BackupEntry>[];
    for (final raw in _list(root['entries'])) {
      final e = _map(raw);
      final cents = _int(e['amountCents'], -1);
      if (cents < 0) continue; // a row without a usable amount is not an entry
      final id = _str(e['id']).trim();
      entries.add(BackupEntry(
        id: id.isEmpty ? 'restored-entry-${entries.length}' : id,
        groupId: _str(e['groupId']).trim(),
        type: _str(e['type']) == 'income' ? 'income' : 'expense',
        amountCents: cents,
        categoryId: _nullableStr(e['categoryId']),
        note: _str(e['note']),
        expression: _str(e['expression']),
        occurredAt: _int(e['occurredAt'], 0),
        recurrence: _recurrenceName(_str(e['recurrence'])),
        deletedAt: e['deletedAt'] == null ? null : _int(e['deletedAt'], 0),
        syncKey: _nullableStr(e['syncKey']),
      ));
    }

    final tape = <BackupTapeRow>[];
    for (final raw in _list(root['tape'])) {
      final t = _map(raw);
      tape.add(BackupTapeRow(
        expression: _str(t['expression']),
        resultCents: _int(t['resultCents'], 0),
        at: _int(t['at'], 0),
      ));
    }

    final budgets = <BackupBudget>[];
    for (final raw in _list(root['budgets'])) {
      final b = _map(raw);
      final limit = _int(b['limitCents'], 0);
      final month = _int(b['monthKey'], 0);
      if (limit <= 0 || month <= 0) continue;
      budgets.add(BackupBudget(
        id: _str(b['id']).trim().isEmpty ? null : _str(b['id']).trim(),
        categoryId: _nullableStr(b['categoryId']),
        limitCents: limit,
        monthKey: month,
      ));
    }

    final settings = <String, String>{};
    for (final entry in _map(root['settings']).entries) {
      if (!carryableSettings.contains(entry.key)) continue;
      final v = entry.value;
      if (v == null) continue;
      settings[entry.key] = v.toString();
    }

    // A file from before sharing was backed up has no `shares` key: it restores
    // as a private ledger, which is what it was.
    final shares = <BackupShare>[];
    for (final raw in _list(root['shares'])) {
      final m = _map(raw);
      final groupId = _str(m['groupId']).trim();
      final folderId = _int(m['folderId'], 0);
      final code = _str(m['code']).trim();
      if (groupId.isEmpty || folderId <= 0) continue;
      if (!RegExp(r'^\d{6}$').hasMatch(code)) continue;
      // A link to a ledger the file does not carry has nothing to attach to.
      if (!groups.any((g) => g.id == groupId)) continue;
      shares.add(BackupShare(groupId: groupId, folderId: folderId, code: code));
    }

    return BackupDocument(
      schema: schema,
      exportedAt: _int(root['exportedAt'], 0),
      groups: groups,
      entries: entries,
      tape: tape,
      budgets: budgets,
      settings: settings,
      shares: shares,
    );
  }
}

/// One shared ledger's place on the server: the folder it writes to and the
/// six-digit code that folder answers to.
class BackupShare {
  const BackupShare({
    required this.groupId,
    required this.folderId,
    required this.code,
  });

  /// The local ledger this folder belongs to.
  final String groupId;

  /// `shared_folders.id` on the server.
  final int folderId;

  /// The code a second phone types to join this folder.
  final String code;

  Map<String, Object?> toJson() => {
        'groupId': groupId,
        'folderId': folderId,
        'code': code,
      };
}

class BackupGroup {
  const BackupGroup({
    required this.id,
    required this.name,
    required this.colorHex,
    required this.createdAt,
    this.shareCode,
    this.sortOrder = 0,
  });

  final String id;
  final String name;
  final int colorHex;
  final int createdAt;
  final String? shareCode;
  final int sortOrder;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'colorHex': colorHex,
        'createdAt': createdAt,
        'shareCode': shareCode,
        'sortOrder': sortOrder,
      };
}

class BackupEntry {
  const BackupEntry({
    required this.id,
    required this.groupId,
    required this.type,
    required this.amountCents,
    required this.categoryId,
    required this.note,
    required this.expression,
    required this.occurredAt,
    required this.recurrence,
    this.deletedAt,
    this.syncKey,
  });

  final String id;
  final String groupId;
  final String type;
  final int amountCents;
  final String? categoryId;
  final String note;
  final String expression;
  final int occurredAt;
  final String recurrence;
  final int? deletedAt;
  final String? syncKey;

  Map<String, Object?> toJson() => {
        'id': id,
        'groupId': groupId,
        'type': type,
        'amountCents': amountCents,
        'categoryId': categoryId,
        'note': note,
        'expression': expression,
        'occurredAt': occurredAt,
        'recurrence': recurrence,
        'deletedAt': deletedAt,
        'syncKey': syncKey,
      };
}

class BackupTapeRow {
  const BackupTapeRow({
    required this.expression,
    required this.resultCents,
    required this.at,
  });

  final String expression;
  final int resultCents;
  final int at;

  Map<String, Object?> toJson() => {
        'expression': expression,
        'resultCents': resultCents,
        'at': at,
      };
}

class BackupBudget {
  const BackupBudget({
    this.id,
    required this.categoryId,
    required this.limitCents,
    required this.monthKey,
  });

  final String? id;
  final String? categoryId;
  final int limitCents;
  final int monthKey;

  Map<String, Object?> toJson() => {
        'id': id,
        'categoryId': categoryId,
        'limitCents': limitCents,
        'monthKey': monthKey,
      };
}

/// What a restore did, so the UI can say it in one sentence.
class RestoreOutcome {
  const RestoreOutcome({
    required this.groups,
    required this.entries,
    required this.budgets,
    required this.tape,
    required this.replaced,
  });

  final int groups;
  final int entries;
  final int budgets;
  final int tape;

  /// True when the ledger was cleared first, false when the backup was merged in.
  final bool replaced;

  String get sentence => replaced
      ? 'Restored $groups ${groups == 1 ? 'ledger' : 'ledgers'} and $entries '
          '${entries == 1 ? 'entry' : 'entries'}.'
      : 'Merged in $entries ${entries == 1 ? 'entry' : 'entries'} '
          'from $groups ${groups == 1 ? 'ledger' : 'ledgers'}.';
}

// --------------------------------------------------------------- helpers

String _recurrenceName(String raw) =>
    const {'none', 'weekly', 'monthly', 'yearly'}.contains(raw) ? raw : 'none';

int _int(Object? v, int fallback) {
  if (v is int) return v;
  if (v is double) return v.isFinite ? v.round() : fallback;
  if (v is String) return int.tryParse(v.trim()) ?? fallback;
  return fallback;
}

String _str(Object? v) => v is String ? v : (v == null ? '' : '$v');

String? _nullableStr(Object? v) {
  if (v == null) return null;
  final s = v is String ? v : '$v';
  return s.isEmpty ? null : s;
}

Map<String, Object?> _map(Object? v) =>
    v is Map ? v.map((k, val) => MapEntry('$k', val)) : const {};

List<Object?> _list(Object? v) => v is List ? v : const [];
