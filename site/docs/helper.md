---
layout: docs
permalink: /docs/helper/
title: 后台助手与权限
lang: zh-CN
alternate: /en/docs/helper/
description: 为什么需要 root、XPC 接口范围，以及如何移除后台服务。
nav: docs
---

## 为什么需要后台助手

`powermetrics` 需要 root 权限，所以采样由一个按需运行的特权助手完成：

- 助手通过 `SMAppService.daemon` 注册为 LaunchDaemon，服务名 `com.m1.TaskManager.helper`，只在 App 连接时由 launchd 启动。
- XPC 接口包含开始采样、停止采样、只读快照推送，以及从 v0.3.0 起的进程快照推送、进程详情与结束进程；不提供任意命令执行或系统配置能力。
- 进程功能只枚举进程、读取命令行并结束当前用户的普通进程；PID 0/1、SIP 保护的系统进程、其他用户进程以及 TaskManager 自身/助手/`powermetrics` 会被拒绝。
- 采样停止后助手空闲约 10 秒退出；退出 App 时助手和 `powermetrics` 立即停止。进程页可见期间助手保持运行，离开页面或窗口不可见后停止进程推送并恢复空闲退出。
- 可以在 **设置 › 后台服务** 里查看状态或移除后台服务。移除不会删除 App。

## 数据边界

- 进程信息只在本机读取，不会上传；不提供修改系统设置或启动项管理能力。
- 功耗是 `powermetrics` 报告的芯片内部电源轨读数，不含屏幕、存储和主板其他部件的功耗。
- 内存构成来自 Mach 内核计数器；磁盘和网络吞吐来自 `powermetrics` 的 IOReport 数据。
- 热压力等级由 `powermetrics` 报告。
- 电池页只显示 `powermetrics` 提供的电量百分比。

## 重新批准服务

如果系统不再允许后台运行，可以打开 **系统设置 › 通用 › 登录项与扩展**，在“允许在后台运行”里检查 TaskManager 的开关，然后回到应用点击 **重新检查**。如果仍然提示不可用，可以先在设置里移除后台服务，再重新注册。

v0.3.0 更新了后台助手与 XPC 协议，升级后首次启动可能需要重新批准一次。如果后台助手还是旧版本，应用会提示需要较新的后台助手，而不会崩溃。
