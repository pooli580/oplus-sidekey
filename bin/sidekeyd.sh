#!/system/bin/sh
# sidekeyd.sh — 一加 Ace 7 侧键三手势守护（输入层 evdev）
# 用法：sh sidekeyd.sh [--dry-run]
#   --dry-run  只记录识别结果，不执行动作
# 依赖：root、toybox getevent、/dev/input/event0 可读

MODDIR=${MODDIR:-/data/adb/modules/sidekey}
DATA=${DATA_DIR:-/data/adb/sidekey}
CONF=$DATA/config.conf
STATE=$DATA/.state
FIFO=$DATA/ev.fifo
LOG=$DATA/sidekey.log
LOCK=$DATA/.sidekeyd.lock
DRYRUN=0
[ "$1" = "--dry-run" ] && DRYRUN=1

mkdir -p "$DATA" 2>/dev/null
[ -f "$CONF" ] || cp -f "$MODDIR/config.conf" "$CONF" 2>/dev/null

# ---------- 默认值 ----------
DEVICE=/dev/input/event0
KEYCODE=704
LONG_PRESS_MS=450
DOUBLE_TAP_MS=300
SINGLE_ACTION=screenshot
DOUBLE_ACTION='app:com.oplus.camera'
LONG_ACTION=home
LOG_LEVEL=1
GRAB=0

[ -f "$CONF" ] && . "$CONF"

[ "$DRYRUN" -eq 1 ] && LOG_LEVEL=2

# ---------- 单实例 ----------
if [ -f "$LOCK" ]; then
    old=$(cat "$LOCK" 2>/dev/null)
    if [ -n "$old" ] && [ -d "/proc/$old" ]; then
        echo "sidekeyd already running (pid $old)" >&2
        exit 0
    fi
fi
echo $$ > "$LOCK"
trap 'rm -f "$LOCK"; exit 0' INT TERM EXIT

# ---------- 日志 ----------
LOG_COUNT=0
log() {
    [ "$LOG_LEVEL" -lt 1 ] && return 0
    echo "[$(date '+%m-%d %H:%M:%S')] $*" >> "$LOG"
    LOG_COUNT=$((LOG_COUNT + 1))
    # 每 200 条检查一次大小，避免每个事件都 fork wc
    if [ "$LOG_COUNT" -ge 200 ]; then
        LOG_COUNT=0
        sz=$(wc -c < "$LOG" 2>/dev/null)
        if [ -n "$sz" ] && [ "$sz" -gt 262144 ]; then
            tail -n 400 "$LOG" > "$LOG.tmp" 2>/dev/null && mv -f "$LOG.tmp" "$LOG"
        fi
    fi
}
dbg() { [ "$LOG_LEVEL" -ge 2 ] && log "$*"; return 0; }

log "=== sidekeyd start (dry_run=$DRYRUN device=$DEVICE key=$KEYCODE) ==="
log "config: single='$SINGLE_ACTION' double='$DOUBLE_ACTION' long='$LONG_ACTION' long_ms=$LONG_PRESS_MS dbl_ms=$DOUBLE_TAP_MS"

if [ ! -e "$DEVICE" ]; then
    log "!! $DEVICE 不存在，退出"
    exit 1
fi

# ---------- 工具函数 ----------
# 毫秒级 sleep（不依赖 awk）
sleep_ms() {
    ms=$1
    if [ "$ms" -lt 1000 ]; then
        sleep "0.$(printf '%03d' "$ms")"
    else
        sleep "$((ms / 1000)).$(printf '%03d' $((ms % 1000)))"
    fi
}

mkdir -p "$DATA/screenshots" 2>/dev/null

run_action() {
    act=$1
    [ -z "$act" ] && return 0
    [ "$act" = none ] && return 0
    if [ "$DRYRUN" -eq 1 ]; then
        log "DRYRUN action: $act"
        return 0
    fi
    log "ACTION: $act"
    case "$act" in
        shell:*)    ( sh -c "${act#shell:}" >/dev/null 2>&1 & ) ;;
        app:*)      ( monkey -p "${act#app:}" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 & ) ;;
        keyevent:*) ( input keyevent "${act#keyevent:}" >/dev/null 2>&1 & ) ;;
        screenshot) ( screencap -p "$DATA/screenshots/sk_$(date +%s).png" >/dev/null 2>&1 & ) ;;
        camera)     ( am start -a android.media.action.STILL_IMAGE_CAMERA >/dev/null 2>&1 & ) ;;
        home)       ( input keyevent 3 >/dev/null 2>&1 & ) ;;
        back)       ( input keyevent 4 >/dev/null 2>&1 & ) ;;
        recents)    ( input keyevent 187 >/dev/null 2>&1 & ) ;;
        assistant)  ( input keyevent 219 >/dev/null 2>&1 & ) ;;
        volume_up)  ( input keyevent 24 >/dev/null 2>&1 & ) ;;
        volume_down)( input keyevent 25 >/dev/null 2>&1 & ) ;;
        *)          log "未知动作，按 shell 处理: $act"; ( sh -c "$act" >/dev/null 2>&1 & ) ;;
    esac
    return 0
}

