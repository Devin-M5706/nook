#!/usr/bin/env bash
# Collect Nook's CI metrics into one flat JSON file (metric -> number).
#
#   scripts/measure.sh <out.json> [build-seconds] [test-log]
#
# build-seconds: wall time of the release build, measured by the caller.
# test-log:      output of scripts/test.sh, for test count and duration.
# Expects dist/Nook.app (scripts/bundle.sh) to exist. Measures sizes, runs nook-bench,
# and runs the app for a while to sample idle CPU and memory.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:?usage: $0 <out.json> [build-seconds] [test-log]}"
BUILD_SECONDS="${2:-}"
TEST_LOG="${3:-}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"; [ -n "${APP_PID:-}" ] && kill "$APP_PID" 2>/dev/null || true' EXIT

swift build -c release --product nook-bench >/dev/null
"$(swift build -c release --show-bin-path)/nook-bench" > "$TMP/bench.json"

APP=dist/Nook.app
bytes() { stat -f %z "$1"; }
{
  echo "app.binary_bytes $(bytes "$APP/Contents/MacOS/Nook")"
  [ -f dist/Nook.zip ] && echo "app.zip_bytes $(bytes dist/Nook.zip)"
  [ -f dist/appstore/Nook.app/Contents/MacOS/Nook ] && \
    echo "appstore.binary_bytes $(bytes dist/appstore/Nook.app/Contents/MacOS/Nook)"
  [ -n "$BUILD_SECONDS" ] && echo "build.release_seconds $BUILD_SECONDS"
  if [ -n "$TEST_LOG" ] && [ -f "$TEST_LOG" ]; then
    # "Test run with 138 tests in 22 suites passed after 3.951 seconds."
    line=$(grep -E "Test run with [0-9]+ tests" "$TEST_LOG" | tail -1 || true)
    if [ -n "$line" ]; then
      echo "tests.count $(sed -E 's/.*with ([0-9]+) tests.*/\1/' <<<"$line")"
      echo "tests.seconds $(sed -E 's/.*after ([0-9.]+) seconds.*/\1/' <<<"$line")"
      grep -q "passed after" <<<"$line" && echo "tests.passed 1" || echo "tests.passed 0"
    fi
  fi
} > "$TMP/plain.txt"

# Idle cost: run the app 25 s, ignore the first 5 s of start-up, sample every second.
# (No Spotify or Claude Code on the runner, so this is the baseline every user pays.)
"$APP/Contents/MacOS/Nook" >/dev/null 2>&1 &
APP_PID=$!
sleep 5
for _ in $(seq 20); do
  ps -o %cpu=,rss= -p "$APP_PID" >> "$TMP/ps.txt" 2>/dev/null || break
  sleep 1
done
kill "$APP_PID" 2>/dev/null || true
APP_PID=

python3 - "$TMP/bench.json" "$TMP/plain.txt" "$TMP/ps.txt" "$OUT" <<'PY'
import json, sys
bench, plain, ps, out = sys.argv[1:]
m = {k: float(v) for k, v in json.load(open(bench)).items()}
for line in open(plain):
    k, v = line.split()
    m[k] = float(v)
rows = [l.split() for l in open(ps) if l.strip()] if __import__("os").path.exists(ps) else []
if rows:
    cpu = [float(r[0]) for r in rows]; rss = [float(r[1]) for r in rows]
    m["idle.cpu_percent_avg"] = sum(cpu) / len(cpu)
    m["idle.cpu_percent_max"] = max(cpu)
    m["idle.rss_mb"] = rss[-1] / 1024
json.dump(m, open(out, "w"), indent=2, sort_keys=True)
print(json.dumps(m, indent=2, sort_keys=True))
PY
