#!/system/bin/sh
# watchdog.sh — 等开机完成后常驻，sidekeyd 掉线自动拉起
# 由 service.sh 以 setsid 启动

MODDIR=${MODDIR:-/data/adb/modules/sidekey}
DATA=${DATA_DIR:-/data/adb/sidekey}
LOG=$DATA/watchdog.log
DAEMON=$MODDIR/bin/daemon.sh

mkdir -p "$DATA" 2>/dev/null
wlog() { echo "[$(date '+%F %T')] $*" >> "$LOG"; }

# 日志轮转
sz=$(wc -c < "$LOG" 2>/dev/null)
if [ -n "$sz" ] && [ "$sz" -gt 131072 ]; then
    tail -n 300 "$LOG" > "$LOG.tmp" 2>/dev/null && mv -f "$LOG.tmp" "$LOG"
fi

# 等 boot_completed，最多 3 分钟
i=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$i" -lt 180 ]; do
    sleep 1
    i=$((i + 1))
done
sleep 3

wlog "watchdog start (boot_completed=$(getprop sys.boot_completed))"

# 动作执行器必须就位：它负责执行 am/settings 等需要干净 binder 的命令，
# 不能从 app_process fork 出来（否则 Failed transaction 2147483646）。
if ! pgrep -f "bin/actiond.sh" >/dev/null 2>&1; then
    wlog "actiond 启动"
    setsid sh "$DATA/bin/actiond.sh" >> "$DATA/actiond.out" 2>&1 &
    sleep 1
fi

while true; do
    if ! pgrep -f "bin/actiond.sh" >/dev/null 2>&1; then
        wlog "actiond 不在运行，拉起"
        setsid sh "$DATA/bin/actiond.sh" >> "$DATA/actiond.out" 2>&1 &
    fi
    if ! pgrep -f "bin/daemon.sh" >/dev/null 2>&1; then
        wlog "sidekeyd 不在运行，拉起"
        setsid sh "$DAEMON" >> "$DATA/sidekeyd.out" 2>&1 &
    fi
    sleep 15
done
