# OPlus SideKey

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

把一加 / OPPO 的**侧键**改成三手势自定义控制器：单击、双击、长按各干一件事。

走**输入层**，直接读 `/dev/input/event0`——不 hook 框架、不改系统 APK、不依赖系统侧键开关，跟 ColorOS 升级基本无关。

开发机：一加 Ace 7（ColorOS / Android 15）。

> English: A KernelSU module that turns the OnePlus/OPPO side button into a three-gesture controller (single / double / long press). Pure evdev input layer — no framework hooks, no system APK patching.

---

## 特性

| 能力 | 说明 |
|---|---|
| 三手势 | 单击 / 双击 / 长按，阈值可调，状态机用时间戳判定 |
| 配置热加载 | 改 `config.conf` 保存即生效，2 秒轮询 mtime，不用重启 |
| 掉线自愈 | `watchdog.sh` 每 15 秒巡检，守护被杀自动拉起 |
| 零冲突 | 系统侧键关掉后内核照常上报，本模块独占消费，不需要 `EVIOCGRAB` |
| 动作丰富 | 起 Activity、起 Service（可带 extras）、切勿扰、模拟按键、截图、任意 shell |
| 无 native 依赖 | 守护是纯 Java（`app_process`），不需要 NDK / Termux / clang |

## 它解决的两个真问题

**1. 后台进程跑不了 `am` / `input` / `settings`**

在 root 常驻进程里执行 `am start`、`input keyevent`、`settings put` 会得到：

```
cmd: Failure calling service activity: Failed transaction (2147483646)
```

原因是 `cmd` 转发时走 `libbinder` 的 `interfaceDescriptor` 校验，长驻进程（含 fork 出来的子进程，因为它继承了父进程已经 mmap 的 binder 区）都过不去。`monkey`、`dumpsys` 反倒能用。

解法：所有动作交给 **`Doer`** —— 一个全新的 `app_process` 子进程，自己 `getService("activity")` 拿 `IActivityManager`，反射直接调 AIDL 方法，完全绕开 `cmd`。

**2. 闪记（小布记忆）只认一个 extra**

`com.oplus.gleanerservice` 的 `DataCollectService` 只接受键名 **`triggerType`**，其他键名一律 `DataCollectService: trigger type error`。取值实测：

| triggerType | 结果 |
|---|---|
| 0 / 5 / 9 | 报错，无卡片 |
| 1 / 2 / 3 / 6 / 8 / 10 | 接受，走 UMS 通道下发 `pages/index.json`，systemui 挂出记忆胶囊 |

`int:3` 在真机上能稳定出胶囊：

```
CardClientTimeOut -> observeCardService: received data, size=638
                  -> card:268452016&641&20
```

## 原理

实测键码链路（logcat）：

```
内核 event0: BTN_TRIGGER_HAPPY32 (735)      ← 704 是 HAPPY1，不是这颗键
  → keyCode=KEYCODE_ACTION_BUTTON_CLICK (735), scanCode=735, deviceId=2
  → StrategyActionButtonKeyLaunchApp 拦截
  → 注入 KEYCODE_ACTION_BUTTON_SINGLE_TAP (781)
  → com.oplus.gesture.actionbuttonkey 执行系统动作
```

关键对照实验：在「设置 → 快捷键」把侧键设成「无」之后，`event0` **照常上报**（单击 199ms、长按 2156ms 都抓到了），而 logcat 里 `ACTION_BUTTON` 彻底消失。也就是说系统开关只切 framework 的消费，不影响内核——这就是输入层方案能零冲突工作的原因。

### 三手势状态机

用事件时间戳 + 独立定时线程，不靠轮询采样：

| 状态 | 事件 | 迁移 |
|---|---|---|
| idle | DOWN | → `down:<t>`，设定长按截止 |
| down | 定时器到点 | → `long`，执行长按 |
| down | UP 且 < 长按阈值 | → `wait:<t>`，设定双击截止 |
| down | UP 且 ≥ 长按阈值 | → `long`（补触发） |
| wait | 定时器到点 | → `idle`，执行单击 |
| wait | DOWN 且间隔 ≤ 窗口 | → `down2`，取消单击 |
| down2 | UP | → `idle`，执行双击 |
| long | UP | → `idle` |

