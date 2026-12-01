#!/bin/bash
set -e
mkdir -p '.'
cat > 'build.gradle.kts' <<'GBEOF'
plugins{
 id("com.android.application") version "8.5.2" apply false
 id("org.jetbrains.kotlin.android") version "1.9.24" apply false
}
GBEOF
mkdir -p '.'
cat > 'gradle.properties' <<'GBEOF'
android.useAndroidX=true
GBEOF
mkdir -p '.'
cat > 'settings.gradle.kts' <<'GBEOF'
pluginManagement{repositories{google();mavenCentral();gradlePluginPortal()}}
dependencyResolutionManagement{repositories{google();mavenCentral()}}
rootProject.name="GameBoost"
include(":app")
GBEOF
mkdir -p 'app'
cat > 'app/build.gradle.kts' <<'GBEOF'
plugins{id("com.android.application");id("org.jetbrains.kotlin.android")}
android{
 namespace="com.gameboost";compileSdk=34
 defaultConfig{applicationId="com.gameboost";minSdk=26;targetSdk=34;versionCode=1;versionName="1.0"}
 compileOptions{sourceCompatibility=JavaVersion.VERSION_17;targetCompatibility=JavaVersion.VERSION_17}
 kotlinOptions{jvmTarget="17"}
}
GBEOF
mkdir -p 'app/src/main'
cat > 'app/src/main/AndroidManifest.xml' <<'GBEOF'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" xmlns:tools="http://schemas.android.com/tools">
 <uses-permission android:name="android.permission.SYSTEM_ALERT_WINDOW"/>
 <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
 <uses-permission android:name="android.permission.FOREGROUND_SERVICE_SPECIAL_USE"/>
 <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
 <uses-permission android:name="android.permission.DUMP" tools:ignore="ProtectedPermissions"/>
 <uses-permission android:name="android.permission.WRITE_SECURE_SETTINGS" tools:ignore="ProtectedPermissions"/>
 <queries><intent><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent></queries>
 <application android:label="GameBoost" android:theme="@android:style/Theme.DeviceDefault.Light.NoActionBar">
  <activity android:name=".MainActivity" android:exported="true">
   <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
  </activity>
  <service android:name=".FpsService" android:exported="false" android:foregroundServiceType="specialUse">
   <property android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE" android:value="fps_overlay"/>
  </service>
 </application>
</manifest>
GBEOF
mkdir -p 'app/src/main/java/com/gameboost'
cat > 'app/src/main/java/com/gameboost/FpsService.kt' <<'GBEOF'
package com.gameboost

import android.app.*
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Color
import android.graphics.PixelFormat
import android.os.Build
import android.os.IBinder
import android.view.Gravity
import android.view.WindowManager
import android.widget.TextView

class FpsService : Service() {
    private lateinit var wm: WindowManager
    private var tv: TextView? = null
    @Volatile private var gen = 0

    override fun onBind(i: Intent?): IBinder? = null

    override fun onStartCommand(i: Intent?, f: Int, id: Int): Int {
        val pkg = i?.getStringExtra("pkg") ?: return START_NOT_STICKY
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel("fps", "FPS", NotificationManager.IMPORTANCE_LOW))
        val n = Notification.Builder(this, "fps").setContentTitle("GameBoost đang chạy")
            .setSmallIcon(android.R.drawable.ic_media_play).build()
        if (Build.VERSION.SDK_INT >= 34) startForeground(1, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        else startForeground(1, n)

        wm = getSystemService(WindowManager::class.java)
        tv?.let { try { wm.removeView(it) } catch (_: Exception) {} }
        val v = TextView(this).apply {
            text = "FPS --"; setTextColor(Color.GREEN); textSize = 16f
            setBackgroundColor(0x88000000.toInt()); setPadding(16, 8, 16, 8)
        }
        tv = v
        wm.addView(v, WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT, WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
            PixelFormat.TRANSLUCENT).apply { gravity = Gravity.TOP or Gravity.START; x = 24; y = 24 })

