#!/system/bin/sh
ROOT="JingluoEsp"
rm -rf "$ROOT"
mkdir -p "$ROOT/app/src/main/java/com/jingluo/esp"
mkdir -p "$ROOT/app/src/main/cpp"
mkdir -p "$ROOT/app/src/main/res/values"
mkdir -p "$ROOT/.github/workflows"

cat > "$ROOT/settings.gradle.kts" <<'EOF'
pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories { google(); mavenCentral(); maven(url = "https://jitpack.io") }
}
rootProject.name = "JingluoEsp"
include(":app")
EOF

cat > "$ROOT/build.gradle.kts" <<'EOF'
plugins {
    id("com.android.application") version "8.5.0" apply false
    id("org.jetbrains.kotlin.android") version "2.0.20" apply false
}
EOF

cat > "$ROOT/gradle.properties" <<'EOF'
org.gradle.jvmargs=-Xmx4g
android.useAndroidX=true
kotlin.code.style=official
EOF

cat > "$ROOT/app/build.gradle.kts" <<'EOF'
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}
android {
    namespace = "com.jingluo.esp"
    compileSdk = 34
    ndkVersion = "27.0.12077973"
    defaultConfig {
        applicationId = "com.jingluo.esp"
        minSdk = 26
        targetSdk = 34
        versionCode = 2
        versionName = "2.0"
        externalNativeBuild { cmake { cppFlags += "-std=c++17" } }
        ndk { abiFilters += listOf("arm64-v8a") }
    }
    buildTypes {
        debug { isMinifyEnabled = false }
        release {
            isMinifyEnabled = false
            signingConfig = signingConfigs.getByName("debug")
        }
    }
    externalNativeBuild {
        cmake { path = file("src/main/cpp/CMakeLists.txt"); version = "3.22.1" }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
}
dependencies {
    implementation("com.github.topjohnwu.libsu:core:5.2.2")
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.appcompat:appcompat:1.7.0")
    implementation("com.google.android.material:material:1.12.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")
}
EOF

cat > "$ROOT/app/src/main/AndroidManifest.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.SYSTEM_ALERT_WINDOW" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_SPECIAL_USE" />
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
    <application
        android:allowBackup="false"
        android:label="鲸萝ESP"
        android:supportsRtl="true"
        android:theme="@style/Theme.Material3.DayNight.NoActionBar">
        <activity android:name=".MainActivity" android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
        <service android:name=".EspService" android:exported="false"
            android:foregroundServiceType="specialUse">
            <property android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"
                android:value="esp_overlay" />
        </service>
    </application>
</manifest>
EOF

cat > "$ROOT/app/src/main/res/values/strings.xml" <<'EOF'
<resources><string name="app_name">鲸萝ESP</string></resources>
EOF

cat > "$ROOT/app/src/main/cpp/CMakeLists.txt" <<'EOF'
cmake_minimum_required(VERSION 3.22.1)
project(espnative)
add_library(espnative SHARED espnative.cpp)
target_link_libraries(espnative log)
EOF

cat > "$ROOT/app/src/main/cpp/espnative.cpp" <<'EOF'
#include <jni.h>
#include <sys/uio.h>
#include <sys/syscall.h>
#include <unistd.h>
#include <cstdio>
#include <cstring>
#include <cstdlib>
#include <vector>
#include <cstdint>

static bool vm_read(pid_t pid, uintptr_t addr, void* buf, size_t len) {
    struct iovec local { buf, len };
    struct iovec remote { (void*)addr, len };
    return syscall(SYS_process_vm_readv, pid, &local, 1, &remote, 1, 0) == (ssize_t)len;
}

extern "C" JNIEXPORT jbyteArray JNICALL
Java_com_jingluo_esp_NativeBridge_nRead(JNIEnv* env, jobject, jint pid, jlong addr, jint size) {
    jbyteArray arr = env->NewByteArray(size);
    if (size <= 0) return arr;
    std::vector<uint8_t> buf(size);
    if (vm_read(pid, (uintptr_t)addr, buf.data(), size))
        env->SetByteArrayRegion(arr, 0, size, (jbyte*)buf.data());
    return arr;
}

extern "C" JNIEXPORT jobjectArray JNICALL
Java_com_jingluo_esp_NativeBridge_nReadVec(JNIEnv* env, jobject, jint pid, jlongArray addrs, jint size) {
    jsize n = env->GetArrayLength(addrs);
    jlong* a = env->GetLongArrayElements(addrs, nullptr);
    jclass cls = env->FindClass("[B");
    jobjectArray result = env->NewObjectArray(n, cls, nullptr);
    std::vector<uint8_t> buf(size);
    for (jsize i = 0; i < n; i++) {
        jbyteArray arr = env->NewByteArray(size);
        if (vm_read(pid, (uintptr_t)a[i], buf.data(), size))
            env->SetByteArrayRegion(arr, 0, size, (jbyte*)buf.data());
        env->SetObjectArrayElement(result, i, arr);
        env->DeleteLocalRef(arr);
    }
    env->ReleaseLongArrayElements(addrs, a, JNI_ABORT);
    return result;
}

extern "C" JNIEXPORT jlong JNICALL
Java_com_jingluo_esp_NativeBridge_nFindModuleBase(JNIEnv* env, jobject, jint pid, jstring jname) {
    const char* name = env->GetStringUTFChars(jname, nullptr);
    char path[64];
    snprintf(path, sizeof(path), "/proc/%d/maps", pid);
    FILE* f = fopen(path, "r");
    uintptr_t base = 0;
    if (f) {
        char line[512];
        while (fgets(line, sizeof(line), f)) {
            if (strstr(line, name)) {
                uintptr_t s = strtoull(line, nullptr, 16);
                if (s && (!base || s < base)) base = s;
            }
        }
        fclose(f);
    }
    env->ReleaseStringUTFChars(jname, name);
    return (jlong)base;
}
EOF

cat > "$ROOT/app/src/main/java/com/jingluo/esp/NativeBridge.kt" <<'EOF'
package com.jingluo.esp
import java.nio.ByteBuffer
import java.nio.ByteOrder

object NativeBridge {
    init { System.loadLibrary("espnative") }
    external fun nRead(pid: Int, addr: Long, size: Int): ByteArray
    external fun nReadVec(pid: Int, addrs: LongArray, size: Int): Array<ByteArray>
    external fun nFindModuleBase(pid: Int, name: String): Long

    fun readPtr(pid: Int, addr: Long): Long {
        val b = nRead(pid, addr, 8)
        if (b.size != 8) return 0L
        return ByteBuffer.wrap(b).order(ByteOrder.LITTLE_ENDIAN).long
    }
    fun readInt(pid: Int, addr: Long): Int {
        val b = nRead(pid, addr, 4)
        if (b.size != 4) return 0
        return ByteBuffer.wrap(b).order(ByteOrder.LITTLE_ENDIAN).int
    }
    fun readFloat(pid: Int, addr: Long): Float {
        val b = nRead(pid, addr, 4)
        if (b.size != 4) return 0f
        return ByteBuffer.wrap(b).order(ByteOrder.LITTLE_ENDIAN).float
    }
    fun findPid(pkg: String): Int = try {
        val p = ProcessBuilder("su", "-c", "pidof $pkg").redirectErrorStream(true).start()
        val out = p.inputStream.bufferedReader().readText().trim()
        p.waitFor()
        out.lineSequence().firstOrNull()?.trim()?.toIntOrNull() ?: 0
    } catch (_: Throwable) { 0 }
}
EOF

cat > "$ROOT/app/src/main/java/com/jingluo/esp/Ue4Offsets.kt" <<'EOF'
package com.jingluo.esp
data class Ue4Offsets(
    var gworld: Long = 0L, var persistentLevel: Long = 0L, var actors: Long = 0L,
    var rootComponent: Long = 0L, var relativeLocation: Long = 0L,
    var playerCameraManager: Long = 0L, var cameraCache: Long = 0L,
    var pov: Long = 0L, var projectionMatrix: Long = 0L, var cameraLocation: Long = 0L
) { fun ready(): Boolean = gworld != 0L && persistentLevel != 0L && actors != 0L }
EOF

cat > "$ROOT/app/src/main/java/com/jingluo/esp/OffsetBootstrapper.kt" <<'EOF'
package com.jingluo.esp
class OffsetBootstrapper(private val pid: Int, private val log: (String) -> Unit) {
    private val GW = longArrayOf(0x0AFAC398L,0x0B1A2B88L,0x0B3D4F10L,0x0A8C1230L,0x0B5E7788L,0x0AF2C4A8L,0x0B0F2D90L,0x0B6A1C10L)
    private val PL = longArrayOf(0x5B8L,0x5A8L,0x5C0L,0x5D0L,0x5E0L,0x580L)
    private val AC = longArrayOf(0xA0L,0xA8L,0x98L,0xB0L,0xB8L,0x90L)

    private fun plausible(level: Long, actOff: Long): Boolean {
        val arr = level + actOff
        val data = NativeBridge.readPtr(pid, arr)
        val count = NativeBridge.readInt(pid, arr + 8)
        if (data == 0L || count !in 1..20000) return false
        var good = 0
        for (i in 0 until minOf(3, count))
            if (NativeBridge.readPtr(pid, data + i * 8L) != 0L) good++
        return good >= 1
    }

    fun bootstrap(): Ue4Offsets? {
        val base = NativeBridge.findModuleBase(pid, "libUE4.so")
        if (base == 0L) { log("[scan] libUE4.so 未加载，先进大厅"); return null }
        log("[scan] base = 0x${base.toString(16)}")
        for (gwOff in GW) {
            val gw = NativeBridge.readPtr(pid, base + gwOff)
            if (gw == 0L) continue
            for (plOff in PL) {
                val lv = NativeBridge.readPtr(pid, gw + plOff)
                if (lv == 0L) continue
                for (acOff in AC) {
                    if (!plausible(lv, acOff)) continue
                    log("[scan] 命中 GWorld=0x${gwOff.toString(16)} Level=0x${plOff.toString(16)} Actors=0x${acOff.toString(16)}")
                    return Ue4Offsets(gwOff, plOff, acOff, 0x1B0L, 0x1E0L, 0x4A8L, 0x1A0L, 0x10L, 0x3E0L, 0x3C0L)
                }
            }
        }
        log("[scan] 未命中，用 set 手动补")
        return null
    }
}
EOF

cat > "$ROOT/app/src/main/java/com/jingluo/esp/Ue4Reader.kt" <<'EOF'
package com.jingluo.esp
import java.nio.ByteBuffer
import java.nio.ByteOrder
data class Pov(val x: Float, val y: Float, val z: Float, val matrix: List<Float>)
class Ue4Reader(private val pid: Int, private val base: Long, private val off: Ue4Offsets) {
    fun gworld(): Long = NativeBridge.readPtr(pid, base + off.gworld)
    fun persistentLevel(gw: Long): Long = NativeBridge.readPtr(pid, gw + off.persistentLevel)
    fun actors(level: Long): List<Long> {
        val arr = level + off.actors
        val data = NativeBridge.readPtr(pid, arr)
        val count = NativeBridge.readInt(pid, arr + 8)
        if (data == 0L || count !in 1..20000) return emptyList()
        return NativeBridge.nReadVec(pid, LongArray(count) { data + it * 8L }, 8).mapNotNull {
            if (it.size == 8) ByteBuffer.wrap(it).order(ByteOrder.LITTLE_ENDIAN).long.let { v -> if (v != 0L) v else null } else null
        }
    }
    fun positions(actors: List<Long>): Map<Long, Triple<Float,Float,Float>> {
        if (actors.isEmpty()) return emptyMap()
        val roots = NativeBridge.nReadVec(pid, LongArray(actors.size) { actors[it] + off.rootComponent }, 8).map {
            if (it.size == 8) ByteBuffer.wrap(it).order(ByteOrder.LITTLE_ENDIAN).long else 0L
        }
        val valid = roots.indices.filter { roots[it] != 0L }
        if (valid.isEmpty()) return emptyMap()
        val locs = NativeBridge.nReadVec(pid, LongArray(valid.size) { roots[valid[it]] + off.relativeLocation }, 12)
        val out = mutableMapOf<Long, Triple<Float,Float,Float>>()
        for (i in valid.indices) {
            val b = locs.getOrNull(i) ?: break
            if (b.size < 12) continue
            val bb = ByteBuffer.wrap(b).order(ByteOrder.LITTLE_ENDIAN)
            out[actors[valid[i]]] = Triple(bb.float, bb.float, bb.float)
        }
        return out
    }
    fun cameraPov(gw: Long): Pov? {
        val pcm = NativeBridge.readPtr(pid, gw + off.playerCameraManager)
        if (pcm == 0L) return null
        val pb = pcm + off.cameraCache + off.pov
        val m = NativeBridge.nReadVec(pid, LongArray(16) { pb + off.projectionMatrix + it * 4L }, 4).map {
            if (it.size == 4) ByteBuffer.wrap(it).order(ByteOrder.LITTLE_ENDIAN).float else 0f
        }
        if (m.size < 16) return null
        val la = pb + off.cameraLocation
        return Pov(NativeBridge.readFloat(pid, la), NativeBridge.readFloat(pid, la+4), NativeBridge.readFloat(pid, la+8), m)
    }
}
EOF

cat > "$ROOT/app/src/main/java/com/jingluo/esp/W2S.kt" <<'EOF'
package com.jingluo.esp
import android.graphics.PointF
object W2S {
    fun project(wx: Float, wy: Float, wz: Float, p: Pov, sw: Int, sh: Int): PointF? {
        val m = p.matrix
        val vx = wx*m[0]+wy*m[1]+wz*m[2]+m[3]
        val vy = wx*m[4]+wy*m[5]+wz*m[6]+m[7]
        val vw = wx*m[12]+wy*m[13]+wz*m[14]+m[15]
        if (vw < 0.001f) return null
        val sx = sw/2f*(vx/vw+1f)
        val sy = sh/2f*(1f-vy/vw)
        if (sx<0||sx>sw||sy<0||sy>sh) return null
        return PointF(sx,sy)
    }
}
EOF

cat > "$ROOT/app/src/main/java/com/jingluo/esp/EspOverlay.kt" <<'EOF'
package com.jingluo.esp
import android.content.Context
import android.graphics.*
import android.view.SurfaceHolder
import android.view.SurfaceView
class EspOverlay(c: Context) : SurfaceView(c), SurfaceHolder.Callback {
    private val bp = Paint().apply { color = Color.RED; style = Paint.Style.STROKE; strokeWidth = 3f; isAntiAlias = true }
    private val tp = Paint().apply { color = Color.YELLOW; textSize = 28f; isAntiAlias = true }
    var boxes: List<Pair<Float,Float>> = emptyList()
    init { holder.addCallback(this); setZOrderOnTop(true); holder.setFormat(PixelFormat.TRANSLUCENT) }
    override fun surfaceCreated(h: SurfaceHolder) {}
    override fun surfaceChanged(h: SurfaceHolder, f: Int, w: Int, hh: Int) {}
    override fun surfaceDestroyed(h: SurfaceHolder) {}
    fun render() {
        val c = holder.lockCanvas() ?: return
        try {
            c.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
            for ((sx, sy) in boxes) {
                c.drawRect(sx-40f, sy-100f, sx+40f, sy+20f, bp)
                c.drawText("敌人", sx-30f, sy-110f, tp)
            }
        } finally { holder.unlockCanvasAndPost(c) }
    }
}
EOF

cat > "$ROOT/app/src/main/java/com/jingluo/esp/EspService.kt" <<'EOF'
package com.jingluo.esp
import android.app.*
import android.content.Intent
import android.graphics.PixelFormat
import android.os.*
import android.view.Gravity
import android.view.WindowManager
class EspService : Service() {
    private lateinit var wm: WindowManager
    private var ov: EspOverlay? = null
    private lateinit var worker: HandlerThread
    private lateinit var handler: Handler
    companion object {
        private const val CH = "esp_fg"; private const val NID = 1001
        const val PKG = "com.tencent.tmgp.pubgmhd"
        @Volatile var running = false
        @Volatile var offsets: Ue4Offsets? = null
    }
    override fun onCreate() {
        super.onCreate()
        val nm = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
            nm.createNotificationChannel(NotificationChannel(CH, "ESP", NotificationManager.IMPORTANCE_LOW))
        val n = (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, CH)
                 else @Suppress("DEPRECATION") Notification.Builder(this))
            .setContentTitle("鲸萝ESP 运行中").setContentText("尾鳍待命")
            .setSmallIcon(android.R.drawable.ic_menu_view).build()
        startForeground(NID, n)
        wm = getSystemService(WINDOW_SERVICE) as WindowManager
        val o = EspOverlay(this)
        wm.addView(o, WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
            PixelFormat.TRANSLUCENT).apply { gravity = Gravity.TOP or Gravity.START })
        ov = o
        worker = HandlerThread("esp").also { it.start() }
        handler = Handler(worker.looper)
        running = true
        loop()
    }
    private fun loop() {
        handler.postDelayed(object : Runnable {
            override fun run() { try { tick() } catch (_: Throwable) {}; if (running) handler.postDelayed(this, 200) }
        }, 1000)
    }
    private fun tick() {
        val off = offsets ?: return
        if (!off.ready()) return
        val pid = NativeBridge.findPid(PKG)
        if (pid == 0) { ov?.boxes = emptyList(); ov?.render(); return }
        val base = NativeBridge.findModuleBase(pid, "libUE4.so")
        if (base == 0L) return
        val r = Ue4Reader(pid, base, off)
        val gw = r.gworld(); if (gw == 0L) return
        val lv = r.persistentLevel(gw); if (lv == 0L) return
        val actors = r.actors(lv); if (actors.isEmpty()) { ov?.boxes = emptyList(); ov?.render(); return }
        val pos = r.positions(actors)
        val pov = r.cameraPov(gw) ?: return
        val dm = resources.displayMetrics
        ov?.boxes = pos.values.mapNotNull { W2S.project(it.first, it.second, it.third, pov, dm.widthPixels, dm.heightPixels) }.map { it.x to it.y }
        ov?.render()
    }
    override fun onDestroy() {
        running = false; handler.removeCallbacksAndMessages(null); worker.quitSafely()
        ov?.let { runCatching { wm.removeView(it) } }
        super.onDestroy()
    }
    override fun onBind(i: Intent?): IBinder? = null
}
EOF

