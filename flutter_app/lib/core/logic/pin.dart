// الدخول بدون إنترنت: PIN/كلمة سر مجزّأة بملح (PBKDF2-HMAC-SHA256، 100000 دورة) — مطابق لـ src/core/pin.ts.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

const int kPbkdf2Iterations = 100000;

String _hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

/// ملح عشوائي 16 بايت (32 خانة hex).
String newSalt() {
  final r = Random.secure();
  return _hex(List<int>.generate(16, (_) => r.nextInt(256)));
}

/// PBKDF2-HMAC-SHA256 بطول مخرج 32 بايت (كتلة واحدة). الملح = UTF-8 للنص (زي الويب بالظبط).
Uint8List pbkdf2Sha256(List<int> password, List<int> salt, int iterations) {
  final hmac = Hmac(sha256, password);
  final block = Uint8List(salt.length + 4)
    ..setRange(0, salt.length, salt)
    ..[salt.length + 3] = 1;
  var u = hmac.convert(block).bytes;
  final out = Uint8List.fromList(u);
  for (var i = 1; i < iterations; i++) {
    u = hmac.convert(u).bytes;
    for (var j = 0; j < out.length; j++) {
      out[j] ^= u[j];
    }
  }
  return out;
}

String hashPin(String pin, String salt) =>
    _hex(pbkdf2Sha256(utf8.encode(pin), utf8.encode(salt), kPbkdf2Iterations));

bool validPin(String pin) => RegExp(r'^\d{4,8}$').hasMatch(pin);

bool canLoginOffline(String role) => true;

bool validPassword(String p) => p.length >= 6 && p.length <= 72;

bool verifyPin(String pin, String salt, String hash) => constantTimeEquals(hashPin(pin, salt), hash);

/// مقارنة ثابتة الزمن عشان ما نسرّبش طول التطابق.
bool constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var r = 0;
  for (var i = 0; i < a.length; i++) {
    r |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return r == 0;
}
