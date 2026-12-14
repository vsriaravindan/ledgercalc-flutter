/// Deciding which SMS are real spending, for the "add from messages" sheet.
///
/// Pure Dart, no Flutter and no platform calls, so every rule below is testable
/// on a machine with no phone. The rules are ported from SMSGrid's `money.dart`
/// and `sender_key.dart`, which have been measured against the owner's 3,265
/// real messages; this file takes only the parts a ledger needs and leaves the
/// card-fold machinery behind.
///
/// The owner's requirement, in their words: *"our algo should be used to filter
/// to avoid cc repayment and show actual trx from messages mainly upi"*. So the
/// two rules that matter most are:
///
///  * a credit-card repayment is **not** spending — it has already been counted
///    by whatever the card bought, and counting it again doubles the month;
///  * a UPI debit **is** spending, and is the main case to get right.
library;



/// One SMS as the phone stored it.
///
/// Declared here, in the pure layer, because both the reader (which fills it)
/// and the filter (which judges it) need it, and a domain file may not import
/// from `data/`. `sms_reader.dart` re-exports it so callers have one import.
class SmsMessage {
  const SmsMessage({
    required this.id,
    required this.sender,
    required this.body,
    required this.receivedAt,
  });

  /// The provider's row id. Stable, so an entry can record which message it came
  /// from and never be offered the same one twice.
  final String id;

  /// The address as received: a DLT header (`AX-ICICIT-S`) or a phone number.
  final String sender;
  final String body;
  final int receivedAt;

  @override
  String toString() => 'SmsMessage($id, $sender, ${body.length} chars)';
}

/// A row the sheet can offer as an entry.
class SpendingCandidate {
  const SpendingCandidate({
    required this.messageId,
    required this.label,
    required this.amountCents,
    required this.occurredAt,
    required this.isIncome,
    required this.accountTail,
    required this.raw,
  });

  /// The provider row id, so an entry can record which SMS it came from.
  final String messageId;

  /// Merchant, UPI beneficiary, or a plain description when neither is printed.
  final String label;
  final int amountCents;
  final int occurredAt;

  /// A credit rather than a spend: a refund, a salary, money received.
  final bool isIncome;

  /// `XX1547` when the message printed an account tail, otherwise ''.
  final String accountTail;

  /// The message itself, so a row can open its SMS.
  final String raw;

  Map<String, Object?> toMap() => <String, Object?>{
        'messageId': messageId,
        'label': label,
        'amountCents': amountCents,
        'occurredAt': occurredAt,
        'isIncome': isIncome,
        'accountTail': accountTail,
        'raw': raw,
      };
}

// ---------------------------------------------------------------------------
// sender identity
// ---------------------------------------------------------------------------

/// A telecom operator prefixes the same short code per route — `AD-`, `JD-`,
/// `VM-` — and suffixes the category: `-T` transactional, `-S` service, `-P`
/// promotional. Only the middle is the sender's identity.
final RegExp _headerRe = RegExp(r'^([A-Z]{2})-([A-Za-z0-9]{3,12})-([TSP])$');

/// Brands the app trusts as a source of money messages, with the name a person
/// would recognise. Kept small on purpose: an unknown sender can still qualify
/// through [_hasAlertStructure], so a new bank is not silently ignored.
const Map<String, String> kMoneyBrands = <String, String>{
  'SLCBNK': 'slice',
  'ICICIT': 'ICICI',
  'ICICIO': 'ICICI',
  'ICICIS': 'ICICI',
  'KOTAKB': 'Kotak',
  'KOTAKD': 'Kotak',
  'HDFCBK': 'HDFC',
  'HDFC': 'HDFC',
  'SBIINB': 'SBI',
  'SBI': 'SBI',
  'AXISBK': 'Axis',
  'AXISB': 'Axis',
  'IDFCFB': 'IDFC',
  'IDFC': 'IDFC',
  'EQUTAS': 'Equitas',
  'INDBNK': 'IndusInd',
  'YESBNK': 'Yes Bank',
  'RBLBNK': 'RBL',
  'AMEXIN': 'Amex',
  'CRED': 'CRED',
  'AUBANK': 'AU Bank',
  'FEDBK': 'Federal',
  'BOB': 'Bank of Baroda',
  'PAYTM': 'Paytm',
  'APAY': 'Amazon Pay',
  'GPAY': 'Google Pay',
};

