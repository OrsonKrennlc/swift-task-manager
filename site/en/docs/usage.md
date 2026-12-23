---
layout: docs
permalink: /en/docs/usage/
title: Features & menu bar
lang: en
alternate: /docs/usage/
description: The eight monitor pages, the menu bar indicator, sampling intervals and history curves.
nav: docs
---

## Eight pages

- **Overview**: CPU and GPU usage, memory breakdown, disk read/write, network throughput, whole-machine estimated power and thermal pressure, each card with a mini trend curve.
- **CPU**: performance- and efficiency-core clusters, per-core usage and frequency, and frequency residency.
- **GPU**: activity, frequency and frequency residency.
- **Memory**: app, wired, compressed, cached, free and swap, plus the memory-pressure level.
- **Disk / Network**: read/write and up/down throughput, IOPS and packet rate.
- **Power**: CPU, GPU, Neural Engine and whole-machine estimated power plus fan speed, with the power curve shared across pages.
- **Battery**: the charge curve. powermetrics only reports the current charge percentage — not charging state or cycle count.
- **Temperature & fan**: the helper reads CPU chip temperature and fan speed over AppleSMC; temperature appears on the overview, CPU pages and menu bar indicator, fan speed on the power page, menu bar indicator and popover.

## Menu bar indicator

The menu bar indicator is off by default; enable it under **Settings › General › Menu Bar**.

- Two styles: **graphics** (up to 3 slots, uniform monochrome white icons) and **text** (up to 2 slots, fixed slot widths so numbers don't shift, with the network slot showing upload/download on two lines).
- Choose CPU load, GPU load, up/down network speed, temperature or fan speed.
- Refresh interval of 1 / 2 / 5 seconds, default 2 seconds.
- You can also enable "Hide Dock Icon". With it on, closing the main window hides the Dock icon and clicking the menu bar icon shows only the popover; opening the main window from the popover restores the Dock icon, and closing it hides it again.
- With the indicator on, sampling continues as long as the app is running; with it off and the window hidden, sampling pauses.

## Sampling & history curves

- Sampling interval of 0.5 / 1 / 2 / 5 seconds, default 1 second; also switchable from the "Monitor" menu in the menu bar.
- History curves support 1, 5 and 15-minute windows, keeping 15 minutes of data; charts hold up to 240 points and downsample automatically on longer windows.

## Appearance & language

Color mode follows the system, light or dark; the interface follows the system, Chinese or English. Both switch in Settings and take effect immediately, no restart needed.

> Without the menu bar indicator on, sampling pauses when the window is minimized, fully occluded or the app is hidden, and the background helper idles for about 10 seconds before exiting. With the indicator on, sampling continues as long as the app is running. Quitting the app always stops `powermetrics` and lets the helper exit.
