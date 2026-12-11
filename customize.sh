# customize.sh — 安装时执行（Magisk set_perm API，KernelSU 兼容）
SKIPUNZIP=0

ui_print "*******************************"
ui_print "  OPlus SideKey  v1.1.0"
ui_print "  一加 / OPPO 侧键三手势"
ui_print "  evdev 输入层 · 不 hook 框架"
ui_print "*******************************"

# 全局可执行
set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/bin/sidekeyd.sh" 0 0 0755
set_perm "$MODPATH/bin/watchdog.sh" 0 0 0755
set_perm "$MODPATH/bin/sidekey"    0 0 0755
set_perm "$MODPATH/service.sh"     0 0 0755
set_perm "$MODPATH/action.sh"      0 0 0755
set_perm "$MODPATH/uninstall.sh"   0 0 0755

mkdir -p /data/adb/sidekey/screenshots
if [ -f /data/adb/sidekey/config.conf ]; then
    ui_print "- 保留已有配置 /data/adb/sidekey/config.conf"
else
    cp -f "$MODPATH/config.conf" /data/adb/sidekey/config.conf
    ui_print "- 已写入默认配置"
fi

ui_print "- 安装完成，重启或执行："
ui_print "  su -c 'sh /data/adb/modules/sidekey/bin/sidekey restart'"
