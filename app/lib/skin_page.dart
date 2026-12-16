import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'account.dart';
import 'home.dart';
import 'people.dart';
import 'profile.dart' show pColors;
import 'skin.dart';
import 'wallpaper.dart';
import 'widgets.dart';

/// Settings a shared look may carry. Anything else (and the logo file) is dropped on import.
const _numKeys = {'radius', 'cardR', 'sheetR', 'border', 'density', 'glowK', 'iconScale', 'navStyle', 'navLabels', 'barA', 'barH', 'sideW', 'msgGap', 'bwA', 'cPrimary', 'cSecondary', 'cSurface', 'cCard', 'cText', 'cBubIn', 'cBubInT', 'cBubOutT'};
const _boolKeys = {'clearHead', 'showStatus', 'showStrip', 'showSearch', 'sidePanel', 'bAttach', 'bGif', 'bWriter', 'dmAv', 'bBorder'};
const _strKeys = {'appName', 'tabOrder', 'tabHide', 'startTab', 'tabLabel_chats', 'tabLabel_friends', 'tabLabel_you'};
const _tabIconKeys = {'tabIcon_chats', 'tabIcon_friends', 'tabIcon_you'};

/// Keep only known keys with the right type and sane size. Used for imports.
Map<String, dynamic> cleanLook(Object? raw) {
  final out = <String, dynamic>{};
  if (raw is! Map) return out;
  raw.forEach((k, v) {
    if (k is! String) return;
    if ((_numKeys.contains(k) || _tabIconKeys.contains(k)) && v is num && v.isFinite) {
      out[k] = v;
    } else if (_boolKeys.contains(k) && v is bool) {
      out[k] = v;
    } else if (_strKeys.contains(k) && v is String && v.length <= 200) {
      out[k] = v.replaceAll(RegExp(r'[\u0000-\u001f\u007f‪-‮⁦-⁩]'), '');
    }
  });
  return out;
}

const _presets = <(String, IconData, Map<String, dynamic>)>[
  ('Midnight neon', Icons.nightlight_outlined, {'cPrimary': 0xFF7C4DFF, 'cSecondary': 0xFF18FFFF, 'cSurface': 0xFF0B0B16, 'cCard': 0xFF151528, 'glowK': 1.5, 'radius': 22.0}),
  ('Soft paper', Icons.description_outlined, {'cPrimary': 0xFF6D5D4B, 'cSecondary': 0xFFB08968, 'cSurface': 0xFFF6F1E9, 'cCard': 0xFFECE4D6, 'cText': 0xFF2B2620, 'glowK': 0.2, 'radius': 14.0}),
  ('Terminal', Icons.terminal, {'cPrimary': 0xFF33FF66, 'cSecondary': 0xFF00B140, 'cSurface': 0xFF050805, 'cCard': 0xFF0C140C, 'glowK': 1.2, 'radius': 4.0, 'border': 1.0}),
  ('Rose glass', Icons.favorite_border, {'cPrimary': 0xFFFF6B9D, 'cSecondary': 0xFFC44DFF, 'cSurface': 0xFF1A0F17, 'cCard': 0xFF2A1825, 'glowK': 1.4, 'radius': 28.0}),
  ('Compact pro', Icons.view_compact_outlined, {'density': 0, 'radius': 8.0, 'cardR': 10.0, 'glowK': 0.4, 'msgGap': 0.0, 'navLabels': 1}),
  ('Roomy and round', Icons.bubble_chart_outlined, {'density': 2, 'radius': 32.0, 'cardR': 36.0, 'msgGap': 2.0, 'glowK': 1.0}),
];

