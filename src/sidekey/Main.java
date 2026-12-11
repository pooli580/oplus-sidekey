package com.sidekey;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileReader;
import java.io.FileWriter;
import java.io.IOException;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * sidekeyd (Java 版) —— 一加 Ace 7 侧键三手势守护
 *
 * 由 app_process 直接运行，无需 native 编译：
 *   CLASSPATH=/data/adb/modules/sidekey/bin/sidekey.jar \
 *       app_process /system/bin com.sidekey.Main
 *
 * 参数：
 *   -d           dry-run，只记日志不执行动作
 *   -c <path>    指定配置文件
 *   --probe      探测模式：打印 20 个原始事件后退出
 */
public class Main {

    static final int EV_KEY = 1;

    // 配置
    static volatile String dev = "/dev/input/event0";
    static volatile int keycode = 735;
    static volatile int longMs = 450;
    static volatile int dblMs = 300;
    static volatile int logLevel = 1;
    static volatile String onSingle = "screenshot";
    static volatile String onDouble = "app:com.oplus.camera";
    static volatile String onLong = "home";
    static volatile String confPath = "/data/adb/sidekey/config.conf";
    static volatile String logPath = "/data/adb/sidekey/sidekey.log";
    static volatile String dataDir = "/data/adb/sidekey";

    static volatile boolean dry = false;

    // 状态机
    static final Object LOCK = new Object();
    static final int ST_IDLE = 0, ST_DOWN = 1, ST_LONG = 2, ST_WAIT = 3, ST_DOWN2 = 4;
    static int st = ST_IDLE;
    static long downAt = 0, upAt = 0, longDeadline = 0, dblDeadline = 0;
    static long lastConfCheck = 0;
    static long confMtime = 0;

    static long now() {
        return System.nanoTime() / 1000000L;
    }

    static synchronized void log(String s) {
        if (logLevel < 1) return;
        try {
            String ts = new SimpleDateFormat("MM-dd HH:mm:ss", Locale.US).format(new Date());
            FileWriter fw = new FileWriter(logPath, true);
            fw.write("[" + ts + "] " + s + "\n");
            fw.close();
        } catch (IOException e) {
            // 忽略
        }
    }

    static void dbg(String s) {
        if (logLevel >= 2) log(s);
    }

    static String unquote(String v) {
        if (v.length() >= 2) {
            char a = v.charAt(0), b = v.charAt(v.length() - 1);
            if ((a == '\'' && b == '\'') || (a == '"' && b == '"')) {
                return v.substring(1, v.length() - 1);
            }
        }
        return v;
    }

    static void loadConf() {
        File f = new File(confPath);
        if (!f.exists()) return;
        BufferedReader br = null;
        try {
            br = new BufferedReader(new FileReader(f));
            String line;
            while ((line = br.readLine()) != null) {
                line = line.trim();
                if (line.length() == 0 || line.charAt(0) == '#') continue;
                int i = line.indexOf('=');
                if (i <= 0) continue;
                String k = line.substring(0, i).trim();
                String v = unquote(line.substring(i + 1).trim());
                if (k.equals("DEVICE")) dev = v;
                else if (k.equals("KEYCODE")) keycode = parseInt(v, keycode);
                else if (k.equals("LONG_PRESS_MS")) longMs = parseInt(v, longMs);
                else if (k.equals("DOUBLE_TAP_MS")) dblMs = parseInt(v, dblMs);
                else if (k.equals("LOG_LEVEL")) logLevel = parseInt(v, logLevel);
                else if (k.equals("SINGLE_ACTION")) onSingle = v;
                else if (k.equals("DOUBLE_ACTION")) onDouble = v;
                else if (k.equals("LONG_ACTION")) onLong = v;
            }
        } catch (IOException e) {
            log("配置读取失败: " + e);
        } finally {
            if (br != null) try { br.close(); } catch (IOException ignored) { }
        }
        if (longMs < 100) longMs = 450;
        if (dblMs < 50) dblMs = 300;
        confMtime = f.lastModified();
    }

    static int parseInt(String v, int dflt) {
        try { return Integer.parseInt(v.trim()); } catch (Exception e) { return dflt; }
    }

    static void reloadIfChanged() {
        File f = new File(confPath);
        long m = f.exists() ? f.lastModified() : 0;
        if (m != confMtime) {
            loadConf();
            log("配置已重载: single='" + onSingle + "' double='" + onDouble + "' long='" + onLong + "'");
            synchronized (LOCK) { st = ST_IDLE; }
        }
    }

