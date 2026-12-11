# 安装说明

## 前置条件

| 项 | 要求 |
|---|---|
| Root | KernelSU 或 Magisk（推荐 KernelSU，模块管理更规范） |
| 系统 | ColorOS / OPlus（一加、OPPO 实测；其他机型需自行确认键码） |
| 侧键 | 建议在「设置 → 快捷键」把侧键设成「无」，避免系统动作与本模块同时触发 |

确认自己的 root 环境：

```bash
adb shell su -c id
# 或直接在终端：su -c id
```

## 一、安装

### 方式 A：KernelSU 管理器

1. 把 `sidekey.zip` 传到手机
2. 打开 KernelSU → 模块 → 从本地安装 → 选 zip
3. 重启

### 方式 B：命令行

```bash
# KernelSU
adb push sidekey.zip /data/local/tmp/
adb shell su -c '/data/adb/ksud module install /data/local/tmp/sidekey.zip'

# Magisk
adb push sidekey.zip /data/local/tmp/
adb shell su -c 'magisk --install-module /data/local/tmp/sidekey.zip'

adb reboot
```

### 不想重启就试

```bash
adb shell su -c 'sh /data/adb/modules/sidekey/bin/sidekey restart'
```

## 二、确认键码

**这是最关键的一步**。不同机型侧键的内核键值不一样，抄错就完全收不到事件。

```bash
# 1. 列出输入设备，找到带 gpio-keys 的那个
adb shell su -c 'cat /proc/bus/input/devices | grep -A5 -i gpio'

# 2. 侧键按几下，看哪个 event 有反应
adb shell su -c 'getevent -lt /dev/input/event0'
```

一加 Ace 7（本项目的开发机）实测：

```
/dev/input/event0  (gpio-keys)
  /dev/input/event0: EV_KEY  KEY_??  DOWN
  code 735 (BTN_TRIGGER_HAPPY32)
```

如果按侧键时 `event0` 无输出，换 `event1`、`event2` 继续试。找到后把 `DEVICE` 和 `KEYCODE` 写进配置：

```bash
adb shell su -c 'vi /data/adb/sidekey/config.conf'
```

```sh
DEVICE=/dev/input/event0
KEYCODE=735
```

> 注意：704 是 `BTN_TRIGGER_HAPPY1`，不是这颗侧键。别看到「70x」就抄。

## 三、配置动作

配置在 `/data/adb/sidekey/config.conf`，改完保存 2 秒自动重载，不用重启。

默认是三手势：

```sh
SINGLE_ACTION='svc:oplus.gleanerservice.intent.action.COLLECT_DATA|com.oplus.gleanerservice|fg|triggerType=int:3'
DOUBLE_ACTION='app:com.oplus.camera'
LONG_ACTION='dnd:toggle'
```

| 手势 | 默认行为 |
|---|---|
| 单击 | 唤出小布记忆胶囊 |
| 双击 | 打开相机 |
| 长按 2 秒 | 切换勿扰模式 |

改为别的动作，见 [README 的动作格式表](README.md#动作格式)。

## 四、验证

```bash
# 进程状态
adb shell su -c 'sh /data/adb/modules/sidekey/bin/sidekey status'

# 最近手势日志
adb shell su -c 'sh /data/adb/modules/sidekey/bin/sidekey log 20'

# 直接看日志文件
adb shell su -c 'tail -n 30 /data/adb/sidekey/sidekey.log'
```

正常工作的日志长这样：

```
[12-11 22:11:47] GESTURE single
[12-11 22:11:47] ACTION: svc:oplus.gleanerservice.intent.action.COLLECT_DATA|...|triggerType=int:3
[12-11 22:11:48] doer: startService=ComponentInfo{com.oplus.gleanerservice/...DataCollectService}
[12-11 22:11:48] doer exit=0
```

按侧键没有任何日志 → 键码错了，回第二步。

## 五、卸载

管理器里禁用或删除模块，重启即可。用户配置留在 `/data/adb/sidekey/` 不会被删，重装后直接沿用。

彻底清理：

```bash
adb shell su -c 'rm -rf /data/adb/sidekey'
```

## 故障排查

| 现象 | 原因 | 处理 |
|---|---|---|
| 按侧键无日志 | `KEYCODE` 或 `DEVICE` 不对 | `getevent -lt` 重新抓 |
| 日志有 GESTURE 无 ACTION | 动作字符串格式错 | 对照 README 的动作格式表 |
| `doer: Failed transaction` | 动作交给了后台 shell 执行 | 确认用的是 `svc:` / `app:` / `dnd:`，不要用 `shell:am` |
| 单击没反应但双击正常 | 系统侧键还开着，抢了单击 | 设置里把侧键设为「无」 |
| 息屏后侧键失灵 | ColorOS 输入策略挂起 evdev | 点亮屏幕后使用 |
| 守护掉了 | 被系统杀 | `watchdog.sh` 15 秒会拉起；也可 `sidekey restart` |
