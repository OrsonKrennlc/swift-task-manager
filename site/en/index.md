---
layout: home
permalink: /en/
title: TaskManager
lang: en
alternate: /
image: /assets/site/screenshots/overview-en-light.png
hero:
  icon: true
  headline: Your Mac's performance, in one overview.
  tagline: A lightweight native SwiftUI performance monitor that uses powermetrics, kernel counters and libproc to aggregate CPU, GPU, memory, disk, network, power, battery, thermal pressure and a process list.
  badge: false
  cta: { label: Download v0.2.3, url: "https://github.com/OrsonKrennlc/swift-task-manager/releases/download/v0.2.3/TaskManager-0.2.3.dmg" }
  note: macOS 14.0+ · Apple Silicon · one-time admin approval for the background helper
  screenshots:
    - { light: /assets/site/screenshots/overview-en-light.png, dark: /assets/site/screenshots/overview-en-dark.png, alt: "TaskManager overview page", width: 1600, height: 1006 }
features:
  - title: From a whole-machine overview down to every core
    text: |
      The overview page puts CPU, GPU, memory, disk, network, power and thermal pressure in one place, with a mini trend curve on every card.

      - **CPU / GPU**: performance- and efficiency-core clusters, per-core usage and frequency, and frequency residency.
      - **Memory**: app, wired, compressed, cached, free and swap, plus the memory-pressure level.
      - **Disk / network / power / battery**: throughput, IOPS, packet rate, whole-machine estimated power and the battery curve.
      - **Processes** (from v0.3.0): the Processes page lists name, PID, user, CPU %, memory, state and start time, with sorting, search, multi-select and an inspector; ordinary processes of the current user can be ended.
    screenshot: { light: /assets/site/screenshots/cpu-en-light.png, dark: /assets/site/screenshots/cpu-en-dark.png, alt: "CPU page", width: 1600, height: 1006 }
  - title: Readable in the menu bar, without jittery numbers
    text: |
      The menu bar indicator is off by default; enable it under Settings › General › Menu Bar, in either the graphics or text style.

      - **Graphics**: up to 3 slots with uniform monochrome template icons that adapt to light and dark menu bars.
      - **Text**: up to 2 slots, each metric at a fixed width; the network slot shows upload and download on two lines.
      - Choose CPU load, GPU load, up/down network speed, temperature or fan speed, refreshed every 1 / 2 / 5 seconds.
      - Pair it with "Hide Dock Icon"; clicking the menu bar icon shows only the popover, and the Dock icon returns when you open the main window.
    screenshot: { light: /assets/site/screenshots/settings-general-en-light.png, dark: /assets/site/screenshots/settings-general-en-dark.png, alt: "TaskManager settings page", width: 700, height: 907 }
grid:
  title: Details made for macOS
  lead: Native SwiftUI, system frameworks, no third-party dependencies.
  items:
    - { title: Native SwiftUI, text: "A native macOS interface, built with Swift 6.4, arm64, and no third-party dependencies." }
    - { title: Low-overhead sampling, text: "The background helper is started by launchd only while the app is connected, and process snapshots are pushed only while the Processes page is visible; quitting stops powermetrics and cleans up the helper." }
    - { title: Temperature and fan, text: "Reads chip temperature and fan speed over AppleSMC, shown on the overview, CPU, power pages and in the menu bar." }
    - { title: History curves, text: "1, 5 and 15-minute windows, up to 240 points, downsampled automatically on longer windows." }
    - { title: Appearance and language, text: "Color mode follows the system, light or dark; the interface follows the system, Chinese or English, applied instantly." }
    - { title: Accessibility, text: "Charts, readings and status badges all carry VoiceOver labels." }
faq_title: Frequently asked questions
faq:
  - q: What system do I need?
    a: macOS 14.0 or later, on Apple Silicon (arm64).
  - q: Why do I need an administrator password?
    a: powermetrics requires root. The app registers a background helper, com.m1.TaskManager.helper, which starts/stops sampling, pushes read-only snapshots, and from v0.3.0 provides the process list and process termination. It has no arbitrary command execution or system-configuration ability.
  - q: Why might the first launch be blocked?
    a: The current build is ad-hoc signed and not notarized. Right-click TaskManager.app in the Finder and choose "Open", or remove the quarantine attribute as described in the install guide.
  - q: Does it keep sampling with the menu bar open?
    a: Yes. With the menu bar indicator on, sampling continues as long as the app is running; with it off and the window hidden, sampling pauses. Quitting stops sampling and cleans up the helper.
  - q: Can it list or kill processes?
    a: Yes, from v0.3.0. The Processes page lists name, PID, user, CPU %, memory, state and start time, with sorting, search, multi-select and an inspector, and can end ordinary processes of the current user. PID 0/1, SIP-protected system processes, other users' processes and TaskManager's own components are protected; it still cannot change system settings.
  - q: How do I uninstall?
    a: Quit the app and delete it from Applications. You can also remove the background service first under Settings › Background Service; removing the service does not delete the app.
---
