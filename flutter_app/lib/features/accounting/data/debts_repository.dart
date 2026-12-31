import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:sahla/core/network/supabase_service.dart';
import 'package:sahla/features/accounting/data/finance_repository.dart';

enum PartyKind { customer, supplier }

class PartyBalance {
  const PartyBalance({required this.id, required this.name, required this.phone, required this.balance});
  final String id;
  final String name;
  final String? phone;
  final int balance;

  factory PartyBalance.fromJson(Map<String, dynamic> j) => PartyBalance(
        id: j['id'] as String,
        name: (j['name'] ?? '') as String,
        phone: j['phone'] as String?,
        balance: (j['balance'] as num? ?? 0).toInt(),
      );

  PartyBalance withBalance(int b) => PartyBalance(id: id, name: name, phone: phone, balance: b);
}

class LedgerEntry {
  const LedgerEntry({required this.id, required this.kind, required this.delta, required this.note, required this.createdAt});
  final String id;
  final String kind;
  final int delta;
  final String? note;
  final DateTime createdAt;

  factory LedgerEntry.fromJson(Map<String, dynamic> j) => LedgerEntry(
        id: j['id'] as String,
        kind: (j['kind'] ?? '') as String,
        delta: (j['delta'] as num? ?? 0).toInt(),
        note: j['note'] as String?,
        createdAt: DateTime.tryParse('${j['created_at']}') ?? DateTime.now(),
      );
}

class DebtTotals {
  const DebtTotals(this.receivable, this.payable);
  final int receivable;
  final int payable;
}

/// الديون (الآجل): العملاء (ليك) والموردين (عليك). كل حركة بتتسجّل في دفتر ما بيتعدّلش وبتترحّل للأستاذ.
class DebtsRepository {
  DebtsRepository([SupabaseClient? client]) : _client = client;
  final SupabaseClient? _client;
  SupabaseClient get _s => _client ?? SupabaseService.client;
  static const int pageSize = 50;

  Future<T> _guard<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on PostgrestException catch (e) {
      throw FinanceException(e.message);
    }
  }

  Future<DebtTotals> totals() => _guard(() async {
        final r = await _s.rpc<dynamic>('nv_debt_totals');
        if (r is! Map) return const DebtTotals(0, 0);
        return DebtTotals((r['receivable'] as num? ?? 0).toInt(), (r['payable'] as num? ?? 0).toInt());
      });

  Future<List<PartyBalance>> balances(PartyKind kind, {String? q, int offset = 0}) => _guard(() async {
        final r = await _s.rpc<dynamic>('nv_party_balances', params: <String, dynamic>{
          'p_kind': kind.name,
          'p_q': (q ?? '').trim().isEmpty ? null : q!.trim(),
          'p_limit': pageSize,
          'p_offset': offset,
        });
        return ((r as List<dynamic>?) ?? <dynamic>[])
            .map((dynamic e) => PartyBalance.fromJson((e as Map<dynamic, dynamic>).cast<String, dynamic>()))
            .toList();
      });

  Future<List<LedgerEntry>> ledger(PartyKind kind, String partyId) => _guard(() async {
        final List<Map<String, dynamic>> rows = await _s
            .from('party_ledger')
            .select('id,kind,delta,note,created_at')
            .eq('party_kind', kind.name)
            .eq('party_id', partyId)
            .order('created_at', ascending: false)
            .limit(20);
        return rows.map(LedgerEntry.fromJson).toList();
      });

  /// حسابات الخزينة/البنوك اللي ينفع الدفع منها (تحت 1100).
  Future<List<Account>> paymentAccounts() => _guard(() async {
        final seeded = await _s.rpc<dynamic>('finance_ensure_chart');
        if (seeded is Map && seeded['error'] != null) return <Account>[];
        final List<Map<String, dynamic>> rows = await _s
            .from('finance_accounts')
            .select('id,code,name,parent_id,account_type,normal_balance,is_group,is_active,allow_manual_entry')
            .order('code');
        final all = rows.map(Account.fromJson).toList();
        final parent = all.where((Account a) => a.code == '1100').map((Account a) => a.id).firstOrNull;
        return all
            .where((Account a) =>
                !a.isGroup &&
                a.isActive &&
                a.accountType == 'asset' &&
                a.normalBalance == 'debit' &&
                (a.code == '1110' || a.code == '1120' || a.parentId == parent))
            .toList();
      });

  /// kind: 'credit' (آجل جديد) أو 'payment' (تحصيل/سداد).
  Future<void> record({
    required PartyKind party,
    required String partyId,
    required String kind,
    required int amount,
    String? note,
    String? paymentAccountId,
  }) {
    if (amount <= 0) throw const FinanceException('اكتب مبلغ صح');
    return _guard(() => _s.rpc<dynamic>('finance_record_party_movement', params: <String, dynamic>{
          'p_party_kind': party.name,
          'p_party_id': partyId,
          'p_kind': kind,
          'p_amount': amount,
          'p_note': (note ?? '').trim().isEmpty ? null : note!.trim(),
          'p_payment_account_id': kind == 'payment' && (paymentAccountId ?? '').isNotEmpty ? paymentAccountId : null,
          'p_branch_id': null,
        }));
  }
}

final Provider<DebtsRepository> debtsRepositoryProvider =
    Provider<DebtsRepository>((Ref ref) => DebtsRepository());