    static String buildCmd(String act) {
        if (act.startsWith("shell:")) return act.substring(6);
        if (act.startsWith("app:")) return "monkey -p '" + act.substring(4) + "' -c android.intent.category.LAUNCHER 1";
        if (act.startsWith("keyevent:")) return "input keyevent " + act.substring(9);
        if (act.equals("screenshot"))
            return "d=/sdcard/Pictures/SideKey; mkdir -p $d; "
                 + "f=$d/sk_$(date +%Y%m%d_%H%M%S).png; "
                 + "screencap -p \"$f\" || exit 1; "
                 + "cp -f \"$f\" " + dataDir + "/screenshots/ 2>/dev/null; "
                 + "am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d \"file://$f\" >/dev/null 2>&1; "
                 + "cmd notification post -S bigtext -i android.resource://com.android.shell/drawable/ic_menu_gallery "
                 + "-t '侧键截图已保存' sidekey_shot \"$f\" >/dev/null 2>&1; "
                 + "echo \"SHOT: $f\"";
        if (act.equals("camera")) return "am start -a android.media.action.STILL_IMAGE_CAMERA";
        if (act.equals("home")) return "am start -a android.intent.action.MAIN -c android.intent.category.HOME >/dev/null 2>&1";
        if (act.equals("back")) return "input keyevent 4";
        if (act.equals("recents")) return "input keyevent 187";
        if (act.equals("assistant")) return "input keyevent 219";
        if (act.equals("volume_up")) return "input keyevent 24";
        if (act.equals("volume_down")) return "input keyevent 25";
        return act;
    }

    // 动作串行执行：screencap 与 input 并发会撞 input 服务事务
    static final ExecutorService ACTION_POOL = Executors.newSingleThreadExecutor();

    // 用单引号安全包裹，供 su -c 接收
    static String sq(String s) {
        return "'" + s.replace("'", "'\\''") + "'";
    }

    static void runAction(final String act) {
        if (act == null) return;
        final String a = act.trim();
        if (a.length() == 0 || a.equals("none")) return;
        log("ACTION: " + a);
        if (dry) return;
        ACTION_POOL.submit(new Runnable() {
            public void run() {
                try {
                    if (a.startsWith("app:")) {
                        startApp(a.substring(4).trim());
                        return;
                    }
                    if (a.startsWith("svc:")) {
                        String rest = a.substring(4);
                        String[] p = rest.split("\\|");
                        String ac = p[0].trim();
                        String pk = p.length > 1 ? p[1].trim() : "";
                        boolean fg = p.length > 2 && p[2].trim().equals("fg");
                        String ex = p.length > 3 ? p[3].trim() : "";
                        startSvc(ac, pk, fg, ex);
                        return;
                    }
                    if (a.startsWith("dnd:")) {
                        execDoer("dnd", a.substring(4).trim());
                        return;
                    }
                } catch (Throwable t) {
                    log("反射执行失败: " + t);
                }
                // 其余 shell:/dnd:/mail: 等走队列，由 actiond 消费执行
                try {
                    java.io.FileWriter fw = new java.io.FileWriter(dataDir + "/action.queue", true);
                    fw.write(buildCmd(a) + "\n");
                    fw.close();
                } catch (Exception e) {
                    log("写动作队列失败: " + e);
                }
            }
        });
    }

    static void handle(int v, long t) {
        synchronized (LOCK) {
            if (v == 1) { // DOWN
                if (st == ST_WAIT && t - upAt <= dblMs) {
                    st = ST_DOWN2;
                    downAt = t;
                    dblDeadline = 0;
                    dbg("DOWN#2 gap=" + (t - upAt) + "ms");
                } else if (st == ST_IDLE || st == ST_LONG || st == ST_WAIT) {
                    st = ST_DOWN;
                    downAt = t;
                    longDeadline = t + longMs;
                    dbg("DOWN");
                }
            } else if (v == 0) { // UP
                long dur = t - downAt;
                if (st == ST_DOWN) {
                    if (dur >= longMs) {
                        st = ST_LONG;
                        log("GESTURE long (dur=" + dur + "ms)");
                        runAction(onLong);
                    } else {
                        st = ST_WAIT;
                        upAt = t;
                        dblDeadline = t + dblMs;
                        dbg("UP dur=" + dur + "ms");
                    }
                } else if (st == ST_DOWN2) {
                    st = ST_IDLE;
                    log("GESTURE double");
                    runAction(onDouble);
                } else if (st == ST_LONG) {
                    st = ST_IDLE;
                    longDeadline = 0;
                }
            }
        }
    }

    static void checkTimers(long t) {
        synchronized (LOCK) {
            if (st == ST_DOWN && longDeadline > 0 && t >= longDeadline) {
                st = ST_LONG;
                log("GESTURE long (" + longMs + "ms)");
                runAction(onLong);
            }
            if (st == ST_WAIT && dblDeadline > 0 && t >= dblDeadline) {
                st = ST_IDLE;
                log("GESTURE single");
                runAction(onSingle);
            }
        }
        if (t - lastConfCheck > 2000) {
            lastConfCheck = t;
            reloadIfChanged();
        }
    }

    static int u16(byte[] b, int o) {
        return (b[o] & 0xff) | ((b[o + 1] & 0xff) << 8);
    }

    static int i32(byte[] b, int o) {
        return (b[o] & 0xff) | ((b[o + 1] & 0xff) << 8)
             | ((b[o + 2] & 0xff) << 16) | ((b[o + 3] & 0xff) << 24);
    }

