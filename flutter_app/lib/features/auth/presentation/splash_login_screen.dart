import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/theme/app_theme.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/auth/presentation/sahla_hero_scene.dart';

const Duration kSplashHold = Duration(milliseconds: 1800);
const Duration kMorph = Duration(milliseconds: 750);
const Curve kMorphCurve = Curves.easeInOutCubicEmphasized;

/// شاشة واحدة متصلة: مشهد ترحيبي ← يصعد ويتقلّص كترويسة ← بطاقة الدخول تنزلق من تحت.
class SplashLoginScreen extends ConsumerStatefulWidget {
  const SplashLoginScreen({super.key});

  @override
  ConsumerState<SplashLoginScreen> createState() => _SplashLoginScreenState();
}

class _SplashLoginScreenState extends ConsumerState<SplashLoginScreen> {
  final TextEditingController _login = TextEditingController();
  final TextEditingController _pass = TextEditingController();
  final TextEditingController _pin = TextEditingController();
  final GlobalKey<FormState> _form = GlobalKey<FormState>();

  bool _showLogin = false;
  bool _busy = false;
  bool _obscure = true;
  bool _pinMode = false;
  String? _error;
  SceneMode _scene = SceneMode.idle;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(kSplashHold, () {
      if (mounted) setState(() => _showLogin = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _login.dispose();
    _pass.dispose();
    _pin.dispose();
    super.dispose();
  }

  String _t(String ar, String en) => context.isArabic ? ar : en;

  String get _greeting {
    final h = DateTime.now().hour;
    if (h < 12) return _t('صباح الخير', 'Good morning');
    if (h < 18) return _t('أهلاً بيك', 'Welcome');
    return _t('مساء الخير', 'Good evening');
  }

  Future<void> _submit() async {
    if (_busy) return;
    final canon = _pinMode ? _pin.text.trim() : _pass.text;
    final loginText = _pinMode ? ref.read(authControllerProvider.notifier).cachedEmail : _login.text;
    if (loginText.trim().isEmpty || canon.isEmpty) {
      setState(() => _error = _t('اكتب بيانات الدخول', 'Enter your credentials'));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _scene = SceneMode.working;
    });
    final auth = ref.read(authControllerProvider.notifier);
    try {
      if (_pinMode) {
        await auth.offlineSignIn(loginText, canon);
      } else {
        await auth.signIn(loginText, canon);
      }
      if (!mounted) return;
      setState(() => _scene = SceneMode.success);
      // الراوتر بيفتح لوحة التحكم تلقائيًا لما الحالة تبقى SessionSignedIn.
    } on AuthFailure catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _scene = SceneMode.idle;
        _error = e.noInvite
            ? _t('حسابك لسه مش مفعّل في أي نشاط. تواصل مع الدعم عشان يفعّله بإيميلك.',
                'Your account is not activated yet. Contact support to activate it.')
            : context.tr(e.message);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _scene = SceneMode.idle;
        _error = _t('حصلت مشكلة في الاتصال. جرّب تاني.', 'Connection problem. Try again.');
      });
    }
  }

  Future<void> _google() async {
    setState(() => _error = null);
    try {
      await ref.read(authControllerProvider.notifier).google();
    } catch (_) {
      if (mounted) setState(() => _error = _t('تعذّر فتح تسجيل الدخول بجوجل.', 'Could not open Google sign-in.'));
    }
  }

  void _forgot() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (BuildContext c) => Directionality(
        textDirection: Directionality.of(context),
        child: _ForgotSheet(initialEmail: _login.text.contains('@') ? _login.text.trim() : ''),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final lang = ref.watch(localeProvider);
    final brand = lang.languageCode == 'ar' ? 'سهلة' : 'Sahla';

    return Scaffold(
      backgroundColor: SahlaColors.greenDeep,
      body: LayoutBuilder(builder: (BuildContext context, BoxConstraints box) {
        final wide = box.maxWidth >= 900;
        final h = box.maxHeight;
        final w = box.maxWidth;

        final headerH = wide ? h : (_showLogin ? h * .36 : h);
        final headerW = wide ? (_showLogin ? w * .55 : w) : w;
        final cardW = wide ? w - w * .55 : w;
        final cardTop = wide ? 0.0 : h * .36 - 32;

        final header = AnimatedContainer(
          duration: kMorph,
          curve: kMorphCurve,
          width: headerW,
          height: headerH,
          child: Stack(fit: StackFit.expand, children: <Widget>[
            SahlaHeroScene(mode: _scene),
            Align(
              alignment: _showLogin && !wide ? const Alignment(0, .62) : const Alignment(0, .78),
              child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
                AnimatedDefaultTextStyle(
                  duration: kMorph,
                  curve: kMorphCurve,
                  style: TextStyle(
                    fontFamily: AppTheme.fontFamily,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    fontSize: _showLogin && !wide ? 34 : 52,
                    shadows: const <Shadow>[Shadow(color: Color(0x55000000), blurRadius: 12)],
                  ),
                  child: Text(brand),
                ).animate().fadeIn(duration: 700.ms, delay: 250.ms).scale(
                    begin: const Offset(.85, .85), duration: 700.ms, curve: Curves.easeOutBack),
                const SizedBox(height: 4),
                Text(
                  _t('كاشير ومتجر في تطبيق واحد', 'Cashier and online store in one app'),
                  style: const TextStyle(color: Colors.white70, fontSize: 14),
                ).animate().fadeIn(duration: 600.ms, delay: 600.ms),
              ]),
            ),
          ]),
        );

        final card = _buildCard(context, scheme, wide);

        return Stack(children: <Widget>[
          Positioned(top: 0, left: 0, child: header),
          Positioned(
            top: cardTop,
            bottom: 0,
            left: wide ? null : 0,
            right: wide ? 0 : 0,
            width: wide ? cardW : null,
            child: AnimatedSlide(
              duration: kMorph,
              curve: kMorphCurve,
              offset: _showLogin ? Offset.zero : (wide ? const Offset(1, 0) : const Offset(0, 1)),
              child: AnimatedOpacity(
                duration: kMorph,
                opacity: _showLogin ? 1 : 0,
                child: card,
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.paddingOf(context).top + 8,
            right: 12,
            child: IconButton.filledTonal(
              tooltip: _t('English / عربي', 'English / عربي'),
              onPressed: () => ref.read(localeProvider.notifier).toggle(),
              icon: const Icon(Icons.translate),
            ),
          ),
        ]);
      }),
    );
  }

  Widget _buildCard(BuildContext context, ColorScheme scheme, bool wide) {
    final hasPin = ref.read(authControllerProvider.notifier).cachedEmail.isNotEmpty;
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: wide ? null : const BorderRadius.vertical(top: Radius.circular(32)),
        boxShadow: const <BoxShadow>[BoxShadow(color: Color(0x33000000), blurRadius: 24, offset: Offset(0, -4))],
      ),
      child: SafeArea(
        top: false,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Form(
                key: _form,
                child: AutofillGroup(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                    Text(_greeting,
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(_t('مرحباً بعودتك، سجّل دخولك وكمّل شغلك', 'Welcome back, sign in to continue'),
                        style: TextStyle(color: scheme.onSurface.withValues(alpha: .6))),
                    const SizedBox(height: 20),
                    AnimatedSwitcher(
                      duration: 250.ms,
                      child: _pinMode
                          ? TextField(
                              key: const ValueKey<String>('pin'),
                              controller: _pin,
                              autofocus: true,
                              obscureText: true,
                              keyboardType: TextInputType.number,
                              inputFormatters: <TextInputFormatter>[FilteringTextInputFormatter.digitsOnly],
                              maxLength: 8,
                              textInputAction: TextInputAction.done,
                              onSubmitted: (_) => _submit(),
                              decoration: InputDecoration(
                                labelText: _t('الرقم السري للجهاز (أوفلاين)', 'Device PIN (offline)'),
                                prefixIcon: const Icon(Icons.pin_outlined),
                                counterText: '',
                              ),
                            )
                          : Column(key: const ValueKey<String>('pw'), children: <Widget>[
                              TextFormField(
                                controller: _login,
                                autofillHints: const <String>[AutofillHints.username],
                                keyboardType: TextInputType.emailAddress,
                                textInputAction: TextInputAction.next,
                                autocorrect: false,
                                decoration: InputDecoration(
                                  labelText: _t('اسم المستخدم أو البريد الإلكتروني (مثال: ahmed@mall1)',
                                      'Username or email (e.g. ahmed@mall1)'),
                                  prefixIcon: const Icon(Icons.person_outline),
                                ),
                              ),
                              const SizedBox(height: 14),
                              TextFormField(
                                controller: _pass,
                                obscureText: _obscure,
                                autofillHints: const <String>[AutofillHints.password],
                                textInputAction: TextInputAction.done,
                                onFieldSubmitted: (_) => _submit(),
                                decoration: InputDecoration(
                                  labelText: _t('كلمة السر', 'Password'),
                                  prefixIcon: const Icon(Icons.lock_outline),
                                  suffixIcon: IconButton(
                                    tooltip: _obscure ? _t('إظهار', 'Show') : _t('إخفاء', 'Hide'),
                                    onPressed: () => setState(() => _obscure = !_obscure),
                                    icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                                  ),
                                ),
                              ),
                            ]),
                    ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(_error!, style: const TextStyle(color: SahlaColors.danger, fontSize: 13.5))
                            .animate()
                            .shakeX(hz: 4, amount: 4, duration: 350.ms),
                      ),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(
                        onPressed: _busy ? null : _forgot,
                        child: Text(_t('نسيت كلمة السر؟', 'Forgot password?')),
                      ),
                    ),
                    const SizedBox(height: 4),
                    _SubmitButton(busy: _busy, label: _t('تسجيل الدخول', 'Sign in'), onPressed: _submit),
                    const SizedBox(height: 12),
                    if (hasPin)
                      OutlinedButton.icon(
                        onPressed: _busy ? null : () => setState(() => _pinMode = !_pinMode),
                        icon: Icon(_pinMode ? Icons.password : Icons.dialpad),
                        label: Text(_pinMode
                            ? _t('الدخول بكلمة السر', 'Sign in with password')
                            : _t('الدخول السريع برمز PIN', 'Quick sign-in with PIN')),
                      ),
                    if (hasPin) const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _google,
                      icon: const Icon(Icons.g_mobiledata, size: 30),
                      label: Text(_t('الدخول بحساب جوجل', 'Continue with Google')),
                    ),
                    const SizedBox(height: 6),
                    TextButton(
                      onPressed: _busy ? null : () => context.push('/discover'),
                      child: Text(_t('استكشاف المتاجر والخدمات العامة', 'Explore public stores & services')),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// زر بيتقلص لدايرة فيها مؤشر تحميل أثناء التحقق.
class _SubmitButton extends StatelessWidget {
  const _SubmitButton({required this.busy, required this.label, required this.onPressed});
  final bool busy;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: LayoutBuilder(builder: (BuildContext c, BoxConstraints box) {
        return AnimatedContainer(
          duration: 300.ms,
          curve: Curves.easeInOut,
          width: busy ? 54 : box.maxWidth,
          height: 54,
          child: FilledButton(
            onPressed: busy ? null : onPressed,
            style: FilledButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(54, 54),
              shape: busy ? const CircleBorder() : RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            child: busy
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.6, color: Colors.white),
                  )
                : Text(label),
          ),
        );
      }),
    );
  }
}

