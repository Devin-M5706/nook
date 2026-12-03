# Runtime tracing

Nook records timed spans and logs for the things that can go slow or wrong while it runs:

| Span / event | What it times |
|---|---|
| `spotify.read` | One full read of Spotify's state over Apple Events, queueing included |
| `spotify.command` | A play/pause, skip, seek, volume, shuffle or repeat command (`command` attribute) |
| `bluetooth.battery.quick_read` | The synchronous battery read when headphones connect |
| `bluetooth.battery.read` | Each delayed battery retry after a connect (`attempt`, `found`) |
| `bluetooth.battery.refresh` → `bluetooth.battery.full_scan` | The periodic battery pass, and the `system_profiler` run inside it (not in the App Store edition, which has no battery reads) |
| `artwork.fetch` | Downloading album art (`http.host`, `http.status_code`, `bytes`) |
| `island.compact` / `island.toast` / `island.expanded` | How long the island stayed in each state |
| `bluetooth.connected`, `bluetooth.disconnected`, `audio.output_changed` | Point events |

Logs come from the `spotify`, `bluetooth`, `audio` and `island` categories.

Nothing personal goes into spans or logs: no device names, track titles or file paths.
Devices are described by kind (`airpods`, `headphones`, ...), and output changes only by
whether the new output is AirPods.

## On your Mac, any build

Everything goes to Apple's unified log and signposts. Nothing leaves the Mac.

```bash
log stream --level debug --predicate 'subsystem == "io.github.devin-m5706.nook"'
```

Or filter Console.app on that subsystem. For a timeline, open Instruments, choose the
**os_signpost** (or Points of Interest) instrument, and attach to Nook.

## In Datadog, debug builds only

Debug builds can also send the same spans and logs over OTLP to a Datadog Agent running on
your Mac, which forwards them to Datadog. Release builds don't contain this code at all,
so the app people install still sends nothing anywhere.

The exporter is off unless you name an endpoint, and it accepts only `localhost`,
`127.0.0.1` or `::1`.

### 1. Run the Datadog Agent with OTLP on

Install the Agent for macOS (Datadog → Integrations → Agent → macOS) with your API key.
Then turn on its OTLP receiver in `/opt/datadog-agent/etc/datadog.yaml`:

```yaml
logs_enabled: true
otlp_config:
  receiver:
    protocols:
      http:
        endpoint: localhost:4318
  logs:
    enabled: true
```

Restart the Agent (its menu bar app has Restart).

### 2. Run a debug build of Nook pointed at it

Quit the installed Nook first: only one copy runs at a time.

Straight from the build folder:

```bash
swift build && NOOK_OTLP_ENDPOINT=http://localhost:4318 .build/debug/Nook
```

Or as an app bundle, which keeps its Automation permission between launches:

```bash
./scripts/bundle.sh debug
defaults write io.github.devin-m5706.nook NookOTLPEndpoint http://localhost:4318
open dist/Nook.app
```

Turn it off again with `defaults delete io.github.devin-m5706.nook NookOTLPEndpoint`.

Nook logs `OTLP export on: …` when it starts exporting, and `OTLP export … failed` once
if the Agent isn't listening. Spans and logs are sent in batches every 2 seconds. If the
Agent is down, up to 2,000 are kept in memory and the oldest are dropped.

### 3. Look in Datadog

- **APM → Traces**: `service:nook env:dev`
- **Logs**: `service:nook env:dev`. A log written inside a span links to that trace.
