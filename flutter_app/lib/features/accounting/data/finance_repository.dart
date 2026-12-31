import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'package:sahla/core/logic/accounting.dart';
import 'package:sahla/core/network/supabase_service.dart';

class FinanceException implements Exception {
  const FinanceException(this.message);
  final String message;
  @override
  String toString() => message;
}

class Account {
  const Account({
    required this.id,
    required this.parentId,
    required this.code,
    required this.name,
    required this.nameEn,
    required this.accountType,
    required this.normalBalance,
    required this.isGroup,
    required this.isActive,
    required this.allowManualEntry,
  });

  final String id;
  final String? parentId;
  final String code;
  final String name;
  final String? nameEn;
  final String accountType;
  final String normalBalance;
  final bool isGroup;
  final bool isActive;
  final bool allowManualEntry;

  factory Account.fromJson(Map<String, dynamic> j) => Account(
        id: j['id'] as String,
        parentId: j['parent_id'] as String?,
        code: (j['code'] ?? '') as String,
        name: (j['name'] ?? '') as String,
        nameEn: j['name_en'] as String?,
        accountType: (j['account_type'] ?? '') as String,
        normalBalance: (j['normal_balance'] ?? 'debit') as String,
        isGroup: (j['is_group'] as bool?) ?? false,
        isActive: (j['is_active'] as bool?) ?? true,
        allowManualEntry: (j['allow_manual_entry'] as bool?) ?? false,
      );
}

class AccountingSnapshot {
  const AccountingSnapshot({
    required this.accounts,
    required this.journals,
    required this.balances,
    required this.expenses,
    required this.transfers,
    required this.dailyCosts,
  });
  final List<Account> accounts;
  final List<Map<String, dynamic>> journals;
  final List<TrialBalanceRow> balances;
  final List<Map<String, dynamic>> expenses;
  final List<Map<String, dynamic>> transfers;
  final List<Map<String, dynamic>> dailyCosts;
}

/// كل عمليات المحاسبة بتعدّي على نفس RPC/جداول نسخة الويب (finance_*) — الأرقام بالقروش (أعداد صحيحة).
class FinanceRepository {
  FinanceRepository([SupabaseClient? client]) : _client = client;
  final SupabaseClient? _client;
  SupabaseClient get _s => _client ?? SupabaseService.client;
  static const Uuid _uuid = Uuid();