/// Pick a colour: swatches, a hex box, or back to the theme's own. Returns null if cancelled, 0 to reset.
Future<int?> pickLookColor(BuildContext context, int? current) {
  const extra = [0xFF000000, 0xFF1E1E2E, 0xFF37474F, 0xFF795548, 0xFFFFFFFF, 0xFFFF1744, 0xFF00E676, 0xFF2979FF];
  final hex = TextEditingController(text: current == null ? '' : (current & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase());
  return showDialog<int>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Pick a colour'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final c in [...pColors, ...extra])
                GestureDetector(onTap: () => Navigator.pop(ctx, c), child: Container(width: 38, height: 38, decoration: BoxDecoration(color: Color(c), shape: BoxShape.circle, border: Border.all(color: Colors.white30)))),
            ]),
            const SizedBox(height: 14),
            TextField(controller: hex, maxLength: 6, decoration: const InputDecoration(prefixText: '#', labelText: 'Hex colour, like FF7A59'), onSubmitted: (v) {
              final n = int.tryParse(v.trim(), radix: 16);
              if (n != null && v.trim().length == 6) Navigator.pop(ctx, 0xFF000000 | n);
            }),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, 0), child: const Text('Use the theme\'s')),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final n = int.tryParse(hex.text.trim(), radix: 16);
            if (n != null && hex.text.trim().length == 6) Navigator.pop(ctx, 0xFF000000 | n);
          },
          child: const Text('Use'),
        ),
      ],
    ),
  );
}

class SkinPage extends StatefulWidget {
  const SkinPage({super.key});
  @override
  State<SkinPage> createState() => _SkinPageState();
}

