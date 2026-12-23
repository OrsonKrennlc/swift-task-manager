---
layout: support
permalink: /support/
title: 支持
lang: zh-CN
alternate: /en/support/
description: 遇到问题时的排查顺序、反馈渠道和常见问题。
nav: support
---

## 反馈问题

如果遇到问题，可以在 [GitHub Issues](https://github.com/OrsonKrennlc/swift-task-manager/issues) 提交反馈，并附上：

- macOS 版本与 Mac 型号（Apple Silicon）
- TaskManager 版本（当前为 v0.2.3）
- 问题复现步骤，以及设置 › 后台服务里显示的状态

## 先看文档

- [安装与首次启动]({{ '/docs/' | relative_url }})
- [功能与菜单栏]({{ '/docs/usage/' | relative_url }})
- [后台助手与权限]({{ '/docs/helper/' | relative_url }})
- [从源码构建]({{ '/docs/build/' | relative_url }})

## 常见问题

### 应用显示“后台服务不可用”

先确认是从“应用程序”文件夹启动，而不是 `build/` 里的调试副本。然后打开 **系统设置 › 通用 › 登录项与扩展**，在“允许在后台运行”里检查 TaskManager 的开关，再回到应用点击 **重新检查**。

### 打开时提示应用已损坏或无法验证

当前构建没有经过公证。请在 Finder 里右键 `TaskManager.app` 选择“打开”，或在终端执行：

```bash
xattr -dr com.apple.quarantine /Applications/TaskManager.app
```

### 菜单栏没有读数

确认已在 **设置 › 通用 › 菜单栏** 开启菜单栏指示器，并且至少选择了一个指标。菜单栏指示器默认关闭。
