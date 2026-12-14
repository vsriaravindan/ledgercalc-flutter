// The owner's own real messages, verbatim from their decoded backup
// (smsgrid-data/payload.json). The point of quoting exactly is that a filter
// fixed against a tidied paraphrase is not fixed: real alerts carry the
// spelling, the operator header and the spacing the phone actually delivered.
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:ledgercalc/src/domain/sms_spending.dart';

SmsMessage _sms(String sender, String body, {int at = 1797050000000, String id = '1'}) =>
    SmsMessage(id: id, sender: sender, body: body, receivedAt: at);

void main() {
  group('a real UPI spend is offered', () {
    test('sent from an account to a person', () {
      final String body =
          'Sent Rs.50.00 from A/c *3202 on 04-12-26 to Amazon Pay Balance.'
          'RRN 633890678899.Avl Bal Rs.182.06.Not you?SMS BLOCK to 9';
      final List<SpendingCandidate> out = spendingFrom(<SmsMessage>[
        _sms('JD-INDBNK-S', body),
      ]);
      expect(out.length, 1, reason: 'a UPI debit is the main case this exists for');
      expect(out.single.amountCents, 5000);
      expect(out.single.isIncome, false);
      expect(out.single.accountTail, 'XX3202');
    });

    test('spent on a card at a merchant', () {
      final String body =
          'INR 111.00 spent using ICICI Bank Card XX5005 on 11-Dec-26 on AMAZON PAY IN G. '
          'Avl Limit: INR 1,15,844.89. If not you, c';
      final List<SpendingCandidate> out = spendingFrom(<SmsMessage>[
        _sms('AX-ICICIT-S', body),
      ]);
      expect(out.length, 1);
      expect(out.single.amountCents, 11100,
          reason: 'the available limit must not be read as the amount');
      expect(out.single.label.toUpperCase(), contains('AMAZON'));
    });

    test('spent at a merchant on a debit card', () {
      final String body =
          'Rs.2000.00 spent via Kotak Debit Card XX7683 at ONE MOBIWIK SYSTEM PVT on '
          '03/12/2026. Avl bal Rs.14351.54 Not you?Tap ht';
      final List<SpendingCandidate> out = spendingFrom(<SmsMessage>[
        _sms('JX-KOTAKB-S', body),
      ]);
      expect(out.length, 1);
      expect(out.single.amountCents, 200000);
    });

    test('a UPI transfer to a person by VPA', () {
      const String body =
          'Rs.99,999 received in slice A/c xx1547 on 03-Nov-26 from RANJITH R via UPI';
      final List<SpendingCandidate> out = spendingFrom(<SmsMessage>[
        _sms('AD-SLCBNK-S', body, id: '9'),
      ]);
      expect(out.length, 1);
      expect(out.single.isIncome, true, reason: 'money arrived, so it is income');
    });
  });

  group('a credit-card repayment is never spending', () {
    test('repayment received for a slice card', () {
      const String body =
          'Repayment of Rs.1,000 received for the slice credit card. The amount has';
      expect(
        spendingFrom(<SmsMessage>[_sms('VM-SLCBNK-T', body)]),
        isEmpty,
        reason: 'the owner asked for exactly this: avoid cc repayment',
      );
    });

    test('the issuer confirming a payment received', () {
      const String body =
          'Payment of Rs 500.00 has been received on your ICICI Bank Credit Card XX2000 '
          'through Bharat Bill Payment System on 30-NOV-26';
      expect(spendingFrom(<SmsMessage>[_sms('BP-ICICIT-S', body)]), isEmpty);
    });

    test('a bank debit made towards a credit card payment', () {
      const String body =
          'Rs. 1,000 sent from a/c xx1547 to slice on 12-Dec-26 (Ref: 634600009811). '
          'Not you? Call 08048329999 - slice';
      expect(
        spendingFrom(<SmsMessage>[_sms('BT-SLCBNK-S', body)]),
        isEmpty,
        reason: 'the recipient is the card issuer, not a shop',
      );
    });

    test('a card bill payment reminder is not a purchase', () {
      const String body =
          'Your ICICI Bank Credit Card XX5005 total amount due is Rs.20,000. '
          'Due date 25-12-2026.';
      expect(spendingFrom(<SmsMessage>[_sms('AD-ICICIB', body)]), isEmpty);
    });

    // Money sent TO a card whose name puts "Repayment" after it. Every branch
    // of the repayment matcher expected "Repayment of <amount> ... credit
    // card"; the owner's phone also says "to CheQ Credit Card Repayment", and
    // Rs 36,973 was offered as a purchase while it was a card being settled.
    test('a UPI transfer to "<card> Credit Card Repayment"', () {
      const String body =
          'Rs. 36,973 sent from a/c xx1547 on 03-Nov-26 to CheQ Credit Card '
          'Repayment (UPI Ref: 667335408084). Not you? Call 08048329999 - slice';
      expect(
        spendingFrom(<SmsMessage>[_sms('JD-SLCBNK-S', body)]),
        isEmpty,
        reason: 'the beneficiary is the card being paid off, not a shop',
      );
    });

    // A statement summary is the bank restating a bill in an email. Nine of
    // these are in the owner's corpus, Rs 1,34,152.08 together, and each one
    // read as a purchase because "Statement is sent to <email>" satisfied the
    // completed-verb escape hatch meant for "spent ... pay now to avoid late fee".
    test('a statement summary emailed to the owner is not a purchase', () {
      const String body =
          'ICICI Bank Credit Card XX5005 Statement is sent to vx*********xn@gmail.com. '
          'Total of Rs 50,326.55 or minimum of Rs 2,520.00 is due by 30-JUL-26.';
      expect(
        spendingFrom(<SmsMessage>[_sms('AD-ICICIT', body)]),
        isEmpty,
        reason: 'a bill restated is not a payment made',
      );
    });

    test('a statement summary is not income either', () {
      const String body = 'ICICI Bank Credit Card XX2000 Statement is sent to '
          'vx*********xn@gmail.com. Total of Rs 32,975.40 or minimum of Rs '
          '2,520.00 is due by 30-JUL-26.';
      final List<SpendingCandidate> out =
          spendingFrom(<SmsMessage>[_sms('AD-ICICIT', body)]);
      expect(out, isEmpty);
    });

    // The statement guard must not swallow a real refund whose sentence happens
    // to end with the statement's own wording.
    test('a refund that ends with "Revised total due" is still income', () {
      const String body =
          'AMAZON PAY IN E COMMERC refund of Rs 762.41 credited to ICICI Bank '
          'Credit Card XX5005 on 29-OCT-26. Revised total due Rs';
      final List<SpendingCandidate> out =
          spendingFrom(<SmsMessage>[_sms('AD-ICICIT-S', body)]);
      expect(out.length, 1, reason: 'the refund is real money coming back');
      expect(out.single.isIncome, isTrue);
      expect(out.single.amountCents, 76241);
    });
  });

  group('junk and promotions never become entries', () {
    test('the keyboard smash from a personal number', () {
      const String body =
          r'sghkkbcrty $300000, -₹1,997,000,000 spent from your account';
      for (final String sender in <String>['+917****6561', '9876543210', '919876543210']) {
        expect(spendingFrom(<SmsMessage>[_sms(sender, body)]), isEmpty,
            reason: 'a person can never invent money');
      }
    });

    test('a cashback offer in the promotional lane', () {
      const String body =
          'Get assured Rs.25 cashback on credit card bill payment today. '
          'Use code: PACHEES. Pay Now: ct3.i';
      expect(spendingFrom(<SmsMessage>[_sms('AD-MOBIKW-P', body)]), isEmpty);
    });

    test('a loan advert', () {
      const String body =
          'Dear Customer, Rs.2,000-10,00,000* loan available. Choose EMI tenure 1-60 months* '
          'Bank A/c cred';
      expect(spendingFrom(<SmsMessage>[_sms('VA-PSAWAL-P', body)]), isEmpty);
    });

    test('an OTP is not money', () {
      const String body =
          '038696 is One-Time Password for INR 111.00 transaction towards AMAZON using ICIC';
      expect(spendingFrom(<SmsMessage>[_sms('AD-ICICIO-T', body)]), isEmpty);
    });
  });

  group('guards that keep a parse honest', () {
    test('two currencies with no pipe is refused', () {
      const String body = 'Charged USD 29.90 and -₹2,500 something';
      expect(spendingFrom(<SmsMessage>[_sms('AD-ICICIT-S', body)]), isEmpty);
    });

    test('a converted amount written with the pipe is kept', () {
      const String body = 'USD 10 | Rs. 927.75 spent on your credit card at AMAZON';
      final List<SpendingCandidate> out =
          spendingFrom(<SmsMessage>[_sms('AX-ICICIT-S', body)]);
      expect(out.length, 1);
      expect(out.single.amountCents, 92775);
    });

    test('an amount beyond any retail alert is refused', () {
      const String body = 'Rs 50,00,00,000 spent from your account';
      expect(spendingFrom(<SmsMessage>[_sms('AX-ICICIT-S', body)]), isEmpty);
    });
  });

  group('a personal number is never a money sender', () {
    test('and neither is an empty sender', () {
      for (final String addr in <String>['', '9876543210', '+919876543210', '+917****6561']) {
        expect(senderMayBeMoney(addr, 'Rs 500 spent at a shop'), isFalse, reason: addr);
      }
    });

    test('a known brand is trusted, a `-P` lane is not', () {
      expect(senderMayBeMoney('AX-ICICIT-S', 'anything'), isTrue);
      expect(senderMayBeMoney('AX-MOBIKW-P', 'anything'), isFalse);
    });

    test('an unknown brand needs structure, and a real alert has it', () {
      const String structured =
          'Rs.963.00 debited from A/c XX1234 on 05-12-26. Avl Bal INR 5,000. Ref 123456789';
      expect(senderMayBeMoney('AX-INDANE-S', structured), isTrue,
          reason: 'an unknown brand with a masked tail, balance and ref is a real alert');
      expect(senderMayBeMoney('AX-INDANE-S', 'hello there'), isFalse);
    });
  });

  group('the label is readable', () {
    test('a merchant beats a bare amount', () {
      const String body =
          'Rs. 643 spent on your credit card xx0098 at Instamart on 27-Nov-26';
      final List<SpendingCandidate> out =
          spendingFrom(<SmsMessage>[_sms('AD-SLCBNK-S', body)]);
      expect(out.single.label.toUpperCase(), contains('INSTAMART'));
    });

    test('a UPI handle becomes a readable name', () {
      const String body = 'Rs 250 debited to VPA swiggy@okaxis on 01-12-26';
      final List<SpendingCandidate> out =
          spendingFrom(<SmsMessage>[_sms('AX-HDFCBK-S', body)]);
      expect(out.single.label.toLowerCase(), contains('swiggy'));
    });
  });
}
