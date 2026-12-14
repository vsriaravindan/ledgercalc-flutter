# LedgerCalc 2.0 — Flutter rebuild · frozen contract

App: `/home/ubuntu/projects/ledgercalc-flutter` (Flutter 3.50.2, Dart 3.14.2, package name
`ledgercalc`, Android applicationId `com.aistudio.ledgercalc.xmkzpl`, minSdk 24, targetSdk 36).

This replaces the Kotlin/Compose rebuild. The Kotlin tree at `/home/ubuntu/projects/ledgercalc`
is reference only — it is where the bugs and the old schema live.

## Lanes

**the data layer owns** (do not edit anything else)
```
lib/src/domain/money.dart          lib/src/domain/expr_engine.dart
lib/src/domain/category.dart       lib/src/data/models.dart
lib/src/data/db.dart               lib/src/data/ledger_repository.dart
lib/src/data/legacy_import.dart    lib/src/data/export/csv_exporter.dart
lib/src/data/export/pdf_exporter.dart
lib/src/state/ledger_store.dart
test/domain/**  test/data/**
```
**the UI layer owns**
```
lib/main.dart  lib/src/ui/**  pubspec.yaml  assets/**  android/**  linux/**
test/ui/**
```
the data layer may add pure-Dart deps to `pubspec.yaml` by message only; Frontend applies them.
Already available: `sqflite`, `sqflite_common_ffi`, `path`, `path_provider`, `intl`, `pdf`,
`share_plus`.

## Hard rules

1. **Money is `int` cents. Never `double`.** The only `double` allowed is inside the parser's
   intermediate maths, and it must be rounded to cents with `BigInt`/`num.toStringAsFixed`
   before it becomes a `Money`. `0.1 + 0.2` must be exactly `0.3`.
2. **The engine never returns a silently wrong number.** `EvalResult` is `Ok(Money)` or
   `Err(String reason)`. Unknown chars, dangling operators and empty input are errors.
3. **No autosave.** The only writer of history is `commitEquals`. No timer, no lifecycle hook.
4. **Every entry is typed** `income`/`expense` with a positive magnitude. Balance =
   `sum(income) − sum(expense)`, inclusive of soft-deleted rows excluded.
5. All public API below is frozen. If a signature is impossible, message Frontend before
   working around it. Do not add a parallel API the UI cannot see.

## Signatures the data layer must produce

### `lib/src/domain/money.dart`
```dart
/// Immutable cents. No operator touches a double.
class Money implements Comparable<Money> {
  final int cents;
  const Money(this.cents);
  const Money.zero() : cents = 0;
  factory Money.fromCents(int c);
  /// "1,234.50" -> Money(123450). Rejects >2dp, empty, junk. Returns null on failure.
  static Money? tryParse(String text, {bool allowNegative = false});
  Money operator +(Money o); Money operator -(Money o);
  Money operator -();                       // negate
  bool get isZero; bool get isNegative; Money abs(); Money get magnitude;
  @override int compareTo(Money o);
  @override String toString();              // "1234.50" plain, no separators
}

/// Grouping/currency for display only. Uses `intl` NumberFormat.
String formatMoney(int cents, {String symbol = '₹', bool showSign = false, bool compact = false});
/// "₹1,234.50" / "-₹12.00" / compact "₹1.2L" style is NOT required; use standard compact.
int? parseMoneyToCents(String text, {bool allowNegative = false});
```

### `lib/src/domain/expr_engine.dart`
```dart
sealed class EvalResult { const EvalResult(); }
class Ok extends EvalResult { final Money value; const Ok(this.value); }
class Err extends EvalResult { final String reason; final int? caret; const Err(this.reason, {this.caret}); }

class ExprEngine {
  /// Accepts: digits, `.`, `+ - * / × ÷ ^ %`, `( )`, unary minus, `√`.
  /// `%` is postfix percent: `50%` = 0.50, `200+10%` = 220.00, `5%2` must NOT be 0.00499 —
  /// treat `%` as postfix-then-implicit-multiply is WRONG; `5%` then `2` is a syntax error.
  /// `√` is a prefix function and binds tighter than `×`.
  /// Returns Err on: empty, unknown char, dangling operator, unbalanced paren, div by zero.
  const ExprEngine();
  EvalResult evaluate(String input);
}

/// Live preview: the value shown while typing, or null when the input is incomplete.
/// Trailing operator is legal here (user is still typing); a *bad* input returns null.
Money? previewValue(String input);

/// Grouping for display: "1234567.5" -> "12,345.67" is the UI's job (formatMoney), but this
/// keeps the raw ASCII expression the UI renders and parses.
String normalizeExpression(String input);
```