/// True for any spelling of an Indian mobile number, including a masked one.
///
/// A person's own message can never be money: a keyboard smash containing a
/// rupee figure was once booked as a ₹199.7 crore debit, and that is a class of
/// error a ledger cannot recover from.
bool isPersonalNumber(String address) {
  final String a = address.trim();
  if (a.isEmpty) return false;
  final String digits = a.replaceAll(RegExp(r'[^0-9]'), '');
  // A masked number keeps its stars and a visible head and tail; the digit
  // count is then short, so the masked test is separate.
  if (RegExp(r'^\+?\d{1,3}[*\dx]{2,}[*\d]{2,}$').hasMatch(a) &&
      a.contains('*')) {
    return true;
  }
  if (a.startsWith('+')) return digits.length >= 10 && digits.length <= 13;
  return digits.length == 10 || (digits.length == 12 && digits.startsWith('91'));
}

/// The brand a sender header names, or null.
String? brandOf(String address) {
  final RegExpMatch? m = _headerRe.firstMatch(address.trim().toUpperCase());
  if (m == null) return null;
  return m.group(2)!.toUpperCase();
}

/// The category letter of a DLT header: `T`, `S`, `P`, or null.
String? headerCategory(String address) {
  final RegExpMatch? m = _headerRe.firstMatch(address.trim().toUpperCase());
  return m?.group(3);
}

/// What the person would call this sender.
String descriptionFor(String address) {
  final String? brand = brandOf(address);
  if (brand != null) return kMoneyBrands[brand] ?? brand;
  if (isPersonalNumber(address)) return address;
  return address;
}

/// The markers a genuine bank alert carries, used to trust a sender that is not
/// in [kMoneyBrands]. One is enough: an unknown brand is only let through when
/// its message is plainly structured like an alert, never on prose alone.
final List<RegExp> _alertStructure = <RegExp>[
  RegExp(r'[A-Za-z]{0,4}[Xx*]{2,}\d{2,6}'), // a masked account tail
  RegExp(r'\b(?:a/?c|account)\s*(?:no\.?)?\s*[*xX\d]{3,}', caseSensitive: false),
  RegExp(r'\bavl\.?\s*bal', caseSensitive: false),
  RegExp(r'\bavailable\s+(?:bal|limit)', caseSensitive: false),
  RegExp(r'\b(?:ref|rrn|utr|txn)\s*(?:no\.?|id)?\s*[:#]?\s*\d{6,}', caseSensitive: false),
  RegExp(r'\b[\w.\-]{2,30}@[a-z]{2,20}\b', caseSensitive: false), // a VPA
];

bool _hasAlertStructure(String body) =>
    _alertStructure.any((RegExp r) => r.hasMatch(body));

/// Whether a sender may produce money at all.
bool senderMayBeMoney(String address, String body) {
  if (address.trim().isEmpty) return false;
  if (isPersonalNumber(address)) return false;
  // `-P` is the operator's promotional lane. A bank's marketing is not a
  // transaction, and treating it as one manufactures spending out of cashback
  // offers.
  if (headerCategory(address) == 'P') return false;
  final String? brand = brandOf(address);
  if (brand != null && kMoneyBrands.containsKey(brand)) return true;
  return _hasAlertStructure(body);
}

// ---------------------------------------------------------------------------
// amounts
// ---------------------------------------------------------------------------

const String _moneyPrefix =
    r'(?:₹|(?<![a-z])rs\.?\s*|(?<![a-z])inr\s*|(?<![a-z])rupees\s*)';
const String _amountPattern =
    r'([0-9]{1,3}(?:,[0-9]{2,3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?)(?![0-9])';
final RegExp _rupeeAmount = RegExp('$_moneyPrefix$_amountPattern', caseSensitive: false);

/// A retail alert cannot report more than this. Same ceiling SMSGrid uses, for
/// the same reason: a parse that survives everything else can still invent a
/// number, and one invented number poisons the month's total.
const int kMaxAmountCents = 100000000 * 100; // ₹10 crore

final RegExp _balanceClause = RegExp(
  r'\b(?:avl\.?\s*bal|available\s+bal(?:ance)?|bal(?:ance)?\s+is)\b[^.]{0,24}?'
  '$_moneyPrefix$_amountPattern',
  caseSensitive: false,
);
final RegExp _limitClause = RegExp(
  r'\b(?:available\s+limit|avl\.?\s*limit|limit)\b[^.]{0,24}?'
  '$_moneyPrefix$_amountPattern',
  caseSensitive: false,
);
final RegExp _dueClause = RegExp(
  r'\b(?:total\s+)?(?:amount\s+)?due\b[^.]{0,24}?'
  '$_moneyPrefix$_amountPattern',
  caseSensitive: false,
);