    static void probe() throws IOException {
        System.out.println("probe: opening " + dev);
        FileInputStream fis = new FileInputStream(dev);
        byte[] buf = new byte[24];
        long t0 = now();
        int count = 0;
        System.out.println("probe: 请按侧键，采集 20 个事件或 20 秒");
        while (count < 20 && now() - t0 < 20000) {
            int n = fis.read(buf);
            if (n < 24) continue;
            int type = u16(buf, 16);
            int code = u16(buf, 18);
            int value = i32(buf, 20);
            long sec = ((long) i32(buf, 4) & 0xffffffffL) << 32 | (i32(buf, 0) & 0xffffffffL);
            long usec = ((long) i32(buf, 12) & 0xffffffffL) << 32 | (i32(buf, 8) & 0xffffffffL);
            System.out.println("ev type=" + type + " code=" + code + " value=" + value
                    + " ts=" + sec + "." + usec + " (@" + now() + "ms)");
            count++;
        }
        fis.close();
        System.out.println("probe: done " + count + " events");
    }

    static String binderProbe() {
        try {
            Object iam = Class.forName("android.app.ActivityManager")
                    .getMethod("getService").invoke(null);
            return String.valueOf(iam);
        } catch (Throwable t) {
            return "ERR " + t;
        }
    }

    static Object iamObj() throws Exception {
        return Class.forName("android.app.ActivityManager")
                .getMethod("getService").invoke(null);
    }

    static Object mkIntent(String action, String pkg) throws Exception {
        Class<?> ic = Class.forName("android.content.Intent");
        Object i = ic.getConstructor(String.class).newInstance(action);
        if (pkg != null && pkg.length() > 0) {
            ic.getMethod("setPackage", String.class).invoke(i, pkg);
        }
        return i;
    }

    static void execDoer(String... args) {
        if (dry) { log("[dry] doer " + java.util.Arrays.toString(args)); return; }
        StringBuilder sb = new StringBuilder(
                "CLASSPATH=/data/adb/sidekey/bin/doer.jar /system/bin/app_process /system/bin Doer");
        for (String a : args) sb.append(" '").append(a.replace("'", "'\\''")).append('\'');
        String out = dataDir + "/doer.out";
        try {
            new java.io.File(out).delete();
            Process p = new ProcessBuilder("/system/bin/sh", "-c",
                    sb + " >" + out + " 2>&1").redirectErrorStream(true).start();
            boolean done = p.waitFor(5, java.util.concurrent.TimeUnit.SECONDS);
            if (!done) { p.destroy(); log("doer timeout"); }
            java.io.BufferedReader r = new java.io.BufferedReader(new java.io.InputStreamReader(
                    new java.io.FileInputStream(out)));
            String line;
            while ((line = r.readLine()) != null) log("doer: " + line);
            log("doer exit=" + (done ? p.exitValue() : -1));
        } catch (Throwable t) {
            log("doer 启动失败: " + t);
        }
    }

    static void startApp(String pkg) {
        execDoer("start", pkg);
    }

    static void startSvc(String action, String pkg, boolean fg, String extras) {
        execDoer("svc", action, pkg, fg ? "fg" : "bg", extras);
    }

    public static void main(String[] args) throws Exception {
        for (int i = 0; i < args.length; i++) {
            if (args[i].equals("-d") || args[i].equals("--dry-run")) dry = true;
            else if (args[i].equals("-c") && i + 1 < args.length) confPath = args[++i];
        }
        loadConf();
        if (dry) logLevel = 2;

        new File(dataDir + "/screenshots").mkdirs();

        for (String a : args) {
            if (a.equals("--probe")) { probe(); return; }
        }

        log("=== sidekeyd(java) start dry=" + dry + " dev=" + dev + " key=" + keycode
                + " long=" + longMs + " dbl=" + dblMs + " ===");
        log("single='" + onSingle + "' double='" + onDouble + "' long='" + onLong + "'");

        Thread timer = new Thread(new Runnable() {
            public void run() {
                while (true) {
                    try { Thread.sleep(10); } catch (InterruptedException e) { return; }
                    checkTimers(now());
                }
            }
        });
        timer.setDaemon(true);
        timer.start();

        FileInputStream fis = new FileInputStream(dev);
        // 一次 read 可能返回多个 24 字节事件，必须按 n/24 全部解析，否则会丢 up
        byte[] buf = new byte[24 * 64];
        while (true) {
            int n;
            try {
                n = fis.read(buf);
            } catch (IOException e) {
                log("读取失败: " + e);
                break;
            }
            if (n < 24) continue;
            long t = now();
            for (int off = 0; off + 24 <= n; off += 24) {
                int type = u16(buf, off + 16);
                int code = u16(buf, off + 18);
                int value = i32(buf, off + 20);
                if (type != EV_KEY || code != keycode) continue;
                handle(value, t);
            }
        }
    }
}
