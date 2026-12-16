import 'dart:io';

import 'package:flutter/material.dart';

import 'account.dart';
import 'core.dart';
import 'profile.dart';
import 'skin_page.dart';
import 'theme.dart';
import 'themes_page.dart';
import 'wallpaper.dart';
import 'widgets.dart';

/// Launcher icons (Android). Same keys as assets/icons/icons.txt.
const appIcons = [
  ('default', 'Classic'),
  ('midnight', 'Midnight'),
  ('gold', 'Gold'),
  ('rose', 'Rose'),
  ('ocean', 'Ocean'),
  ('forest', 'Forest'),
  ('violet', 'Violet'),
  ('light', 'Light'),
];

/// Corner radius of a chat bubble for the chosen shape.
double bubbleRadius() => const [20.0, 12.0, 4.0][Account.bubbleShape.clamp(0, 2)];

/// One place for everything about how Hush looks on this device.
class LookPage extends StatefulWidget {
  const LookPage({super.key});
  @override
  State<LookPage> createState() => _LookPageState();
}

class _LookPageState extends State<LookPage> {
  Future<void> _set(String k, Object v) async {
    await Account.setLook(k, v);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    Widget head(String t) => Padding(padding: const EdgeInsets.fromLTRB(4, 24, 4, 10), child: Text(t, style: tt.titleSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)));
    final cur = Account.theme.value;
    void go(Widget w) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => w)).then((_) {
          if (mounted) setState(() {});
        });
    final wallApp = Walls.app(), wallChats = Walls.scope('chats');
    return Scaffold(
      appBar: AppBar(title: const Text('Customize')),
      body: Stack(children: [
        const HushBackdrop(),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 40), children: [
              head('Theme'),
              Reveal(
                child: Card(
                  child: Column(children: [
                    ListTile(leading: CircleAvatar(backgroundColor: cur.seed, radius: 14), title: const Text('App themes'), subtitle: Text('${cur.name}. Classic, frosted glass and liquid glass'), trailing: const Icon(Icons.chevron_right), onTap: () => go(const ThemesPage())),
                    ListTile(leading: const Icon(Icons.auto_fix_high), title: const Text('Customize everything'), subtitle: const Text('Colours, shapes, bars, tabs, layout, logo, bubble wallpapers'), trailing: const Icon(Icons.chevron_right), onTap: () => go(const SkinPage())),
                    ListTile(leading: const Icon(Icons.tune), title: const Text('Make your own theme'), subtitle: const Text('Colour, light or dark, glass, roundness, font'), trailing: const Icon(Icons.chevron_right), onTap: () => go(const ThemeBuilderPage())),
                  ]),
                ),
              ),
              head('Wallpapers'),
              Reveal(
                delay: 50,
                child: Card(
                  child: Column(children: [
                    ListTile(leading: const Icon(Icons.wallpaper_outlined), title: const Text('App wallpaper'), subtitle: Text(wallApp.active ? 'On' : 'Off'), trailing: const Icon(Icons.chevron_right), onTap: () => go(const WallpaperPage(scope: 'app', title: 'App wallpaper'))),
                    ListTile(leading: const Icon(Icons.chat_outlined), title: const Text('Wallpaper for all chats'), subtitle: Text(wallChats.active ? 'On. A single chat can use its own' : 'Off. Open a chat menu to set one for just that chat'), trailing: const Icon(Icons.chevron_right), onTap: () => go(const WallpaperPage(scope: 'chats', title: 'Chat wallpaper'))),
                  ]),
                ),
              ),
              head('Text and chats'),
              Reveal(
                delay: 100,
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Text size', style: tt.titleSmall),
                      Slider(value: Account.textScale, min: .8, max: 1.4, divisions: 12, label: '${(Account.textScale * 100).round()}%', onChanged: (v) => _set('textScale', v)),
                      const SizedBox(height: 6),
                      Text('Message bubbles', style: tt.titleSmall),
                      const SizedBox(height: 8),
                      SegmentedButton<int>(
                        segments: const [ButtonSegment(value: 0, label: Text('Round')), ButtonSegment(value: 1, label: Text('Soft')), ButtonSegment(value: 2, label: Text('Square'))],
                        selected: {Account.bubbleShape.clamp(0, 2)},
                        onSelectionChanged: (s) => _set('bubble', s.first),
                      ),
                      const SizedBox(height: 16),
                      Text('Your bubble colour', style: tt.titleSmall),
                      const SizedBox(height: 8),
                      Wrap(spacing: 10, runSpacing: 10, children: [
                        for (final c in [0, ...pColors])
                          GestureDetector(
                            onTap: () => _set('myBubble', c),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(shape: BoxShape.circle, color: c == 0 ? cs.primary : Color(c), border: Border.all(color: Account.myBubble == c ? cs.onSurface : Colors.transparent, width: 2.5)),
                              child: c == 0 ? Icon(Icons.auto_awesome, size: 16, color: cs.onPrimary) : null,
                            ),
                          ),
                      ]),
                    ]),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Card(
                child: Column(children: [
                  SwitchListTile(secondary: const Icon(Icons.schedule), title: const Text('Show message times'), value: Account.showTimes, onChanged: (v) => _set('showTime', v)),
                  if (Account.desktop) SwitchListTile(secondary: const Icon(Icons.keyboard_return), title: const Text('Enter sends'), subtitle: const Text('Shift+Enter makes a new line'), value: Account.enterSends, onChanged: (v) => _set('enterSends', v)),
                  SwitchListTile(secondary: const Icon(Icons.animation), title: const Text('Reduce motion'), subtitle: const Text('Fewer animations. Saves battery'), value: Account.reduceMotion, onChanged: (v) => _set('reduceMotion', v)),
                ]),
              ),
              head('App icon'),
              Reveal(
                delay: 150,
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Wrap(spacing: 12, runSpacing: 12, children: [
                        for (final i in appIcons)
                          GestureDetector(
                            onTap: () async {
                              final e = await Account.setAppIcon(i.$1);
                              if (!mounted) return;
                              if (e != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e)));
                              setState(() {});
                            },
                            child: Column(children: [
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                padding: const EdgeInsets.all(3),
                                decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: Account.appIcon == i.$1 ? cs.primary : Colors.transparent, width: 2.5), boxShadow: Account.appIcon == i.$1 ? glow(cs.primary, blur: 14, a: .4) : null),
                                child: ClipRRect(borderRadius: BorderRadius.circular(16), child: Image.asset('assets/icons/ic_${i.$1}.png', width: 56, height: 56)),
                              ),
                              const SizedBox(height: 4),
                              Text(i.$2, style: tt.labelSmall),
                            ]),
                          ),
                      ]),
                      const SizedBox(height: 10),
                      Text(Platform.isAndroid ? 'Your launcher may take a moment to show the new icon.' : 'Changing the icon only works on Android. Windows and Linux use the Hush icon.', style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                    ]),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Build a theme of your own and see it at once.
