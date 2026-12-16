#!/usr/bin/env python3
"""Android extras for Hush, run by setup.sh after `flutter create`.

* app icon choices (one launcher alias per icon, switchable at runtime)
* a small native helper: block screenshots, switch icon, save the backup copy to Downloads/Hush

Safe to run more than once.
"""
import glob
import os
import re
import sys

APP = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
os.chdir(APP)
MAIN = "android/app/src/main"
MANIFEST = f"{MAIN}/AndroidManifest.xml"
if not os.path.exists(MANIFEST):
    sys.exit("android folder not found, skipping")

icons = [l.split("|") for l in open("assets/icons/icons.txt").read().split()]
# [key, label, color1, color2]


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


def copy(src, dst):
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    with open(src, "rb") as a, open(dst, "wb") as b:
        b.write(a.read())


# ---- icon resources
for key, _label, c1, c2 in icons:
    if key == "default":
        continue
    write(
        f"{MAIN}/res/drawable/ic_alt_{key}_bg.xml",
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="rectangle">\n'
        f'    <gradient android:angle="315" android:startColor="#FF{c1}" android:endColor="#FF{c2}"/>\n'
        "</shape>\n",
    )
    write(
        f"{MAIN}/res/mipmap-anydpi-v26/ic_alt_{key}.xml",
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        f'    <background android:drawable="@drawable/ic_alt_{key}_bg"/>\n'
        f'    <foreground android:drawable="@mipmap/ic_alt_{key}_fg"/>\n'
        "</adaptive-icon>\n",
    )
    copy(f"assets/icons/ic_{key}_fg.png", f"{MAIN}/res/mipmap-xxxhdpi/ic_alt_{key}_fg.png")
    copy(f"assets/icons/ic_{key}.png", f"{MAIN}/res/mipmap-xxxhdpi/ic_alt_{key}.png")

# ---- manifest: every launcher entry becomes an alias, so the icon can be switched
m = open(MANIFEST).read()
if "IconDefault" not in m:
    pat = re.compile(
        r'\s*<intent-filter>\s*<action android:name="android.intent.action.MAIN"\s*/>\s*'
        r'<category android:name="android.intent.category.LAUNCHER"\s*/>\s*</intent-filter>'
    )
    m, n = pat.subn("", m, count=1)
    if n != 1:
        sys.exit("could not find the launcher entry in the manifest; icons not installed")
    aliases = ""
    for key, _label, _c1, _c2 in icons:
        name = key.capitalize()
        icon = "@mipmap/ic_launcher" if key == "default" else f"@mipmap/ic_alt_{key}"
        aliases += (
            f'        <activity-alias android:name=".Icon{name}" android:targetActivity=".MainActivity" '
            f'android:enabled="{"true" if key == "default" else "false"}" android:exported="true" android:icon="{icon}">\n'
            "            <intent-filter>\n"
            '                <action android:name="android.intent.action.MAIN"/>\n'
            '                <category android:name="android.intent.category.LAUNCHER"/>\n'
            "            </intent-filter>\n"
            "        </activity-alias>\n"
        )
    m = m.replace("</application>", aliases + "    </application>", 1)
if "POST_NOTIFICATIONS" not in m:
    m = m.replace("<application", '<uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>\n    <application', 1)
if "WRITE_EXTERNAL_STORAGE" not in m:
    m = m.replace("<application", '<uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="28"/>\n    <application', 1)
open(MANIFEST, "w").write(m)

# ---- native helper
found = glob.glob(f"{MAIN}/kotlin/**/MainActivity.kt", recursive=True) + glob.glob(f"{MAIN}/java/**/MainActivity.kt", recursive=True)
if not found:
    sys.exit("MainActivity.kt not found")
