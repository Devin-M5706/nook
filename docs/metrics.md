# Metrics per PR

Every CI run (each PR push, and each merge to `main`) measures Nook and sends the numbers
to Datadog as `nook.ci.*` gauges, tagged `pr:<number>`, `branch:<name>` and
`git.commit.sha:<sha>`. The job summary on GitHub shows the same numbers next to `main`'s
latest, so you can see a PR's effect without opening Datadog.

Everything is measured on CI with synthetic inputs. Nothing comes from anyone's Mac, and
the app itself sends nothing anywhere. (For tracing a debug build on your own Mac, see
[tracing.md](tracing.md).)

| Metric | What it is | Better |
|---|---|---|
| `knock.detect_rate` | Share of 40 varied synthetic double knocks recognised | higher |
| `knock.false_positives_typing_per_min` | Doubles the recogniser alone finds in 60 s of hard synthetic typing | lower |
| `knock.false_positives_typing_app_per_min` | Same, after the app's rule of ignoring knocks right after a key press (what you'd see) | 0 |
| `knock.false_positives_single` / `_triple` | Doubles recognised in 20 single / 20 triple knocks | 0 |
| `knock.recognizer_msamples_per_s` | Recogniser throughput (million samples per CPU second) | higher |
| `claude_scan.cold_ms` | First scan of ~30 MB of synthetic transcripts (best of 3) | lower |
| `claude_scan.mb_per_s` | Same scan as throughput | higher |
| `claude_scan.incremental_ms` | Rescan after 50 new lines (what runs while you work) | lower |
| `idle.cpu_percent_avg` / `_max` | App CPU over 20 s with nothing playing | lower |
| `idle.rss_mb` | App memory after 25 s | lower |
| `app.binary_bytes`, `app.zip_bytes`, `appstore.binary_bytes` | Sizes | lower |
| `build.release_seconds` | Release build wall time | lower |
| `tests.count`, `tests.seconds`, `tests.passed` | Test suite | — |

Timing metrics move about ±15% between runner machines. Trust larger moves, or ones that
repeat across pushes.

## Setup

1. In Datadog: Organization Settings → API Keys → create a key.
2. In GitHub: repo Settings → Secrets and variables → Actions:
   - secret `DD_API_KEY` = the key
   - variable `DD_SITE` = your Datadog site if it isn't `datadoghq.com`
     (e.g. `us5.datadoghq.com`, `datadoghq.eu`)

Without the secret CI still measures and shows the summary; it just doesn't send.

## Using it

- Compare a PR with main: graph `nook.ci.<metric>` grouped by `branch`, or filter
  `pr:<number>`.
- Per-commit history on main: filter `branch:main`.
- Each run also sends one log (`service:nook`, `source:github-actions`) with every value.

## Adding a metric

Add it to `Sources/NookBench/main.swift` (deterministic synthetic input) or
`scripts/measure.sh`, then add a row above. Values must be numbers; the name becomes
`nook.ci.<name>`.
