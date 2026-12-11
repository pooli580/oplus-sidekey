#!/system/bin/sh
# 独立动作执行器。
# 由 watchdog 以独立 shell 进程启动，绝不从 app_process fork：
# app_process 已建立的 binder 上下文会被子进程继承，导致 am 的
# ActivityManager 事务失败（Failed transaction 2147483646）。
DATA=${SIDEKEY_DATA:-/data/adb/sidekey}
Q="$DATA/action.queue"
LOG="$DATA/action.log"
mkdir -p "$DATA" 2>/dev/null
[ -f "$Q" ] || : > "$Q"
: >> "$LOG"
echo "[$(date '+%m-%d %H:%M:%S')] actiond start pid=$$" >> "$LOG"
while true; do
  if [ -s "$Q" ]; then
    P="$Q.proc"
    if mv "$Q" "$P" 2>/dev/null; then
      : > "$Q"
      while IFS= read -r cmd; do
        case "$cmd" in ''|'#'*) continue ;; esac
        printf '[%s] RUN %s\n' "$(date '+%m-%d %H:%M:%S')" "$cmd" >> "$LOG"
        sh -c "$cmd" >> "$LOG" 2>&1
        printf '[%s] rc=%s\n' "$(date '+%m-%d %H:%M:%S')" "$?" >> "$LOG"
      done < "$P"
      rm -f "$P"
    fi
  fi
  sleep 0.5
done
