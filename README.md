# MacPowerMonitor

A lightweight macOS menu bar app that shows real-time power draw and estimated battery life remaining.

## What it does

- Displays current power consumption (watts) directly in the menu bar
- Optionally shows estimated battery time remaining next to the wattage (e.g. `44.4W  2:18`)
- Battery estimate uses a rolling average of recent power readings — stable, not jumpy
- Reads directly from the System Management Controller (SMC) via IOKit — no background daemons, no telemetry

## Why

Most battery widgets show the system's own time estimate, which swings wildly based on momentary load. MacPowerMonitor shows the actual watt draw at a glance, and derives a calmer time estimate from a longer power average so you get a realistic picture without the noise.

## Options

All settings are in the menu bar menu:

| Option | Choices |
|---|---|
| Detail | Low (0 dec) / Medium (1 dec) / High (2 dec) |
| Pace | Fast (1s) / Medium (3s) / Slow (5s) |
| Width | Dynamic / Fixed |
| Battery Life | Show / Hide |
| Launch | at Login |

## Build & Install

**Requirements:** Xcode 16+, macOS 13+

```bash
git clone <repo>
cd MacPowerMonitor
./build.sh
open dist/MacPowerMonitor.app
```

To install permanently, drag `dist/MacPowerMonitor.app` to `/Applications`.

The build script also supports code signing and DMG packaging:

```bash
./build.sh --sign "Developer ID Application: ..." --create-dmg
```

Run `./build.sh --help` for all options.

## Attribution

- SMC reading code based on [exelban/stats](https://github.com/exelban/stats) by Serhiy Mytrovtsiy (MIT License)
- App structure based on [WattSec](https://github.com/benbeutton/wattsec) by Ben Beutton (MIT License)
