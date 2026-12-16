import 'dart:convert';

import 'package:flutter/material.dart';

import 'account.dart';

/// Everything about the app's looks that a person can change, kept in one saved note (`skin`).
/// Colours are ARGB numbers; a missing key means "use the theme". Nothing here touches security or chats.
class TabDef {
  const TabDef(this.id, this.label, this.icon, this.selected);
  final String id, label;
  final IconData icon, selected;
}

/// Icons a tab can use (outline, filled).
const skinIcons = <(String, IconData, IconData)>[
  ('Chat', Icons.chat_bubble_outline, Icons.chat_bubble),
  ('Forum', Icons.forum_outlined, Icons.forum),
  ('People', Icons.people_outline, Icons.people),
  ('Person', Icons.person_outline, Icons.person),
  ('Account', Icons.account_circle_outlined, Icons.account_circle),
  ('Home', Icons.home_outlined, Icons.home),
  ('Star', Icons.star_outline, Icons.star),
  ('Heart', Icons.favorite_border, Icons.favorite),
  ('Bolt', Icons.bolt_outlined, Icons.bolt),
  ('Shield', Icons.shield_outlined, Icons.shield),
  ('Lock', Icons.lock_outline, Icons.lock),
  ('Flame', Icons.local_fire_department_outlined, Icons.local_fire_department),
  ('Moon', Icons.dark_mode_outlined, Icons.dark_mode),
  ('Sun', Icons.wb_sunny_outlined, Icons.wb_sunny),
  ('Cloud', Icons.cloud_outlined, Icons.cloud),
  ('Rocket', Icons.rocket_launch_outlined, Icons.rocket_launch),
  ('Pets', Icons.pets_outlined, Icons.pets),
  ('Music', Icons.music_note_outlined, Icons.music_note),
  ('Game', Icons.sports_esports_outlined, Icons.sports_esports),
  ('Gift', Icons.card_giftcard_outlined, Icons.card_giftcard),
  ('Leaf', Icons.eco_outlined, Icons.eco),
  ('Diamond', Icons.diamond_outlined, Icons.diamond),
  ('Coffee', Icons.coffee_outlined, Icons.coffee),
  ('Palette', Icons.palette_outlined, Icons.palette),
];

const _defaultIcon = {'chats': 0, 'friends': 2, 'you': 4};
const _defaultLabel = {'chats': 'Chats', 'friends': 'Friends', 'you': 'You'};
const tabIds = ['chats', 'friends', 'you'];

class Skin {
  Skin._();

  static String _raw = '';
  static Map<String, dynamic> _cache = {};

  static Map<String, dynamic> get _m {
    String s;
    try {
      s = Account.prefs.getString('skin') ?? '';
    } catch (_) {
      return const {}; // not signed in yet
    }
    if (s != _raw) {
      _raw = s;
      try {
        final j = s.isEmpty ? null : jsonDecode(s);
        _cache = j is Map<String, dynamic> ? j : {};
      } catch (_) {
        _cache = {};
      }
    }
    return _cache;
  }

  /// A copy of all settings (for export).
  static Map<String, dynamic> all() => Map<String, dynamic>.from(_m);

  static Future<void> set(String k, Object? v) async {
    final m = all();
    if (v == null) {
      m.remove(k);
    } else {
      m[k] = v;
    }
    await Account.setLook('skin', jsonEncode(m));
  }

  static Future<void> replaceAll(Map<String, dynamic> m) => Account.setLook('skin', jsonEncode(m));
  static Future<void> reset() => Account.setLook('skin', '');

  // ---- typed access
  static double _d(String k, double def, double lo, double hi) => ((_m[k] as num?)?.toDouble() ?? def).clamp(lo, hi);
  static int _i(String k, int def, int lo, int hi) => ((_m[k] as num?)?.toInt() ?? def).clamp(lo, hi);
  static bool _b(String k, bool def) => _m[k] is bool ? _m[k] as bool : def;
  static String _s(String k, String def) => _m[k] is String ? _m[k] as String : def;
  static Color? color(String k) {
    final v = _m[k];
    return v is num ? Color(v.toInt() & 0xFFFFFFFF) : null;
  }