cat > "$ROOT/app/src/main/java/com/jingluo/esp/CommandRouter.kt" <<'EOF'
package com.jingluo.esp
object AppContextHolder { var ctx: android.content.Context? = null }
class CommandRouter(private val print: (String) -> Unit) {
    private var cur: Ue4Offsets? = null
    fun exec(line: String) {
        val p = line.trim().split(Regex("\\s+"))
        when (p.firstOrNull()) {
            "help" -> print(HELP)
            "pid" -> { val v = NativeBridge.findPid(EspService.PKG); print(if (v==0) "未运行" else "pid = $v") }
            "base" -> {
                val id = NativeBridge.findPid(EspService.PKG); if (id==0) { print("未运行"); return }
                val b = NativeBridge.findModuleBase(id, "libUE4.so")
                print(if (b==0L) "libUE4.so 未加载" else "base = 0x${b.toString(16)}")
            }
            "scan" -> {
                val id = NativeBridge.findPid(EspService.PKG); if (id==0) { print("未运行"); return }
                print("扫描 pid=$id ...")
                val o = OffsetBootstrapper(id) { print(it) }.bootstrap()
                if (o != null) { cur = o; EspService.offsets = o; print("完成，敲 esp start") }
                else print("未命中，用 set 手动补")
            }
            "offsets" -> {
                val o = cur ?: EspService.offsets ?: run { print("先 scan"); return }
                print("gworld=0x${o.gworld.toString(16)} level=0x${o.persistentLevel.toString(16)} actors=0x${o.actors.toString(16)}")
            }
            "set" -> {
                if (p.size < 3) { print("用法: set <key> <hex>"); return }
                val v = p[2].removePrefix("0x").removePrefix("0X").toLongOrNull(16) ?: run { print("非法 hex"); return }
                val o = cur ?: Ue4Offsets()
                when (p[1]) {
                    "gworld" -> o.gworld = v; "level" -> o.persistentLevel = v
                    "actors" -> o.actors = v; "root" -> o.rootComponent = v
                    "loc" -> o.relativeLocation = v; "pcm" -> o.playerCameraManager = v
                    "ccache" -> o.cameraCache = v; "pov" -> o.pov = v
                    "matrix" -> o.projectionMatrix = v; "camloc" -> o.cameraLocation = v
                    else -> { print("未知 key"); return }
                }
                cur = o; EspService.offsets = o
                print("已设置 ${p[1]} = 0x${v.toString(16)}")
            }
            "esp" -> {
                val ctx = AppContextHolder.ctx ?: run { print("上下文丢失"); return }
                when (p.getOrNull(1)) {
                    "start" -> {
                        val o = cur ?: EspService.offsets
                        if (o == null || !o.ready()) { print("先 scan 或 set"); return }
                        EspService.offsets = o
                        ctx.startForegroundService(android.content.Intent(ctx, EspService::class.java))
                        print("ESP 已启动")
                    }
                    "stop" -> { ctx.stopService(android.content.Intent(ctx, EspService::class.java)); print("已停止") }
                    else -> print("用法: esp start|stop")
                }
            }
            else -> print("未知命令，输入 help")
        }
    }
    companion object {
        private val HELP = """
命令：
  help          帮助
  pid           查进程
  base          查 libUE4.so 基址
  scan          自举扫描
  offsets       打印偏移
  set k hex     手动设 (gworld/level/actors/root/loc/pcm/ccache/pov/matrix/camloc)
  esp start     启动悬浮窗
  esp stop      停止
""".trimIndent()
    }
}
EOF

