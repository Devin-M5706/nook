#!/usr/bin/env bash
# Send a metrics file from scripts/measure.sh to Datadog as gauges, plus one log event,
# tagged so any PR can be compared with main. Also writes a GitHub step summary with
# the change against main's latest numbers when a baseline file is given.
#
#   scripts/datadog-report.sh <metrics.json> [baseline.json]
#
# Environment: DD_API_KEY (skip sending when unset, e.g. PRs from forks), DD_SITE
# (default datadoghq.com), and GitHub's GITHUB_* variables for tags.
set -euo pipefail
METRICS="${1:?usage: $0 <metrics.json> [baseline.json]}"
BASELINE="${2:-}"
SITE="${DD_SITE:-datadoghq.com}"

PR_NUMBER=""
if [ "${GITHUB_EVENT_NAME:-}" = "pull_request" ] && [ -n "${GITHUB_EVENT_PATH:-}" ]; then
  PR_NUMBER=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["number"])' "$GITHUB_EVENT_PATH")
fi
BRANCH="${GITHUB_HEAD_REF:-${GITHUB_REF_NAME:-local}}"
SHA="${GITHUB_SHA:-$(git rev-parse HEAD)}"

python3 - "$METRICS" "$BASELINE" "$PR_NUMBER" "$BRANCH" "$SHA" > /tmp/nook-dd.json <<'PY'
import json, sys, time, os
metrics, baseline, pr, branch, sha = sys.argv[1:]
m = json.load(open(metrics))
tags = ["service:nook", "env:ci", f"branch:{branch}", f"git.commit.sha:{sha[:12]}",
        f"event:{os.environ.get('GITHUB_EVENT_NAME', 'local')}",
        f"runner:{os.environ.get('RUNNER_OS', 'local')}-{os.environ.get('RUNNER_ARCH', '')}".lower()]
if pr: tags.append(f"pr:{pr}")
now = int(time.time())
series = [{"metric": f"nook.ci.{k}", "type": 3, "points": [{"timestamp": now, "value": v}], "tags": tags}
          for k, v in sorted(m.items())]
log = {"ddsource": "github-actions", "service": "nook", "ddtags": ",".join(tags),
       "message": f"nook CI metrics for {'PR #' + pr if pr else branch} @ {sha[:7]}", "metrics": m}
json.dump({"series": series, "log": log}, sys.stdout)
PY

if [ -n "${DD_API_KEY:-}" ]; then
  python3 -c 'import json; d=json.load(open("/tmp/nook-dd.json")); json.dump({"series": d["series"]}, open("/tmp/nook-series.json","w")); json.dump([d["log"]], open("/tmp/nook-log.json","w"))'
  curl -fsS -X POST "https://api.$SITE/api/v2/series" \
    -H "Content-Type: application/json" -H "DD-API-KEY: $DD_API_KEY" \
    --data-binary @/tmp/nook-series.json >/dev/null && echo "Sent $(python3 -c 'import json; print(len(json.load(open("/tmp/nook-series.json"))["series"]))') metrics to Datadog ($SITE)"
  curl -fsS -X POST "https://http-intake.logs.$SITE/api/v2/logs" \
    -H "Content-Type: application/json" -H "DD-API-KEY: $DD_API_KEY" \
    --data-binary @/tmp/nook-log.json >/dev/null && echo "Sent log event to Datadog"
else
  echo "DD_API_KEY not set: not sending to Datadog (metrics are still in the step summary)"
fi

# Step summary: this run's numbers, with the change against main when available.
python3 - "$METRICS" "$BASELINE" <<'PY' >> "${GITHUB_STEP_SUMMARY:-/dev/stdout}"
import json, os, sys
m = json.load(open(sys.argv[1]))
b = json.load(open(sys.argv[2])) if sys.argv[2] and os.path.exists(sys.argv[2]) else {}
print("### Nook metrics\n")
print("| Metric | This run | main | Change |\n|---|---:|---:|---:|")
fmt = lambda v: f"{v:,.3f}".rstrip("0").rstrip(".") if abs(v) < 1000 else f"{v:,.0f}"
for k in sorted(m):
    v = m[k]; base = b.get(k)
    if base is None: print(f"| `{k}` | {fmt(v)} | — | — |"); continue
    pct = "" if base == 0 else f" ({(v - base) / abs(base) * 100:+.1f}%)"
    print(f"| `{k}` | {fmt(v)} | {fmt(base)} | {fmt(v - base)}{pct} |")
print("\nTiming metrics (`*_ms`, `*_seconds`, `*_per_s`, `idle.*`) vary roughly ±15% between runner machines; trust bigger moves or repeated ones.")
PY
