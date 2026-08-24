# 🛰️ AGLocationPro v3.0 — Elite Production

**Antigravity Location Spoofing Engine** — A premium iOS location spoofing dylib built with Theos/Logos.

## Architecture

| #   | Component                 | Role                                                                           |
| --- | ------------------------- | ------------------------------------------------------------------------------ |
| 0   | `AGLogger`                | Persistent file logger with rotation (`Documents/AGLocationPro/debug.log`)     |
| 1   | `AGLocationManager`       | Singleton — thread-safe prefs, jitter, coordinate validation, runtime counters |
| 2   | `AGPresetLocation`        | Value-object for 10 quick-pick cities                                          |
| 3   | `AGMapViewController`     | Full `MKMapView` picker with search + pin-drop + reverse geocoding             |
| 4   | `AGStatusDot`             | Floating indicator (🟢 green / 🟠 orange / 🔴 red) reflecting runtime state    |
| 5   | `CLLocationManager` hooks | The Engine — Heartbeat timer + Jitter + Exception safety + Instrumentation     |
| 6   | `UIWindow` hook           | The Trigger — Two-finger long-press (1.0s)                                     |

## Features

- **GPS Jitter** — ±0.5m random drift on every location to defeat static-coordinate detection
- **Heartbeat Timer** — 1.0s repeating fake location delivery for live-tracking apps
- **Crash-Safe** — `@try/@catch` on every hook and callback. The host app **never** crashes.
- **File Logging** — Full debug log visible in the iOS Files app (`AGLocationPro/debug.log`)
- **Log Rotation** — Automatic 512KB cap with 3 archive slots
- **Runtime Statistics** — Live hook counters (spoofed, passthrough, errors, intercept rate)
- **Status Dot** — Three-color dot: 🟢 = working, 🟠 = waiting, 🔴 = errors detected
- **`_safePresent`** — Every VC presentation goes through crash-safe presenter
- **Retain-Cycle Free** — `__weak`/`__strong` dance in all timer and async blocks

## Menu Options

| Action               | Description                                                  |
| -------------------- | ------------------------------------------------------------ |
| 🗺️ Pick on Map       | Full MapKit picker with search and tap-to-pin                |
| 🌍 Quick Locations   | 10 preset cities (Paris, NYC, Tokyo, etc.)                   |
| ⌨️ Enter Coordinates | Manual lat/lon input with validation                         |
| 🟢/🔴 Enable/Disable | Toggle spoofing on/off                                       |
| 📊 Status & Logs     | Diagnostics submenu (live stats, debug log, log path, reset) |
| 🔘 Show/Hide Dot     | Toggle the floating status indicator                         |

## Build

```bash
make clean && make package THEOS_PACKAGE_SCHEME=rootless ARCHS=arm64
```

## Debug Logs

Logs are written to the app's `Documents/AGLocationPro/debug.log`. To access:

1. Open **Files** app on iPhone
2. Navigate to **On My iPhone → [App Name] → AGLocationPro**
3. Open `debug.log`

Or use the in-app **📊 Status & Logs → 📋 View Debug Log** menu.

## File Structure

```
AGLocationPro/
├── Tweak.x               # Main source (~1000 lines, Objective-C/Logos)
├── Makefile               # Theos build config (rootless, arm64)
├── AGLocationPro.plist    # Bundle filter
├── control                # Debian package metadata
├── packages/              # Built .deb artifacts
└── README.md              # This file
```

## 
