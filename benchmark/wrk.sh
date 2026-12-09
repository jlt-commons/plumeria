#!/usr/bin/env bash
# plumeria against http-kit in the shape of http-kit's own server benchmark
# (test/org/httpkit/benchmark/server.clj, wiki/4-Benchmarking.md): wrk with
# keep-alive, a 1280-byte body, and two loads, /wrk (no handler work) and
# /wrk-work (sleep 10-70 ms, then busy-loop 0-20 ms). http-kit runs with the
# fixed pool its benchmark picks for this core count (16 threads per core,
# queue 65536); plumeria runs with its defaults. wrk's thread count is
# http-kit's formula, a third of the cores.
#
#   benchmark/wrk.sh                          # both servers, both loads, conns 32 64 96
#   SERVERS="plumeria" benchmark/wrk.sh
#   CONNS="64" DURATION=10s WARMUP=3s benchmark/wrk.sh   # quick look
#   HTTPKIT_POOLS="160 360" benchmark/wrk.sh  # one http-kit per pool size
#
# Requires: wrk, curl, lsof, netstat, the Clojure CLI with a JDK, jolt.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HTTPKIT_DIR="$ROOT/benchmark/minimal-ring-httpkit"
REPORT="$ROOT/benchmark/wrk-report.lua"
JOLT="${JOLT:-jolt}"
PLUMERIA_PORT="${PLUMERIA_PORT:-8081}"
HTTPKIT_PORT="${HTTPKIT_PORT:-8085}"
SERVERS="${SERVERS:-httpkit plumeria}"
# http-kit worker pool sizes, one http-kit run each; empty means its
# benchmark's own pick, 16 threads per core
HTTPKIT_POOLS="${HTTPKIT_POOLS:-}"
CONNS="${CONNS:-32 64 96}"
PATHS="${PATHS:-/wrk /wrk-work}"
WARMUP="${WARMUP:-10s}"
DURATION="${DURATION:-41s}"
TIMEOUT="${TIMEOUT:-2s}"
NCPU="$(sysctl -n hw.ncpu 2>/dev/null || nproc)"
# http-kit's formula: (max 1 (round (* cores 0.333)))
WRK_THREADS="${WRK_THREADS:-$(awk -v n="$NCPU" 'BEGIN{t=int(n*0.333+0.5); print (t<1?1:t)}')}"
LOG_DIR="$(mktemp -d "${TMPDIR:-/tmp}/plumeria-wrk.XXXXXX")"
PID=""

# macOS answers sysctl, Linux /proc/loadavg
loadavg() { sysctl -n vm.loadavg 2>/dev/null || cut -d' ' -f1-3 /proc/loadavg 2>/dev/null || true; }
listener_pids() { lsof -nP -iTCP:"$1" -sTCP:LISTEN -t 2>/dev/null || true; }
# lsof only sees this user's processes; netstat sees every listener
port_busy() {
  [ -n "$(listener_pids "$1")" ] ||
    netstat -an -p tcp 2>/dev/null | grep -qE "[.:]$1 .*LISTEN" ||
    netstat -ltn 2>/dev/null | grep -qE "[.:]$1 " ||
    ss -ltn 2>/dev/null | grep -qE "[.:]$1 "
}

# a JVM takes a moment to exit after SIGTERM: wait for the port to free,
# then SIGKILL, so the next script's port check doesn't find it still bound
wait_port_free() {
  local i pids
  for i in $(seq 1 100); do
    [ -z "$(listener_pids "$1")" ] && return 0
    sleep 0.1
  done
  pids="$(listener_pids "$1")"
  [ -n "$pids" ] && kill -9 $pids 2>/dev/null || true
}
stop_server() { # port
  [ -n "$PID" ] && kill "$PID" 2>/dev/null || true
  local pids; pids="$(listener_pids "$1")"
  [ -n "$pids" ] && kill $pids 2>/dev/null || true
  wait_port_free "$1"
  PID=""
}

