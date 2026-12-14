// Categories: a fixed list with a stable id, a name, a colour and a kind, so an
// entry never depends on a user-typed label.
enum CategoryKind { income, expense }

class Category {
  final String id;
  final String name;
  final CategoryKind kind;
  final String iconKey;
  final int colorHex;
  const Category({
    required this.id,
    required this.name,
    required this.kind,
    this.iconKey = 'dot',
    this.colorHex = 0xFF7C5CFF,
  });
}

class Categories {
  static const fallback = Category(id: 'other', name: 'Other', kind: CategoryKind.expense, colorHex: 0xFF9AA3B8);

  static const List<Category> all = [
    Category(id: 'food', name: 'Food', kind: CategoryKind.expense, colorHex: 0xFFFFB84D),
    Category(id: 'transport', name: 'Transport', kind: CategoryKind.expense, colorHex: 0xFF22D3EE),
    Category(id: 'home', name: 'Home', kind: CategoryKind.expense, colorHex: 0xFF7C5CFF),
    Category(id: 'health', name: 'Health', kind: CategoryKind.expense, colorHex: 0xFF34E5A0),
    Category(id: 'fun', name: 'Fun', kind: CategoryKind.expense, colorHex: 0xFFFF7AB6),
    Category(id: 'shopping', name: 'Shopping', kind: CategoryKind.expense, colorHex: 0xFF5B8CFF),
    Category(id: 'bills', name: 'Bills', kind: CategoryKind.expense, colorHex: 0xFFFF8A65),
    Category(id: 'other', name: 'Other', kind: CategoryKind.expense, colorHex: 0xFF9AA3B8),
    Category(id: 'salary', name: 'Salary', kind: CategoryKind.income, colorHex: 0xFF34E5A0),
    Category(id: 'refund', name: 'Refund', kind: CategoryKind.income, colorHex: 0xFF22D3EE),
    Category(id: 'gift', name: 'Gift', kind: CategoryKind.income, colorHex: 0xFFFF7AB6),
    Category(id: 'other_income', name: 'Other in', kind: CategoryKind.income, colorHex: 0xFFB69CFF),
  ];

  static Category? byId(String id) {
    for (final c in all) {
      if (c.id == id) return c;
    }
    return null;
  }

  static List<Category> forKind(CategoryKind kind) => all.where((c) => c.kind == kind).toList();
}
