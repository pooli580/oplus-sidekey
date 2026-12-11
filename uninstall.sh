#!/system/bin/sh
# uninstall.sh — 卸载模块时停进程
# 注意：故意保留 /data/adb/sidekey（配置、日志、截图），重装后直接接着用。
# 需要彻底清理时手动执行：rm -rf /data/adb/sidekey

pkill -f "bin/sidekeyd.sh" 2>/dev/null
pkill -f "bin/watchdog.sh" 2>/dev/null
pkill -f "getevent -t /dev/input/event0" 2>/dev/null
rm -f /data/adb/sidekey/.sidekeyd.lock /data/adb/sidekey/ev.fifo /data/adb/sidekey/.state 2>/dev/null
