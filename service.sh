#!/system/bin/sh
# service.sh — KernelSU/Magisk late_start service 阶段执行
# 只做三件事：准备数据目录、同步默认配置、以 setsid 拉起看门狗

MODDIR=${0%/*}
DATA=/data/adb/sidekey
export MODDIR DATA

mkdir -p "$DATA/screenshots" 2>/dev/null
[ -f "$DATA/config.conf" ] || cp -f "$MODDIR/config.conf" "$DATA/config.conf" 2>/dev/null

# 清掉上一轮残留
pkill -f "bin/daemon.sh" 2>/dev/null
pkill -f "bin/watchdog.sh" 2>/dev/null
rm -f "$DATA/.sidekeyd.lock" "$DATA/ev.fifo" 2>/dev/null

setsid sh "$MODDIR/bin/watchdog.sh" >/dev/null 2>&1 &
