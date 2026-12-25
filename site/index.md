---
layout: home
permalink: /
title: TaskManager
lang: zh-CN
alternate: /en/
image: /assets/site/screenshots/overview-zh-light.png
hero:
  icon: true
  headline: 把 Mac 的性能，收进一张总览里。
  tagline: 原生 SwiftUI 编写的轻量性能监视器，用 powermetrics、内核计数器与 libproc 汇总 CPU、GPU、内存、磁盘、网络、功耗、电池、热压力与进程列表。
  badge: false
  cta: { label: 下载 v0.2.3, url: "https://github.com/OrsonKrennlc/swift-task-manager/releases/download/v0.2.3/TaskManager-0.2.3.dmg" }
  note: macOS 14.0+ · Apple Silicon · 需要管理员批准一次后台助手
  screenshots:
    - { light: /assets/site/screenshots/overview-zh-light.png, dark: /assets/site/screenshots/overview-zh-dark.png, alt: "TaskManager 总览页面", width: 1600, height: 1006 }
features:
  - title: 从整机总览，到每个核心
    text: |
      总览页把 CPU、GPU、内存、磁盘、网络、功耗和热压力放在一处，每张卡片带一条迷你趋势曲线。

      - **CPU / GPU**：性能核与能效核集群、每核心占用与频率、频率驻留分布。
      - **内存**：App、联动、压缩、已缓存、空闲和交换空间，以及内存压力等级。
      - **磁盘 / 网络 / 功耗 / 电池**：吞吐、IOPS、包速率、整机估算功耗与电池曲线。
      - **进程**（v0.3.0 起）：侧栏「进程」页列出进程名、PID、用户、CPU%、内存、状态与启动时间，支持排序、搜索、多选和详情面板，可结束当前用户的普通进程。
    screenshot: { light: /assets/site/screenshots/cpu-zh-light.png, dark: /assets/site/screenshots/cpu-zh-dark.png, alt: "CPU 页面", width: 1600, height: 1006 }
  - title: 菜单栏也能看，而且读数不会跳动
    text: |
      菜单栏指示器默认关闭，可在设置 › 通用 › 菜单栏开启，支持图形和文字两种方式。

      - **图形**：最多 3 个槽位，统一单色模板图标，自动适配深浅色菜单栏。
      - **文字**：最多 2 个槽位，每个指标固定宽度；网速槽位上下两行显示上传和下载。
      - 可选 CPU 负载、GPU 负载、上下行网速、温度、风扇转速，刷新间隔 1 / 2 / 5 秒。
      - 可同时开启“隐藏 Dock 图标”；点击菜单栏图标只弹出弹窗，从弹窗打开主窗口时恢复 Dock 图标。
    screenshot: { light: /assets/site/screenshots/settings-general-zh-light.png, dark: /assets/site/screenshots/settings-general-zh-dark.png, alt: "TaskManager 设置页面", width: 700, height: 907 }
grid:
  title: 为 macOS 而做的细节
  lead: 原生 SwiftUI，系统框架，没有第三方依赖。
  items:
    - { title: 原生 SwiftUI, text: "原生 macOS 界面，Swift 6.4 构建，arm64，无第三方依赖。" }
    - { title: 低开销采样, text: "后台助手只在 App 连接时由 launchd 启动，进程列表只在「进程」页可见时推送；退出 App 会停止 powermetrics 并清理助手。" }
    - { title: 温度与风扇, text: "通过 AppleSMC 读取芯片温度和风扇转速，显示在总览、CPU、功耗页和菜单栏。" }
    - { title: 历史曲线, text: "1、5、15 分钟窗口，最多 240 个点，长时间窗口自动降采样。" }
    - { title: 外观与语言, text: "色彩模式跟随系统、浅色或深色；界面支持跟随系统、中文、English，切换立即生效。" }
    - { title: 无障碍, text: "图表、读数和状态徽标都提供 VoiceOver 标签。" }
faq_title: 常见问题
faq:
  - q: 需要什么系统？
    a: macOS 14.0 或更高版本，Apple Silicon（arm64）。
  - q: 为什么需要管理员密码？
    a: powermetrics 需要 root 权限。App 会注册后台助手 com.m1.TaskManager.helper，负责开始/停止采样、推送只读快照，以及从 v0.3.0 起的进程列表与结束进程。它不提供任意命令执行或系统配置能力。
  - q: 首次打开为什么可能被拦截？
    a: 当前构建使用 ad-hoc 签名、没有经过公证。请在 Finder 里右键 TaskManager.app 选择“打开”，或按安装文档移除隔离属性。
  - q: 菜单栏开着会持续采样吗？
    a: 会。开启菜单栏指示器后，只要 App 仍在运行就会持续采样；关闭指示器且窗口隐藏时暂停，退出 App 会停止采样并清理助手。
  - q: 能看到或结束进程吗？
    a: 可以（v0.3.0 起）。侧栏「进程」页列出进程名、PID、用户、CPU%、内存、状态与启动时间，支持排序、搜索、多选和详情面板，并可结束当前用户的普通进程。PID 0/1、SIP 保护的系统进程、其他用户进程和 TaskManager 自身组件受保护；仍不提供修改系统设置的功能。
  - q: 如何卸载？
    a: 退出 App，从“应用程序”文件夹删除；也可以在设置 › 后台服务里先移除后台服务。移除服务不会删除 App。
---
