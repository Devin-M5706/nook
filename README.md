# Nook

A free, open-source notch island for MacBooks. It shows what Spotify is playing, gives
you play/pause, skip, scrub and volume right in the notch, and pops up when your AirPods
connect, with their battery.

No Spotify API key, no account, nothing to buy. Nook talks to the Spotify app on your Mac
through Apple Events, the same way AppleScript does.

| Playing | Hover to open |
|---|---|
| ![Compact](docs/screenshots/2-compact-playing.png) | ![Expanded](docs/screenshots/4-expanded-playing.png) |

| AirPods connected | Disconnected |
|---|---|
| ![Toast](docs/screenshots/8-toast-connected.png) | ![Disconnected](docs/screenshots/11-toast-disconnected.png) |

*Screenshots are rendered from the real views with sample data (`Nook --snapshot <dir>`).*

## What it does

- **Music pill**: album art beside the notch, equaliser bars tinted from the artwork.
  Stays for 10 minutes after you pause (configurable), then tucks away.
- **Hover the notch** to open the player: title, artist, scrubber, previous / play-pause /
  next, shuffle, repeat, volume, and which output you're on (AirPods battery included).
- **AirPods and headphones**: an island toast when they connect or disconnect, with
  battery when macOS reports it.
- Springy, Dynamic-Island-style morphs between every state. Respects Reduce Motion.
- Click-through everywhere except the island itself, so the menu bar still works.
- ~0% CPU when idle: no polling while music is paused.

## Install

Needs macOS 14 or later. Best on a Mac with a notch; other screens get a virtual one.

```bash
curl -fsSL https://raw.githubusercontent.com/Devin-M5706/nook/main/install.sh | bash
```

That downloads the latest release, puts Nook.app in `/Applications` (or `~/Applications`
if that isn't writable; no sudo), and opens it. Pin a version with
`NOOK_VERSION=v0.2.0` before `bash`; remove everything with
`curl -fsSL https://raw.githubusercontent.com/Devin-M5706/nook/main/install.sh | bash -s -- --uninstall`.
The script is short and commented: [read it first](install.sh) if you like.

**Or download** `Nook.zip` from [Releases](https://github.com/Devin-M5706/nook/releases/latest),
unzip it and drag Nook.app into Applications.

**Or build from source** (Xcode or just the Command Line Tools):

```bash
git clone https://github.com/Devin-M5706/nook.git
cd nook
./scripts/bundle.sh          # builds dist/Nook.app
mv dist/Nook.app /Applications/
open /Applications/Nook.app
```

First launch:
1. macOS asks **"Nook wants to control Spotify"**. Click **Allow**. If you missed it:
   System Settings → Privacy & Security → Automation → Nook → Spotify.
2. The build is ad-hoc signed (no paid Apple developer account). The install script and
   source builds open without a warning; if a browser-downloaded copy is blocked, open
   System Settings → Privacy & Security and click **Open Anyway** (or run
   `xattr -dr com.apple.quarantine /Applications/Nook.app`).
3. Nook lives in the menu bar (capsule icon): Settings, launch at login, Quit.

If you also run Alcove or a similar app, quit it: two apps can't both own the notch.

## Your own critter

The Claude page has a little pixel critter that types while a session works, naps when
nothing's running and hops when a session finishes. Swap in your own by dropping a
`critter.json` into `~/.nook/`: a palette of single-character colours and frames drawn
as text grids, for the states `typing`, `idle`, `sleeping` and `done`. The format is
documented at the top of `Sources/NookCore/Critter/CritterSprite.swift`. Or drop in an
animated `critter.gif` instead: it loops in place of the sprite, with a dark background
removed automatically. Restart Nook to pick either up.

## How it works

```
Spotify.app ──Apple Events──▶ SpotifyController ──┐
   └─ PlaybackStateChanged notification ──────────┤
IOBluetooth ──▶ BluetoothMonitor + BatteryReader ─┼──▶ IslandModel ──▶ SwiftUI island
CoreAudio ────▶ OutputDeviceMonitor ──────────────┘         ▲
                                     NotchPanel + HoverTracker (window, hover, click-through)
```

- Spotify posts a notification on every play/pause/track change; Nook re-reads all state
  in one AppleScript round trip. While playing it resyncs every 5 s; paused, nothing
  runs. The scrubber interpolates locally.
- Nook never launches Spotify on its own, only when you press "Open Spotify".
- AirPods battery comes from IOBluetooth's battery getters, falling back to
  `system_profiler`.
- Zero third-party dependencies. Swift Package Manager, no Xcode project.

## Measured on every PR

Every pull request is benchmarked in CI and the results go to Datadog as `nook.ci.*`
metrics, tagged with the PR number, branch and commit. The job summary compares each
number with `main`, so a change's effect is measured, not guessed. Inputs are synthetic
and deterministic. Nothing is collected from anyone's Mac, and the app itself sends
nothing anywhere.

What it tracks: knock-detection accuracy and false positives, how fast the Claude tab
scans transcripts, idle CPU and memory, app size, and build and test time. The full list
is in [docs/metrics.md](docs/metrics.md).

These numbers already drove a fix ([#6](https://github.com/Devin-M5706/nook/pull/6)):

| Metric | Before | After |
|---|---:|---:|
| Double knocks recognised (`knock.detect_rate`) | 72.5% | 100% |
| Triple knocks wrongly counted as a double | 20 / 20 | 0 / 20 |
| False switches per minute while typing, as the app behaves | — | 0 |

Baseline cost of running Nook, from CI: about 0.1% CPU and 34 MB of memory when idle.

## Develop

```bash
swift build
./scripts/test.sh            # unit tests (Swift Testing; works with Command Line Tools)
./scripts/bundle.sh debug    # debug .app in dist/
.build/debug/Nook --snapshot /tmp/snaps   # render every island state to PNG
```

**Runtime tracing.** Nook records spans and logs for Spotify Apple Events, battery reads,
artwork fetches and island state changes, in the unified log on every build. A debug build
can also send them to a Datadog Agent on your Mac, where they show up in APM and Logs as
`service:nook`. Release builds don't contain that exporter. Setup is in
[docs/tracing.md](docs/tracing.md).

`Sources/NookCore` holds the testable logic and system adapters; `Sources/NookApp` holds
the window, views and wiring. Apple Music support would be a second `MediaPlayer`
conformer; PRs welcome.

## License

MIT
