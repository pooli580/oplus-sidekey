#!/system/bin/sh
# daemon.sh —— 启动 Java 守护（app_process，阻塞 read 实时读 evdev）
# 用法：sh daemon.sh [--dry-run]
# 保护：单实例锁 + 自身被 watchdog 监控

MODDIR=${0%/*}
DATA=${SIDEKEY_DATA:-/data/adb/sidekey}
CONF=$DATA/config.conf
JAR=$DATA/bin/sidekey.jar
OUT=$DATA/sidekeyd.out
LOCK=$DATA/.sidekeyd.lock
MAX_OUT=262144

MODE=""
[ "$1" = "--dry-run" ] && MODE="-d"

[ -f "$CONF" ] || { echo "missing config: $CONF" >&2; exit 1; }
[ -f "$JAR" ]  || { echo "missing jar: $JAR" >&2; exit 1; }

# ---- 单实例 ----
if [ -d "$LOCK" ]; then
    old=$(cat "$LOCK/pid" 2>/dev/null)
    if [ -n "$old" ] && kill -0 "$old" 2>/dev/null; then
        echo "already running pid=$old" >&2
        exit 0
    fi
    rm -rf "$LOCK"
fi
mkdir -p "$LOCK" || exit 1
echo $$ > "$LOCK/pid"
trap 'rm -rf "$LOCK"' EXIT INT TERM HUP

# ---- 清掉遗留的 app_process ----
pkill -f com.sidekey.Main 2>/dev/null

# ---- 输出轮转 ----
if [ -f "$OUT" ]; then
    sz=$(wc -c < "$OUT" 2>/dev/null || echo 0)
    [ "$sz" -gt "$MAX_OUT" ] && tail -n 400 "$OUT" > "$OUT.tmp" && mv "$OUT.tmp" "$OUT"
fi

echo "[$(date '+%m-%d %H:%M:%S')] daemon start mode=${MODE:-real} jar=$JAR" >> "$OUT"

# ---- 前台跑，让 watchdog 能按命令行 pgrep ----
env CLASSPATH="$JAR" app_process /system/bin com.sidekey.Main $MODE >> "$OUT" 2>&1 &
child=$!
wait "$child"
rc=$?
echo "[$(date '+%m-%d %H:%M:%S')] daemon exit rc=$rc" >> "$OUT"
rm -rf "$LOCK"
exit $rc
