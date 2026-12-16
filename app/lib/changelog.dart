import 'package:flutter/material.dart';

import 'version.dart';
import 'widgets.dart';

class Release {
  const Release(this.version, this.date, this.title, this.items);
  final String version, date, title;
  final List<String> items;
}

/// Newest first.
const releases = <Release>[
  Release('0.7.0', 'Dec 2026', 'Markdown, replies, link cards, communities and full customization', [
    'A real writer: Discord-style markdown with a formatting bar and live preview, plus @mentions in every kind of chat',
    'Reply (swipe or hold), copy, forward to any chat, pin, and delete your own messages, or others\' when you have the right in that chat or group',
    'Link cards: a GitHub repository, a video or any page shows a card built through Tor by the sender. You only touch the site if you tap to load the picture',
    'Communities: join a server someone hosts, with categories, text, announcement and forum channels, roles, join questions, moderation, scheduled messages and a screenshot blocker option',
    'Customize everything: colours, shapes, bars, tabs, layout, your own logo, wallpapers inside chat bubbles, quick looks and shareable looks',
    'GIPHY replaces Tenor for GIF search, still through Tor with your own key',
    'The screenshot blocker is more reliable on Android and Windows, and on Linux the chat now hides when you switch away and says it cannot be blocked',
    'Friends show with their real names instead of a short code once you are friends',
    'The app lock no longer asks every time you leave. It is off by default; turn it on in Settings',
    'You stay signed in: Hush opens straight into your chats. The sign-in is kept in your device\'s secure storage and removed when you sign out. You can turn this off in Settings',
    'Chat bubbles fit their text instead of all being full width, and the message box is smaller, with attach, GIF and formatting in one + menu',
  ]),
  Release('0.6.5', 'Dec 2026', 'Sync, status, GIFs and smoother menus', [
    'Use one account on two devices with no server: pair with a one-time code over Tor. Contacts, groups, profile, settings and chats stay in step; one device is main, the other takes over with one tap',
    'What are you up to? Set Online, Away, Busy or Invisible and an activity (Playing, Listening, Working…) with a timer. Friends see it live, straight from you. You show as Away when you leave the app',
    'Notifications on Windows, Linux and Android, raised on the device with no push service. Hide the text, and choose sound and vibration for each chat',
    'Mute any chat, group or friend for 15 minutes, 8 hours, a week or until you turn it back on. Hold a chat in the list to mute it',
    'Group pictures, still or animated. Owners and admins set them; members get them straight from the admin',
    'Send GIFs: keep your own GIF library, and search Tenor through Tor with your own key',
    'The same notice repeated in a row now shows once with a count, like “×3”',
    '16 more animated avatar decorations (45 in all), and 14 one-tap profile presets that set colours, font, effect and decoration together',
    'Fixed: some decorations, fonts and effects did not save past a low number',
    'Settings is now a search-and-cards hub with its own pages for notifications, devices, privacy and network',
    'Pages, sheets, menus and dialogs now glide in with softer, smoother motion',
    'Android: a one-time prompt to turn off battery optimisation, so messages keep arriving',
    'Fixed two build errors from 0.6.0',
  ]),
  Release('0.6.0', 'Dec 2026', 'Groups, people and a lot of looks', [
    'Avatar decorations fixed. Custom uploads are gone (GIFs cannot be see-through); there are now 28 built-in animated ones, from fire and lightning to bunny ears and a laurel wreath',
    'A video effect now plays once over your whole profile card, then fades away. Tap the card to see it again',
    'Unfriend, block or ignore anyone. Blocked and ignored people are listed in Settings',
    'Leave a group chat any time. Owners hand the group to someone else first',
    'Group chats now have an owner, admins and a group profile (name, about, colour, icon)',
    'Owners and admins can kick, ban and timeout members. Owners can make admins and hand over the group',
    'Screenshot blocker: the owner can switch it on for the whole group (Android and Windows)',
    'Scheduled messages in group chats: hold the send button, or use the chat menu',
    'Pictures, videos and sounds from friends and group members open right in the chat. No accept step. Pictures you send have their location data removed',
    'Your backup copy refreshes every 30 seconds when something changed',
    'App wallpaper, wallpaper for all chats, and a wallpaper for each chat',
    'Make your own theme: colour, light, dark or black, solid, frosted or liquid, roundness and font',
    'Custom app icons (Android), text size, bubble shape and colour, reduce motion',
    '14 more name fonts and 8 more name effects, 20 and 13 in total',
    'You now choose your name when you sign up, and are asked for one if your account has none',
    'Communities (servers with channels and roles) are coming in 0.7',
  ]),
  Release('0.5.8', 'Dec 2026', 'Decorations fixed', [
    'Your own decoration must have a transparent background; solid ones are refused with a clear message instead of covering your picture',
    'Built-in decorations no longer use blur filters, so they draw the same on every phone',
    'Upload errors for pictures and videos now show in the profile editor',
  ]),
  Release('0.5.7', 'Dec 2026', 'Tor start fix', [
    'Fixes "Tor could not start: unable to determine HOME directory" on Android',
    'Welcome and error messages no longer mention the removed /help command',
  ]),
  Release('0.5.6', 'Dec 2026', 'Fixes', [
    'Tor now starts on Android: it was quitting at once because of a folder permission check',
    'Fixes friends not being able to connect: invites now wait for your Tor address, and cannot be copied before it exists',
    'Tor status is shown on the home card, with the reason and a Try again button if it fails',
    'App lock now locks the moment you leave the app (it used to wait a minute) and stays locked when you come back',
    'Picking a file or using your fingerprint no longer locks the app',
    'Chat notices no longer repeat over and over',
    'Hush is now released under the GNU General Public License v3',
  ]),
  Release('0.5.0', 'Dec 2026', 'Make it yours', [
    'Avatar decorations: nine animated built-in ones, or upload your own transparent image',
    'Profile wallpapers, full profile themes with two colours, and three card styles',
    'Frosted glass and liquid glass app themes, each in dark and light',
    'A dedicated Themes panel with live previews',
    'Update check on every start, with a pop-up and release notes, sent over Tor',
    'This changelog',
    'The "/" popup now lists plain quick actions. Typed commands are gone from the app',
    'Removed the terminal client; Hush is now a graphical app only',
  ]),
  Release('0.4.0', 'Dec 2026', 'A new look', [
    'Bottom tabs on phones, side rail and profile panel on desktop',
    'Home card with Tor and address status, friends strip, chat search',
    'Friends tab, banner-tinted chat header, day dividers',
    'Command popup that springs up as you type "/"',
    'New logo',
  ]),
  Release('0.3.0', 'Dec 2026', 'Friends and backups', [
    'Friend requests with a profile preview before you send one',
    'Onion address created at once, so invites work right away',
    'Encrypted backup file and restore on a new device',
    'Friends learn your new address after a reinstall',
    'Strangers can only send a friend request, nothing else',
  ]),
  Release('0.2.0', 'Dec 2026', 'Profiles and privacy', [
    'Profiles with picture, banner, video effect, colour, font and name effect',
    'Encrypted chat history with auto-delete timers',
    'App lock with its own password',
    'Stays connected in the background on Android',
    'PIN and duress code bound to the device',
  ]),
  Release('0.1.0', 'Nov 2026', 'First release', [
    'Direct, group and relay chats over Tor',
    'End-to-end encryption with an encrypted vault',
    'Email and password sign-in, key file, PIN and biometrics',
    'Eight themes',
  ]),
];

class ChangelogPage extends StatelessWidget {
  const ChangelogPage({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Changelog')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
            for (var i = 0; i < releases.length; i++)
              Reveal(
                delay: i * 60,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                            decoration: BoxDecoration(color: cs.primary.withOpacity(.14), borderRadius: BorderRadius.circular(20), border: Border.all(color: cs.primary.withOpacity(.4))),
                            child: Text('v${releases[i].version}', style: tt.labelMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
                          ),
                          if (releases[i].version == kVersion) ...[
                            const SizedBox(width: 8),
                            Text('you are here', style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                          ],
                          const Spacer(),
                          Text(releases[i].date, style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                        ]),
                        const SizedBox(height: 10),
                        Text(releases[i].title, style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 8),
                        for (final it in releases[i].items)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 5),
                            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Padding(padding: const EdgeInsets.only(top: 7, right: 10), child: Container(width: 5, height: 5, decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle))),
                              Expanded(child: Text(it, style: tt.bodyMedium)),
                            ]),
                          ),
                      ]),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