/// نسيت كلمة السر: (1) الإيميل ← كود، (2) الكود + كلمة سر جديدة.
class _ForgotSheet extends ConsumerStatefulWidget {
  const _ForgotSheet({required this.initialEmail});
  final String initialEmail;

  @override
  ConsumerState<_ForgotSheet> createState() => _ForgotSheetState();
}

class _ForgotSheetState extends ConsumerState<_ForgotSheet> {
  late final TextEditingController _email = TextEditingController(text: widget.initialEmail);
  final TextEditingController _code = TextEditingController();
  final TextEditingController _pw = TextEditingController();
  bool _sent = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _pw.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final auth = ref.read(authControllerProvider.notifier);
    try {
      if (!_sent) {
        await auth.resetStart(_email.text);
        if (mounted) setState(() => _sent = true);
      } else {
        await auth.resetFinish(_email.text, _code.text, _pw.text);
        if (mounted) Navigator.of(context).pop();
      }
    } on AuthFailure catch (e) {
      if (mounted) setState(() => _error = context.tr(e.message));
    } catch (_) {
      if (mounted) setState(() => _error = context.tr('حصلت مشكلة في الاتصال. جرّب تاني.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(24, 0, 24, 24 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Text(context.tr('نسيت كلمة السر'), style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(_sent
            ? context.tr('اكتب الكود اللي وصلك وحدد كلمة سر جديدة')
            : context.tr('اكتب الإيميل المسجّل وهنبعتلك كود')),
        const SizedBox(height: 16),
        TextField(
          controller: _email,
          enabled: !_sent,
          keyboardType: TextInputType.emailAddress,
          decoration: InputDecoration(labelText: context.tr('البريد الإلكتروني')),
        ),
        if (_sent) ...<Widget>[
          const SizedBox(height: 12),
          TextField(
            controller: _code,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: context.isArabic ? 'الكود' : 'Code'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pw,
            obscureText: true,
            decoration: InputDecoration(labelText: context.tr('كلمة السر')),
          ),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(_error!, style: const TextStyle(color: SahlaColors.danger)),
          ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy ? null : _go,
          child: _busy
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
              : Text(_sent ? context.tr('حفظ') : (context.isArabic ? 'ابعت الكود' : 'Send code')),
        ),
      ]),
    );
  }
}