两个踩过的坑：

1. **一次 `read()` 会返回多个 24 字节事件**。必须按 `n/24` 循环解析。只取第一个会把同批里的 UP 丢掉，状态机卡在 DOWN，阈值一到就误判成长按。
2. **动作必须串行**。`screencap` 和 `am start` 并发时 `input` 服务会抛 `Failed transaction`。现在单线程池排队，`rc != 0` 重试一次。

### 阈值依据

17 组真实按压（关闭系统侧键前后都抓过）：

| 项 | 实测 |
|---|---|
| 单击 | 68 / 94 / 101 / 105 / 115 / 117 / 118 / 122 / 123 / 129 / 132 / 139 / 145 / 199 / 215 ms |
| 双击间隔 | 71 / 108 ms |
| 长按 | 2156 / 3823 ms |

所以默认 `LONG_PRESS_MS=2000`、`DOUBLE_TAP_MS=300`：单击最长 215ms 和长按最短 2156ms 之间有很大空隙，双击窗口覆盖 71/108ms 的连击。

## 安装

完整步骤见 **[INSTALL.md](INSTALL.md)**。最短路径：

```bash
adb push sidekey.zip /data/local/tmp/
adb shell su -c '/data/adb/ksud module install /data/local/tmp/sidekey.zip'
adb reboot
```

装完先确认键码——不同机型侧键键值不同，抄错就完全收不到事件：

```bash
adb shell su -c 'getevent -lt /dev/input/event0'   # 按几下侧键看 code
```

## 配置

`/data/adb/sidekey/config.conf`，改完保存 2 秒自动重载。

```sh
DEVICE=/dev/input/event0
KEYCODE=735

LONG_PRESS_MS=2000
DOUBLE_TAP_MS=300

SINGLE_ACTION='svc:oplus.gleanerservice.intent.action.COLLECT_DATA|com.oplus.gleanerservice|fg|triggerType=int:3'
DOUBLE_ACTION='app:com.oplus.camera'
LONG_ACTION='dnd:toggle'

LOG_LEVEL=1    # 0 关 1 只记动作 2 记录每个事件
GRAB=0         # 仅 C 版生效
```

### 动作格式

| 写法 | 含义 |
|---|---|
| `none` | 不做事 |
| `shell:<命令>` | 交给 actiond 队列，adb 等价环境，可带管道 |
| `app:<包名>` | Doer 子进程 `startActivity` |
| `svc:<action>\|<包名>\|fg\|k=int:v` | Doer 子进程 `startService`；第 4 段起是 extras，逗号分隔，值前缀 `int:` / `str:` |
| `dnd:on` / `dnd:off` / `dnd:toggle` | Doer 反射 `IMms.setZenMode` |
| `keyevent:<码>` | `input keyevent` |
| `screenshot` | 存到 `/data/adb/sidekey/screenshots/` |
| `camera` / `home` / `back` / `recents` / `assistant` | 常用内置 |
| `volume_up` / `volume_down` | 音量键 |

其他字符串按 `shell:` 处理。

常用例子：

```sh
SINGLE_ACTION='screenshot'                                  # 单击截屏
DOUBLE_ACTION='app:com.tencent.mm'                          # 双击微信
LONG_ACTION='shell:am start -a android.intent.action.VIEW -d "https://www.bilibili.com"'
SINGLE_ACTION='keyevent:187'                                # 单击最近任务
```

> 注意：`dnd:` 不能用 `shell:settings put global zen_mode ...` 代替，后台进程的 `settings` 同样被 binder 校验挡住。`dnd:` 走 Doer 反射 `IMms.setZenMode(int, Uri, String, boolean)`（Android 15 的签名，老的四个 String 版本已经不存在）。

## 编译

需要 JDK 8+、Android build-tools 的 `d8.jar`、任意 `android.jar`。

