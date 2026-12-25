---
layout: docs
permalink: /en/docs/
title: Install & first launch
lang: en
alternate: /docs/
description: Download v0.3.1, complete first launch and approve the background helper.
nav: docs
---

## Download

Pick either package from [GitHub Releases](https://github.com/OrsonKrennlc/swift-task-manager/releases/tag/v0.3.1):

- **DMG** (`TaskManager-0.3.1.dmg`): open the disk image and drag `TaskManager.app` into the Applications folder.
- **PKG** (`TaskManager-0.3.1.pkg`): double-click the installer and follow the prompts to install into Applications.

You can also download them directly:

- [TaskManager-0.3.1.dmg](https://github.com/OrsonKrennlc/swift-task-manager/releases/download/v0.3.1/TaskManager-0.3.1.dmg)
- [TaskManager-0.3.1.pkg](https://github.com/OrsonKrennlc/swift-task-manager/releases/download/v0.3.1/TaskManager-0.3.1.pkg)

## First launch

1. First open: right-click `TaskManager.app` in the Finder and choose "Open". The app is ad-hoc signed and not notarized, so macOS may block a double-click launch.
2. In the main window, click **Register Background Service**.
3. Follow the prompt to open **System Settings › General › Login Items & Extensions**, and turn on TaskManager under "Allow in the Background".
4. Return to the app and click **Check Again** to start sampling.

If macOS reports the app as damaged or unverifiable, remove the download quarantine attribute in the terminal before opening:

```bash
xattr -dr com.apple.quarantine /Applications/TaskManager.app
```

## System requirements

- macOS 14.0 or later
- Apple Silicon (arm64)
- An administrator password, for the one-time background-helper approval

> If you previously ran a debug copy from the `build/` directory, the system may have tied the background service to that copy, making the newly located app report "background service unavailable". Launch only from the Applications folder.