**Engine acceptance cases (tests must fail against the old behaviour):**
`0.1+0.2` → `0.30` exactly · `5%2` → Err · `1÷0` → Err · `5+` → Err · `5×-3` → `-15.00` ·
`(2+3)×4` → `20.00` · `√9` → `3.00` · `200+10%` → `220.00` · `abc` → Err ·
`2^10` → `1024.00` · `0.005` → `1` cent (half-up) · max input 60 chars → Err beyond that.

### `lib/src/domain/category.dart`
```dart
enum CategoryKind { income, expense }
class Category {
  final String id;        // stable: 'food', 'salary', ...
  final String name;
  final CategoryKind kind;
  final String iconKey;   // UI maps to an icon; unknown keys fall back to a dot
  final int colorHex;     // 0xFFRRGGBB
  const Category({...});
}
class Categories {
  static const List<Category> all;             // >= 8 expense, >= 4 income
  static Category? byId(String id);
  static List<Category> forKind(CategoryKind kind);
  static const Category fallback;              // used for null categoryId
}
```

### `lib/src/data/models.dart`
```dart
enum EntryType { income, expense }             // .name stored
enum Recurrence { none, weekly, monthly, yearly }
enum BudgetPeriod { monthly }

class LedgerGroup {
  final String id; final String name; final int colorHex;
  final int createdAt; final String? shareCode;  // null = private
  final int sortOrder;
  const LedgerGroup({...});
  LedgerGroup copyWith({...});
}

class LedgerEntry {
  final String id; final String groupId;
  final EntryType type; final int amountCents;   // always > 0
  final String? categoryId; final String note; final String expression;
  final int occurredAt;                          // epoch ms
  final Recurrence recurrence;
  final int? deletedAt;                          // soft delete
  final String? syncKey;
  const LedgerEntry({...});
  LedgerEntry copyWith({...});
}

class Budget {
  final String id; final String? categoryId;      // null = whole month
  final int limitCents; final int monthKey;       // yyyymm, e.g. 202612
  final int createdAt;
  const Budget({...});
}

class CalcTapeItem {
  final String id; final String expression; final int resultCents; final int at;
  const CalcTapeItem({...});
}

class LedgerSnapshot {                            // what the UI renders
  final List<LedgerGroup> groups;
  final LedgerGroup? activeGroup;
  final List<LedgerEntry> entries;                // active group, filter applied, newest first
  final List<LedgerEntry> upcomingRecurring;
  final List<Budget> budgets;                     // active month
  final int incomeCents; final int expenseCents;  // active month, active group
  int get balanceCents => incomeCents - expenseCents;
  final Map<String, int> spendByCategory;         // categoryId -> cents, active month
  final Map<int, ({int income, int expense})> monthly; // last 6 months, monthKey -> totals
  final List<CalcTapeItem> tape;                  // newest first, max 200
  const LedgerSnapshot({...});
}

class EntryFilter {
  final String query;            // matches note, expression, category name, amount text
  final EntryType? type;
  final String? categoryId;
  final int? fromMs; final int? toMs;
  const EntryFilter({this.query = '', this.type, this.categoryId, this.fromMs, this.toMs});
  bool get isEmpty;
  EntryFilter copyWith({...});
}
```

### `lib/src/data/db.dart`
```dart
class Db {
  static Future<void> open();          // Android: sqflite; desktop: sqflite_common_ffi
  static Database get instance;        // schema v1, file 'ledger_v1.db'
  static const int schemaVersion = 1;
  static Future<void> close();
  static Future<void> deleteAllForTest();
}
```
Schema v1 (names are frozen):
```sql
ledger_group(id TEXT PK, name TEXT, color_hex INTEGER, created_at INTEGER,
             share_code TEXT, sort_order INTEGER)
ledger_entry(id TEXT PK, group_id TEXT, type TEXT, amount_cents INTEGER,
             category_id TEXT, note TEXT, expression TEXT, occurred_at INTEGER,
             recurrence TEXT, deleted_at INTEGER, sync_key TEXT)
budget(id TEXT PK, category_id TEXT, limit_cents INTEGER, month_key INTEGER, created_at INTEGER)
calc_tape(id TEXT PK, expression TEXT, result_cents INTEGER, at INTEGER)
setting(key TEXT PK, value TEXT)
```
Indexes on `ledger_entry(group_id, occurred_at)`, `ledger_entry(deleted_at)`,
`budget(month_key)`. `amount_cents > 0` CHECK. `type IN ('income','expense')` CHECK.

