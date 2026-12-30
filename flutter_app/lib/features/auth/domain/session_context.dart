import 'package:sahla/core/logic/permissions.dart';
import 'package:sahla/core/logic/subscription.dart';

class AuthFailure implements Exception {
  const AuthFailure(this.message, {this.noInvite = false});
  final String message;

  /// الحساب موجود بس مفيش دعوة/نشاط مفعّل (NoInvite في الويب).
  final bool noInvite;
  @override
  String toString() => message;
}

class Profile {
  const Profile({
    required this.userId,
    required this.tenantId,
    required this.fullName,
    required this.role,
    required this.branchIds,
    required this.screens,
  });

  final String userId;
  final String? tenantId;
  final String? fullName;
  final Role role;
  final List<String> branchIds;
  final List<String>? screens;

  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
        userId: j['user_id'] as String,
        tenantId: j['tenant_id'] as String?,
        fullName: j['full_name'] as String?,
        role: Role.parse(j['role'] as String?),
        branchIds: ((j['branch_ids'] as List<dynamic>?) ?? <dynamic>[]).cast<String>(),
        screens: (j['screens'] as List<dynamic>?)?.cast<String>(),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'user_id': userId,
        'tenant_id': tenantId,
        'full_name': fullName,
        'role': role.wire,
        'branch_ids': branchIds,
        'screens': screens,
      };
}

class Branch {
  const Branch(this.id, this.name);
  final String id;
  final String name;
  factory Branch.fromJson(Map<String, dynamic> j) => Branch(j['id'] as String, (j['name'] as String?) ?? '');
  Map<String, dynamic> toJson() => <String, dynamic>{'id': id, 'name': name};
}

class Subscription {
  const Subscription({
    required this.state,
    required this.baseState,
    required this.daysLeft,
    required this.trialEndsAt,
    required this.subscriptionUntil,
    this.clock = false,
    this.raw = const <String, dynamic>{},
  });

  final SubState state;
  final SubState baseState;
  final int? daysLeft;
  final String? trialEndsAt;
  final String? subscriptionUntil;
  final bool clock;

  /// باقي حقول nv_my_subscription (الأسعار، آخر طلب دفع…) محفوظة كما هي لمرحلة الاشتراكات.
  final Map<String, dynamic> raw;

  factory Subscription.fromJson(Map<String, dynamic> j) {
    final s = SubState.parse(j['state'] as String?);
    return Subscription(
      state: s,
      baseState: SubState.parse((j['base_state'] ?? j['state']) as String?),
      daysLeft: (j['days_left'] as num?)?.toInt(),
      trialEndsAt: j['trial_ends_at'] as String?,
      subscriptionUntil: j['subscription_until'] as String?,
      clock: (j['clock'] as bool?) ?? false,
      raw: j,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        ...raw,
        'state': state.name,
        'base_state': baseState.name,
        'days_left': daysLeft,
        'trial_ends_at': trialEndsAt,
        'subscription_until': subscriptionUntil,
        'clock': clock,
      };

  /// إعادة حساب الحالة محليًا (بدون إنترنت) من تاريخ الانتهاء وساعة الجهاز.
  Subscription refreshed(int nowMs, int? lastSeenMs) {
    final r = localSubState(
      state: baseState,
      trialEndsAt: trialEndsAt,
      subscriptionUntil: subscriptionUntil,
      nowMs: nowMs,
      lastSeenMs: lastSeenMs,
    );
    return Subscription(
      state: r.state,
      baseState: baseState,
      daysLeft: r.daysLeft,
      trialEndsAt: trialEndsAt,
      subscriptionUntil: subscriptionUntil,
      clock: r.clock,
      raw: raw,
    );
  }
}

/// سياق الجلسة بعد الدخول (مطابق لـ Ctx في src/ui/session.ts).
class SessionContext {
  const SessionContext({
    required this.profile,
    required this.email,
    this.hasBranches = false,
    this.businessType = 'retail',
    this.settings = const <String, dynamic>{},
    this.tenantCode,
    this.branches = const <Branch>[],
    this.warehouseId,
    this.currency = 'EGP',
    this.offline = false,
    this.sub,
    this.engines = const <String>[],
    this.needsActivity = false,
    this.activities = const <String>[],
    this.modules,
  });

  final Profile profile;
  final String email;
  final bool hasBranches;
  final String businessType;
  final Map<String, dynamic> settings;
  final String? tenantCode;
  final List<Branch> branches;
  final String? warehouseId;
  final String currency;
  final bool offline;
  final Subscription? sub;
  final List<String> engines;
  final bool needsActivity;
  final List<String> activities;
  final List<String>? modules;

  Role get role => profile.role;
  bool get locked =>
      sub != null &&
      role != Role.superAdmin &&
      (sub!.state == SubState.expired || sub!.state == SubState.suspended);

  SessionContext copyWith({bool? offline, Subscription? sub}) => SessionContext(
        profile: profile,
        email: email,
        hasBranches: hasBranches,
        businessType: businessType,
        settings: settings,
        tenantCode: tenantCode,
        branches: branches,
        warehouseId: warehouseId,
        currency: currency,
        offline: offline ?? this.offline,
        sub: sub ?? this.sub,
        engines: engines,
        needsActivity: needsActivity,
        activities: activities,
        modules: modules,
      );

  factory SessionContext.fromJson(Map<String, dynamic> j) => SessionContext(
        profile: Profile.fromJson((j['profile'] as Map<dynamic, dynamic>).cast<String, dynamic>()),
        email: j['email'] as String,
        hasBranches: (j['hasBranches'] as bool?) ?? false,
        businessType: (j['businessType'] as String?) ?? 'retail',
        settings: ((j['settings'] as Map<dynamic, dynamic>?) ?? <dynamic, dynamic>{}).cast<String, dynamic>(),
        tenantCode: j['tenantCode'] as String?,
        branches: ((j['branches'] as List<dynamic>?) ?? <dynamic>[])
            .map((dynamic b) => Branch.fromJson((b as Map<dynamic, dynamic>).cast<String, dynamic>()))
            .toList(),
        warehouseId: j['warehouseId'] as String?,
        currency: (j['currency'] as String?) ?? 'EGP',
        sub: j['sub'] == null
            ? null
            : Subscription.fromJson((j['sub'] as Map<dynamic, dynamic>).cast<String, dynamic>()),
        engines: ((j['engines'] as List<dynamic>?) ?? <dynamic>[]).cast<String>(),
        needsActivity: (j['needsActivity'] as bool?) ?? false,
        activities: ((j['activities'] as List<dynamic>?) ?? <dynamic>[]).cast<String>(),
        modules: (j['modules'] as List<dynamic>?)?.cast<String>(),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'profile': profile.toJson(),
        'email': email,
        'hasBranches': hasBranches,
        'businessType': businessType,
        'settings': settings,
        'tenantCode': tenantCode,
        'branches': branches.map((Branch b) => b.toJson()).toList(),
        'warehouseId': warehouseId,
        'currency': currency,
        'sub': sub?.toJson(),
        'engines': engines,
        'needsActivity': needsActivity,
        'activities': activities,
        'modules': modules,
      };
}