  // shape
  static double get radius => _d('radius', -1, -1, 40); // -1 = from the theme
  static double get cardRadius => _d('cardR', -1, -1, 40);
  static double get sheetRadius => _d('sheetR', -1, -1, 44);
  static double get border => _d('border', 0, 0, 3);
  static int get density => _i('density', 1, 0, 2); // 0 compact, 1 normal, 2 roomy
  static double get glowK => _d('glowK', 1, 0, 2);
  static double get iconScale => _d('iconScale', 1, .8, 1.5);

  // bars
  static int get navStyle => _i('navStyle', 0, 0, 2); // 0 by screen size, 1 bottom, 2 side
  static int get navLabels => _i('navLabels', 0, 0, 2); // 0 always, 1 selected, 2 never
  static double get barAlpha => _d('barA', .96, .2, 1);
  static double get barHeight => _d('barH', 72, 52, 100);
  static bool get clearHeader => _b('clearHead', false);

  // layout
  static bool get showStatus => _b('showStatus', true);
  static bool get showStrip => _b('showStrip', true);
  static bool get showSearch => _b('showSearch', true);
  static double get sideWidth => _d('sideW', 350, 280, 460);
  static bool get sidePanel => _b('sidePanel', true);
  static bool get btnAttach => _b('bAttach', true);
  static bool get btnGif => _b('bGif', true);
  static bool get btnWriter => _b('bWriter', true);
  static bool get avatarsInDm => _b('dmAv', false);
  static double get msgGap => _d('msgGap', 1, 0, 3); // 0 tight … 3 airy

  // text colours / chat
  static Color? get bubbleIn => color('cBubIn');
  static Color? get bubbleInText => color('cBubInT');
  static Color? get bubbleOutText => color('cBubOutT');
  static double get bubbleWallAlpha => _d('bwA', .55, .05, 1);
  static bool get bubbleBorder => _b('bBorder', false);

  // names and logo
  static String get appName => _s('appName', 'Hush').trim().isEmpty ? 'Hush' : _s('appName', 'Hush').trim();
  static String? get logoPath {
    final p = _m['logo'];
    return p is String && p.isNotEmpty ? p : null;
  }

  // tabs
  static List<String> get _order {
    final raw = _s('tabOrder', tabIds.join(',')).split(',').where(tabIds.contains).toList();
    for (final t in tabIds) {
      if (!raw.contains(t)) raw.add(t);
    }
    return raw.toSet().toList();
  }

  static List<String> get _hidden => _s('tabHide', '').split(',').where(tabIds.contains).toList();

  static String label(String id) {
    final v = _s('tabLabel_$id', '').trim();
    return v.isEmpty ? _defaultLabel[id]! : (v.length > 14 ? v.substring(0, 14) : v);
  }

  static int iconIndex(String id) => _i('tabIcon_$id', _defaultIcon[id]!, 0, skinIcons.length - 1);

  static List<String> get order => _order;
  static bool visible(String id) => !_hidden.contains(id);

  /// The tabs to show, in order. There is always at least one.
  static List<TabDef> tabs() {
    final hide = _hidden;
    var ids = _order.where((t) => !hide.contains(t)).toList();
    if (ids.isEmpty) ids = ['chats'];
    return [
      for (final id in ids)
        TabDef(id, label(id), skinIcons[iconIndex(id)].$2, skinIcons[iconIndex(id)].$3),
    ];
  }

  static int startIndex() {
    final ts = tabs();
    final i = ts.indexWhere((t) => t.id == _s('startTab', 'chats'));
    return i < 0 ? 0 : i;
  }

  // ---- applying to the theme
  static Color _on(Color bg) => ThemeData.estimateBrightnessForColor(bg) == Brightness.dark ? Colors.white : Colors.black;

