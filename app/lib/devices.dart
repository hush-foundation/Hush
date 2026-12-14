import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'account.dart';
import 'core.dart';
import 'home.dart' show askFields, signOut;
import 'widgets.dart';

/// Link a second device to this account, with no server: a one-time code, over Tor.
class DevicesPage extends StatefulWidget {
  const DevicesPage({super.key, required this.h});
  final Hush h;
  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  Hush get h => widget.h;
  final _code = TextEditingController();
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: h,
      builder: (context, _) {
        final linked = h.devs.length == 2;
        final me = h.devs.where((d) => d.me).toList();
        final other = h.devs.where((d) => !d.me).toList();
        final left = h.pairExp - DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final failed = h.pairState.startsWith('failed');
        return Scaffold(
          appBar: AppBar(title: const Text('Devices and sync')),
          body: Stack(children: [
            const HushBackdrop(),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
                  Reveal(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          'Use Hush on two devices as the same account, with no server. Your contacts, groups, profile, settings and chats are copied straight between your devices over Tor, whenever both are online.\n\n'
                          'One device is the main device and receives messages; the other mirrors it and can take over with one tap.',
                          style: tt.bodyMedium,
                        ),
                      ),
                    ),
                  ),
                  if (h.standby) Reveal(delay: 40, child: _standbyCard(context, cs)),
                  if (linked) ...[
                    const SizedBox(height: 14),
                    Reveal(
                      delay: 60,
                      child: Card(
                        child: Column(children: [
                          for (final d in [...me, ...other])
                            ListTile(
                              leading: CircleAvatar(backgroundColor: d.main ? cs.primaryContainer : cs.surfaceContainerHighest, child: Icon(d.main ? Icons.star_rounded : Icons.devices_other_outlined, color: d.main ? cs.onPrimaryContainer : cs.onSurfaceVariant)),
                              title: Text('${d.name}${d.me ? ' (this device)' : ''}'),
                              subtitle: Text(d.main ? 'Main device · receives messages' : 'Standby · mirrors the main device${d.me ? '' : (d.online ? ' · connected' : ' · not connected right now')}'),
                              trailing: d.me ? IconButton(tooltip: 'Rename', icon: const Icon(Icons.edit_outlined), onPressed: _rename) : null,
                            ),
                          if (h.standby) ...[
                            ListTile(leading: const Icon(Icons.swap_horiz), title: const Text('Make this device main'), subtitle: const Text('Asks the other device to hand over, so nothing is lost'), onTap: () => h.takeover()),
                            ListTile(leading: Icon(Icons.warning_amber_rounded, color: cs.error), title: const Text('Take over anyway'), subtitle: const Text('Use only if the other device is lost or off. Its newest changes may be lost'), onTap: _force),
                          ],
                          if (!h.standby) ListTile(leading: Icon(Icons.link_off, color: cs.error), title: const Text('Unlink the other device'), subtitle: const Text('It forgets this account and starts fresh'), onTap: _unlink),
                        ]),
                      ),
                    ),
                  ],
                  if (!linked) ...[
                    const SizedBox(height: 18),
                    _head(context, 'Add a second device'),
                    Reveal(
                      delay: 80,
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('On this device (it has your account)', style: tt.titleSmall),
                            const SizedBox(height: 8),
                            if (h.pairCode.isEmpty)
                              FilledButton.icon(onPressed: h.addr.isEmpty ? null : h.pairNew, icon: const Icon(Icons.qr_code_2), label: Text(h.addr.isEmpty ? 'Waiting for your private address…' : 'Create a pairing code'))
                            else ...[
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(14)),
                                child: SelectableText(h.pairCode, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                              ),
                              const SizedBox(height: 8),
                              Row(children: [
                                FilledButton.tonalIcon(onPressed: () => Clipboard.setData(ClipboardData(text: h.pairCode)), icon: const Icon(Icons.copy), label: const Text('Copy')),
                                const SizedBox(width: 10),
                                TextButton(onPressed: h.pairCancel, child: const Text('Cancel')),
                                const Spacer(),
                                Text(left > 0 ? '${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}' : 'expired', style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                              ]),
                              const SizedBox(height: 6),
                              Text('Open Hush on the new device, make a new account, then go to Settings → Devices and sync and paste this code. It works once and expires in 10 minutes. Anyone with the code and a quick hand could join, so keep it private.', style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                            ],
                            const Divider(height: 28),
                            Text('On the new device (a fresh account)', style: tt.titleSmall),
                            const SizedBox(height: 8),
                            TextField(
                              controller: _code,
                              minLines: 1,
                              maxLines: 3,
                              decoration: InputDecoration(
                                labelText: 'Paste the pairing code',
                                suffixIcon: IconButton(
                                  tooltip: 'Paste',
                                  icon: const Icon(Icons.content_paste),
                                  onPressed: () async {
                                    final d = await Clipboard.getData('text/plain');
                                    if (d?.text != null) setState(() => _code.text = d!.text!.trim());
                                  },
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            FilledButton.icon(
                              onPressed: _code.text.trim().isEmpty || h.pairState == 'connecting' || h.pairState == 'waiting' ? null : () => h.pairJoin(_code.text.trim()),
                              icon: const Icon(Icons.link),
                              label: const Text('Link this device'),
                            ),
                            if (h.pairState.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: Row(children: [
                                  if (!failed && h.pairState != 'done') const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) else Icon(failed ? Icons.error_outline : Icons.check_circle, size: 18, color: failed ? cs.error : cs.primary),
                                  const SizedBox(width: 10),
                                  Expanded(child: Text(_stateText(h.pairState), style: tt.bodySmall?.copyWith(color: failed ? cs.error : cs.onSurfaceVariant))),
                                ]),
                              ),
                            const SizedBox(height: 6),
                            Text('Linking replaces the account on this device, so it only works on a fresh one with no friends yet.', style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                          ]),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  _head(context, 'Good to know'),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        '• Both devices share one identity key. Anyone who gets into a linked device (and your password or lock) is you, so only link devices you own.\n'
                        '• If a linked device is lost, unlink it from the main device if you can. A lost device cannot be revoked remotely.\n'
                        '• Sent and received pictures, videos and files stay on the device that received them. Chats, contacts and settings sync about every 20 seconds.\n'
                        '• Up to two devices per account.',
                        style: tt.bodySmall?.copyWith(height: 1.45),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
          ]),
        );
      },
    );
  }

  Widget _head(BuildContext context, String t) => Padding(padding: const EdgeInsets.fromLTRB(4, 6, 4, 10), child: Text(t, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700)));

  Widget _standbyCard(BuildContext context, ColorScheme cs) => Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: cs.tertiaryContainer, borderRadius: BorderRadius.circular(20)),
          child: Row(children: [Icon(Icons.pause_circle_outline, color: cs.onTertiaryContainer), const SizedBox(width: 12), Expanded(child: Text('This device is on standby. Messages arrive on your main device and appear here a moment later.', style: TextStyle(color: cs.onTertiaryContainer)))]),
        ),
      );

  String _stateText(String s) => switch (s) {
        'connecting' => 'Reaching your other device over Tor… this can take a minute.',
        'waiting' => 'Connected. Waiting for your account to arrive…',
        'done' => 'Linked.',
        'removed' => 'This device was unlinked.',
        _ => s.startsWith('failed') ? _cap(s.replaceFirst('failed:', '').trim()) : s,
      };

  String _cap(String s) => s.isEmpty ? 'Something went wrong.' : s[0].toUpperCase() + s.substring(1);

  Future<void> _rename() async {
    final r = await askFields(context, 'Name this device', ['Device name'], initial: [h.devs.firstWhere((d) => d.me).name]);
    if (r != null && r[0].trim().isNotEmpty) h.devName(r[0].trim());
  }

  Future<void> _unlink() async {
    final ok = await showHushDialog<bool>(
      context,
      (ctx) => AlertDialog(
        title: const Text('Unlink the other device?'),
        content: const Text('It will forget this account and its chats, and start with a new identity. This cannot be undone.'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Unlink'))],
      ),
    );
    if (ok == true) h.devRemove();
  }

  Future<void> _force() async {
    final ok = await showHushDialog<bool>(
      context,
      (ctx) => AlertDialog(
        title: const Text('Take over anyway?'),
        content: const Text('Use this only if your other device is lost or turned off. Anything that arrived there since the last sync is lost.'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Take over'))],
      ),
    );
    if (ok == true) h.takeover(force: true);
  }
}

/// The engine replaced the account on this device: sign out so the new one opens.
Future<void> restartDialog(BuildContext context, Hush h) async {
  final removed = h.pairState == 'removed';
  await showHushDialog<void>(
    context,
    barrierDismissible: false,
    (ctx) => PopScope(
      canPop: false,
      child: AlertDialog(
        icon: Icon(removed ? Icons.link_off : Icons.check_circle_outline, size: 36),
        title: Text(removed ? 'This device was unlinked' : 'Device linked'),
        content: Text(removed ? 'Hush forgot the account on this device. Sign in again to start fresh.' : 'Your account is on this device now. Sign in again with this device\'s email and password to finish.'),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Sign in again'))],
      ),
    ),
  );
  if (context.mounted) signOut(context);
}