wait_up() { # port label log
  local i
  for i in $(seq 1 90); do
    curl -s -m 1 "http://127.0.0.1:$1/wrk" >/dev/null 2>&1 && return 0
    sleep 1
  done
  echo "$2 did not start; log: $3" >&2
  return 1
}

start_server() { # name
  case "$1" in
    httpkit*)
      (cd "$HTTPKIT_DIR" && PORT="$HTTPKIT_PORT" HTTPKIT_THREADS="$( [ "$1" = httpkit ] || echo "${1#httpkit-}" )" clojure -M:wrk >"$LOG_DIR/$1.log" 2>&1) &
      PID=$!; wait_up "$HTTPKIT_PORT" "$1" "$LOG_DIR/$1.log";;
    plumeria)
      (cd "$ROOT" && PORT="$PLUMERIA_PORT" JOLT_PWD="$ROOT" JOLT_QUIET=1 "$JOLT" -m wrk-server >"$LOG_DIR/plumeria.log" 2>&1) &
      PID=$!; wait_up "$PLUMERIA_PORT" plumeria "$LOG_DIR/plumeria.log";;
  esac
}

command -v wrk >/dev/null || { echo "wrk is not installed (brew install wrk)" >&2; exit 2; }
if [ -n "$HTTPKIT_POOLS" ]; then
  expanded=""
  for name in $SERVERS; do
    if [ "$name" = httpkit ]; then for n in $HTTPKIT_POOLS; do expanded="$expanded httpkit-$n"; done
    else expanded="$expanded $name"; fi
  done
  SERVERS="$expanded"
fi
for name in $SERVERS; do
  case "$name" in httpkit*) port="$HTTPKIT_PORT";; plumeria) port="$PLUMERIA_PORT";;
    *) echo "unknown server $name" >&2; exit 2;; esac
  if port_busy "$port"; then echo "port $port ($name) already has a listener; refusing to run" >&2; exit 2; fi
done
trap 'for p in $HTTPKIT_PORT $PLUMERIA_PORT; do stop_server "$p"; done' EXIT INT TERM

echo "wrk $(wrk -v 2>&1 | head -1 | awk '{print $2}')  threads=$WRK_THREADS  conns='$CONNS'  warmup=$WARMUP  duration=$DURATION  timeout=$TIMEOUT  cpus=$NCPU  load='$(loadavg)'  logs=$LOG_DIR"
printf '%-12s %-10s %5s %10s %9s %9s %9s %9s  %s\n' SERVER PATH CONNS 'REQ/S' 'P50(ms)' 'P99(ms)' 'P99.9' 'MAX(ms)' ERRORS
for name in $SERVERS; do
  start_server "$name"
  case "$name" in httpkit*) port="$HTTPKIT_PORT";; plumeria) port="$PLUMERIA_PORT";; esac
  for path in $PATHS; do
    for c in $CONNS; do
      url="http://127.0.0.1:$port$path"
      wrk -t "$WRK_THREADS" -c "$c" -d "$WARMUP" --timeout "$TIMEOUT" "$url" >/dev/null 2>&1 || true
      line="$(wrk -t "$WRK_THREADS" -c "$c" -d "$DURATION" --timeout "$TIMEOUT" -s "$REPORT" "$url" 2>&1 | grep '^RESULT' || echo "RESULT failed")"
      if [ "$line" = "RESULT failed" ]; then
        printf '%-12s %-10s %5s  wrk failed\n' "$name" "$path" "$c"; continue
      fi
      v() { sed -E "s/.* $1=([0-9]+).*/\1/" <<<"$line"; }
      ms() { awk -v u="$1" 'BEGIN{printf "%.1f", u/1000}'; }
      errs="$(sed -E 's/.*(err_connect=.*)/\1/' <<<"$line" | tr ' ' ',')"
      printf '%-12s %-10s %5s %10s %9s %9s %9s %9s  %s\n' "$name" "$path" "$c" "$(v rps)" \
        "$(ms "$(v p50)")" "$(ms "$(v p99)")" "$(ms "$(v p999)")" "$(ms "$(v max)")" "$errs"
    done
  done
  stop_server "$port"
done
