import 'dart:io';

import 'package:flutter/material.dart';

import 'account.dart';
import 'core.dart';
import 'notify.dart';
import 'widgets.dart';

/// Pick how long to silence a chat.
Future<void> showMuteSheet(BuildContext context, Hush h, Chat chat) {
  return showHushSheet<void>(
    context,
    (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
          child: Text('Mute ${chat.isHome ? 'Hush' : chat.name}', style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        ),
        if (chat.muted) Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 6), child: Text(muteLabel(chat.mute), style: Theme.of(ctx).textTheme.bodySmall?.copyWith(color: Theme.of(ctx).colorScheme.primary))),
        for (final m in muteChoices)
          ListTile(
            leading: const Icon(Icons.notifications_off_outlined),
            title: Text(m.$2),
            onTap: () {
              Navigator.pop(ctx);
              h.mute(chat.i, m.$1);
            },
          ),
        if (chat.muted)
          ListTile(
            leading: const Icon(Icons.notifications_active_outlined),
            title: const Text('Unmute'),
            onTap: () {
              Navigator.pop(ctx);
              h.mute(chat.i, 0);
            },
          ),
        ListTile(
          leading: const Icon(Icons.tune),
          title: const Text('Sound and vibration for this chat'),
          onTap: () {
            Navigator.pop(ctx);
            showChatSoundSheet(context, chat);
          },
        ),
      ]),
    ),
  );
}

/// Sound and vibration for one chat only.
Future<void> showChatSoundSheet(BuildContext context, Chat chat) {
  return showHushSheet<void>(context, (ctx) => _ChatSound(chat: chat));
}

class _ChatSound extends StatefulWidget {
  const _ChatSound({required this.chat});
  final Chat chat;
  @override
  State<_ChatSound> createState() => _ChatSoundState();
}

class _ChatSoundState extends State<_ChatSound> {
  late var _o = Notify.forChat(widget.chat.key);

  Future<void> _set({bool? sound, int? vibe}) async {
    final n = (sound: sound ?? _o.sound, vibe: vibe ?? _o.vibe);
    await Notify.setChat(widget.chat.key, sound: n.sound, vibe: n.vibe);
    setState(() => _o = n);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.chat.name, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Play a sound'), value: _o.sound, onChanged: (v) => _set(sound: v)),
          const Text('Vibration'),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [for (var i = 0; i < Notify.vibes.length; i++) ChoiceChip(label: Text(Notify.vibes[i]), selected: _o.vibe == i, onSelected: (_) => _set(vibe: i))]),
          const SizedBox(height: 8),
          Text('Android sets the sound itself; Windows and Linux use the system sound.', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          if (Notify.hasOverride(widget.chat.key))
            TextButton(
              onPressed: () async {
                await Notify.clearChat(widget.chat.key);
                if (mounted) setState(() => _o = Notify.forChat(widget.chat.key));
              },
              child: const Text('Use my default for this chat'),
            ),
        ]),
      ),
    );
  }
}

/// All notification settings in one place.
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key, required this.h});
  final Hush h;
  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  Future<void> _b(String k, bool v) async {
    await Account.prefs.setBool(k, v);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final muted = widget.h.chats.where((c) => c.muted).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications')),
      body: Stack(children: [
        const HushBackdrop(),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              Reveal(
                child: Card(
                  child: Column(children: [
                    SwitchListTile(secondary: const Icon(Icons.notifications_outlined), title: const Text('Message notifications'), subtitle: const Text('Raised on this device by Hush itself. No Google or Apple push service is involved, so nothing about your chats leaves the device'), value: Notify.on, onChanged: (v) => _b('nOn', v)),
                    SwitchListTile(secondary: const Icon(Icons.alternate_email), title: const Text('Mentions break through mute'), subtitle: const Text('You still get notified when someone @mentions you in a muted chat'), value: Notify.mentionBypass, onChanged: Notify.on ? (v) => _b('nMention', v) : null),
                    SwitchListTile(secondary: const Icon(Icons.visibility_off_outlined), title: const Text('Hide message text'), subtitle: const Text('Show only "New message", not who or what'), value: Notify.hide, onChanged: Notify.on ? (v) => _b('nHide', v) : null),
                  ]),
                ),
              ),
              const SizedBox(height: 14),
              Reveal(
                delay: 60,
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Defaults for every chat', style: tt.titleSmall),
                      SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Play a sound'), value: Notify.sound, onChanged: Notify.on ? (v) => _b('nSound', v) : null),
                      const Text('Vibration'),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, children: [
                        for (var i = 0; i < Notify.vibes.length; i++)
                          ChoiceChip(
                            label: Text(Notify.vibes[i]),
                            selected: Notify.vibe == i,
                            onSelected: Notify.on
                                ? (_) async {
                                    await Account.prefs.setInt('nVibe', i);
                                    if (mounted) setState(() {});
                                  }
                                : null,
                          ),
                      ]),
                      const SizedBox(height: 10),
                      Text('Open a chat and use its bell icon to mute it or give it its own sound and vibration.', style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                    ]),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Reveal(
                delay: 100,
                child: Card(
                  child: Column(children: [
                    SwitchListTile(secondary: const Icon(Icons.nightlight_outlined), title: const Text('Show me as away when I leave'), subtitle: const Text('Friends see "Away" while Hush is in the background'), value: Notify.autoAway, onChanged: (v) => _b('autoAway', v)),
                    ListTile(leading: const Icon(Icons.notifications_active_outlined), title: const Text('Send a test notification'), onTap: Notify.test),
                    if (Platform.isAndroid) ...[
                      ListTile(leading: const Icon(Icons.lock_open_outlined), title: const Text('Allow notifications'), subtitle: const Text('Android may ask once'), onTap: Notify.askPermission),
                      ListTile(leading: const Icon(Icons.battery_saver_outlined), title: const Text('Allow unrestricted battery use'), subtitle: const Text('So Android does not stop Hush and miss messages'), onTap: Account.batteryExemption),
                    ],
                  ]),
                ),
              ),
              if (muted.isNotEmpty) ...[
                Padding(padding: const EdgeInsets.fromLTRB(4, 22, 4, 10), child: Text('Muted chats', style: tt.titleSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700))),
                Card(
                  child: Column(children: [
                    for (final c in muted)
                      ListTile(
                        leading: const Icon(Icons.notifications_off_outlined),
                        title: Text(c.name),
                        subtitle: Text(muteLabel(c.mute)),
                        trailing: TextButton(
                          onPressed: () {
                            widget.h.mute(c.i, 0);
                            setState(() {});
                          },
                          child: const Text('Unmute'),
                        ),
                      ),
                  ]),
                ),
              ],
            ]),
          ),
        ),
      ]),
    );
  }
}


/// Android only, once: ask to turn off battery optimisation so Hush keeps receiving messages.
Future<void> batteryPrompt(BuildContext context) async {
  if (!Platform.isAndroid || Account.prefs.getBool('batteryAsked') == true) return;
  await Account.prefs.setBool('batteryAsked', true);
  if (!context.mounted) return;
  final go = await showHushDialog<bool>(
    context,
    barrierDismissible: false,
    (ctx) => AlertDialog(
      icon: const Icon(Icons.battery_saver_outlined, size: 36),
      title: const Text('Turn off battery optimisation?'),
      content: const Text('Android stops apps it thinks use too much battery, and Hush could miss messages and calls while it is closed. Allowing unrestricted battery use keeps Hush connected through Tor. You can change this later in Settings → Notifications.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Turn off')),
      ],
    ),
  );
  if (go == true) await Account.batteryExemption();
  await Notify.askPermission();
}
