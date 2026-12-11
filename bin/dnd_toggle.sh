#!/system/bin/sh
# dnd_toggle.sh —— 切换勿扰，全程走 su 拿回正常 binder 上下文
LOG=/data/adb/sidekey/dnd.log

log() { echo "[$(date +%H:%M:%S)] $*" >> "$LOG"; }

log "begin uid=$(id -u) ctx=$(cat /proc/self/attr/current 2>/dev/null)"

z=$(su -c 'settings get global zen_mode' 2>&1)
log "zen_mode=[$z]"

if [ "$z" = "0" ]; then
    out=$(su -c 'cmd notification set_dnd on' 2>&1)
    log "set on rc=$? out=[$out]"
else
    out=$(su -c 'cmd notification set_dnd off' 2>&1)
    log "set off rc=$? out=[$out]"
fi

log "after=[$(su -c 'settings get global zen_mode' 2>&1)]"