read_state() {
    st=idle
    [ -f "$STATE" ] && read -r st < "$STATE" 2>/dev/null
    [ -z "$st" ] && st=idle
    echo "$st"
}

# ---------- 定时器 ----------
long_timer() {
    d=$1
    (
        sleep_ms "$LONG_PRESS_MS"
        cur=$(read_state)
        if [ "$cur" = "down:$d" ]; then
            echo "long:$d" > "$STATE"
            log "GESTURE long (${LONG_PRESS_MS}ms)"
            run_action "$LONG_ACTION"
        fi
    ) &
}

single_timer() {
    u=$1
    (
        sleep_ms "$DOUBLE_TAP_MS"
        cur=$(read_state)
        if [ "$cur" = "wait:$u" ]; then
            echo idle > "$STATE"
            log "GESTURE single"
            run_action "$SINGLE_ACTION"
        fi
    ) &
}

# ---------- 配置热重载 ----------
conf_mtime() { stat -c %Y "$CONF" 2>/dev/null || echo 0; }
CM=$(conf_mtime)
last_check=0

reload_conf() {
    old_dev=$DEVICE
    . "$CONF"
    CM=$(conf_mtime)
    log "配置已重载: single='$SINGLE_ACTION' double='$DOUBLE_ACTION' long='$LONG_ACTION'"
    if [ "$old_dev" != "$DEVICE" ]; then
        log "DEVICE 变更 -> 需要重启守护"
        exit 3
    fi
}

# ---------- 事件源 ----------
rm -f "$FIFO"
mkfifo "$FIFO" 2>/dev/null || { log "!! 无法创建 fifo"; exit 1; }

getevent -t "$DEVICE" > "$FIFO" 2>/dev/null &
GE_PID=$!
echo idle > "$STATE"
log "getevent pid=$GE_PID"

exec 3< "$FIFO"

while IFS= read -r line <&3; do
    # 每 20 个事件检查一次配置 mtime（节流，避免 stat 风暴）
    last_check=$((last_check + 1))
    if [ "$last_check" -ge 20 ]; then
        last_check=0
        now_m=$(conf_mtime)
        [ "$now_m" != "$CM" ] && reload_conf
    fi

    # 行格式：[  510746.192034] 0001 02c0 00000001
    set -- $line
    [ $# -eq 5 ] || continue
    [ "$3" = "0001" ] || continue
    code=$((0x$4))
    [ "$code" -eq "$KEYCODE" ] || continue

    ts=${2%]}
    s=${ts%%.*}
    f=${ts#*.}
    now=$((s * 1000 + f / 1000))
    v=$((0x$5))

    case "$v" in
    1) # DOWN
        cur=$(read_state)
        case "$cur" in
        wait:*)
            prev=${cur#wait:}
            if [ $((now - prev)) -le "$DOUBLE_TAP_MS" ]; then
                echo "down2:$now" > "$STATE"
                dbg "DOWN#2 gap=$((now - prev))ms -> double pending"
            else
                echo "down:$now" > "$STATE"
                dbg "DOWN (双击窗口已过 gap=$((now - prev))ms)"
                long_timer "$now"
            fi
            ;;
        down:*|down2:*)
            dbg "DOWN 重复，忽略"
            ;;
        *)
            echo "down:$now" > "$STATE"
            dbg "DOWN"
            long_timer "$now"
            ;;
        esac
        ;;
    0) # UP
        cur=$(read_state)
        case "$cur" in
        down:*)
            d=${cur#down:}
            dur=$((now - d))
            if [ "$dur" -ge "$LONG_PRESS_MS" ]; then
                echo "long:$d" > "$STATE"
                log "GESTURE long (dur=${dur}ms)"
                run_action "$LONG_ACTION"
            else
                echo "wait:$now" > "$STATE"
                dbg "UP dur=${dur}ms -> 等待双击窗口"
                single_timer "$now"
            fi
            ;;
        down2:*)
            echo idle > "$STATE"
            log "GESTURE double"
            run_action "$DOUBLE_ACTION"
            ;;
        long:*)
            echo idle > "$STATE"
            dbg "UP 结束长按"
            ;;
        *)
            dbg "UP (stale)"
            ;;
        esac
        ;;
    esac
done

log "getevent 已退出，守护结束"
kill "$GE_PID" 2>/dev/null
rm -f "$FIFO"
exit 0
