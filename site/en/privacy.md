---
layout: page
permalink: /en/privacy/
title: Privacy
lang: en
alternate: /privacy/
description: Privacy notes for the TaskManager website and app.
nav: support
---

## Website

This website only presents TaskManager's overview, documentation and download information. The site uses no cookies, analytics scripts or third-party tracking; the theme only uses browser local storage to remember your light or dark mode choice, and never sends data to any server.

## App

TaskManager reads system performance data on your Mac to display aggregated metrics in the interface and menu bar; while the Processes page is open it also reads the local process list, paths and command lines for sorting, search and details. The app has no accounts, telemetry or cloud sync, and does not upload performance data, process information or device information.

## Permissions

`powermetrics` requires root. The background helper starts/stops sampling, pushes read-only snapshots, and from v0.3.0 enumerates processes and ends ordinary processes of the current user; it has no arbitrary command execution or system-configuration ability and never uploads process data. You can remove the background service at any time under Settings › Background Service.
