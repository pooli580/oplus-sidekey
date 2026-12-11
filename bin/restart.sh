#!/system/bin/sh
# 重启 actiond + daemon。顺序重要：actiond 先起，daemon 后起。
DATA=${SIDEKEY_DATA:-/data/adb/sidekey}
echo "== restart $(date '+%m-%d %H:%M:%S') =="
for p in $(pgrep -f "com.sidekey.Main" 2>/dev/null); do kill -9 "$p" 2>/dev/null; done
for p in $(pgrep -f "bin/actiond.sh" 2>/dev/null); do kill -9 "$p" 2>/dev/null; done
for p in $(pgrep -f "bin/daemon.sh" 2>/dev/null); do kill -9 "$p" 2>/dev/null; done
sleep 0.5
setsid sh "$DATA/bin/actiond.sh" >> "$DATA/actiond.out" 2>&1 &
sleep 0.6
setsid sh "$DATA/bin/daemon.sh" >> "$DATA/sidekeyd.out" 2>&1 &
sleep 1.2
echo "--- procs ---"
ps -A -o PID,CMD 2>/dev/null | grep -E "com.sidekey.Main|actiond.sh" | grep -v grep
echo "--- actiond.log tail ---"
tail -3 "$DATA/action.log" 2>/dev/null
