import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'journal_style.dart';

class AuthPage extends StatefulWidget {
  const AuthPage({
    super.key,
    required this.client,
    required this.openGoogle,
    required this.emailRedirectTo,
    this.initialRegistration = false,
  });

  final SupabaseClient client;
  final Future<void> Function() openGoogle;
  final String emailRedirectTo;
  final bool initialRegistration;

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  late final StreamSubscription<AuthState> _subscription;
  late bool _register = widget.initialRegistration;
  bool _visible = false;
  String? _pending;
  String? _error;
  String? _confirmEmail;

  @override
  void initState() {
    super.initState();
    _subscription = widget.client.auth.onAuthStateChange.listen((auth) {
      if (auth.event == AuthChangeEvent.signedIn &&
          auth.session != null &&
          mounted &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
    });
  }

  String _authMessage(Object error) {
    final code = error is AuthException ? error.code : null;
    return switch (code) {
      'invalid_credentials' => 'Email hoặc mật khẩu chưa đúng.',
      'email_not_confirmed' => 'Hãy xác nhận email trước khi đăng nhập.',
      'over_email_send_rate_limit' || 'over_request_rate_limit' =>
        'Bạn vừa gửi nhiều yêu cầu. Hãy đợi một chút rồi thử lại.',
      'weak_password' => 'Hãy chọn mật khẩu dài và khó đoán hơn.',
      'email_address_not_authorized' =>
        'Chưa gửi được email xác nhận. Bạn có thể tiếp tục bằng Google.',
      _ =>
        _register
            ? 'Chưa đăng ký được. Hãy thử lại hoặc tiếp tục bằng Google.'
            : 'Chưa đăng nhập được. Hãy thử lại.',
    };
  }

  Future<void> _submit() async {
    if (_pending != null || !(_form.currentState?.validate() ?? false)) return;
    final email = _email.text.trim();
    setState(() {
      _pending = 'email';
      _error = null;
    });
    try {
      if (_register) {
        final result = await widget.client.auth.signUp(
          email: email,
          password: _password.text,
          emailRedirectTo: widget.emailRedirectTo,
        );
        if (mounted && result.session == null) {
          _password.clear();
          setState(() => _confirmEmail = email);
        }
      } else {
        await widget.client.auth.signInWithPassword(
          email: email,
          password: _password.text,
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = _authMessage(error));
    } finally {
      if (mounted) setState(() => _pending = null);
    }
  }

  Future<void> _google() async {
    if (_pending != null) return;
    setState(() {
      _pending = 'google';
      _error = null;
    });
    try {
      await widget.openGoogle();
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Chưa mở được đăng nhập Google. Hãy thử lại.');
      }
    } finally {
      if (mounted) setState(() => _pending = null);
    }
  }

  void _showMode(bool register) {
    final email = _email.text;
    _form.currentState?.reset();
    _email.text = email;
    _password.clear();
    setState(() {
      _register = register;
      _visible = false;
      _confirmEmail = null;
      _error = null;
    });
  }

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: paper,
    appBar: AppBar(backgroundColor: paper, leading: const BackButton()),
    body: SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 394),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Image.asset(
                      'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png',
                      width: 60,
                      height: 60,
                      semanticLabel: 'Sổ Kỷ Niệm',
                    ),
                  ),
                ),
                const SizedBox(height: 17),
                Semantics(
                  header: true,
                  child: Text(
                    _confirmEmail != null
                        ? 'Kiểm tra email'
                        : _register
                        ? 'Tạo tài khoản'
                        : 'Chào bạn trở lại',
                    textAlign: TextAlign.center,
                    style: journalTitle,
                  ),
                ),
                const SizedBox(height: 24),
                if (_confirmEmail case final email?) ...[
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      'Nếu yêu cầu hợp lệ, liên kết xác nhận sẽ được gửi đến $email. Xác nhận xong, bạn có thể đăng nhập.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: muted),
                    ),
                  ),
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: () => _showMode(false),
                    child: const Text('Đến trang đăng nhập'),
                  ),
                ] else ...[
                  OutlinedButton.icon(
                    onPressed: _pending == null ? _google : null,
                    style: OutlinedButton.styleFrom(
                      backgroundColor: cream,
                      shape: const StadiumBorder(),
                    ),
                    icon: const Text(
                      'G',
                      style: TextStyle(
                        color: Color(0xFF3466C0),
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    label: Text(
                      _pending == 'google'
                          ? 'Đang mở Google…'
                          : 'Tiếp tục với Google',
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Row(
                      children: [
                        Expanded(child: Divider(color: journalLine)),
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: 12),
                          child: Text('hoặc', style: TextStyle(color: muted)),
                        ),
                        Expanded(child: Divider(color: journalLine)),
                      ],
                    ),
                  ),
                  AutofillGroup(
                    child: Form(
                      key: _form,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextFormField(
                            controller: _email,
                            enabled: _pending == null,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.email],
                            decoration: const InputDecoration(
                              labelText: 'Email',
                            ),
                            validator: (value) => (value ?? '').contains('@')
                                ? null
                                : 'Nhập địa chỉ email hợp lệ.',
                          ),
                          const SizedBox(height: 10),
                          TextFormField(
                            controller: _password,
                            enabled: _pending == null,
                            obscureText: !_visible,
                            textInputAction: TextInputAction.done,
                            autofillHints: [
                              _register
                                  ? AutofillHints.newPassword
                                  : AutofillHints.password,
                            ],
                            decoration: InputDecoration(
                              labelText: 'Mật khẩu',
                              hintText: _register ? 'Ít nhất 8 ký tự' : null,
                              suffixIcon: IconButton(
                                tooltip: _visible
                                    ? 'Ẩn mật khẩu'
                                    : 'Hiện mật khẩu',
                                onPressed: () =>
                                    setState(() => _visible = !_visible),
                                icon: Icon(
                                  _visible
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                ),
                              ),
                            ),
                            validator: (value) {
                              if (value == null || value.isEmpty) {
                                return 'Nhập mật khẩu.';
                              }
                              if (_register && value.length < 8) {
                                return 'Dùng ít nhất 8 ký tự.';
                              }
                              return null;
                            },
                            onFieldSubmitted: (_) => unawaited(_submit()),
                          ),
                          if (_error case final error?) ...[
                            const SizedBox(height: 10),
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                error,
                                style: const TextStyle(color: clay),
                              ),
                            ),
                          ],
                          const SizedBox(height: 15),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: ink,
                              shape: const StadiumBorder(),
                            ),
                            onPressed: _pending == null ? _submit : null,
                            child: Text(
                              _pending == 'email'
                                  ? 'Đang xử lý…'
                                  : _register
                                  ? 'Đăng ký'
                                  : 'Đăng nhập',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.center,
                    children: [
                      Text(
                        _register ? 'Đã có tài khoản?' : 'Chưa có tài khoản?',
                        style: const TextStyle(color: muted),
                      ),
                      TextButton(
                        onPressed: _pending == null
                            ? () => _showMode(!_register)
                            : null,
                        child: Text(_register ? 'Đăng nhập' : 'Đăng ký'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
