/*
 * sidekeyd.c — 一加 Ace 7 侧键三手势守护（C 版，可选增强）
 *
 * 比 shell 版强的地方：
 *   - 直接 read() evdev，零 fork、微秒级判定
 *   - 支持 EVIOCGRAB 独占设备（系统彻底收不到侧键）
 *   - 一个 poll() 循环同时处理事件和定时器，无双进程状态同步问题
 *
 * 编译（Termux，手机原生）：
 *   pkg install clang
 *   clang -O2 -Wall -o sidekeyd sidekeyd.c
 *
 * 编译（NDK 交叉）：
 *   $NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android31-clang \
 *       -O2 -Wall -static -o sidekeyd sidekeyd.c
 *
 * 运行：sidekeyd [-d] [-c config.conf]
 *   -d  dry-run，只打印手势不执行动作
 */

#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <time.h>
#include <signal.h>
#include <poll.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <linux/input.h>

#define DEFAULT_DEV    "/dev/input/event0"
#define DEFAULT_KEY    704          /* BTN_TRIGGER_HAPPY32 */
#define DEFAULT_LONG   450
#define DEFAULT_DBL    300
#define DEFAULT_CONF   "/data/adb/sidekey/config.conf"
#define DEFAULT_LOG    "/data/adb/sidekey/sidekey.log"
#define ACTION_MAX     512

static volatile sig_atomic_t g_stop = 0;
static int g_dry = 0;
static int g_debug = 1;

struct cfg {
    char dev[256];
    int  keycode;
    int  long_ms;
    int  dbl_ms;
    int  grab;
    int  log_level;
    char on_single[ACTION_MAX];
    char on_double[ACTION_MAX];
    char on_long[ACTION_MAX];
    char logpath[256];
};

static struct cfg C;