  static ThemeData apply(ThemeData t) {
    final m = _m;
    if (m.isEmpty) return t;
    var cs = t.colorScheme;
    final pr = color('cPrimary'), se = color('cSecondary'), su = color('cSurface'), ca = color('cCard'), tx = color('cText');
    if (pr != null) cs = cs.copyWith(primary: pr, onPrimary: _on(pr), primaryContainer: Color.alphaBlend(pr.withOpacity(.28), cs.surface), onPrimaryContainer: _on(Color.alphaBlend(pr.withOpacity(.28), cs.surface)));
    if (se != null) cs = cs.copyWith(secondary: se, onSecondary: _on(se), secondaryContainer: Color.alphaBlend(se.withOpacity(.28), cs.surface));
    if (su != null) cs = cs.copyWith(surface: su, onSurface: tx ?? _on(su));
    if (ca != null) {
      cs = cs.copyWith(surfaceContainer: ca, surfaceContainerHigh: ca, surfaceContainerHighest: ca, surfaceContainerLow: ca);
    }
    if (tx != null) cs = cs.copyWith(onSurface: tx);

    final double r = radius, cr = cardRadius >= 0 ? cardRadius : (r >= 0 ? r + 6 : -1.0), sr = sheetRadius >= 0 ? sheetRadius : (r >= 0 ? r + 12 : -1.0);
    final bw = border;
    final line = BorderSide(color: cs.outlineVariant.withOpacity(.9), width: bw);
    final transparentScaffold = t.scaffoldBackgroundColor.opacity < 1;

    var out = t.copyWith(
      colorScheme: cs,
      scaffoldBackgroundColor: transparentScaffold ? null : (su ?? t.scaffoldBackgroundColor),
      visualDensity: switch (density) {
        0 => VisualDensity.compact,
        2 => const VisualDensity(horizontal: 1, vertical: 1),
        _ => t.visualDensity,
      },
    );

    if (cr >= 0 || bw > 0) {
      final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(cr >= 0 ? cr : 22.0), side: bw > 0 ? line : BorderSide.none);
      out = out.copyWith(cardTheme: CardThemeData(color: ca, elevation: 0, shape: shape));
    }
    if (r >= 0) {
      final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(r));
      out = out.copyWith(
        filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(64, 52), shape: shape)),
        inputDecorationTheme: out.inputDecorationTheme.copyWith(border: OutlineInputBorder(borderRadius: BorderRadius.circular(r), borderSide: BorderSide.none)),
        popupMenuTheme: out.popupMenuTheme.copyWith(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(r + 2))),
      );
    }
    if (sr >= 0) {
      out = out.copyWith(
        bottomSheetTheme: out.bottomSheetTheme.copyWith(shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(sr)))),
        dialogTheme: out.dialogTheme.copyWith(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(sr))),
      );
    }

    final bar = color('cBar');
    final a = barAlpha;
    final barColor = (bar ?? (transparentScaffold ? null : cs.surfaceContainer))?.withOpacity(a);
    out = out.copyWith(
      appBarTheme: out.appBarTheme.copyWith(
        backgroundColor: clearHeader ? Colors.transparent : (bar != null ? bar.withOpacity(a) : null),
        foregroundColor: bar != null ? _on(bar) : null,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      navigationBarTheme: out.navigationBarTheme.copyWith(
        height: barHeight,
        backgroundColor: barColor,
        labelBehavior: switch (navLabels) {
          1 => NavigationDestinationLabelBehavior.onlyShowSelected,
          2 => NavigationDestinationLabelBehavior.alwaysHide,
          _ => NavigationDestinationLabelBehavior.alwaysShow,
        },
      ),
      navigationRailTheme: out.navigationRailTheme.copyWith(
        backgroundColor: bar?.withOpacity(a),
        labelType: switch (navLabels) {
          1 => NavigationRailLabelType.selected,
          2 => NavigationRailLabelType.none,
          _ => NavigationRailLabelType.all,
        },
      ),
      iconTheme: out.iconTheme.copyWith(size: 24 * iconScale, color: color('cIcon')),
      primaryIconTheme: out.primaryIconTheme.copyWith(size: 24 * iconScale),
    );
    if (tx != null) {
      out = out.copyWith(textTheme: out.textTheme.apply(bodyColor: tx, displayColor: tx));
    }
    return out;
  }
}