path = found[0]
pkg = re.search(r"^package\s+([\w.]+)", open(path).read(), re.M).group(1)
names = ", ".join(f'"{k.capitalize()}"' for k, *_ in icons)
write(
    path,
    f'''package {pkg}

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Intent
import android.content.ContentUris
import android.content.ContentValues
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterFragmentActivity() {{
    private val iconNames = listOf({names})

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {{
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.hush/native").setMethodCallHandler {{ call, result ->
            try {{
                when (call.method) {{
                    "secure" -> {{
                        val on = call.arguments as Boolean
                        runOnUiThread {{
                            try {{
                                if (on) window.setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE)
                                else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                                if (Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(!on)
                                result.success((window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0) == on)
                            }} catch (e: Exception) {{
                                result.success(false)
                            }}
                        }}
                    }}
                    "setIcon" -> {{
                        setIcon(call.arguments as String)
                        result.success(null)
                    }}
                    "saveBackup" -> result.success(saveBackup(File(call.arguments as String)))
                    "askNotif" -> {{
                        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {{
                            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 7001)
                        }}
                        result.success(null)
                    }}
                    "notify" -> {{
                        notifyMsg(
                            call.argument<Int>("id") ?: 1,
                            call.argument<String>("title") ?: "Hush",
                            call.argument<String>("body") ?: "",
                            call.argument<Boolean>("sound") ?: true,
                            call.argument<Int>("vibe") ?: 1,
                            call.argument<String>("tag") ?: ""
                        )
                        result.success(null)
                    }}
                    else -> result.notImplemented()
                }}
            }} catch (e: Exception) {{
                result.error("native", e.message, null)
            }}
        }}
    }}

    /** Turn on the launcher entry for [key] first, then turn the others off, so there is never none. */
    private fun setIcon(key: String) {{
        val want = iconNames.firstOrNull {{ it.equals(key, ignoreCase = true) }} ?: "Default"
        val pm = packageManager
        fun state(name: String, on: Boolean) = pm.setComponentEnabledSetting(
            ComponentName(packageName, "$packageName.Icon$name"),
            if (on) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
            PackageManager.DONT_KILL_APP
        )
        state(want, true)
        for (n in iconNames) if (n != want) state(n, false)
    }}

    /** A local message notification. The channel carries the sound and vibration choice. */
    private fun notifyMsg(id: Int, title: String, body: String, sound: Boolean, vibe: Int, tag: String) {{
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        val v = vibe.coerceIn(0, 3)
        val pattern = when (v) {{
            1 -> longArrayOf(0, 150)
            2 -> longArrayOf(0, 600)
            else -> longArrayOf(0, 120, 100, 120)
        }}
        val chId = "msg_s" + (if (sound) 1 else 0) + "_v" + v
        if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(chId) == null) {{
            val ch = NotificationChannel(chId, "Messages" + (if (sound) "" else " (silent)") + (if (v == 0) "" else " " + v), NotificationManager.IMPORTANCE_HIGH)
            if (!sound) ch.setSound(null, null)
            if (v == 0) ch.enableVibration(false) else {{ ch.enableVibration(true); ch.vibrationPattern = pattern }}
            ch.lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            nm.createNotificationChannel(ch)
        }}
        val open = packageManager.getLaunchIntentForPackage(packageName) ?: return
        open.flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        val pi = PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, chId) else Notification.Builder(this)
        b.setSmallIcon(android.R.drawable.stat_notify_chat)
            .setContentTitle(title)
            .setContentText(body)
            .setAutoCancel(true)
            .setContentIntent(pi)
            .setCategory(Notification.CATEGORY_MESSAGE)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
        if (Build.VERSION.SDK_INT < 26) {{
            var d = 0
            if (sound) d = d or Notification.DEFAULT_SOUND
            if (v > 0) d = d or Notification.DEFAULT_VIBRATE
            b.setDefaults(d)
        }}
        nm.notify(tag, id, b.build())
    }}

    /** Copies the (already encrypted) backup file to Downloads/Hush, replacing the older copy. */
    private fun saveBackup(src: File): String {{
        val name = "Hush-backup.hbk"
        if (Build.VERSION.SDK_INT >= 29) {{
            val col = MediaStore.Downloads.EXTERNAL_CONTENT_URI
            val rel = Environment.DIRECTORY_DOWNLOADS + "/Hush"
            var found: Uri? = null
            contentResolver.query(
                col, arrayOf(MediaStore.MediaColumns._ID),
                MediaStore.MediaColumns.DISPLAY_NAME + "=? AND " + MediaStore.MediaColumns.RELATIVE_PATH + "=?",
                arrayOf(name, "$rel/"), null
            )?.use {{ c -> if (c.moveToFirst()) found = ContentUris.withAppendedId(col, c.getLong(0)) }}
            val target = found ?: contentResolver.insert(col, ContentValues().apply {{
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, "application/octet-stream")
                put(MediaStore.MediaColumns.RELATIVE_PATH, rel)
            }}) ?: throw Exception("could not create the backup file")
            contentResolver.openOutputStream(target, "wt")!!.use {{ out -> src.inputStream().use {{ it.copyTo(out) }} }}
        }} else {{
            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "Hush")
            dir.mkdirs()
            src.copyTo(File(dir, name), true)
        }}
        return "Downloads/Hush/$name"
    }}
}}
''',
)
print("Android extras installed")
