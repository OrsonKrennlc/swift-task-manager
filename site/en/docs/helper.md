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
- The XPC interface only exposes start sampling, stop sampling and read-only snapshot push — no process management or system configuration.
- After sampling stops, the helper idles for about 10 seconds before exiting; quitting the app stops the helper and `powermetrics` immediately.
- You can check status or remove the background service under **Settings › Background Service**. Removing it does not delete the app.

## Data boundaries

- No process listing, no end-task, no system-settings or login-item management.
- Power is the chip-internal power-rail reading reported by `powermetrics`; it excludes the display, storage and other motherboard components.
- The memory breakdown comes from Mach kernel counters; disk and network throughput from `powermetrics` IOReport data.
- The thermal-pressure level is reported by `powermetrics`.
- The battery page only shows the charge percentage that `powermetrics` provides.

## Re-approving the service

If the system no longer allows background running, open **System Settings › General › Login Items & Extensions**, check TaskManager under "Allow in the Background", then return to the app and click **Check Again**. If it still reports unavailable, remove the background service in Settings first, then register again.
