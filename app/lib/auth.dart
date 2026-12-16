import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'account.dart';
import 'core.dart';
import 'home.dart';
import 'widgets.dart';

class AuthPage extends StatefulWidget {
  const AuthPage({super.key});
  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _pw = TextEditingController();
  final _pw2 = TextEditingController();
  final _pin = TextEditingController();
  String _keyfile = '';
  bool _busy = false, _usePw = false, _show = false;
  String? _err;
  bool _signup = !Account.exists;
  String? _info;
  bool _boot = false; // signing in from the saved login: show a splash, not the form

  @override
  void initState() {
    super.initState();
    if (!_signup && Account.stay) {
      _boot = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _auto());
    } else if (!_signup && Account.hasBio) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _bio());
    }
  }

  /// Open the vault with the saved login. Anything that goes wrong just shows the normal sign-in form.
  Future<void> _auto() async {
    final pass = await Account.savedLogin();
    if (!mounted) return;
    if (pass == null) {
      setState(() => _boot = false);
      if (Account.hasBio) _bio();
      return;
    }
    final e = await Account.start(Account.home, pass);
    if (!mounted) return;
    if (e == null) {
      // the app lock still guards a cold start
      _enter(false);
      if (Account.lockEnabled) WidgetsBinding.instance.addPostFrameCallback((_) => Account.locked.value = true);
    } else {
      setState(() {
        _boot = false;
        _err = e;
      });
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _email, _pw, _pw2, _pin]) {
      c.dispose();
    }
    super.dispose();
  }

  void _enter(bool first) {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => HomePage(firstRun: first)),
      (_) => false,
    );
  }

  Future<void> _run(Future<String?> Function() f, {bool first = false}) async {
    setState(() {
      _busy = true;
      _err = null;
    });
    final e = await f();
    if (!mounted) return;
    if (e == null) {
      _enter(first);
    } else {
      setState(() {
        _busy = false;
        _err = e;
      });
    }
  }

  Future<String?> _withPassword({required bool create}) async {
    final email = _email.text.trim();
    final name = _name.text.trim();
    if (create && name.isEmpty) return 'Choose a name. It is what your friends see.';
    if (!email.contains('@') || email.length < 5) return 'Enter a valid email (used only as part of your key — never sent anywhere).';
    if (create) {
      if (_pw.text.length < 10) return 'Use a password of at least 10 characters.';
      if (_pw.text != _pw2.text) return 'Passwords do not match.';
    }
    if ((create ? _keyfile.isNotEmpty : Account.needsKeyfile) && _keyfile.isEmpty) return 'Choose your key file.';
    final d = await Native.derive(email, _pw.text, _keyfile);
    if (d['ok'] != true) return d['error'].toString();
    final pass = d['pass'] as String;
    final e = await Account.start(Account.home, pass);
    if (e == null && create) {
      Account.meta = {'keyfile': _keyfile.isNotEmpty, 'pin': false, 'bio': false};
      await Account.saveMeta();
      Account.session?.saveProfile(name: name.length > 32 ? name.substring(0, 32) : name);
    }
    return e;
  }

  Future<void> _pinGo() async {
    final code = _pin.text;
    if (code.isEmpty) return;
    await _run(() async {
      final r = await Account.pinUnlock(code);
      if (r['ok'] != true) return r['error'].toString();
      return Account.start(r['home'] as String? ?? Account.home, r['pass'] as String);
    });
  }

  Future<void> _bio() async {
    final pass = await Account.bioUnlock();
    if (pass == null || !mounted) return;
    await _run(() => Account.start(Account.home, pass));
  }

  Future<void> _restore() async {
    final r = await Account.away(() => FilePicker.pickFiles());
    if (r.isEmpty) return;
    final path = r.single.path;
    if (path == null) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final e = await Account.restoreBackup(path);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _err = e;
      if (e == null) {
        _signup = !Account.exists;
        _info = 'Backup restored. Sign in with the same email and password you used before.';
      }
    });
  }

  Future<void> _pickKey() async {
    final r = await Account.away(() => FilePicker.pickFiles());
    if (r.isEmpty) return;
    final path = r.single.path;
    if (path != null) setState(() => _keyfile = path);
  }

  Future<void> _genKey() async {
    final rnd = Random.secure();
    final bytes = Uint8List.fromList(List.generate(64, (_) => rnd.nextInt(256)));
    final uri = await Account.away(() => FilePicker.saveFile(dialogTitle: 'Save your Hush key file', fileName: 'hush.key', bytes: bytes));
    if (uri == null) return;
    final path = uri.toFilePath();
    try {
      final f = File(path);
      if (!f.existsSync() || f.lengthSync() != bytes.length) await f.writeAsBytes(bytes);
    } catch (_) {}
    setState(() => _keyfile = path);
  }

  @override
  Widget build(BuildContext context) {
    if (_boot) {
      return Scaffold(
        body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [GlowLogo(size: 96), const SizedBox(height: 28), const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.5))])),
      );
    }
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final pinMode = !_signup && Account.hasPin && !_usePw;
    return Scaffold(
      body: Stack(children: [
       const HushBackdrop(),
       SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Center(child: GlowLogo(size: 92)),
                const SizedBox(height: 20),
                Text(_signup ? 'Create your Hush' : 'Welcome back', textAlign: TextAlign.center, style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(
                  _signup ? 'Everything stays on this device, encrypted. No server, no tracking.' : 'Unlock your encrypted vault.',
                  textAlign: TextAlign.center,
                  style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 28),
                if (pinMode) ...[
                  TextField(
                    controller: _pin,
                    obscureText: true,
                    autofocus: true,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 24, letterSpacing: 8),
                    decoration: const InputDecoration(hintText: 'PIN'),
                    onSubmitted: (_) => _pinGo(),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: _busy ? null : _pinGo, child: const Text('Unlock')),
                  if (Account.hasBio) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(onPressed: _busy ? null : _bio, icon: const Icon(Icons.fingerprint), label: const Text('Use biometrics'), style: OutlinedButton.styleFrom(minimumSize: const Size(64, 52))),
                  ],
                  TextButton(onPressed: () => setState(() => _usePw = true), child: const Text('Use email and password')),
                ] else ...[
                  if (_signup) ...[
                    TextField(controller: _name, maxLength: 32, textCapitalization: TextCapitalization.words, autofillHints: const [AutofillHints.nickname], decoration: const InputDecoration(labelText: 'Your name', helperText: 'Shown to your friends. You can change it later.', prefixIcon: Icon(Icons.badge_outlined), counterText: '')),
                    const SizedBox(height: 12),
                  ],
                  TextField(controller: _email, keyboardType: TextInputType.emailAddress, autofillHints: const [AutofillHints.email], decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.alternate_email))),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _pw,
                    obscureText: !_show,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Password',
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(icon: Icon(_show ? Icons.visibility_off : Icons.visibility), onPressed: () => setState(() => _show = !_show)),
                    ),
                  ),
                  if (_signup) ...[
                    const SizedBox(height: 8),
                    _Strength(_pw.text),
                    const SizedBox(height: 12),
                    TextField(controller: _pw2, obscureText: !_show, decoration: const InputDecoration(labelText: 'Repeat password', prefixIcon: Icon(Icons.lock_reset))),
                  ],
                  const SizedBox(height: 12),
                  if (_signup || Account.needsKeyfile) _keyRow(cs),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Stay signed in on this device'),
                    subtitle: const Text('Opens straight into your chats. Sign out to remove it'),
                    value: Account.stay,
                    onChanged: (v) async {
                      await Account.setStay(v);
                      if (mounted) setState(() {});
                    },
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _busy ? null : () => _run(() => _withPassword(create: _signup), first: _signup),
                    child: Text(_signup ? 'Create account' : 'Sign in'),
                  ),
                  if (!_signup && Account.hasPin) TextButton(onPressed: () => setState(() => _usePw = false), child: const Text('Use PIN')),
                ],
                if (_signup && !_busy) TextButton.icon(onPressed: _restore, icon: const Icon(Icons.restore), label: const Text('Restore from a backup')),
                if (_info != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_info!, textAlign: TextAlign.center, style: TextStyle(color: cs.primary))),
                if (_busy) ...[const SizedBox(height: 18), const LinearProgressIndicator(), const SizedBox(height: 6), Text('Deriving keys (heavy on purpose)…', textAlign: TextAlign.center, style: tt.bodySmall)],
                if (_err != null) Padding(padding: const EdgeInsets.only(top: 16), child: Text(_err!, textAlign: TextAlign.center, style: TextStyle(color: cs.error))),
                if (_signup) Padding(
                  padding: const EdgeInsets.only(top: 22),
                  child: Text(
                    'Your email and password are combined into the key that encrypts your vault. They cannot be recovered or reset — if you forget them, the data is gone.',
                    textAlign: TextAlign.center,
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
     ]),
    );
  }

  Widget _keyRow(ColorScheme cs) {
    final name = _keyfile.isEmpty ? null : _keyfile.split(RegExp(r'[\\/]')).last;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
      child: Row(children: [
        Icon(Icons.key, color: cs.primary),
        const SizedBox(width: 12),
        Expanded(child: Text(name ?? (_signup ? 'Key file (optional, extra factor)' : 'Key file required'), maxLines: 1, overflow: TextOverflow.ellipsis)),
        TextButton(onPressed: _pickKey, child: const Text('Choose')),
        if (_signup) TextButton(onPressed: _genKey, child: const Text('Create')),
      ]),
    );
  }
}

class _Strength extends StatelessWidget {
  const _Strength(this.pw);
  final String pw;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    var s = 0;
    if (pw.length >= 10) s++;
    if (pw.length >= 14) s++;
    if (RegExp(r'[A-Z]').hasMatch(pw) && RegExp(r'[a-z]').hasMatch(pw)) s++;
    if (RegExp(r'\d').hasMatch(pw) && RegExp(r'[^A-Za-z0-9]').hasMatch(pw)) s++;
    final colors = [cs.error, cs.error, Colors.orange, Colors.lightGreen, Colors.green];
    return Row(children: [
      for (var i = 0; i < 4; i++)
        Expanded(child: Container(height: 4, margin: const EdgeInsets.symmetric(horizontal: 2), decoration: BoxDecoration(color: i < s ? colors[s] : cs.outlineVariant, borderRadius: BorderRadius.circular(2)))),
    ]);
  }
}
