---
layout: docs
permalink: /en/docs/helper/
title: Background helper & permissions
lang: en
alternate: /docs/helper/
description: Why root is required, the XPC interface surface, and how to remove the background service.
nav: docs
---

## Why a background helper

`powermetrics` requires root, so sampling is performed by a privileged helper that runs on demand:

- The helper is registered as a LaunchDaemon via `SMAppService.daemon`, service name `com.m1.TaskManager.helper`, started by launchd only while the app is connected.
- The XPC interface exposes start sampling, stop sampling, read-only snapshot push, and from v0.3.0 process snapshot push, process details and process termination — no arbitrary command execution or system configuration.
- Process features only enumerate processes, read command lines and end ordinary processes of the current user; PID 0/1, SIP-protected system processes, other users' processes and TaskManager's own app/helper/`powermetrics` are refused.
- After sampling stops, the helper idles for about 10 seconds before exiting; quitting the app stops the helper and `powermetrics` immediately. The helper stays alive while the Processes page is visible and stops process streaming and resumes idle exit when you leave it or the window is hidden.
- You can check status or remove the background service under **Settings › Background Service**. Removing it does not delete the app.

## Data boundaries

- Process information is read locally and never uploaded; there is no system-settings or login-item management.
- Power is the chip-internal power-rail reading reported by `powermetrics`; it excludes the display, storage and other motherboard components.
- The memory breakdown comes from Mach kernel counters; disk and network throughput from `powermetrics` IOReport data.
- The thermal-pressure level is reported by `powermetrics`.
- The battery page only shows the charge percentage that `powermetrics` provides.

## Re-approving the service

If the system no longer allows background running, open **System Settings › General › Login Items & Extensions**, check TaskManager under "Allow in the Background", then return to the app and click **Check Again**. If it still reports unavailable, remove the background service in Settings first, then register again.

v0.3.0 updates the background helper and XPC protocol, so the first launch after upgrading may ask you to approve it again. If the helper is still an older version, the app shows that a newer background helper is needed instead of crashing.
