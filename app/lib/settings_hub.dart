import 'package:flutter/material.dart';

import 'account.dart';
import 'changelog.dart';
import 'core.dart';
import 'devices.dart';
import 'look.dart';
import 'notif_page.dart';
import 'presence.dart';
import 'profile.dart';
import 'settings.dart';
import 'themes_page.dart';
import 'updater.dart';
import 'version.dart';
import 'widgets.dart';

class _Entry {
  const _Entry(this.icon, this.title, this.subtitle, this.words, this.accent, this.open, {this.badge});
  final IconData icon;
  final String title, subtitle, words;
  final Color accent;
  final void Function(BuildContext) open;
  final String? badge;
}

/// The front door of Settings: a search box and one card per area.
class SettingsHub extends StatefulWidget {
  const SettingsHub({super.key, required this.h});
  final Hush h;
  @override
  State<SettingsHub> createState() => _SettingsHubState();
}

class _SettingsHubState extends State<SettingsHub> {
  final _q = TextEditingController();
  Hush get h => widget.h;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  void _go(BuildContext c, Widget w) => Navigator.of(c).push(MaterialPageRoute(builder: (_) => w)).then((_) {
        if (mounted) setState(() {});
      });

  List<_Entry> _entries() {
    final decoy = Account.isDecoy;
    final muted = h.chats.where((c) => c.muted).length;
    return [
      _Entry(Icons.person_outline, 'Profile and status', 'Picture, banner, colours, fonts, effects, decorations', 'profile avatar banner name font decoration effect preset status presence activity', const Color(0xFFFFB02E), (c) => _go(c, ProfileEditor(h: h))),
      _Entry(Icons.palette_outlined, 'Appearance', 'Wallpapers, text size, bubbles, app icon', 'appearance wallpaper text size bubble icon customize look', const Color(0xFF8B5CF6), (c) => _go(c, const LookPage())),
      _Entry(Icons.color_lens_outlined, 'Themes', 'Classic, frosted glass and liquid glass', 'theme dark light glass frosted liquid colour', const Color(0xFF0EA5C6), (c) => _go(c, const ThemesPage())),
      _Entry(Icons.notifications_outlined, 'Notifications', 'Mute chats, sound and vibration', 'notification mute sound vibration alert away', const Color(0xFFE5486E), (c) => _go(c, NotificationsPage(h: h)), badge: muted > 0 ? '$muted' : null),
      if (!decoy) _Entry(Icons.shield_outlined, 'Privacy and security', 'App lock, PIN, duress code, blocked people', 'privacy security lock pin password biometric duress blocked ignored media', const Color(0xFF3FA564), (c) => _go(c, const SettingsPage(only: 'security'))),
      if (!decoy) _Entry(Icons.devices_other_outlined, 'Devices and sync', h.devs.length == 2 ? 'Two devices linked' : 'Use one account on two devices, no server', 'devices sync link pair second phone computer', const Color(0xFF5EC8F2), (c) => _go(c, DevicesPage(h: h))),
      _Entry(Icons.hub_outlined, 'Network and Tor', 'Built-in Tor, ports, Wi-Fi discovery', 'network tor port socks onion address lan wifi', const Color(0xFF9AA0A6), (c) => _go(c, const SettingsPage(only: 'network'))),
      _Entry(Icons.cloud_sync_outlined, 'Backup and account', 'Automatic backup, updates, sign out', 'backup restore account sign out update', const Color(0xFFFF8A4C), (c) => _go(c, const SettingsPage(only: 'account'))),
      _Entry(Icons.tune, 'General', 'Background connection, video effects', 'general background battery video effects', const Color(0xFFB6C4D8), (c) => _go(c, const SettingsPage(only: 'general'))),
      _Entry(Icons.history, 'What is new', 'Changelog for every version', 'changelog version new release', const Color(0xFFFFD166), (c) => _go(c, const ChangelogPage())),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final q = _q.text.trim().toLowerCase();
    final list = [for (final e in _entries()) if (q.isEmpty || e.title.toLowerCase().contains(q) || e.words.contains(q) || e.subtitle.toLowerCase().contains(q)) e];
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: Stack(children: [
        const HushBackdrop(),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListenableBuilder(
              listenable: h,
              builder: (context, _) => ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
                Reveal(child: _header(context, cs, tt)),
                const SizedBox(height: 14),
                Reveal(
                  delay: 40,
                  child: TextField(
                    controller: _q,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: 'Search settings', suffixIcon: q.isEmpty ? null : IconButton(icon: const Icon(Icons.close), onPressed: () => setState(_q.clear))),
                  ),
                ),
                const SizedBox(height: 12),
                LayoutBuilder(builder: (context, box) {
                  final two = box.maxWidth > 640;
                  final w = two ? (box.maxWidth - 12) / 2 : box.maxWidth;
                  return Wrap(spacing: 12, runSpacing: 12, children: [
                    for (var i = 0; i < list.length; i++)
                      SizedBox(
                        width: w,
                        child: Reveal(key: ValueKey(list[i].title), delay: 60 + i.clamp(0, 8) * 35, child: HubCard(icon: list[i].icon, title: list[i].title, subtitle: list[i].subtitle, accent: list[i].accent, badge: list[i].badge, onTap: () => list[i].open(context))),
                      ),
                  ]);
                }),
                if (list.isEmpty) Padding(padding: const EdgeInsets.all(32), child: Center(child: Text('Nothing matches "$q".', style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)))),
                if (!Account.isDecoy && Account.session != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: OutlinedButton.icon(onPressed: () => Updater.checkAndPrompt(context, Account.session!, manual: true), icon: const Icon(Icons.system_update_alt), label: const Text('Check for updates')),
                  ),
                Padding(padding: const EdgeInsets.only(top: 18), child: Center(child: Text('Hush Beta $kVersion', style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant, letterSpacing: 1.2)))),
              ]),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _header(BuildContext context, ColorScheme cs, TextTheme tt) {
    final me = h.me;
    final accent = me.accent ?? cs.primary;
    return GlassBox(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(24), gradient: LinearGradient(colors: [accent.withOpacity(.2), cs.surfaceContainer]), border: Border.all(color: accent.withOpacity(.2))),
        child: Row(children: [
          ProfAvatar(name: me.name.isEmpty ? 'Me' : me.name, prof: me, size: 58),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              FxText(me.name.isEmpty ? 'Set up your profile' : me.name, prof: me, fallbackColor: cs.onSurface, style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () => showPresenceSheet(context, h),
                child: PresencePill(h.myPres.status == 3 ? Presence(3, 0, 'Invisible', 0) : Presence(h.myPres.status, h.myPres.kind, h.myPres.text, h.myPres.since)),
              ),
            ]),
          ),
          IconButton.filledTonal(tooltip: 'Set status', onPressed: () => showPresenceSheet(context, h), icon: const Icon(Icons.edit_outlined)),
        ]),
      ),
    );
  }
}