class _SkinPageState extends State<SkinPage> {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Account.look,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Customize everything'), actions: [
          IconButton(tooltip: 'Share or import a look', icon: const Icon(Icons.ios_share), onPressed: _share),
        ]),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 48), children: [
              _head('Quick looks'),
              SizedBox(
                height: 92,
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  for (final pr in _presets)
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () async {
                          await Skin.replaceAll({...Skin.all(), ...pr.$3});
                          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${pr.$1} applied')));
                        },
                        child: Container(
                          width: 112,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(18), border: Border.all(color: Color((pr.$3['cPrimary'] as int?) ?? cs.primary.value).withOpacity(.6)), boxShadow: glow(Color((pr.$3['cPrimary'] as int?) ?? cs.primary.value), blur: 12, a: .18)),
                          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(pr.$2, color: Color((pr.$3['cPrimary'] as int?) ?? cs.primary.value)), const SizedBox(height: 6), Text(pr.$1, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))]),
                        ),
                      ),
                    ),
                ]),
              ),
              _head('Colours'),
              _card([
                _ColorRow('Main colour', 'cPrimary'),
                _ColorRow('Second colour', 'cSecondary'),
                _ColorRow('Background', 'cSurface'),
                _ColorRow('Cards and bars', 'cCard'),
                _ColorRow('Text', 'cText'),
              ]),
              _head('Shape and feel'),
              _card([
                _Slide('Roundness', 'radius', -1, 40, -1, auto: true),
                _Slide('Card roundness', 'cardR', -1, 40, -1, auto: true),
                _Slide('Sheet and dialog roundness', 'sheetR', -1, 44, -1, auto: true),
                _Slide('Outline thickness', 'border', 0, 3, 0),
                _Slide('Glow strength', 'glowK', 0, 2, 1),
                _Slide('Icon size', 'iconScale', .8, 1.5, 1),
                const _Seg('Spacing', 'density', ['Compact', 'Normal', 'Roomy'], 1),
              ]),
              _head('Bars and navigation'),
              _card([
                const _Seg('Navigation', 'navStyle', ['By screen', 'Bottom', 'Side'], 0),
                const _Seg('Tab names', 'navLabels', ['Always', 'Selected', 'Never'], 0),
                _Slide('Bar see-through', 'barA', .2, 1, .96),
                _Slide('Bottom bar height', 'barH', 52, 100, 72),
                _Slide('Side panel width (desktop)', 'sideW', 280, 460, 350),
                const _Sw('Transparent header on chat list', 'clearHead', false),
                const _Sw('Show the profile panel on wide screens', 'sidePanel', true),
              ]),
              _head('Tabs'),
              _TabEditor(),
              _head('Home screen'),
              _card([
                const _Sw('Connection status card', 'showStatus', true),
                const _Sw('Friends strip', 'showStrip', true),
                const _Sw('Search box', 'showSearch', true),
                const _Sw('Avatars in direct messages', 'dmAv', false),
              ]),
              _head('Chat'),
              _card([
                const _Sw('Attach button', 'bAttach', true),
                const _Sw('GIF button', 'bGif', true),
                const _Sw('Formatting button', 'bWriter', true),
                _Slide('Space between messages', 'msgGap', 0, 3, 1),
                _ColorRow('Their bubble', 'cBubIn'),
                _ColorRow('Their text', 'cBubInT'),
                _ColorRow('Your text', 'cBubOutT'),
                const _Sw('Outline on bubbles', 'bBorder', false),
              ]),
              _head('Bubble wallpapers'),
              _card([
                ListTile(leading: const Icon(Icons.send_outlined), title: const Text('Your bubbles'), subtitle: const Text('A picture, GIF or video inside the bubbles you send'), trailing: const Icon(Icons.chevron_right), onTap: () => _go(const WallpaperPage(scope: 'bm', title: 'Your bubble wallpaper'))),
                ListTile(leading: const Icon(Icons.inbox_outlined), title: const Text('Their bubbles'), subtitle: const Text('The same for bubbles you receive'), trailing: const Icon(Icons.chevron_right), onTap: () => _go(const WallpaperPage(scope: 'bi', title: 'Incoming bubble wallpaper'))),
                _Slide('How strong the wallpaper is', 'bwA', .05, 1, .55),
              ]),
              _head('Name and logo'),
              _card([
                ListTile(
                  leading: GlowLogo(size: 34),
                  title: const Text('App logo'),
                  subtitle: Text(Skin.logoPath == null ? 'Hush logo' : 'Your picture'),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (Skin.logoPath != null) IconButton(tooltip: 'Back to the Hush logo', icon: const Icon(Icons.restore), onPressed: () => Skin.set('logo', null)),
                    const Icon(Icons.chevron_right),
                  ]),
                  onTap: _logo,
                ),
                ListTile(
                  leading: const Icon(Icons.title),
                  title: const Text('App name on the home screen'),
                  subtitle: Text(Skin.appName),
                  onTap: () async {
                    final r = await askFields(context, 'App name', ['Name (empty for Hush)'], ok: 'Save', initial: [Skin.appName == 'Hush' ? '' : Skin.appName]);
                    if (r != null) await Skin.set('appName', r[0].trim().isEmpty ? null : (r[0].trim().length > 20 ? r[0].trim().substring(0, 20) : r[0].trim()));
                  },
                ),
              ]),
              const SizedBox(height: 22),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: cs.error, minimumSize: const Size.fromHeight(48)),
                onPressed: () async {
                  if (await confirm(context, 'Reset the whole look?', 'Colours, shapes, tabs and layout go back to the theme\'s defaults. Your wallpapers and chats are not touched.', ok: 'Reset', danger: true)) await Skin.reset();
                },
                icon: const Icon(Icons.restart_alt),
                label: const Text('Reset to the theme\'s look'),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _head(String t) => Padding(padding: const EdgeInsets.fromLTRB(4, 22, 4, 8), child: Text(t.toUpperCase(), style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Theme.of(context).colorScheme.primary, letterSpacing: 1.2, fontWeight: FontWeight.w700)));

  Widget _card(List<Widget> c) => Reveal(child: Card(child: Column(children: c)));

  void _go(Widget w) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));

  Future<void> _logo() async {
    final r = await Account.away(() => FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['png', 'jpg', 'jpeg', 'webp']));
    if (r.isEmpty) return;
    final src = r.single.path;
    if (src == null) return;
    if (File(src).lengthSync() > 1024 * 1024) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Pick a picture under 1 MB.')));
      return;
    }
    // only a real image: check the first bytes
    final head = await File(src).openRead(0, 12).fold<List<int>>([], (a, b) => a..addAll(b));
    final png = head.length > 4 && head[0] == 0x89 && head[1] == 0x50 && head[2] == 0x4E && head[3] == 0x47;
    final jpg = head.length > 3 && head[0] == 0xFF && head[1] == 0xD8 && head[2] == 0xFF;
    final webp = head.length >= 12 && String.fromCharCodes(head.sublist(0, 4)) == 'RIFF' && String.fromCharCodes(head.sublist(8, 12)) == 'WEBP';
    if (!png && !jpg && !webp) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('That is not a PNG, JPG or WebP picture.')));
      return;
    }
    final dst = p.join(Account.home, 'skin_logo_${DateTime.now().millisecondsSinceEpoch}.${png ? 'png' : (jpg ? 'jpg' : 'webp')}');
    await File(src).copy(dst);
    final old = Skin.logoPath;
    await Skin.set('logo', dst);
    if (old != null && old != dst && p.dirname(old) == Account.home) {
      try {
        await File(old).delete();
      } catch (_) {}
    }
  }

  Future<void> _share() async {
    await showHushSheet<void>(context, (ctx) {
      return SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.copy_rounded),
            title: const Text('Copy my look'),
            subtitle: const Text('Colours, shapes and layout as text you can send to someone'),
            onTap: () async {
              Navigator.pop(ctx);
              await Clipboard.setData(ClipboardData(text: 'hushlook:${base64Url.encode(utf8.encode(jsonEncode(cleanLook(Skin.all()))))}'));
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Look copied')));
            },
          ),
          ListTile(
            leading: const Icon(Icons.paste),
            title: const Text('Use a look someone sent me'),
            subtitle: const Text('Paste text that starts with hushlook:'),
            onTap: () async {
              Navigator.pop(ctx);
              final r = await askFields(context, 'Use a look', ['Pasted look'], ok: 'Apply', paste: 0);
              if (r == null) return;
              try {
                final t = r[0].trim();
                if (!t.startsWith('hushlook:') || t.length > 20000) throw const FormatException();
                final j = cleanLook(jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(t.substring(9))))));
                if (j.isEmpty) throw const FormatException();
                await Skin.replaceAll({...j, if (Skin.logoPath != null) 'logo': Skin.logoPath});
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Look applied')));
              } catch (_) {
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('That is not a valid look.')));
              }
            },
          ),
        ]),
      );
    });
  }
}