double? _amountOf(RegExpMatch? m) {
  if (m == null || m.groupCount < 1) return null;
  final String? raw = m.group(m.groupCount);
  if (raw == null) return null;
  final double? v = double.tryParse(raw.replaceAll(',', ''));
  if (v == null || v <= 0) return null;
  return v;
}

/// Mask the quantities that are not the amount moved, so the first rupee figure
/// left is the amount. Same trick SMSGrid uses: same-length spaces keep every
/// other index stable.
String _maskNonAmounts(String body) {
  String out = body;
  for (final RegExp re in <RegExp>[_balanceClause, _limitClause, _dueClause]) {
    out = out.replaceAllMapped(re, (Match m) => ' ' * m.group(0)!.length);
  }
  return out;
}

/// The rupee amount the message is about, in cents, or null.
int? amountCentsOf(String body) {
  final String masked = _maskNonAmounts(body);
  final double? v = _amountOf(_rupeeAmount.firstMatch(masked));
  if (v == null) return null;
  final int cents = (v * 100).round();
  if (cents <= 0 || cents > kMaxAmountCents) return null;
  return cents;
}

/// An account tail the message printed, like `xx1547` -> `XX1547`.
String accountTailOf(String body) {
  // One star is enough: "Sent Rs.50.00 from A/c *3202" is how one bank writes
  // a tail, while another writes "a/c xx1547". Requiring two missed the first.
  final RegExpMatch? m =
      RegExp(r'(?:[A-Za-z]{0,4}[Xx*]{2,}|[A-Za-z]/c\s*\*?)(\d{3,6})')
          .firstMatch(body);
  if (m == null) return '';
  return 'XX${m.group(1)}';
}

// ---------------------------------------------------------------------------
// what kind of movement
// ---------------------------------------------------------------------------

final RegExp _debitVerb = RegExp(
  r'\b(?:debited|debit|spent|withdrawn|withdrawal|paid|purchases?|purchased|'
  r'transferred|sent|deducted|charged)\b',
  caseSensitive: false,
);
final RegExp _creditVerb = RegExp(
  r'\b(?:credited|received|deposited|refund(?:ed)?|reversed|cashback|salary|'
  r'added\s+to)\b',
  caseSensitive: false,
);

/// Phrases that mean "money is about to leave", not "money left".
final RegExp _payableNotice = RegExp(
  r'\b(?:last\s+day\s+to\s+pay|pay\s+(?:now|before|by)|to\s+avoid|'
  r'kindly\s+(?:ignore|pay)|due\s+date|is\s+due|bill\s+(?:of|for|ready|generated))\b',
  caseSensitive: false,
);

/// A completed movement, so a payable phrase attached to a real purchase is
/// still a purchase ("spent at FLIPKART ... pay now to avoid late fee").
///
/// Deliberately excludes the verbs that describe a *notice* rather than a
/// movement. "Statement is sent to vx***@gmail.com. Total of Rs 32,975.40 ...
/// is due by 30-JUL-26" contains "sent", and treating that as a completed
/// movement let nine statement summaries through as spending — Rs 1,34,152.08
/// on the owner's phone, every rupee of it a bill restated rather than a
/// purchase. `sent` stays in for "Sent Rs.50.00 from A/c *3202 ... to Amazon
/// Pay Balance", which is why it cannot simply be deleted: the distinction is
/// that a statement notice never puts the amount before the verb.
final RegExp _completedMove = RegExp(
  r'\b(?:spent|debited|paid|received|credited|withdrawn|charged|purchased)\b',
  caseSensitive: false,
);

/// A payment *to* a card, which is not spending.
///
/// The owner asked for exactly this: "avoid cc repayment". The shapes seen on
/// their phone: "Repayment of Rs.1,000 received for the slice credit card",
/// "towards ICICI Credit Card payment", "Payment of Rs 500 received on your
/// ICICI Bank Credit Card XX2000 through Bharat Bill Payment System",
/// "Rs. 1,000 sent from a/c xx1547 to slice" (slice is a card, not a shop).
final RegExp _cardPayment = RegExp(
  // "Repayment of Rs.1,000 received for the slice credit card" — the word
  // Repayment at the start is the whole signal, and it is the most common
  // repayment shape on the owner's phone.
  r'(?:\brepayment\b[^*.]{0,60}?\bcredit\s*card)'
  r'|(?:\brepayment\s+of\b)'
  r'|(?:towards\s+[^*.]{0,30}(?:credit\s*card|card)\s+payment)'
  r'|(?:repayment\s+of\s+[^.]{0,20}\breceived\b[^.]{0,40}\bcredit\s*card)'
  r'|(?:\bpayment\s+of\s+[^.]{0,20}\breceived\s+on\s+your\b[^.]{0,30}\bcredit\s*card)'
  r'|(?:\breceived\s+on\s+your\s+[A-Za-z ]{0,20}credit\s*card)'
  r'|(?:\bbill\s+payment\b[^.]{0,30}\bcredit\s*card)'
  r'|(?:\bcredit\s*card\s+bill\b)'
  r'|(?:\bcard\s+bill\b)'
  // "to CheQ Credit Card Repayment": the beneficiary is the card being paid
  // off, not a shop. The word order defeated every branch above, because
  // "Repayment" follows the card name instead of preceding it, so Rs 36,973
  // was offered as a purchase when it was a card being settled.
  r'|(?:to\s+[^*.\n]{0,30}credit\s*card\s+repayment)',
  caseSensitive: false,
);

