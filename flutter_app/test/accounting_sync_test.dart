import 'package:flutter_test/flutter_test.dart';

import 'package:sahla/core/logic/accounting.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/logic/settlement.dart';
import 'package:sahla/core/logic/sync.dart';

OutboxItem _it(String id, int at) =>
    OutboxItem(id: id, table: 't', op: OutboxOp.insert, payload: const <String, dynamic>{}, createdAt: at);

void main() {
  group('money', () {
    test('split لا يضيع قرش', () {
      expect(split(1000, 3), <int>[334, 333, 333]);
      expect(split(1000, 3).reduce((a, b) => a + b), 1000);
    });
    test('toMinor / fmt / pct', () {
      expect(toMinor('12.5'), 1250);
      expect(toMinor('٣٣٫٣٣'), 3333);
      expect(toMinor('abc'), 0);
      expect(fmt(12345, 'EGP'), '123.45 EGP');
      expect(pct(1050, 14), 147);
    });
    test('parseMoneyInput', () {
      expect(parseMoneyInput('١٬٢٣٤٫٥٠'), 123450);
      expect(parseMoneyInput('-5'), 0);
      expect(parseMoneyInput(''), 0);
    });
  });

  group('accounting', () {
    const ok = <JournalAmountLine>[
      JournalAmountLine(accountId: 'cash', debit: 12500, credit: 0),
      JournalAmountLine(accountId: 'sales', debit: 0, credit: 12500),
    ];
    test('قيد متوازن', () {
      expect(journalTotals(ok), const JournalTotals(12500, 12500));
      expect(journalTotals(ok).difference, 0);
      expect(validateJournal(ok), isNull);
    });
    test('سطر مدين ودائن معًا مرفوض', () {
      expect(
          validateJournal(const <JournalAmountLine>[
            JournalAmountLine(accountId: 'cash', debit: 100, credit: 100),
            JournalAmountLine(accountId: 'sales', debit: 0, credit: 100),
          ]),
          isNotNull);
    });
    test('قيد غير متوازن مرفوض', () {
      expect(
          validateJournal(const <JournalAmountLine>[
            JournalAmountLine(accountId: 'cash', debit: 100, credit: 0),
            JournalAmountLine(accountId: 'sales', debit: 0, credit: 90),
          ]),
          isNotNull);
    });
    test('سطر واحد أو بدون حساب مرفوض', () {
      expect(validateJournal(ok.take(1).toList()), isNotNull);
      expect(
          validateJournal(const <JournalAmountLine>[
            JournalAmountLine(debit: 100, credit: 0),
            JournalAmountLine(accountId: 'x', debit: 0, credit: 100),
          ]),
          isNotNull);
    });
    test('accountNormalBalance', () {
      expect(accountNormalBalance('asset', 100, 20), 80);
      expect(accountNormalBalance('revenue', 20, 100), 80);
    });
    test('القوائم المالية من ميزان المراجعة', () {
      TrialBalanceRow r(String t, int d, int c) => TrialBalanceRow(
          accountId: t, code: t, name: t, accountType: t, debit: d, credit: c, debitBalance: d > c ? d - c : 0, creditBalance: c > d ? c - d : 0);
      // نقدية 1000 مدين، رأس مال 600 دائن، إيراد 500 دائن، مصروف 100 مدين
      final f = financialStatements(<TrialBalanceRow>[
        r('asset', 1000, 0),
        r('equity', 0, 600),
        r('revenue', 0, 500),
        r('expense', 100, 0),
      ]);
      expect(f.revenue, 500);
      expect(f.expense, 100);
      expect(f.netIncome, 400);
      expect(f.assets, 1000);
      expect(f.equity, 600);
      expect(f.isBalanced, isTrue);
    });
  });

  group('settlement', () {
    test('تقسيم العمولة يحافظ على الإجمالي', () {
      final r = settlementBreakdown(10001, 250);
      expect(r.fee, 250);
      expect(r.net, 9751);
      expect(r.fee + r.net, r.gross);
    });
    test('رسوم خارج الحدود', () {
      expect(() => settlementBreakdown(1000, 5000), throwsA(isA<ArgumentError>()));
      expect(() => settlementBreakdown(0, 10), throwsA(isA<ArgumentError>()));
    });
    test('الانتقالات', () {
      expect(canTransitionSettlement(SettlementState.held, SettlementState.released), isFalse);
      expect(canTransitionSettlement(SettlementState.held, SettlementState.releaseRequested), isTrue);
      expect(canTransitionSettlement(SettlementState.releaseRequested, SettlementState.released), isTrue);
      expect(canTransitionSettlement(SettlementState.refunded, SettlementState.held), isFalse);
    });
    test('تأكيد الاستلام بعد 5 ثواني', () {
      expect(isDeliveryReviewReady(10000, 14999), isFalse);
      expect(isDeliveryReviewReady(10000, 15000), isTrue);
    });
    test('ترتيب المتاجر', () {
      expect(rankStore(4.8, 100, 95), greaterThan(rankStore(5, 1, 1)));
      expect(() => rankStore(6, 1, 1), throwsA(isA<ArgumentError>()));
    });
  });

  group('sync', () {
    test('منع تكرار + إيقاف عند الفشل + استئناف', () async {
      var q = <OutboxItem>[];
      q = enqueue(q, _it('a', 1));
      q = enqueue(q, _it('a', 1));
      q = enqueue(q, _it('b', 2));
      expect(q.length, 2);
      var fail = true;
      final seen = <String>[];
      Future<void> send(OutboxItem i) async {
        if (fail && i.id == 'a') throw Exception('offline');
        seen.add(i.id);
      }

      var r = await flush(q, send);
      expect(r.sent, 0);
      expect(r.rest.length, 2);
      expect(r.rest.first.tries, 1);
      expect(r.failed, 'offline');
      fail = false;
      r = await flush(r.rest, send);
      expect(r.sent, 2);
      expect(seen, <String>['a', 'b']);
      expect(r.rest, isEmpty);
    });
    test('LWW', () {
      final m = mergeLww<Map<String, Object>>(
        <Map<String, Object>>[<String, Object>{'id': '1', 'u': 5, 'v': 'L'}],
        <Map<String, Object>>[
          <String, Object>{'id': '1', 'u': 9, 'v': 'R'},
          <String, Object>{'id': '2', 'u': 1, 'v': 'X'},
        ],
        idOf: (x) => x['id']! as String,
        updatedAtOf: (x) => x['u']! as int,
      );
      expect(m.firstWhere((x) => x['id'] == '1')['v'], 'R');
      expect(m.length, 2);
    });
    test('backoff + invoiceNo', () {
      expect(backoffMs(0), 1000);
      expect(backoffMs(3), 8000);
      expect(backoffMs(20), 60000);
      expect(invoiceNo('D1A2', 3, 17), 'D1A2-0003-00017');
    });
  });
}
