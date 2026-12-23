---
layout: support
permalink: /en/support/
title: Support
lang: en
alternate: /support/
description: Troubleshooting order, feedback channels and common questions.
nav: support
---

## Report a problem

If you run into an issue, file it on [GitHub Issues](https://github.com/OrsonKrennlc/swift-task-manager/issues) and include:

- Your macOS version and Mac model (Apple Silicon)
- The TaskManager version (currently v0.2.3)
- Steps to reproduce, plus the status shown under Settings › Background Service

## Read the docs first

- [Install & first launch]({{ '/en/docs/' | relative_url }})
- [Features & menu bar]({{ '/en/docs/usage/' | relative_url }})
- [Background helper & permissions]({{ '/en/docs/helper/' | relative_url }})
- [Build from source]({{ '/en/docs/build/' | relative_url }})

## Common questions

### The app says "background service unavailable"

First confirm you're launching from the Applications folder rather than a debug copy in `build/`. Then open **System Settings › General › Login Items & Extensions**, check TaskManager under "Allow in the Background", and return to the app to click **Check Again**.

### "App is damaged or can't be verified" on open

The current build is not notarized. Right-click `TaskManager.app` in the Finder and choose "Open", or run in the terminal:

```bash
xattr -dr com.apple.quarantine /Applications/TaskManager.app
```

### The menu bar shows nothing

Make sure the menu bar indicator is enabled under **Settings › General › Menu Bar** and at least one metric is selected. The menu bar indicator is off by default.
