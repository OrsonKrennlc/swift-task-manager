---
layout: docs
permalink: /docs/
title: 安装与首次启动
lang: zh-CN
alternate: /en/docs/
description: 下载 v0.2.3，完成首次启动和后台服务批准。
nav: docs
---

## 下载

从 [GitHub Releases](https://github.com/OrsonKrennlc/swift-task-manager/releases/tag/v0.2.3) 任选一种安装包：

- **DMG**（`TaskManager-0.2.3.dmg`）：打开磁盘映像，把 `TaskManager.app` 拖进“应用程序”文件夹。
- **PKG**（`TaskManager-0.2.3.pkg`）：双击运行安装器，按提示安装到“应用程序”。

也可以直接下载：

- [TaskManager-0.2.3.dmg](https://github.com/OrsonKrennlc/swift-task-manager/releases/download/v0.2.3/TaskManager-0.2.3.dmg)
- [TaskManager-0.2.3.pkg](https://github.com/OrsonKrennlc/swift-task-manager/releases/download/v0.2.3/TaskManager-0.2.3.pkg)

## 首次启动

1. 首次打开：在 Finder 里右键 `TaskManager.app` 选择“打开”。应用使用 ad-hoc 签名、没有经过公证，系统可能会拦截双击启动。
2. 在主窗口点击 **注册后台服务**。
3. 按提示打开 **系统设置 › 通用 › 登录项与扩展**，在“允许在后台运行”里打开 TaskManager 的开关。
4. 回到应用点击 **重新检查**，开始采样。

如果 macOS 提示应用已损坏或无法验证，可以在终端里去掉下载隔离属性后再打开：

```bash
xattr -dr com.apple.quarantine /Applications/TaskManager.app
```

## 系统要求

- macOS 14.0 或更高版本
- Apple Silicon（arm64）
- 需要管理员密码，用于首次批准后台助手

> 如果之前运行过 `build/` 目录里的调试副本，系统可能会把后台服务关联到那份副本，导致新位置的应用显示“后台服务不可用”。请只从“应用程序”文件夹启动。