class ThemeBuilderPage extends StatefulWidget {
  const ThemeBuilderPage({super.key});
  @override
  State<ThemeBuilderPage> createState() => _ThemeBuilderPageState();
}

class _ThemeBuilderPageState extends State<ThemeBuilderPage> {
  late HushTheme _t = Account.customTheme();
  final _hex = TextEditingController();

  @override
  void initState() {
    super.initState();
    _hex.text = _hexOf(_t.seed);
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  String _hexOf(Color c) => (c.value & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

  Future<void> _apply({Color? seed, bool? dark, bool? amoled, GlassKind? glass, double? radius, String? font, bool clearFont = false}) async {
    final g = glass ?? _t.glass;
    final next = HushTheme('custom', 'Your theme', seed ?? _t.seed, (dark ?? _t.dark) ? Brightness.dark : Brightness.light, amoled: (dark ?? _t.dark) ? (amoled ?? _t.amoled) : false, glass: g, group: g == GlassKind.none ? 'Classic' : (g == GlassKind.frosted ? 'Frosted glass' : 'Liquid glass'), radius: radius ?? _t.radius, font: clearFont ? null : (font ?? _t.font));
    setState(() => _t = next);
    await Account.saveCustomTheme(seed: next.seed.value, dark: next.dark, amoled: next.amoled, glass: next.glass.index, radius: next.radius, font: next.font);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    Widget head(String t) => Padding(padding: const EdgeInsets.fromLTRB(4, 20, 4, 8), child: Text(t, style: tt.titleSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)));
    final hsv = HSVColor.fromColor(_t.seed);
    final mode = !_t.dark ? 'light' : (_t.amoled ? 'amoled' : 'dark');
    return Scaffold(
      appBar: AppBar(title: const Text('Make your own theme')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 40), children: [
            Reveal(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: Theme(
                  data: _t.build(),
                  child: Builder(builder: (ctx) {
                    final c = Theme.of(ctx).colorScheme;
                    return Container(
                      color: c.surface,
                      padding: const EdgeInsets.all(16),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [CircleAvatar(backgroundColor: c.primary, radius: 16, child: Icon(Icons.person, size: 18, color: c.onPrimary)), const SizedBox(width: 10), Text('Preview', style: TextStyle(color: c.onSurface, fontWeight: FontWeight.w700, fontSize: 16))]),
                        const SizedBox(height: 14),
                        Align(alignment: Alignment.centerLeft, child: Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10), decoration: BoxDecoration(color: c.surfaceContainerHigh, borderRadius: BorderRadius.circular(18)), child: Text('Hello! This is a message.', style: TextStyle(color: c.onSurface)))),
                        const SizedBox(height: 8),
                        Align(alignment: Alignment.centerRight, child: Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10), decoration: BoxDecoration(color: c.primaryContainer, borderRadius: BorderRadius.circular(18), boxShadow: glow(c.primary, blur: 14, a: .25)), child: Text('Looks good.', style: TextStyle(color: c.onPrimaryContainer)))),
                        const SizedBox(height: 14),
                        Row(children: [
                          FilledButton(onPressed: () {}, child: const Text('Button')),
                          const SizedBox(width: 10),
                          Expanded(child: TextField(enabled: false, decoration: InputDecoration(hintText: 'Type here'))),
                        ]),
                      ]),
                    );
                  }),
                ),
              ),
            ),
            head('Mode'),
            SegmentedButton<String>(
              segments: const [ButtonSegment(value: 'dark', label: Text('Dark')), ButtonSegment(value: 'amoled', label: Text('Black')), ButtonSegment(value: 'light', label: Text('Light'))],
              selected: {mode},
              onSelectionChanged: (s) => _apply(dark: s.first != 'light', amoled: s.first == 'amoled'),
            ),
            head('Surface'),
            SegmentedButton<GlassKind>(
              segments: const [ButtonSegment(value: GlassKind.none, label: Text('Solid')), ButtonSegment(value: GlassKind.frosted, label: Text('Frosted')), ButtonSegment(value: GlassKind.liquid, label: Text('Liquid'))],
              selected: {_t.glass},
              onSelectionChanged: (s) => _apply(glass: s.first),
            ),
            head('Accent colour'),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (final c in pColors)
                GestureDetector(
                  onTap: () {
                    _hex.text = _hexOf(Color(c));
                    _apply(seed: Color(c));
                  },
                  child: Container(width: 38, height: 38, decoration: BoxDecoration(shape: BoxShape.circle, color: Color(c), border: Border.all(color: _t.seed.value == c ? cs.onSurface : Colors.transparent, width: 2.5))),
                ),
            ]),
            const SizedBox(height: 12),
            Text('Shade', style: tt.labelMedium),
            Slider(
              value: hsv.hue,
              max: 360,
              onChanged: (v) => setState(() => _t = HushTheme('custom', 'Your theme', hsv.withHue(v).toColor(), _t.brightness, amoled: _t.amoled, glass: _t.glass, group: _t.group, radius: _t.radius, font: _t.font)),
              onChangeEnd: (v) {
                final col = hsv.withHue(v).toColor();
                _hex.text = _hexOf(col);
                _apply(seed: col);
              },
            ),
            TextField(
              controller: _hex,
              maxLength: 6,
              decoration: const InputDecoration(labelText: 'Or type a colour (hex)', prefixText: '#', counterText: ''),
              onSubmitted: (v) {
                final n = int.tryParse(v.trim().replaceAll('#', ''), radix: 16);
                if (n != null && v.trim().replaceAll('#', '').length == 6) _apply(seed: Color(0xFF000000 | n));
              },
            ),
            head('Roundness'),
            Slider(value: _t.radius, min: 4, max: 28, divisions: 12, label: _t.radius.round().toString(), onChanged: (v) => setState(() => _t = HushTheme('custom', 'Your theme', _t.seed, _t.brightness, amoled: _t.amoled, glass: _t.glass, group: _t.group, radius: v, font: _t.font)), onChangeEnd: (v) => _apply(radius: v)),
            head('Font'),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final f in pFonts)
                ChoiceChip(label: Text(f.name, style: TextStyle(fontFamily: f.family)), selected: _t.font == f.family, onSelected: (_) => f.family == null ? _apply(clearFont: true) : _apply(font: f.family)),
            ]),
            const SizedBox(height: 18),
            Text('Saved as you go, and in use right away.', style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        ),
      ),
    );
  }
}
