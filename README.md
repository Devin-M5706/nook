<p align="center"><img src="docs/images/icon.png" width="128" alt="Nook's app icon"></p>

# Nook

A free, open-source notch island for MacBooks. It shows what Spotify is playing, gives
you play/pause, skip, scrub and volume right in the notch, and pops up when your AirPods
connect, with their battery.

No Spotify API key, no account, nothing to buy. Nook talks to the Spotify app on your Mac
through Apple Events, the same way AppleScript does.

![Hovering the notch opens the player; next and previous skip the track in Spotify](docs/images/nook-skip.gif)

*A real screen recording of Nook on a MacBook: hover the notch, press next (Spotify skips
and the new artwork loads), press previous to go back.*

| At rest, beside the notch | Hover to open |
|---|---|
| ![The compact pill: album art left of the notch, level meter right](docs/images/nook-compact.png) | ![The open island](docs/images/nook-expanded.png) |

| AirPods connected | Low battery |
|---|---|
| ![Toast](docs/screenshots/8-toast-connected.png) | ![Low battery toast](docs/screenshots/9-toast-connected-low.png) |

*Top: captured from the screen. Bottom: rendered from the real views with sample data
(`Nook --snapshot <dir>`), since connecting headphones on cue is hard to film.*

## What it does

- **Music pill**: album art beside the notch, equaliser bars tinted from the artwork.
  Stays for 10 minutes after you pause (configurable), then tucks away.
- **Hover the notch** to open the player: title, artist, scrubber, previous / play-pause /
  next, shuffle, repeat, volume, and which output you're on (AirPods battery included).
- **AirPods and headphones**: an island toast when they connect or disconnect, with
  battery when macOS reports it.
- **Claude tab**, with three sections picked at its top right (Claude, Gemini, Grok):
  - **Claude**: live Claude Code sessions, the current 5-hour usage window, tokens per
    hour and per model, and a toast when a session finishes. Read from Claude Code's local
    files; nothing is sent anywhere.
  - **Gemini** and **Grok**: the voice assistant, answering with that provider (see below).
- **Timer tab**: a pomodoro with short and long breaks, a countdown with presets, and a
  stopwatch with laps. The time left shows in the pill, it rings when done (sound and
  ring length in Settings), and a running timer keeps going if you quit and reopen Nook.

  ![The Timer tab: starting and pausing a pomodoro, running a 10-minute countdown, then the stopwatch](docs/images/nook-timer.gif)

- **Assistant** (the Claude tab's Gemini and Grok sections): ask a question by voice (hold
  ⌘Space, which opens the Claude tab on the provider you used last, or click the mic) or
  by typing. The answer streams into the island and is read aloud (turn that off
  in Settings). Gemini uses Sign in with Google; Grok uses your xAI API key, kept in the
  macOS Keychain. Spotlight owns ⌘Space by default: turn its shortcut off in System
  Settings → Keyboard → Keyboard Shortcuts to use it for Nook. Nothing is sent until you
  ask, and the microphone is only asked for the first time you talk.
- **Switch tabs** (Music, Claude, Timer) by double-knocking on the MacBook (the motion
  sensor; calibrate it in Settings), with ⌃⌥Space, by swiping on the island, or with the
  dots. The pill slides to the next tab and stays there.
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

### Updating

Nook checks GitHub every six hours, when your Mac wakes and when Settings opens. When there
is a newer build, the expanded island shows an **Update to vX** button beside the page
dots, which installs the newest build of main in one click. The same item is in Nook's
menu: the menu-bar icon, or right-click the notch (macOS hides menu-bar icons behind the
notch when the menu bar is full). Every change merged to main is published automatically.
Re-running the install command also updates.

You can turn the check off in Settings → Updates. Besides album artwork and the questions
you ask the assistant, it is Nook's only network request, and it sends nothing about you:
one plain GET to api.github.com.

If you installed before v0.4, re-run the install command once to get the updater. macOS
may ask again for the Spotify Automation permission after an update.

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

## Observability

Two kinds of evidence, both in Datadog: benchmarks on every PR, and live traces from the
app running on a Mac.

### Measured on every PR

Every pull request is benchmarked in CI and the results go to Datadog as `nook.ci.*`
metrics, tagged with the PR number, branch and commit. The job summary compares each
number with `main`, so a change's effect is measured, not guessed. Inputs are synthetic
and deterministic. Nothing is collected from anyone's Mac, and the app people install
sends nothing anywhere.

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

### Traced while it runs

Nook times its own work as spans: every Spotify read and command over Apple Events,
album-art downloads, Bluetooth battery reads, and how long the island stays in each state.
On every build these go to Apple's unified log and Instruments. A **debug** build can also
export them over OTLP to a Datadog Agent on the same Mac, which is how the screenshots
below were made. Release builds, the ones people install, don't contain the exporter, and
CI fails if it ever appears in one. Setup: [docs/tracing.md](docs/tracing.md).

One hour of a debug build on the author's MacBook while Spotify played:

| Span | Count | p95 latency | Errors |
|---|---:|---:|---:|
| `spotify.read` (full state read over Apple Events) | 707 | 219 ms | 0 |
| `artwork.fetch` (album art download) | 11 | 168 ms | 0 |
| `spotify.command` (play/pause, skip, …) | 2 | 10.1 ms | 0 |

About 740 spans in total, none failed. A read asks Spotify for its whole state in one
script, which takes about 200 ms; a command is one small Apple Event and returns in about
10 ms. The island never waits for either: it updates as soon as you click.

![Live in Datadog APM: hovering span durations for service:nook, then opening a spotify.read trace's flame graph, and the Mac's CPU, memory, disk and network metrics at the time of that trace](docs/images/datadog-live.gif)

Nook's logs from the same build go to Datadog Logs under `service:nook` too. Here are the
island's state changes, one line each (the host column is blanked out):

![Datadog Log Explorer for service:nook: a histogram of log volume over the hour, then island mode changes such as "mode compact -> expanded"](docs/images/datadog-logs.png)

<details>
<summary>Service summary, resources and full-size screenshots</summary>

![Datadog APM for service:nook: the service summary, latency by resource, then the trace list](docs/images/datadog-tour.gif)

![Datadog APM service summary for nook: requests over the hour, zero errors](docs/images/datadog-service-summary.png)

![Datadog APM resources for nook: spotify.read, artwork.fetch, spotify.command and island spans with p95 latency](docs/images/datadog-resources.png)

![Datadog trace list for nook: span durations over the hour and individual spotify.read spans](docs/images/datadog-traces.png)

</details>

## Develop

```bash
swift build
./scripts/test.sh            # unit tests (Swift Testing; works with Command Line Tools)
./scripts/bundle.sh debug    # debug .app in dist/
.build/debug/Nook --snapshot /tmp/snaps   # render every island state to PNG
```

Runtime tracing to a local Datadog Agent: [docs/tracing.md](docs/tracing.md). CI metrics:
[docs/metrics.md](docs/metrics.md).

`Sources/NookCore` holds the testable logic and system adapters; `Sources/NookApp` holds
the window, views and wiring. Apple Music support would be a second `MediaPlayer`
conformer; PRs welcome.

## License

MIT