### `lib/src/data/legacy_import.dart`
Old Kotlin app DB: `/data/data/com.aistudio.ledgercalc.xmkzpl/databases/calculator-db`
(tables `global_history(expression,result REAL,note,timestamp)`,
`ledger_group(id,name,color,timestamp)`,
`transaction_entry(groupId,amount REAL,label,expression,timestamp)`).
```dart
class LegacyImport {
  static Future<LegacyImportReport> runIfNeeded();  // idempotent, setting flag 'legacy_import_v1'
}
class LegacyImportReport { final int groups, entries, skippedJunk; final bool ran; }
```
Rules: create one default group "Personal" if none; `amount > 0` → income, `< 0` → expense with
`abs` magnitude, `0` → skipped; drop `global_history` rows with note `'Not saved'` or
`'Not completed'` (the two autosave bugs) and count them; group rows import as groups;
missing group → "Personal". Never crash: a missing/corrupt legacy DB returns `ran:false`.
Legacy `id` values are integers — new ids are uuids; keep a `setting` map only if a row needs it.

### `lib/src/data/ledger_repository.dart`
```dart
class LedgerRepository {
  LedgerRepository(Database db);
  Future<LedgerSnapshot> load({String? groupId, EntryFilter filter, int? monthKey});
  Stream<void> get changes;                       // fires after every write
  Future<void> seedIfEmpty();                     // demo-free: one "Personal" group, no entries

  Future<LedgerGroup> createGroup(String name, {int colorHex});
  Future<void> renameGroup(String id, String name);
  Future<void> deleteGroup(String id);            // cascade entries

  Future<LedgerEntry> addEntry({required String groupId, required EntryType type,
      required int amountCents, String? categoryId, String note = '',
      String expression = '', int? occurredAt, Recurrence recurrence = Recurrence.none});
  Future<void> updateEntry(LedgerEntry e);
  Future<void> softDelete(String id);             // sets deleted_at
  Future<void> restore(String id);
  Future<int> hardDeleteOlderThan(int ms);        // purge tombstones

  Future<void> setBudget({String? categoryId, required int limitCents, required int monthKey});
  Future<void> removeBudget(String id);

  Future<CalcTapeItem> tapePush(String expression, int resultCents);  // keeps newest 200
  Future<void> tapeClear();

  Future<List<LedgerEntry>> postDueRecurring({int? now});  // idempotent per period
  Future<String> setting(String key, String fallback);
  Future<void> setSetting(String key, String value);
}
```

### `lib/src/data/export/csv_exporter.dart` + `pdf_exporter.dart`
```dart
class CsvExporter {
  /// RFC4180 quoted. Header: Date,Type,Category,Note,Expression,Amount,Currency
  static String build(List<LedgerEntry> entries, {required String currencySymbol,
      required Map<String, String> categoryNames});
  /// Writes to a temp file and returns its absolute path for sharing.
  static Future<String> writeFile(List<LedgerEntry> entries, {...});
}
class PdfExporter {
  static Future<String> writeFile({required String groupName, required List<LedgerEntry> entries,
      required Map<String, String> categoryNames, required String currencySymbol,
      required int incomeCents, required int expenseCents, required int fromMs, required int toMs});
}
```
PDF must be a real A4 doc with the group name, the period, a summary block and a table.

### `lib/src/state/ledger_store.dart` — the only thing the UI talks to
```dart
class LedgerStore extends ChangeNotifier {
  LedgerStore(this._repo);
  LedgerSnapshot get snapshot;
  EntryFilter get filter;
  bool get loading;
  String? get activeGroupId;
  int get monthKey;                        // yyyymm currently shown

  Future<void> init();
  Future<void> selectGroup(String? id);
  Future<void> setFilter(EntryFilter f);
  Future<void> setMonth(int monthKey);
  Future<void> refresh();

  Future<void> addEntry({required EntryType type, required int amountCents,
      String? categoryId, String note = '', String expression = '',
      int? occurredAt, Recurrence recurrence = Recurrence.none});
  Future<void> updateEntry(LedgerEntry e);
  Future<UndoHandle> deleteEntry(String id);     // soft-delete; UndoHandle.undo() restores
  Future<void> setBudget({String? categoryId, required int limitCents});
  Future<void> removeBudget(String id);

  // calculator
  String get expression; EvalResult get eval; bool get hasError;
  void key(String k);                      // '0'..'9' '.' '+' '-' '×' '÷' '%' '^' '√' '(' ')' 'AC' 'DEL'
  void backspace(); void clearAll();
  bool get canUndo; bool get canRedo; void undo(); void redo();
  Future<CalcTapeItem?> commitEquals({required EntryType type, String? categoryId, String note});
  Future<void> clearTape();

  // settings
  String get currencySymbol; Future<void> setCurrency(String symbol);
  Future<void> setThemeMode(String mode);  // 'dark' | 'light' | 'system'
  Future<void> importLegacy();
  Future<String> exportCsv(); Future<String> exportPdf();
}
class UndoHandle { final String entryId; Future<void> undo(); }
```
`commitEquals` is the ONLY writer of `calc_tape` and of history. It returns null when `eval`
is an `Err` (nothing is written) and must not clear the tape.