// ---------------------------------------------------------------- reusable controls (all read and write [Skin])

class _ColorRow extends StatelessWidget {
  const _ColorRow(this.label, this.k);
  final String label, k;
  @override
  Widget build(BuildContext context) {
    final c = Skin.color(k);
    return ListTile(
      title: Text(label),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 28, height: 28, decoration: BoxDecoration(color: c, shape: BoxShape.circle, border: Border.all(color: Colors.white38)), child: c == null ? const Icon(Icons.auto_awesome, size: 14) : null),
        if (c != null) IconButton(tooltip: 'Use the theme\'s', icon: const Icon(Icons.close, size: 18), onPressed: () => Skin.set(k, null)),
      ]),
      onTap: () async {
        final v = await pickLookColor(context, c?.value);
        if (v != null) await Skin.set(k, v == 0 ? null : v);
      },
    );
  }
}

class _Slide extends StatelessWidget {
  const _Slide(this.label, this.k, this.lo, this.hi, this.def, {this.auto = false});
  final String label, k;
  final double lo, hi, def;
  final bool auto;
  @override
  Widget build(BuildContext context) {
    final raw = Skin.all()[k];
    final v = ((raw as num?)?.toDouble() ?? def).clamp(lo, hi).toDouble();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 8, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(label)),
          Text(auto && v < 0 ? 'Theme' : v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          IconButton(visualDensity: VisualDensity.compact, tooltip: 'Reset', icon: const Icon(Icons.restart_alt, size: 18), onPressed: raw == null ? null : () => Skin.set(k, null)),
        ]),
        Slider(value: v, min: lo, max: hi, onChanged: (x) => Skin.set(k, double.parse(x.toStringAsFixed(2)))),
      ]),
    );
  }
}