        val g = ++gen
        Thread {
            var layer = ""; var last = 0L; var t0 = System.nanoTime(); var first = true
            while (g == gen) {
                if (layer.isEmpty()) layer = findLayer(pkg)
                var cnt = 0
                if (layer.isNotEmpty()) {
                    var mx = last
                    for (l in Sh.run("dumpsys", "SurfaceFlinger", "--latency", layer).lines().drop(1)) {
                        val p = l.trim().split(Regex("\\s+"))
                        if (p.size == 3) {
                            val ts = p[1].toLongOrNull() ?: continue
                            if (ts > last && ts < Long.MAX_VALUE) { cnt++; if (ts > mx) mx = ts }
                        }
                    }
                    last = mx
                }
                val now = System.nanoTime()
                val fps = Math.round(cnt * 1e9 / (now - t0)); t0 = now
                if (cnt == 0) layer = ""
                if (first) first = false else v.post { v.text = "FPS $fps" }
                try { Thread.sleep(1000) } catch (_: Exception) {}
            }
        }.start()
        return START_NOT_STICKY
    }

    private fun findLayer(pkg: String): String {
        val c = Sh.run("dumpsys", "SurfaceFlinger", "--list").lines()
            .filter { it.contains(pkg) && !it.startsWith("Background") && !it.contains("Bounds") }
        return c.firstOrNull { it.startsWith("SurfaceView") } ?: c.firstOrNull() ?: ""
    }

    override fun onDestroy() {
        gen++
        tv?.let { try { wm.removeView(it) } catch (_: Exception) {} }
    }
}
GBEOF
mkdir -p 'app/src/main/java/com/gameboost'
cat > 'app/src/main/java/com/gameboost/MainActivity.kt' <<'GBEOF'
package com.gameboost

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.view.View
import android.widget.*

class MainActivity : Activity() {
    private lateinit var sp: SharedPreferences
    private lateinit var list: ListView
    private lateinit var status: TextView
    private val scales = intArrayOf(100, 75, 60, 50)

