---
layout: docs
permalink: /docs/build/
title: 从源码构建
lang: zh-CN
alternate: /en/docs/build/
description: 构建要求、打包命令、测试与目录结构。
nav: docs
---

## 环境

- macOS 14.0 或更高版本
- Apple Silicon（arm64）
- Xcode 27 或对应的 Swift 6.4 工具链

## 构建与运行

```bash
./Scripts/build-app.sh
open build/TaskManager.app
```

脚本会执行 `swift build -c release`，组装 `build/TaskManager.app`（含助手、LaunchDaemon plist、图标和编译后的中英文字符串目录），然后做 ad-hoc 签名。没有 Xcode 工程文件，全部由 Swift Package Manager 管理。

## 打包发布

```bash
./Scripts/package-release.sh   # 输出到 build/dist/
```

## 运行测试

```bash
swift test
```

## 目录结构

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
Tests/CoreTests/          解析器与历史聚合测试
```
