---
layout: docs
permalink: /en/docs/build/
title: Build from source
lang: en
alternate: /docs/build/
description: Build requirements, packaging commands, tests and directory layout.
nav: docs
---

## Environment

- macOS 14.0 or later
- Apple Silicon (arm64)
- Xcode 27 or the matching Swift 6.4 toolchain

## Build & run

```bash
./Scripts/build-app.sh
open build/TaskManager.app
```

The script runs `swift build -c release`, assembles `build/TaskManager.app` (helper, LaunchDaemon plist, icon and the compiled Chinese/English string catalog), then ad-hoc signs it. There is no Xcode project; everything is managed by Swift Package Manager.

## Package a release

```bash
./Scripts/package-release.sh   # outputs to build/dist/
```

## Run tests

```bash
swift test
```

## Directory layout

```
Sources/
  Core/     Shared models, powermetrics output parsing, history aggregation, XPC protocol
  App/      SwiftUI interface, settings, localization, helper communication
  Daemon/   The privileged helper and XPC service implementation
  CLI/      tmprobe: a development command-line tool that parses the powermetrics stream
Resources/
  Info.plist
  Localizable.xcstrings   Chinese and English string catalog
  LaunchDaemons/          Helper LaunchDaemon configuration
Scripts/
  build-app.sh            Builds and packages the .app
  package-release.sh      Generates DMG and PKG installers
  make-icon.swift         Generates the app icon
Tests/CoreTests/          Parser and history-aggregation tests
```
