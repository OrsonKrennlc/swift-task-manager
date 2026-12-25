# TaskManager

一个用 Swift 和 SwiftUI 写的原生 macOS 性能监视器。数据来自 `powermetrics`、Mach 内核计数器与 `libproc`，界面展示汇总指标和进程列表；只能结束当前用户的普通进程，不提供任意命令执行或修改系统状态的功能。

![总览，中文浅色](docs/screenshots/overview-zh-light.png)

## 功能

- **九个页面**：总览、CPU、GPU、内存、磁盘、网络、功耗、电池、进程。没有电池的设备会自动隐藏电池页。
- **总览**：CPU 与 GPU 占用、内存构成、磁盘读写、网络吞吐、整机估算功耗、热压力，每张卡片带一条迷你趋势曲线。
- **CPU**：性能核与能效核集群，每核心占用与频率，频率驻留分布。
- **GPU**：活跃度、频率、频率驻留。
- **内存**：App、联动、压缩、已缓存、空闲和交换空间，以及内存压力等级。
- **磁盘 / 网络**：读写与上下行吞吐、IOPS 与包速率。
- **功耗**：CPU、GPU、神经网络引擎、整机估算功耗与风扇转速，以及各页共享的功耗曲线。
- **电池**：电量曲线（`powermetrics` 只提供当前电量百分比，不含充电状态和循环次数）。
- **温度与风扇**：助手通过 AppleSMC 读取 CPU 芯片温度与风扇转速；温度显示在总览、CPU 页和菜单栏指示器，风扇转速显示在功耗页、菜单栏指示器和弹窗。
- **进程**：侧栏「进程」页基于现有 root 助手，用 `libproc` 枚举 PID、父 PID、UID、状态、线程数、启动时间、可执行路径与进程名；`proc_pid_rusage` 差分计算 CPU%，`ri_phys_footprint` 读取物理内存。表格展示进程名、PID、用户、CPU%、内存、状态、启动时间，支持列头排序、搜索过滤、拖动列分隔线调整列宽、右键菜单（结束任务、复制 PID/路径）与多选批量结束；选中行用 Inspector 展示路径、命令行、父进程、线程数与 CPU 时间。结束任务先发 `SIGTERM`，超时后再发 `SIGKILL`；PID 0/1、SIP 保护的系统进程、其他用户进程以及 TaskManager 自身/助手/`powermetrics` 受保护并拒绝结束。CPU% 可在设置中切换占整机（默认）或占单核。
- **菜单栏指示器**（默认关闭）：可在设置 › 通用 › 菜单栏开启，支持图形（最多 3 个槽位，统一单色白色图标）和文字（最多 2 个槽位，固定槽位宽度防止数字变化时跳动，网速槽位上下两行显示上传/下载）两种方式，可选 CPU 负载、GPU 负载、上下行网速、温度、风扇转速，刷新间隔 1/2/5 秒；可同时开启“隐藏 Dock 图标”，勾选不会立即关闭窗口或隐藏 Dock 图标，关闭主窗口后 Dock 图标与主窗口一起隐藏，点击菜单栏图标只弹出弹窗，从弹窗打开主窗口时恢复 Dock 图标并固定进入总览页，关闭主窗口后再次隐藏。
- **检查更新**：系统菜单栏应用菜单与设置 › 关于都可与 GitHub 最新发布版本核对；支持自动检查（每天或每周，默认每天），发现新版本时可前往下载。
- **历史曲线**：1、5、15 分钟窗口，数据保留 15 分钟；图表最多 240 个点，长时间窗口自动降采样。
- **采样间隔**：0.5、1、2、5 秒，默认 1 秒；也可以在菜单栏的“监控”菜单里切换。
- **省电**：未开启菜单栏指示器时，窗口最小化、被完全遮挡或 App 隐藏后会暂停采样，后台助手空闲约 10 秒后退出；开启菜单栏指示器后只要 App 仍在运行就会持续采样。退出 App 都会停止 `powermetrics` 并让助手退出。「进程」页可见时每秒推送一次进程快照；离开页面或窗口不可见后停止进程推送，助手按空闲规则退出。
- **外观与语言**：色彩模式支持跟随系统、浅色、深色；界面支持跟随系统、中文、English。两项都在设置里切换并立即生效，无需重启。
- **无障碍**：图表、读数与状态徽标都带有 VoiceOver 标签。

| 英文深色总览 | CPU 页 |
| --- | --- |
| ![总览，英文深色](docs/screenshots/overview-en-dark.png) | ![CPU，英文浅色](docs/screenshots/cpu-en-light.png) |

| 设置 · 通用 | 设置 · 关于 |
| --- | --- |
| ![设置通用页](docs/screenshots/settings-general-en-dark.png) | ![设置关于页](docs/screenshots/settings-about-en-light.png) |

## 系统要求

- macOS 14.0 或更高版本
- Apple Silicon（arm64）
- 需要管理员密码，用于首次批准后台助手

## 安装

