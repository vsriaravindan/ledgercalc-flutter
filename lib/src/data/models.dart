// The model the whole app reads: typed entries, exact cents, groups, budgets,
// the tape, and the snapshot a screen renders from.
enum EntryType { income, expense }

enum Recurrence { none, weekly, monthly, yearly }

enum BudgetPeriod { monthly }

class LedgerGroup {
  final String id;
  final String name;
  final int colorHex;
  final int createdAt;
  final String? shareCode;
  final int sortOrder;
  const LedgerGroup({
    required this.id,
    required this.name,
    this.colorHex = 0xFF7C5CFF,
    this.createdAt = 0,
    this.shareCode,
    this.sortOrder = 0,
  });

  LedgerGroup copyWith({String? name, int? colorHex, String? shareCode, int? sortOrder, bool clearShareCode = false}) =>
      LedgerGroup(
        id: id,
        name: name ?? this.name,
        colorHex: colorHex ?? this.colorHex,
        createdAt: createdAt,
        shareCode: clearShareCode ? null : (shareCode ?? this.shareCode),
        sortOrder: sortOrder ?? this.sortOrder,
      );
}

class LedgerEntry {
  final String id;
  final String groupId;
  final EntryType type;
  final int amountCents;
  final String? categoryId;
  final String note;
  final String expression;
  final int occurredAt;
  final Recurrence recurrence;
  final int? deletedAt;
  final String? syncKey;
  const LedgerEntry({
    required this.id,
    required this.groupId,
    required this.type,
    required this.amountCents,
    this.categoryId,
    this.note = '',
    this.expression = '',
    this.occurredAt = 0,
    this.recurrence = Recurrence.none,
    this.deletedAt,
    this.syncKey,
  });

  LedgerEntry copyWith({
    EntryType? type,
    int? amountCents,
    String? categoryId,
    String? note,
    String? expression,
    int? occurredAt,
    Recurrence? recurrence,
    int? deletedAt,
    bool clearDeletedAt = false,
  }) =>
      LedgerEntry(
        id: id,
        groupId: groupId,
        type: type ?? this.type,
        amountCents: amountCents ?? this.amountCents,
        categoryId: categoryId ?? this.categoryId,
        note: note ?? this.note,
        expression: expression ?? this.expression,
        occurredAt: occurredAt ?? this.occurredAt,
        recurrence: recurrence ?? this.recurrence,
        deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
        syncKey: syncKey,
      );
}

class Budget {
  final String id;
  final String? categoryId;
  final int limitCents;
  final int monthKey;
  final int createdAt;
  const Budget({
    required this.id,
    this.categoryId,
    required this.limitCents,
    required this.monthKey,
    this.createdAt = 0,
  });
}

class CalcTapeItem {
  final String id;
  final String expression;
  final int resultCents;
  final int at;
  const CalcTapeItem({
    required this.id,
    required this.expression,
    required this.resultCents,
    this.at = 0,
  });
}

class LedgerSnapshot {
  final List<LedgerGroup> groups;
  final LedgerGroup? activeGroup;
  final List<LedgerEntry> entries;
  final List<LedgerEntry> upcomingRecurring;
  final List<Budget> budgets;
  final int incomeCents;
  final int expenseCents;
  final Map<String, int> spendByCategory;
  final Map<int, ({int income, int expense})> monthly;
  final List<CalcTapeItem> tape;

  int get balanceCents => incomeCents - expenseCents;

  const LedgerSnapshot({
    this.groups = const [],
    this.activeGroup,
    this.entries = const [],
    this.upcomingRecurring = const [],
    this.budgets = const [],
    this.incomeCents = 0,
    this.expenseCents = 0,
    this.spendByCategory = const {},
    this.monthly = const {},
    this.tape = const [],
  });
}

class EntryFilter {
  final String query;
  final EntryType? type;
  final String? categoryId;
  final int? fromMs;
  final int? toMs;
  const EntryFilter({this.query = '', this.type, this.categoryId, this.fromMs, this.toMs});

  bool get isEmpty => query.isEmpty && type == null && categoryId == null && fromMs == null && toMs == null;

  EntryFilter copyWith({
    String? query,
    EntryType? type,
    String? categoryId,
    int? fromMs,
    int? toMs,
    bool clearType = false,
    bool clearCategory = false,
  }) =>
      EntryFilter(
        query: query ?? this.query,
        type: clearType ? null : (type ?? this.type),
        categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
        fromMs: fromMs ?? this.fromMs,
        toMs: toMs ?? this.toMs,
      );
}