  Future<T> _guard<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on PostgrestException catch (e) {
      throw FinanceException(e.message);
    }
  }

  /// شجرة الحسابات الافتراضية بتتنشأ لكل شركة أول ما تتفتح المحاسبة.
  Future<void> ensureChart() => _guard(() => _s.rpc<dynamic>('finance_ensure_chart'));

  Future<AccountingSnapshot> load({
    required String section,
    String? from,
    String? to,
    String? branchId,
  }) =>
      _guard(() async {
        await ensureChart();
        final today = _today();
        final toD = (to == null || to.isEmpty) ? today : to;
        final fromD = (from == null || from.isEmpty) ? '1900-01-01' : from;
        final pnl = section == 'acc_profit_loss';

        final results = await Future.wait<dynamic>(<Future<dynamic>>[
          _s
              .from('finance_accounts')
              .select('id,parent_id,code,name,name_en,account_type,normal_balance,is_group,is_active,allow_manual_entry')
              .order('code'),
          _s
              .from('finance_journals')
              .select('id,entry_no,entry_date,description,status,branch_id,total_debit,total_credit,created_at')
              .gte('entry_date', fromD)
              .lte('entry_date', toD)
              .order('entry_date', ascending: false)
              .limit(200),
          _s.rpc<dynamic>('finance_trial_balance', params: <String, dynamic>{
            'p_from': pnl ? (from == null || from.isEmpty ? null : from) : null,
            'p_to': toD,
            'p_branch_id': _nz(branchId),
          }),
          _s
              .from('finance_expenses')
              .select('id,expense_no,expense_date,description,amount,expense_account_id,payment_account_id,branch_id,receipt_url,journal_id')
              .gte('expense_date', fromD)
              .lte('expense_date', toD)
              .order('expense_date', ascending: false)
              .limit(100),
          _s
              .from('finance_cash_transfers')
              .select('id,transfer_no,transfer_date,from_account_id,to_account_id,amount,description,branch_id,journal_id')
              .gte('transfer_date', fromD)
              .lte('transfer_date', toD)
              .order('transfer_date', ascending: false)
              .limit(100),
          pnl
              ? _s.rpc<dynamic>('finance_daily_cost_report', params: <String, dynamic>{
                  'p_from': from == null || from.isEmpty ? null : from,
                  'p_to': toD,
                  'p_branch_id': _nz(branchId),
                })
              : Future<dynamic>.value(<dynamic>[]),
        ]);

        List<Map<String, dynamic>> rows(dynamic d) =>
            ((d as List<dynamic>?) ?? <dynamic>[]).map((dynamic e) => (e as Map<dynamic, dynamic>).cast<String, dynamic>()).toList();

        return AccountingSnapshot(
          accounts: rows(results[0]).map(Account.fromJson).toList(),
          journals: rows(results[1]),
          balances: rows(results[2]).map(TrialBalanceRow.fromJson).toList(),
          expenses: rows(results[3]),
          transfers: rows(results[4]),
          dailyCosts: rows(results[5]),
        );
      });

  /// ترحيل قيد يومية. بيرجع true لو القيد كان مسجّل قبل كده (idempotent بنفس المفتاح).
  Future<bool> postJournal({
    required String entryDate,
    required String description,
    required List<JournalAmountLine> lines,
    String? branchId,
  }) {
    final err = validateJournal(lines);
    if (err != null) throw FinanceException(err);
    if (description.trim().isEmpty) throw const FinanceException('اكتب شرح القيد');
    return _guard(() async {
      final r = await _s.rpc<dynamic>('finance_post_journal', params: <String, dynamic>{
        'p_entry_date': entryDate,
        'p_description': description.trim(),
        'p_branch_id': _nz(branchId),
        'p_lines': lines.map((JournalAmountLine l) => l.toRpc()).toList(),
        'p_idempotency_key': _uuid.v4(),
      });
      return r is Map && r['duplicate'] == true;
    });
  }

  Future<void> createAccount({
    required String code,
    required String name,
    String? nameEn,
    required Account parent,
    required String normalBalance,
  }) {
    if (code.trim().isEmpty || name.trim().isEmpty) {
      throw const FinanceException('أكمل كود واسم الحساب واختار الحساب الأب');
    }
    return _guard(() => _s.rpc<dynamic>('finance_create_account', params: <String, dynamic>{
          'p_code': code.trim(),
          'p_name': name.trim(),
          'p_name_en': (nameEn ?? '').trim().isEmpty ? null : nameEn!.trim(),
          'p_parent_id': parent.id,
          'p_account_type': parent.accountType,
          'p_normal_balance': normalBalance,
        }));
  }

  /// بيرجع رقم السند.
  Future<String> recordExpense({
    required String date,
    required String expenseAccountId,
    required String paymentAccountId,
    required int amount,
    required String description,
    String? receiptUrl,
    String? branchId,
  }) {
    if (expenseAccountId.isEmpty || paymentAccountId.isEmpty || amount <= 0 || description.trim().length < 2) {
      throw const FinanceException('اختار حساب المصروف وحساب السداد واكتب المبلغ والبيان');
    }
    return _guard(() async {
      final r = await _s.rpc<dynamic>('finance_record_expense', params: <String, dynamic>{
        'p_expense_date': date,
        'p_branch_id': _nz(branchId),
        'p_expense_account_id': expenseAccountId,
        'p_payment_account_id': paymentAccountId,
        'p_amount': amount,
        'p_description': description.trim(),
        'p_receipt_url': _nz(receiptUrl?.trim()),
        'p_idempotency_key': _uuid.v4(),
      });
      return r is Map ? '${r['expense_no'] ?? ''}' : '';
    });
  }

  Future<String> recordTransfer({
    required String date,
    required String fromAccountId,
    required String toAccountId,
    required int amount,
    required String description,
    String? branchId,
  }) {
    if (fromAccountId.isEmpty ||
        toAccountId.isEmpty ||
        fromAccountId == toAccountId ||
        amount <= 0 ||
        description.trim().length < 2) {
      throw const FinanceException('اختار حسابين مختلفين من الخزينة أو البنوك، واكتب المبلغ والبيان');
    }
    return _guard(() async {
      final r = await _s.rpc<dynamic>('finance_record_transfer', params: <String, dynamic>{
        'p_transfer_date': date,
        'p_branch_id': _nz(branchId),
        'p_from_account_id': fromAccountId,
        'p_to_account_id': toAccountId,
        'p_amount': amount,
        'p_description': description.trim(),
        'p_idempotency_key': _uuid.v4(),
      });
      return r is Map ? '${r['transfer_no'] ?? ''}' : '';
    });
  }

  /// ترحيل الأرصدة الافتتاحية (مرة واحدة). بيرجع true لو كان اترحّل قبل كده.
  Future<bool> postOpeningBalances() => _guard(() async {
        final r = await _s.rpc<dynamic>('finance_post_opening_balances');
        return r is Map && r['duplicate'] == true;
      });

  static String? _nz(String? v) => (v == null || v.isEmpty) ? null : v;

  static String _today() {
    final d = DateTime.now();
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }
}

final Provider<FinanceRepository> financeRepositoryProvider =
    Provider<FinanceRepository>((Ref ref) => FinanceRepository());