```powershell
pwsh -File build.ps1 `
  -AndroidJar C:\sdk\platforms\android-34\android.jar `
  -D8Jar      C:\sdk\build-tools\34.0.0\lib\d8.jar
```

产出 `bin/sidekey.jar` 和 `bin/doer.jar`。

两个 D8 的坑：

- **不接受裸目录**，必须先把 class `jar` 成包再喂
- **`d8.bat` 在 PowerShell 里认不出来**，直接 `java -cp d8.jar com.android.tools.r8.D8`

## 目录结构

```
sidekey_module/
├── module.prop          # 模块信息
├── customize.sh         # 安装时：权限 + 初始化配置
├── service.sh           # late_start：拉起看门狗（setsid 脱离）
├── action.sh            # KernelSU 动作按钮：状态 / 映射 / 日志
├── uninstall.sh         # 卸载：停进程，保留 /data/adb/sidekey
├── config.conf          # 默认配置（首装复制到 /data/adb/sidekey/）
├── build.ps1            # Windows 一键编译
├── src/
│   ├── sidekey/Main.java    # 守护：读 evdev + 手势状态机 + 配置热加载
│   └── doer/Doer.java       # 动作执行器：独立 app_process，反射调 AMS/INM
└── bin/
    ├── sidekey.jar      # 守护（classes.dex）
    ├── doer.jar         # 动作执行器
    ├── daemon.sh        # 启动器：单实例锁 + 轮转输出
    ├── watchdog.sh      # 15 秒巡检，掉线拉起
    ├── sidekey          # 控制脚本：status/start/stop/restart/reload/log/test
    ├── actiond.sh       # shell 动作队列消费者
    ├── dnd_toggle.sh    # 勿扰切换（保留作回退）
    ├── sidekeyd.sh      # shell 版守护（回退用）
    ├── sidekeyd.c       # C 版守护源码（支持 EVIOCGRAB，需自备 clang）
    └── build.sh         # Termux 内编译 C 版
```

运行期：

```
/data/adb/sidekey/
├── config.conf      # 用户配置
├── sidekey.log      # 手势与动作日志
├── watchdog.log
├── sidekeyd.out     # 启动器输出（崩溃信息）
├── action.out       # shell 动作的 stdout/stderr
└── screenshots/
```

## 控制命令

```bash
sidekey status      # 进程 + 手势映射
sidekey log 30      # 最近 30 行
sidekey restart
sidekey reload      # 立即重载配置
sidekey test        # 干跑模式，只打印手势不执行
```

完整路径：`/data/adb/modules/sidekey/bin/sidekey`

## 已知限制

- **闪记半屏拉不起来**：`com.oplus.aimemory` 的 `MemoryCollectionActivity` 由 root / 后台进程 `startActivity` 一律返回 `-91 SECURITY_EXCEPTION`，AMS 的 BAL 只放行 system uid。胶囊是这条链路能给到的形态。
- **息屏可能失灵**：ColorOS 的输入策略可能挂起 evdev，点亮屏幕后恢复。
- **Java 版无 `EVIOCGRAB`**：`GRAB=1` 对它无效。要独占设备得编 `bin/sidekeyd.c`（Termux 里 `sh bin/build.sh --use`）。
- **只在一加 Ace 7 上验证**：其他 OPlus 机型需要自己确认键码，动作格式通用。
- 系统侧键功能开着时，单击会被系统抢先，建议在设置里设成「无」。

## 为什么不用 LSPosed

`SlimeNull/OppoCustomSideButtonFunctions` 那类方案 hook `StrategyActionButtonKeyLaunchApp`，跑在 system_server 里，身份是 system，能调起任意界面——代价是必须装 LSPosed + 跟随系统版本维护 hook 点。

本项目选输入层：**不注入任何进程**，系统升级后只要 `/dev/input/eventN` 和键码不变就能一直用。代价是拿不到 system uid，所以闪记只能到胶囊这一层。两条路各有取舍，按需选。

## License

[MIT](LICENSE) © 2026 lkwang