static long long now_ms(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static void on_sig(int s) { (void)s; g_stop = 1; }

static void logmsg(const char *fmt, ...)
{
    if (C.log_level < 1) return;
    FILE *f = fopen(C.logpath, "a");
    if (!f) return;
    time_t t = time(NULL);
    struct tm tm;
    localtime_r(&t, &tm);
    fprintf(f, "[%02d-%02d %02d:%02d:%02d] ", tm.tm_mon + 1, tm.tm_mday,
            tm.tm_hour, tm.tm_min, tm.tm_sec);
    va_list ap;
    va_start(ap, fmt);
    vfprintf(f, fmt, ap);
    va_end(ap);
    fputc('\n', f);
    fclose(f);
}

/* 去掉行尾空白和包裹引号 */
static void trim(char *s)
{
    char *p = s;
    while (*p == ' ' || *p == '\t') p++;
    if (p != s) memmove(s, p, strlen(p) + 1);
    size_t n = strlen(s);
    while (n > 0 && (s[n-1] == '\n' || s[n-1] == '\r' || s[n-1] == ' ' || s[n-1] == '\t'))
        s[--n] = 0;
    n = strlen(s);
    if (n >= 2 && ((s[0] == '\'' && s[n-1] == '\'') || (s[0] == '"' && s[n-1] == '"'))) {
        memmove(s, s + 1, n - 2);
        s[n-2] = 0;
    }
}

static void cfg_defaults(void)
{
    memset(&C, 0, sizeof(C));
    snprintf(C.dev, sizeof(C.dev), "%s", DEFAULT_DEV);
    snprintf(C.logpath, sizeof(C.logpath), "%s", DEFAULT_LOG);
    C.keycode = DEFAULT_KEY;
    C.long_ms = DEFAULT_LONG;
    C.dbl_ms  = DEFAULT_DBL;
    C.log_level = 1;
    snprintf(C.on_single, sizeof(C.on_single), "screenshot");
    snprintf(C.on_double, sizeof(C.on_double), "app:com.oplus.camera");
    snprintf(C.on_long,   sizeof(C.on_long),   "home");
}

static void cfg_load(const char *path)
{
    FILE *f = fopen(path, "r");
    if (!f) return;
    char line[1024], key[128], val[ACTION_MAX];
    while (fgets(line, sizeof(line), f)) {
        char *p = line;
        while (*p == ' ' || *p == '\t') p++;
        if (*p == '#' || *p == 0 || *p == '\n') continue;
        if (sscanf(p, "%127[^=]=%511[^\n]", key, val) != 2) continue;
        trim(key); trim(val);
        if      (!strcmp(key, "DEVICE"))        snprintf(C.dev, sizeof(C.dev), "%s", val);
        else if (!strcmp(key, "KEYCODE"))       C.keycode = atoi(val);
        else if (!strcmp(key, "LONG_PRESS_MS")) C.long_ms = atoi(val);
        else if (!strcmp(key, "DOUBLE_TAP_MS")) C.dbl_ms = atoi(val);
        else if (!strcmp(key, "GRAB"))          C.grab = atoi(val);
        else if (!strcmp(key, "LOG_LEVEL"))     C.log_level = atoi(val);
        else if (!strcmp(key, "SINGLE_ACTION")) snprintf(C.on_single, ACTION_MAX, "%s", val);
        else if (!strcmp(key, "DOUBLE_ACTION")) snprintf(C.on_double, ACTION_MAX, "%s", val);
        else if (!strcmp(key, "LONG_ACTION"))   snprintf(C.on_long,   ACTION_MAX, "%s", val);
    }
    fclose(f);
    if (C.long_ms < 100) C.long_ms = DEFAULT_LONG;
    if (C.dbl_ms < 50)   C.dbl_ms = DEFAULT_DBL;
}

/* fork 一个 sh 执行动作；父进程立刻返回，不阻塞事件循环 */
static void run_action(const char *act)
{
    if (!act || !*act || !strcmp(act, "none")) return;
    logmsg("ACTION: %s", act);
    if (g_dry) return;

    char cmd[ACTION_MAX + 256];
    if (!strncmp(act, "shell:", 6)) {
        snprintf(cmd, sizeof(cmd), "%s", act + 6);
    } else if (!strncmp(act, "app:", 4)) {
        snprintf(cmd, sizeof(cmd), "monkey -p '%s' -c android.intent.category.LAUNCHER 1", act + 4);
    } else if (!strncmp(act, "keyevent:", 9)) {
        snprintf(cmd, sizeof(cmd), "input keyevent %s", act + 9);
    } else if (!strcmp(act, "screenshot")) {
        snprintf(cmd, sizeof(cmd), "screencap -p /data/adb/sidekey/screenshots/sk_$(date +%%s).png");
    } else if (!strcmp(act, "camera")) {
        snprintf(cmd, sizeof(cmd), "am start -a android.media.action.STILL_IMAGE_CAMERA");
    } else if (!strcmp(act, "home")) {
        snprintf(cmd, sizeof(cmd), "input keyevent 3");
    } else if (!strcmp(act, "back")) {
        snprintf(cmd, sizeof(cmd), "input keyevent 4");
    } else if (!strcmp(act, "recents")) {
        snprintf(cmd, sizeof(cmd), "input keyevent 187");
    } else if (!strcmp(act, "assistant")) {
        snprintf(cmd, sizeof(cmd), "input keyevent 219");
    } else if (!strcmp(act, "volume_up")) {
        snprintf(cmd, sizeof(cmd), "input keyevent 24");
    } else if (!strcmp(act, "volume_down")) {
        snprintf(cmd, sizeof(cmd), "input keyevent 25");
    } else {
        snprintf(cmd, sizeof(cmd), "%s", act);
    }

    pid_t pid = fork();
    if (pid == 0) {
        setsid();
        int nul = open("/dev/null", O_RDWR);
        if (nul >= 0) { dup2(nul, 0); dup2(nul, 1); dup2(nul, 2); if (nul > 2) close(nul); }
        execl("/system/bin/sh", "sh", "-c", cmd, (char *)NULL);
        _exit(127);
    }
}

enum gstate { ST_IDLE, ST_DOWN, ST_LONG, ST_WAIT, ST_DOWN2 };

int main(int argc, char **argv)
{
    cfg_defaults();

    const char *conf = DEFAULT_CONF;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-d")) g_dry = 1;
        else if (!strcmp(argv[i], "-c") && i + 1 < argc) conf = argv[++i];
    }
    cfg_load(conf);
    if (g_dry) C.log_level = 2;

    signal(SIGINT, on_sig);
    signal(SIGTERM, on_sig);
    signal(SIGPIPE, SIG_IGN);

    int fd = open(C.dev, O_RDONLY);
    if (fd < 0) {
        logmsg("!! open %s: %s", C.dev, strerror(errno));
        return 1;
    }

    if (C.grab) {
        if (ioctl(fd, EVIOCGRAB, 1) < 0)
            logmsg("EVIOCGRAB 失败: %s（继续，不加独占）", strerror(errno));
        else
            logmsg("EVIOCGRAB 成功，系统收不到本设备事件");
    }

    logmsg("=== sidekeyd(c) start dry=%d dev=%s key=%d long=%d dbl=%d grab=%d ===",
           g_dry, C.dev, C.keycode, C.long_ms, C.dbl_ms, C.grab);

    enum gstate st = ST_IDLE;
    long long down_at = 0, up_at = 0, long_deadline = 0, dbl_deadline = 0;
    long long last_conf_check = now_ms();
    struct stat conf_st, prev_st;
    stat(conf, &prev_st);
    struct input_event ev;
    ssize_t n;

    while (!g_stop) {
        long long t = now_ms();

        /* 定时器：长按 / 单击窗口 */
        if (st == ST_DOWN && long_deadline && t >= long_deadline) {
            st = ST_LONG;
            logmsg("GESTURE long (%dms)", C.long_ms);
            run_action(C.on_long);
        }
        if (st == ST_WAIT && dbl_deadline && t >= dbl_deadline) {
            st = ST_IDLE;
            logmsg("GESTURE single");
            run_action(C.on_single);
        }

        /* 配置热重载：2 秒检查一次 */
        if (t - last_conf_check > 2000) {
            last_conf_check = t;
            if (stat(conf, &conf_st) == 0 &&
                (conf_st.st_mtime != prev_st.st_mtime || conf_st.st_size != prev_st.st_size)) {
                prev_st = conf_st;
                cfg_load(conf);
                logmsg("配置已重载: single='%s' double='%s' long='%s'",
                       C.on_single, C.on_double, C.on_long);
                st = ST_IDLE;
            }
        }

        /* 最多阻塞 20ms 等事件；超时就回循环顶部检查定时器 */
        struct pollfd pfd;
        pfd.fd = fd;
        pfd.events = POLLIN;
        pfd.revents = 0;
        int pr = poll(&pfd, 1, 20);
        if (pr < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (pr == 0) continue;
        if (!(pfd.revents & POLLIN)) continue;
        n = read(fd, &ev, sizeof(ev));
        if (n != (ssize_t)sizeof(ev)) continue;

        if (ev.type != EV_KEY || ev.code != C.keycode) continue;

        t = (long long)ev.time.tv_sec * 1000 + ev.time.tv_usec / 1000;

        if (ev.value == 1) {           /* DOWN */
            if (st == ST_WAIT && t - up_at <= C.dbl_ms) {
                st = ST_DOWN2;
                down_at = t;
                dbl_deadline = 0;
                if (g_debug >= 2) logmsg("DOWN#2 gap=%lldms", t - up_at);
            } else if (st == ST_IDLE || st == ST_LONG || st == ST_WAIT) {
                st = ST_DOWN;
                down_at = t;
                long_deadline = t + C.long_ms;
                if (g_debug >= 2) logmsg("DOWN");
            }
        } else if (ev.value == 0) {    /* UP */
            long long dur = t - down_at;
            switch (st) {
            case ST_DOWN:
                if (dur >= C.long_ms) {
                    st = ST_LONG;
                    logmsg("GESTURE long (dur=%lldms)", dur);
                    run_action(C.on_long);
                } else {
                    st = ST_WAIT;
                    up_at = t;
                    dbl_deadline = t + C.dbl_ms;
                    if (g_debug >= 2) logmsg("UP dur=%lldms", dur);
                }
                break;
            case ST_DOWN2:
                st = ST_IDLE;
                logmsg("GESTURE double");
                run_action(C.on_double);
                break;
            case ST_LONG:
                st = ST_IDLE;
                long_deadline = 0;
                break;
            default:
                break;
            }
        }
    }

    if (C.grab) ioctl(fd, EVIOCGRAB, 0);
    close(fd);
    logmsg("=== sidekeyd(c) stop ===");
    return 0;
}