class _Sw extends StatelessWidget {
  const _Sw(this.label, this.k, this.def);
  final String label, k;
  final bool def;
  @override
  Widget build(BuildContext context) => SwitchListTile(title: Text(label), value: Skin.all()[k] is bool ? Skin.all()[k] as bool : def, onChanged: (v) => Skin.set(k, v));
}

class _Seg extends StatelessWidget {
  const _Seg(this.label, this.k, this.names, this.def);
  final String label, k;
  final List<String> names;
  final int def;
  @override
  Widget build(BuildContext context) {
    final v = ((Skin.all()[k] as num?)?.toInt() ?? def).clamp(0, names.length - 1);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label),
        const SizedBox(height: 6),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<int>(showSelectedIcon: false, segments: [for (var i = 0; i < names.length; i++) ButtonSegment(value: i, label: Text(names[i], style: const TextStyle(fontSize: 12)))], selected: {v}, onSelectionChanged: (s) => Skin.set(k, s.first)),
        ),
      ]),
    );
  }
}

/// Reorder, rename, re-icon and hide the main tabs.
class _TabEditor extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final order = Skin.order;
    final shown = order.where(Skin.visible).length;
    return Reveal(
      child: Card(
        child: Column(children: [
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: true,
            onReorder: (a, b) {
              final l = [...order];
              if (b > a) b--;
              l.insert(b, l.removeAt(a));
              Skin.set('tabOrder', l.join(','));
            },
            children: [
              for (final id in order)
                ListTile(
                  key: ValueKey(id),
                  leading: Icon(skinIcons[Skin.iconIndex(id)].$3, color: Skin.visible(id) ? cs.primary : cs.outline),
                  title: Text(Skin.label(id), style: TextStyle(color: Skin.visible(id) ? null : cs.outline)),
                  subtitle: const Text('Tap to change name and icon'),
                  onTap: () => _edit(context, id),
                  trailing: Padding(
                    padding: const EdgeInsets.only(right: 28),
                    child: Switch(
                      value: Skin.visible(id),
                      onChanged: (v) {
                        if (!v && shown <= 1) return; // always keep one
                        final hide = {...Skin.all()['tabHide']?.toString().split(',') ?? <String>[]}..remove('');
                        v ? hide.remove(id) : hide.add(id);
                        Skin.set('tabHide', hide.isEmpty ? null : hide.join(','));
                      },
                    ),
                  ),
                ),
            ],
          ),
          const Divider(height: 1),
          ListTile(
            title: const Text('Open on'),
            trailing: DropdownButton<String>(
              value: Skin.tabs().any((t) => t.id == (Skin.all()['startTab'] ?? 'chats')) ? (Skin.all()['startTab'] as String? ?? 'chats') : Skin.tabs().first.id,
              underline: const SizedBox.shrink(),
              items: [for (final t in Skin.tabs()) DropdownMenuItem(value: t.id, child: Text(t.label))],
              onChanged: (v) => Skin.set('startTab', v),
            ),
          ),
        ]),
      ),
    );
  }

  Future<void> _edit(BuildContext context, String id) async {
    final name = TextEditingController(text: Skin.label(id));
    await showHushSheet<void>(context, (ctx) {
      return StatefulBuilder(
        builder: (ctx, set) => SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.of(ctx).viewInsets.bottom),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(controller: name, maxLength: 14, decoration: const InputDecoration(labelText: 'Name'), onChanged: (v) => Skin.set('tabLabel_$id', v.trim().isEmpty ? null : v.trim())),
              const SizedBox(height: 8),
              Text('Icon', style: Theme.of(ctx).textTheme.labelLarge),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (var i = 0; i < skinIcons.length; i++)
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      Skin.set('tabIcon_$id', i);
                      set(() {});
                    },
                    child: Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: Skin.iconIndex(id) == i ? Theme.of(ctx).colorScheme.primary : Colors.white24, width: Skin.iconIndex(id) == i ? 2 : 1)),
                      child: Icon(skinIcons[i].$3),
                    ),
                  ),
              ]),
            ]),
          ),
        ),
      );
    });
  }
}
