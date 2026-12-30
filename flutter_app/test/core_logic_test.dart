import 'package:flutter_test/flutter_test.dart';

import 'package:sahla/core/localization/en_dictionary.dart';
import 'package:sahla/core/logic/login.dart';
import 'package:sahla/core/logic/permissions.dart';
import 'package:sahla/core/logic/pin.dart';
import 'package:sahla/core/logic/subscription.dart';

void main() {
  group('login', () {
    test('اسم مستخدم + كود شركة', () {
      expect(loginToEmail('Ahmed@Mall1'), 'ahmed@mall1.nodeva.app');
      expect(loginToEmail('admin'), 'admin@platform.nodeva.app');
    });
    test('إيميل حقيقي يفضل زي ما هو', () {
      expect(loginToEmail(' Owner@Gmail.com '), 'owner@gmail.com');
    });
    test('رقم تليفون مصري وأرقام هندية', () {
      expect(loginToEmail('01012345678'), '201012345678@phone.nodeva.app');
      expect(loginToEmail('٠١٠١٢٣٤٥٦٧٨'), '201012345678@phone.nodeva.app');
      expect(loginToEmail('+20 101 234 5678'), '201012345678@phone.nodeva.app');
    });
    test('صيغ غلط', () {
      expect(() => loginToEmail(''), throwsA(isA<LoginFormatException>()));
      expect(() => loginToEmail('a@b@c'), throwsA(isA<LoginFormatException>()));
      expect(() => loginToEmail('أحمد'), throwsA(isA<LoginFormatException>()));
    });
    test('usernameFromEmail', () {
      expect(usernameFromEmail('ahmed@mall1.nodeva.app'), 'ahmed@mall1');
      expect(usernameFromEmail('admin@platform.nodeva.app'), 'admin');
      expect(usernameFromEmail('201012345678@phone.nodeva.app'), '+201012345678');
    });
    test('isUsernameLogin', () {
      expect(isUsernameLogin('ahmed'), isTrue);
      expect(isUsernameLogin('01012345678'), isFalse);
      expect(isUsernameLogin('a@b.com'), isFalse);
    });
  });

  group('pin', () {
    // RFC 7914 / معروفة: PBKDF2-HMAC-SHA256 (password="password", salt="salt")
    test('RFC test vectors', () {
      expect(_hex(pbkdf2Sha256('password'.codeUnits, 'salt'.codeUnits, 2)),
          'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43');
      expect(_hex(pbkdf2Sha256('password'.codeUnits, 'salt'.codeUnits, 4096)),
          'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a');
    });
    test('hashPin مطابق لـ Web Crypto (100000 دورة)', () {
      expect(hashPin('123456', 'abc123'), 'fb0d4e6b0e08cc5749259ee4b7935583bd28a22ea9fa86c86b5fcf475aa6afd5');
    });
    test('verify + validators', () {
      final salt = newSalt();
      expect(salt.length, 32);
      final h = hashPin('4321', salt);
      expect(verifyPin('4321', salt, h), isTrue);
      expect(verifyPin('4322', salt, h), isFalse);
      expect(validPin('1234'), isTrue);
      expect(validPin('12'), isFalse);
      expect(validPassword('123456'), isTrue);
      expect(validPassword('123'), isFalse);
    });
  });

  group('permissions', () {
    test('الكاشير يبيع بس', () {
      expect(can(Role.cashier, Perm.sell), isTrue);
      expect(can(Role.cashier, Perm.managePrices), isFalse);
    });
    test('مدير المنصة مالوش صلاحيات تشغيل', () {
      for (final p in Perm.values) {
        expect(can(Role.superAdmin, p), isFalse);
      }
    });
    test('reportScope', () {
      expect(reportScope(Role.cfo, <String>['a'], <String>['a', 'b'], true), <String>['a', 'b']);
      expect(reportScope(Role.accountant, <String>['a'], <String>['a', 'b'], true), <String>['a']);
      expect(reportScope(Role.cashier, <String>['a'], <String>['a', 'b'], true), isEmpty);
      expect(reportScope(Role.cfo, <String>[], <String>['a', 'b'], false), <String>['a']);
    });
    test('needsSupervisor', () {
      expect(needsSupervisor(Role.cashier, 15), isTrue);
      expect(needsSupervisor(Role.cashier, 5), isFalse);
      expect(needsSupervisor(Role.branchManager, 50), isFalse);
    });
    test('Role.parse', () {
      expect(Role.parse('branch_manager'), Role.branchManager);
    });
  });

  group('subscription', () {
    final now = DateTime.utc(2026, 1, 10).millisecondsSinceEpoch;
    test('تجربة سارية', () {
      final r = localSubState(
          state: SubState.trial,
          trialEndsAt: '2026-01-15T00:00:00Z',
          subscriptionUntil: null,
          nowMs: now,
          lastSeenMs: null);
      expect(r.state, SubState.trial);
      expect(r.daysLeft, 5);
    });
    test('انتهت', () {
      final r = localSubState(
          state: SubState.active,
          trialEndsAt: null,
          subscriptionUntil: '2026-01-01T00:00:00Z',
          nowMs: now,
          lastSeenMs: null);
      expect(r.state, SubState.expired);
    });
    test('رجوع ساعة الجهاز لورا = إيقاف', () {
      final r = localSubState(
          state: SubState.active,
          trialEndsAt: null,
          subscriptionUntil: '2026-06-01T00:00:00Z',
          nowMs: now,
          lastSeenMs: now + 3600000);
      expect(r.state, SubState.suspended);
      expect(r.clock, isTrue);
    });
    test('subBanner', () {
      expect(subBanner(SubState.trial, 1), SubBanner.trialWarn);
      expect(subBanner(SubState.active, 30), SubBanner.none);
      expect(subBanner(SubState.expired, 0), SubBanner.expired);
    });
  });

  test('قاموس الترجمة مولّد', () {
    expect(kEnglishDictionary['الكاشير'], 'Cashier');
    expect(kEnglishDictionary.length, greaterThan(900));
  });
}

String _hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
