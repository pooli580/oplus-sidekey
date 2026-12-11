#!/system/bin/sh
# action.sh — KernelSU 模块卡片的「动作」按钮
# 输出会直接显示在 KernelSU 管理器里

DATA=/data/adb/sidekey
MODDIR=${0%/*}

echo "=== 进程 ==="
if pgrep -f "bin/sidekeyd.sh" >/dev/null 2>&1; then
    echo "sidekeyd : running (pid $(pgrep -f 'bin/sidekeyd.sh' | head -1))"
else
    echo "sidekeyd : STOPPED"
fi
if pgrep -f "bin/watchdog.sh" >/dev/null 2>&1; then
    echo "watchdog : running"
else
    echo "watchdog : STOPPED"
fi

echo ""
echo "=== 手势映射 ==="
if [ -f "$DATA/config.conf" ]; then
    . "$DATA/config.conf"
    echo "single (${DOUBLE_TAP_MS}ms 内 1 次) : $SINGLE_ACTION"
    echo "double (间隔 <${DOUBLE_TAP_MS}ms)  : $DOUBLE_ACTION"
    echo "long   (>${LONG_PRESS_MS}ms 按住)  : $LONG_ACTION"
    echo "device : $DEVICE   keycode : $KEYCODE"
else
    echo "缺少 $DATA/config.conf"
fi

echo ""
echo "=== 最近动作日志 ==="
[ -f "$DATA/sidekey.log" ] && tail -n 12 "$DATA/sidekey.log" || echo "(无日志)"

echo ""
echo "--- 长按此按钮或执行下面命令重启守护 ---"
echo "sh $MODDIR/bin/sidekey restart"