    private fun games() = sp.getString("games", "")!!.split(",").filter { it.isNotEmpty() }
    private fun label(p: String) = try {
        packageManager.getApplicationLabel(packageManager.getApplicationInfo(p, 0)).toString()
    } catch (e: Exception) { p }
    private fun has(p: String) = checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        sp = getSharedPreferences("g", MODE_PRIVATE)
        if (android.os.Build.VERSION.SDK_INT >= 33) requestPermissions(arrayOf("android.permission.POST_NOTIFICATIONS"), 1)
        val root = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(32, 80, 32, 32) }
        root.addView(TextView(this).apply { text = "GameBoost"; textSize = 26f })
        status = TextView(this).apply { setTextIsSelectable(true); setPadding(0, 16, 0, 16) }
        root.addView(status)
        val spin = Spinner(this)
        spin.adapter = ArrayAdapter(this, android.R.layout.simple_spinner_dropdown_item,
            listOf("Đồ họa: Gốc 100%", "Giảm nhẹ 75%", "Giảm vừa 60%", "Giảm mạnh 50%"))
        spin.setSelection(sp.getInt("lvl", 1))
        spin.onItemSelectedListener = object : AdapterView.OnItemSelectedListener {
            override fun onItemSelected(p: AdapterView<*>?, v: View?, i: Int, l: Long) { sp.edit().putInt("lvl", i).apply() }
            override fun onNothingSelected(p: AdapterView<*>?) {}
        }
        root.addView(spin)
        root.addView(Button(this).apply { text = "+ Thêm game"; setOnClickListener { pick() } })
        root.addView(Button(this).apply { text = "Khôi phục độ phân giải"; setOnClickListener { restore() } })
        root.addView(TextView(this).apply { text = "Chạm vào game để chơi • Giữ lâu để xóa"; setPadding(0, 16, 0, 8) })
        list = ListView(this)
        list.setOnItemClickListener { _, _, i, _ -> launch(games()[i]) }
        list.setOnItemLongClickListener { _, _, i, _ ->
            sp.edit().putString("games", games().filterIndexed { j, _ -> j != i }.joinToString(",")).apply(); refresh(); true
        }
        root.addView(list)
        setContentView(root)
    }

    override fun onResume() {
        super.onResume()
        stopService(Intent(this, FpsService::class.java))
        restore()
        refresh()
    }

    private fun refresh() {
        list.adapter = ArrayAdapter(this, android.R.layout.simple_list_item_1, games().map { label(it) })
        status.text = if (has("android.permission.DUMP") && has("android.permission.WRITE_SECURE_SETTINGS"))
            "✅ Đã cấp quyền, sẵn sàng."
        else "⚠️ Cần cấp quyền 1 lần qua ADB (từ máy tính):\n" +
            "adb shell pm grant com.gameboost android.permission.DUMP\n" +
            "adb shell pm grant com.gameboost android.permission.WRITE_SECURE_SETTINGS"
    }

    private fun pick() {
        val pm = packageManager
        val apps = pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0)
            .map { it.activityInfo.packageName }.distinct().filter { it != packageName }
            .sortedBy { label(it).lowercase() }
        val cur = games()
        val checked = BooleanArray(apps.size) { apps[it] in cur }
        AlertDialog.Builder(this).setTitle("Chọn game")
            .setMultiChoiceItems(apps.map { label(it) }.toTypedArray(), checked) { _, i, c -> checked[i] = c }
            .setPositiveButton("Lưu") { _, _ ->
                sp.edit().putString("games", apps.filterIndexed { i, _ -> checked[i] }.joinToString(",")).apply(); refresh()
            }.setNegativeButton("Hủy", null).show()
    }

    private fun launch(pkg: String) {
        if (!Settings.canDrawOverlays(this)) {
            Toast.makeText(this, "Hãy bật 'Hiển thị trên ứng dụng khác' cho GameBoost", Toast.LENGTH_LONG).show()
            startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName"))); return
        }
        val i = packageManager.getLaunchIntentForPackage(pkg) ?: return
        val pct = scales[sp.getInt("lvl", 1)]
        Thread {
            if (pct < 100) { Sh.scale(pct); sp.edit().putBoolean("changed", true).apply() }
            runOnUiThread {
                startForegroundService(Intent(this, FpsService::class.java).putExtra("pkg", pkg))
                startActivity(i)
            }
        }.start()
    }

    private fun restore() {
        if (!sp.getBoolean("changed", false)) return
        sp.edit().putBoolean("changed", false).apply()
        Thread { Sh.reset() }.start()
    }
}
GBEOF
mkdir -p 'app/src/main/java/com/gameboost'
cat > 'app/src/main/java/com/gameboost/Sh.kt' <<'GBEOF'
package com.gameboost

object Sh {
    fun run(vararg a: String): String = try {
        val p = ProcessBuilder(*a).redirectErrorStream(true).start()
        val t = p.inputStream.bufferedReader().readText(); p.waitFor(); t
    } catch (e: Exception) { "" }

    fun scale(pct: Int) {
        if (pct >= 100) return
        val m = Regex("(\\d+)x(\\d+)").find(run("wm", "size").substringAfter("Physical size:")) ?: return
        val w = m.groupValues[1].toInt() * pct / 100 / 2 * 2
        val h = m.groupValues[2].toInt() * pct / 100 / 2 * 2
        run("wm", "size", "${w}x$h")
    }
    fun reset() { run("wm", "size", "reset") }
}
GBEOF
mkdir -p 'gradle/wrapper'
cat > 'gradle/wrapper/gradle-wrapper.properties' <<'GBEOF'
distributionUrl=https\://services.gradle.org/distributions/gradle-8.7-bin.zip
GBEOF