cat > "$ROOT/app/src/main/java/com/jingluo/esp/TerminalView.kt" <<'EOF'
package com.jingluo.esp
import android.content.Context
import android.text.method.ScrollingMovementMethod
import android.util.AttributeSet
import android.view.Gravity
import android.view.inputmethod.EditorInfo
import android.widget.*
import kotlinx.coroutines.*
class TerminalView @JvmOverloads constructor(c: Context, a: AttributeSet? = null) : LinearLayout(c, a) {
    private val out: TextView
    private val inp: EditText
    private val scope = CoroutineScope(Dispatchers.IO)
    private val router = CommandRouter { appendLine(it) }
    init {
        orientation = VERTICAL
        out = TextView(c).apply {
            setTextColor(0xFF33FF33.toInt()); textSize = 12f
            typeface = android.graphics.Typeface.MONOSPACE
            setBackgroundColor(0xFF000000.toInt()); setPadding(24,24,24,24)
            movementMethod = ScrollingMovementMethod()
        }
        val sc = ScrollView(c).apply { addView(out) }
        val row = LinearLayout(c).apply { orientation = HORIZONTAL; setBackgroundColor(0xFF101010.toInt()) }
        val pr = TextView(c).apply { text="$ "; setTextColor(0xFF00FF00.toInt()); typeface=android.graphics.Typeface.MONOSPACE; textSize=14f }
        inp = EditText(c).apply {
            setTextColor(0xFF00FF00.toInt()); hint="输入 help"; textSize=14f
            typeface = android.graphics.Typeface.MONOSPACE
            setBackgroundColor(0x00000000); imeOptions = EditorInfo.IME_ACTION_SEND
        }
        val send = Button(c).apply { text="执行"; textSize=12f }
        row.addView(pr, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply { gravity=Gravity.CENTER_VERTICAL })
        row.addView(inp, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        row.addView(send)
        addView(sc, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        addView(row, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        val sub = {
            val cmd = inp.text.toString().trim()
            if (cmd.isNotEmpty()) { appendLine("$ $cmd"); scope.launch { router.exec(cmd) }; inp.setText("") }
        }
        send.setOnClickListener { sub() }
        inp.setOnEditorActionListener { _, a, _ -> if (a==EditorInfo.IME_ACTION_SEND) { sub(); true } else false }
        appendLine("鲸萝ESP terminal — 输入 help")
    }
    fun appendLine(s: String) { post { out.append("$s\n") } }
}
EOF

cat > "$ROOT/app/src/main/java/com/jingluo/esp/MainActivity.kt" <<'EOF'
package com.jingluo.esp
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.widget.*
import androidx.appcompat.app.AppCompatActivity
class MainActivity : AppCompatActivity() {
    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        AppContextHolder.ctx = applicationContext
        val root = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val st = TextView(this).apply { textSize = 13f; setPadding(24,24,24,8) }
        val pb = Button(this).apply { text = "申请悬浮窗权限" }
        pb.setOnClickListener { startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName"))) }
        st.text = if (Settings.canDrawOverlays(this)) "悬浮窗：已授权" else "悬浮窗：未授权"
        root.addView(st); root.addView(pb)
        root.addView(TerminalView(this), LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))
        setContentView(root)
    }
}
EOF

cat > "$ROOT/.github/workflows/build.yml" <<'EOF'
name: Build APK
on:
  push:
    branches: [ main, master ]
  workflow_dispatch:
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: '17'
      - uses: android-actions/setup-android@v3
      - name: Install NDK
        run: |
          yes | sdkmanager --licenses || true
          sdkmanager "ndk;27.0.12077973" "cmake;3.22.1"
      - uses: gradle/actions/setup-gradle@v3
        with:
          gradle-version: 8.7
      - name: Build APK
        run: gradle assembleDebug --no-daemon
      - uses: actions/upload-artifact@v4
        with:
          name: app-debug
          path: app/build/outputs/apk/debug/app-debug.apk
EOF

echo "工程已生成：$ROOT"
echo "下一步：只上传 setup.sh 和 build.yml 两个文件到 GitHub"