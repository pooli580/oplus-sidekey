#!/system/bin/sh
# build.sh — 在手机 Termux 里编译 C 版守护
# 用法：sh build.sh        编到当前目录 sidekeyd
#       sh build.sh --use  编译并切换 watchdog 使用 C 版
set -e
cd "$(dirname "$0")" 2>/dev/null || true

if ! command -v clang >/dev/null 2>&1; then
    echo "缺少 clang，先执行： pkg install clang"
    exit 1
fi

echo "== 编译 sidekeyd.c =="
clang -O2 -Wall -Wextra -o sidekeyd sidekeyd.c
echo "== 完成：$(pwd)/sidekeyd =="
ls -l sidekeyd

if [ "$1" = "--use" ]; then
    WD=watchdog.sh
    cp -f "$WD" "$WD.bak"
    sed -i 's#^DAEMON=.*#DAEMON=$MODDIR/bin/sidekeyd#' "$WD"
    echo "== 已切换 watchdog 到 C 版（原文件备份为 $WD.bak）=="
    echo "执行 sidekey restart 生效"
fi