/// A message that is a card payment rather than a purchase.
bool isCardRepayment(String body) {
  if (_cardPayment.hasMatch(body)) return true;
  // "Your balance of Rs.4.86 has been transferred to slice xx1547" is an account
  // being closed and its residue moved onto a card. It is not a purchase.
  if (RegExp(r'\bbalance\b[^.]{0,40}\btransferred\s+to\b', caseSensitive: false)
      .hasMatch(body)) {
    return true;
  }
  // "sent from a/c xx1547 to slice" — the recipient is the card issuer.
  final RegExpMatch? sentTo = RegExp(
    r'\b(?:sent|transferred)\s+(?:rs\.?\s*[\d,.]+\s*)?from\s+[^.]{0,30}\bto\s+([A-Za-z][A-Za-z ]{1,24})',
    caseSensitive: false,
  ).firstMatch(body);
  if (sentTo != null) {
    final String to = sentTo.group(1)!.trim().toLowerCase();
    if (RegExp(r'\b(?:slice|cred|onecard|simpl|uni|paytm\s+postpaid)\b').hasMatch(to)) {
      return true;
    }
  }
  return false;
}

// ---------------------------------------------------------------------------
// the label
// ---------------------------------------------------------------------------

const Set<String> _labelStop = <String>{
  'your', 'the', 'a', 'an', 'this', 'that', 'account', 'ac', 'a/c', 'bank',
  'card', 'credit', 'debit', 'upi', 'vpa', 'ref', 'rrn', 'utr', 'txn', 'info',
  'not', 'you', 'if', 'for', 'from', 'to', 'on', 'at', 'via', 'using', 'towards',
};

/// Words that begin a support sentence, never a shop.
///
/// "Not you? Please report on fraudalerts" was read as a merchant called
/// Fraudalerts, which put a fraud helpline in the ledger. Anything after these
/// is the bank talking to the reader, not a purchase.
final RegExp _supportAfter = RegExp(
  r'\b(?:report|visit|call|contact|click|login|log\s*in|download|apply|'
  r'block|sms|help|support|www|http|fraud\w*|phish\w*|care|customercare|'
  r'noreply|no-reply|donotreply|unsubscribe|alerts?)\b',
  caseSensitive: false,
);

/// A phrase that is plainly a shop: "at AMAZON", "to Swiggy". Used to keep a
/// real merchant when a support word appears later in the same sentence.
final RegExp _shopPhraseAtEnd = RegExp(
  r'\b(?:at|on|to)\s+[A-Za-z][A-Za-z0-9&\-\*]*\s*$',
);

String _tidy(String s) {
  final String cleaned = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (cleaned.isEmpty) return '';
  final String lower = cleaned.toLowerCase();
  if (_labelStop.contains(lower)) return '';
  if (cleaned.length > 46) return cleaned.substring(0, 46).trim();
  return cleaned;
}