从 [Releases](https://github.com/OrsonKrennlc/swift-task-manager/releases/tag/v0.3.2) 任选一种安装包：

- **DMG**（`TaskManager-0.3.2.dmg`）：打开磁盘映像，把 `TaskManager.app` 拖进“应用程序”文件夹。
- **PKG**（`TaskManager-0.3.2.pkg`）：双击运行安装器，按提示安装到“应用程序”。

然后：

1. 首次打开：在 Finder 里右键 `TaskManager.app` 选择“打开”。应用使用 ad-hoc 签名、没有经过公证，系统可能会拦截双击启动。
2. 在主窗口点击 **注册后台服务**。
3. 按提示打开 **系统设置 › 通用 › 登录项与扩展**，在“允许在后台运行”里打开 TaskManager 的开关。
4. 回到应用点击 **重新检查**，开始采样。

如果 macOS 提示应用已损坏或无法验证，可以在终端里去掉下载隔离属性后再打开：

```bash
xattr -dr com.apple.quarantine /Applications/TaskManager.app
```

## 后台助手

`powermetrics` 需要 root 权限，所以采样由一个按需运行的特权助手完成：

- 助手通过 `SMAppService.daemon` 注册为 LaunchDaemon，服务名 `com.m1.TaskManager.helper`，只在 App 连接时由 launchd 启动。
- XPC 接口包含开始采样、停止采样、只读快照推送，以及 v0.3 新增的进程快照推送、进程详情与结束进程接口；不提供任意命令执行或系统配置能力。
- 采样停止后助手空闲约 10 秒退出；退出 App 时助手和 `powermetrics` 立即停止。
- 可以在设置 › 后台服务里查看状态或移除后台服务。移除不会删除 App。

> 如果之前运行过 `build/` 目录里的调试副本，系统可能会把后台服务关联到那份副本，导致新位置的应用显示“后台服务不可用”。请只从“应用程序”文件夹启动。

## 从源码构建

需要 Xcode 27 或对应的 Swift 6.4 工具链。

```bash
./Scripts/build-app.sh
open build/TaskManager.app
```

脚本会执行 `swift build -c release`，组装 `build/TaskManager.app`（含助手、LaunchDaemon plist、图标和编译后的中英文字符串目录），然后做 ad-hoc 签名。没有 Xcode 工程文件，全部由 Swift Package Manager 管理。

打包发布用的 DMG 与 PKG：

```bash
./Scripts/package-release.sh   # 输出到 build/dist/
```

运行测试：

```bash
swift test
```

### 目录结构

```
Sources/
  Core/     共享模型、powermetrics 输出解析、历史聚合、XPC 协议
  App/      SwiftUI 界面、设置、本地化、与助手通信
  Daemon/   特权助手与 XPC 服务实现
  CLI/      tmprobe：解析 powermetrics 流的开发用命令行工具
Resources/
  Info.plist
  Localizable.xcstrings   中文与英文字符串目录
  LaunchDaemons/          助手 LaunchDaemon 配置
Scripts/
  build-app.sh            构建并打包 .app
  package-release.sh      生成 DMG 与 PKG 安装包
  make-icon.swift         生成应用图标
Tests/CoreTests/          解析器、历史聚合、进程采样与 XPC 编解码测试
```

## 数据说明

- 功耗是 `powermetrics` 报告的芯片内部电源轨读数，不含屏幕、存储和主板其他部件的功耗。
- 内存构成来自 Mach 内核计数器；磁盘和网络吞吐来自 `powermetrics` 的 IOReport 数据。
- 热压力等级由 `powermetrics` 报告。
- 电池页只显示 `powermetrics` 提供的电量百分比。
- 进程列表来自 `libproc`，CPU% 由 `proc_pid_rusage` 的 CPU 时间差分计算，内存使用 `ri_phys_footprint`；进程数据只在本机读取与展示。

## English

TaskManager is a lightweight, native macOS performance monitor built with Swift and SwiftUI. It shows aggregate CPU, GPU, memory, disk, network, power, battery and thermal pressure data from `powermetrics`, Mach kernel counters and `libproc`, plus a process list. It can end ordinary processes of the current user, but has no arbitrary command execution and cannot change system settings.

- **Requirements:** macOS 14.0+, Apple Silicon, Swift 6.4 / Xcode 27 to build.
- **Install:** download either `TaskManager-0.3.2.dmg` or `TaskManager-0.3.2.pkg` from the [v0.3.2 release](https://github.com/OrsonKrennlc/swift-task-manager/releases/tag/v0.3.2). Open the DMG and drag `TaskManager.app` to Applications, or run the PKG installer. Right-click → Open the first time, then click **Register Background Service** and approve TaskManager in **System Settings › General › Login Items & Extensions**. The build is ad-hoc signed and not notarized.
- **UI:** System / 中文 / English, System / Light / Dark, all switchable in Settings without relaunch. Optional menu bar indicator (graphics or text) with CPU load, GPU load, network throughput, temperature and fan speed; optionally hide the Dock icon when you close the main window.
- **Updates:** Check for Updates in the app menu or Settings › About compares the running version with the latest GitHub release. Automatic checks can run daily (default) or weekly and offer a download link when a new version is found.
- **Processes:** the Processes page lists name, PID, user, CPU %, memory, state and start time with sorting, search, resizable columns, multi-select and an inspector for path, command line, parent, threads and CPU time. End Task sends SIGTERM then SIGKILL; PID 0/1, SIP-protected system processes, other users' processes and TaskManager's own app/helper/powermetrics are protected. CPU % can be shown as a share of the whole machine (default) or of one core.
- **Build from source:** `./Scripts/build-app.sh`, then open `build/TaskManager.app`. Run tests with `swift test`.

## License

[Apache License 2.0](LICENSE)