## Amendments (Frontend, frozen — read these too)

**A1.** `LedgerStore` also exposes:
```dart
/// The '=' key. Evaluates the current expression; if Ok, pushes a tape row
/// (tapePush) and replaces the expression with the result so typing continues
/// from it; if Err, writes nothing and returns null.
Future<CalcTapeItem?> pressEquals();
```
`key('=')` may be treated as `pressEquals()`. Neither writes a ledger entry.

**A2.** `LedgerSnapshot.monthly` maps `monthKey (yyyymm) -> ({int income, int expense})`
for the last six months **including months with no activity** (zeros), so the chart
always has six slots. Type alias is a Dart 3 record as written in models.dart.

**A3.** `commitEquals` writes **one** ledger entry and **one** tape row, together, and
never clears the tape. It returns null (and writes nothing) when `eval` is `Err`.

**A4.** `LedgerStore` also exposes:
```dart
Money? get preview;          // live value while typing; null when incomplete/invalid
```

## Supabase sync — schema is FROZEN (owner's instruction)

Project: `https://iuhbtmfdvfuurtkszvar.supabase.co`. The anon key and URL are currently
hardcoded in the old Kotlin `SupabaseClient.kt` (lines 28-29 of
`/home/ubuntu/projects/ledgercalc/app/src/main/java/com/example/sync/SupabaseClient.kt`).
The person cannot change these tables, so the app adapts to them. Verified live columns:

```
shared_folders  id, local_folder_id, folder_name, secret_code, owner_device_id,
                owner_name, permission, created_at, used_count, currency
shared_members  id, shared_folder_id, device_id, display_name, is_owner, is_active, joined_at
shared_entries  id, shared_folder_id, local_entry_id, amount, label, expression,
                created_by, created_at, updated_at, updated_by, deleted_at, deleted_by
sync_events     id, shared_folder_id, event_type, entry_id, actor_name, amount, label,
                expression, old_amount, old_label, old_expression, created_at
```

**Mapping at the boundary (no new column, no migration on the server):**

| Local | `shared_entries` | Rule |
|---|---|---|
| `type` + `amountCents` | `amount` (double) | **sign carries the type**: income = `+cents/100.0`, expense = `-cents/100.0`. Round-trip with `(amount * 100).round()`. Exact for any plausible amount. |
| `note` | `label` | verbatim |
| `expression` | `expression` | verbatim |
| `id` (uuid) | `local_entry_id` | a stable int is derived once and kept in `setting` key `syncid:<uuid>`; never regenerate |
| `deletedAt` | `deleted_at` | ISO-8601 UTC string, null when live |
| — | `created_by` | the member display name on this device |

**Known, documented limitation:** categories have no column and do not travel between
devices. A member who joins a shared ledger sees each entry's type, amount, note and
expression, and it lands in `Categories.fallback`. Say this in the README and in the
share sheet copy; do not fake it with a prefix in `expression`, which would corrupt the
expression the calculator wrote.

**Rules:**
1. Sync is best-effort and never blocks a write. A local write succeeds with no network.
2. No network in any test. Inject a transport interface and test the mapping functions
   with a fake; the live endpoints are exercised only by hand.
3. `permission` is `'full'` for folders this app creates.
4. `secret_code` is 6 digits, generated client-side, as today.
5. Never ship the anon key in a new hardcoded constant: read it from `--dart-define`
   (`SUPABASE_URL`, `SUPABASE_ANON_KEY`) with the existing public values as the default,
   so the release build is reproducible without a secrets file.

## Verification

Backend:
```
cd /home/ubuntu/projects/ledgercalc-flutter
/home/ubuntu/flutter/bin/dart analyze lib/src/domain lib/src/data lib/src/state
/home/ubuntu/flutter/bin/flutter test test/domain test/data
```
Tests required (each must fail against the old Kotlin behaviour):
- engine: the 12 acceptance cases above, plus `5%` postfix, `√(9+7)`, `((1+2)`, `1..2`.
- money: `tryParse('1,234.5')`, `tryParse('1.234')` → null, half-up rounding of `0.005`.
- repo (sqflite_common_ffi in-memory): balance = income − expense; soft-deleted excluded;
  budget ratio; tape caps at 200 newest-first; recurring posts once per period;
  delete group cascades; filter by type/category/text/date.
- legacy import: a fixture DB with `+500`, `-200`, a `"Not saved"` history row →
  report `entries:2, skippedJunk:1`, balance `30000` cents.