/// The best human label for a movement: a VPA's own name, then the merchant
/// after an "at/on/to/towards", then the account, then the sender's brand.
String labelFor(String body, String sender) {
  // 1. A named beneficiary after "to"/"towards", UPI form.
  final RegExpMatch? toVpa = RegExp(
    r'\b(?:to|towards)\s+(?:vpa\s+|upi\s+id\s+)?([a-z0-9][a-z0-9._\-]{1,30})@([a-z]{2,20})\b',
    caseSensitive: false,
  ).firstMatch(body);
  if (toVpa != null) {
    final String name = _tidy(toVpa.group(1)!.replaceAll(RegExp(r'[._\-]'), ' '));
    if (name.isNotEmpty) return _titleCase(name);
  }
  // 2. A merchant after "at"/"on"/"to"/"towards".
  final RegExpMatch? at = RegExp(
    r"\b(?:at|on|to|towards)\s+((?:[A-Z][A-Za-z0-9&'\-*]*)(?:\s+[A-Z][A-Za-z0-9&'\-*]*){0,2})",
  ).firstMatch(body);
  if (at != null) {
    final String name = _tidy(at.group(1)!);
    // The match position tells us whether a support word came just before it:
    // "report on fraudalerts" matches "on fraudalerts", and the caption is the
    // helpdesk, not a merchant.
    final String before = body.substring(0, at.start).toLowerCase();
    // A support word earlier in the sentence only disqualifies the match when
    // the text right before it is not itself a shop-shaped phrase, so
    // "Debited ... at Amazon, contact us" keeps Amazon.
    final bool isSupport =
        _supportAfter.hasMatch(before) && !_shopPhraseAtEnd.hasMatch(before);
    if (name.isNotEmpty && !isSupport && !name.contains('@')) return name;
  }
  // 3. Any VPA at all — but never a support address.
  //
  // "Please report on fraudalerts@mobikwik.com" is a helpdesk mailbox. Read as
  // a VPA it named fourteen wallet debits "Fraudalerts", which is the bank
  // talking to the reader, not the shop that took the money. When the handle is
  // a support word the honest label is the sender's brand.
  final RegExpMatch? anyVpa =
      RegExp(r'\b([a-z0-9][a-z0-9._\-]{1,30})@([a-z]{2,20})\b', caseSensitive: false)
          .firstMatch(body);
  if (anyVpa != null) {
    final String handle = anyVpa.group(1)!;
    if (!_supportAfter.hasMatch(handle)) {
      final String name = _tidy(handle.replaceAll(RegExp(r'[._\-]'), ' '));
      if (name.isNotEmpty) return _titleCase(name);
    }
  }
  // 4. The sender's brand, so a row is never blank.
  return descriptionFor(sender);
}

String _titleCase(String s) => s
    .split(' ')
    .where((String w) => w.isNotEmpty)
    .map((String w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
    .join(' ');

// ---------------------------------------------------------------------------
// the entry point
// ---------------------------------------------------------------------------

/// Every message that is real spending or real income, in the order given.
///
/// Excluded, deliberately and in this order: an untrusted sender, a credit-card
/// repayment, a bill reminder, anything without a rupee amount, and anything
/// carrying two currencies. What is left is what the sheet may offer.
List<SpendingCandidate> spendingFrom(List<SmsMessage> messages) {
  final List<SpendingCandidate> out = <SpendingCandidate>[];
  final Set<String> seen = <String>{};
  for (final SmsMessage m in messages) {
    if (!senderMayBeMoney(m.sender, m.body)) continue;
    if (isCardRepayment(m.body)) continue;
    // "Last day to pay ... Rs 95,818.62 ... kindly ignore if already paid" is a
    // nudge, not a movement. A completed verb beside it keeps a real purchase.
    if (_payableNotice.hasMatch(m.body) && !_completedMove.hasMatch(m.body)) continue;
    // Two currencies and no bank-style pipe joining them: the rupee figure is a
    // guess, so there is nothing defensible to record.
    if (_foreignCurrency.hasMatch(m.body) && !_convertedPair.hasMatch(m.body)) continue;
    final int? cents = amountCentsOf(m.body);
    if (cents == null) continue;
    final bool debit = _debitVerb.hasMatch(m.body);
    final bool credit = _creditVerb.hasMatch(m.body);
    if (!debit && !credit) continue;
    // A card payment alert often says "received" about the customer's money
    // arriving at the bank; the repayment check above already removed those.
    if (!debit && credit) {
      // Genuine income only for a credit with no debit word anywhere.
      if (!_creditOnly.hasMatch(m.body)) continue;
    }
    final String key = '${m.sender}|${m.receivedAt}|$cents';
    if (!seen.add(key)) continue;
    out.add(SpendingCandidate(
      messageId: m.id,
      label: labelFor(m.body, m.sender),
      amountCents: cents,
      occurredAt: m.receivedAt,
      isIncome: !debit && credit,
      accountTail: accountTailOf(m.body),
      raw: m.body,
    ));
  }
  return out;
}

final RegExp _foreignCurrency = RegExp(
  r'[$€£¥]\s?\d|\b(?:USD|EUR|GBP|AED|SGD|JPY|CHF|CAD|AUD|QAR|SAR)\b',
  caseSensitive: false,
);
final RegExp _convertedPair =
    RegExp(r'\|\s*(?:₹|(?:RS|INR|Rs)\.?\s*)', caseSensitive: false);

/// A credit movement with no purchase verb: a refund, salary or money received.
final RegExp _creditOnly = RegExp(
  r'\b(?:credited|received|deposited|refund(?:ed)?|salary|received\s+from)\b',
  caseSensitive: false,
);
