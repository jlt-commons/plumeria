#!/usr/bin/env bash
# WebSocket benchmarks: plumeria against http-kit 2.9.0, and plumeria builds
# against each other.
#
#   benchmark/ws.sh echo    echo throughput: benchmark/wsbench (a port of
#                           http-kit's test/go/wsbench.go) with C connections
#                           sending N messages of M bytes in all, on
#                           /ws/echo (blocking send) and /ws/echo-async
#   benchmark/ws.sh flood   slow consumers: CLIENTS connections that never
#                           read, while the server pushes 64 KiB to each every
#                           millisecond for HOLD seconds; samples the server's
#                           RSS and a /plaintext request every second
#
# PLUMERIA_DIRS names plumeria checkouts to compare, "name=dir ...", default
# this one. A checkout from before :max-queued-bytes works too:
#
#   git worktree add --detach /tmp/plumeria-precap 59afabb
#   PLUMERIA_DIRS="precap=/tmp/plumeria-precap plumeria=$PWD" benchmark/ws.sh flood
#
# Both modes run ROUNDS rounds. echo starts every server once and rotates
# their order each round; flood starts a fresh server for each cell, one at
# a time, and stops it early once its RSS passes RSS_LIMIT_MB, so a server
# whose queue grows without bound can't take the machine with it.
#
# Requires: go 1.22 or later (1.21 links binaries this macOS refuses to load:
# "missing LC_UUID"), curl, lsof, netstat, the Clojure CLI with a JDK, jolt.

set -euo pipefail

MODE="${1:-}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HTTPKIT_DIR="$ROOT/benchmark/minimal-ring-httpkit"
JOLT="${JOLT:-jolt}"
GO="${GO:-go}"
PLUMERIA_DIRS="${PLUMERIA_DIRS:-plumeria=$ROOT}"
PLUMERIA_BASE_PORT="${PLUMERIA_BASE_PORT:-8096}"
HTTPKIT_PORT="${HTTPKIT_PORT:-8099}"
WITH_HTTPKIT="${WITH_HTTPKIT:-1}"
ROUNDS="${ROUNDS:-3}"
C="${C:-100}"; N="${N:-200000}"; M="${M:-512}"
CLIENTS="${CLIENTS:-10}"; HOLD="${HOLD:-60}"; RSS_LIMIT_MB="${RSS_LIMIT_MB:-4096}"
LOG_DIR="$(mktemp -d "${TMPDIR:-/tmp}/plumeria-ws.XXXXXX")"
WSBENCH="$LOG_DIR/wsbench"

case "$MODE" in echo|flood) ;; *) echo "usage: benchmark/ws.sh echo|flood" >&2; exit 2;; esac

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

# servers: "name port kind dir"
SERVERS=()
port="$PLUMERIA_BASE_PORT"
for d in $PLUMERIA_DIRS; do
  SERVERS+=("${d%%=*} $port plumeria ${d#*=}"); port=$((port + 1))
done
[ "$WITH_HTTPKIT" = 1 ] && SERVERS+=("httpkit $HTTPKIT_PORT httpkit $HTTPKIT_DIR")

for s in "${SERVERS[@]}"; do
  set -- $s
  if port_busy "$2"; then echo "port $2 ($1) already has a listener; refusing to run" >&2; exit 2; fi
done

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
stop_port() {
  local pids; pids="$(listener_pids "$1")"
  [ -n "$pids" ] && kill $pids 2>/dev/null || true
  wait_port_free "$1"
}
cleanup() { for s in "${SERVERS[@]}"; do set -- $s; stop_port "$2"; done; }
trap cleanup EXIT INT TERM

start() { # name port kind dir
  case "$3" in
    plumeria) (cd "$4" && PORT="$2" JOLT_AOT_CACHE=0 JOLT_PWD="$4" JOLT_QUIET=1 \
                 exec "$JOLT" run "$ROOT/benchmark/ws_server.clj" >"$LOG_DIR/$1.log" 2>&1) & ;;
    httpkit) (cd "$4" && PORT="$2" exec clojure -M:ws >"$LOG_DIR/$1.log" 2>&1) & ;;
  esac
  local i
  for i in $(seq 1 120); do
    curl -s -m 1 "http://127.0.0.1:$2/plaintext" >/dev/null 2>&1 && return 0
    sleep 1
  done
  echo "$1 did not start; log: $LOG_DIR/$1.log" >&2; return 1
}

(cd "$ROOT/benchmark/wsbench" && "$GO" build -o "$WSBENCH" .)
echo "mode=$MODE rounds=$ROUNDS cpus=$(sysctl -n hw.ncpu 2>/dev/null || nproc) load='$(loadavg)' logs=$LOG_DIR"
for s in "${SERVERS[@]}"; do set -- $s; [ "$3" = plumeria ] && echo "$1: $(git -C "$4" log --oneline -1)"; done

field() { sed -E "s/.* $1=([0-9.]+).*/\1/" <<<"$2"; }

if [ "$MODE" = echo ]; then
  echo "c=$C n=$N m=$M; client and servers share the machine"
  for s in "${SERVERS[@]}"; do
    set -- $s; start "$1" "$2" "$3" "$4"
    for route in echo echo-async; do
      "$WSBENCH" -url "ws://127.0.0.1:$2/ws/$route" -c "$C" -n 20000 -m "$M" >/dev/null
    done
  done
  printf '%-6s %-10s %-11s %10s %8s  %s\n' ROUND SERVER ROUTE 'MSGS/S' 'MB/S' WRONG_SIZE
  n=${#SERVERS[@]}
  for r in $(seq 1 "$ROUNDS"); do
    for k in $(seq 0 $((n - 1))); do
      set -- ${SERVERS[$(( (k + r) % n ))]}
      for route in echo echo-async; do
        line="$("$WSBENCH" -url "ws://127.0.0.1:$2/ws/$route" -c "$C" -n "$N" -m "$M" 2>&1 | grep '^RESULT' || echo 'RESULT failed')"
        if [ "$line" = "RESULT failed" ]; then printf '%-6s %-10s %-11s  failed\n' "$r" "$1" "$route"; continue; fi
        printf '%-6s %-10s %-11s %10s %8s  %s\n' "$r" "$1" "$route" \
          "$(field msgs_per_s "$line")" "$(field mb_per_s "$line")" "$(field wrong_size "$line")"
      done
    done
  done
  echo "load-after='$(loadavg)'"
  exit 0
fi

# flood
echo "clients=$CLIENTS hold=${HOLD}s rss-limit=${RSS_LIMIT_MB}MB; client and server share the machine"
printf '%-6s %-10s %-12s %8s %8s %8s %8s %8s %7s %9s %8s  %s\n' \
  ROUND SERVER ROUTE 'BASE_MB' 'RSS@10' 'RSS@30' 'RSS@60' 'PEAK_MB' 'END_S' 'LIVE_OK' 'LIVE_MS' STATS
for r in $(seq 1 "$ROUNDS"); do
  for s in "${SERVERS[@]}"; do
    set -- $s
    routes="flood"; [ "$3" = httpkit ] && routes="flood flood-guard"
    for route in $routes; do
      start "$1" "$2" "$3" "$4"
      pid="$(listener_pids "$2")"
      base=$(( $(ps -o rss= -p "$pid") / 1024 ))
      "$WSBENCH" -url "ws://127.0.0.1:$2/ws/$route" -mode idle -c "$CLIENTS" -hold "$((HOLD + 5))s" \
        >"$LOG_DIR/idle-$1-$route-$r.log" 2>&1 &
      cpid=$!
      peak=$base; at10=-; at30=-; at60=-; ok=0; worst=0; end=$HOLD
      for t in $(seq 1 "$HOLD"); do
        sleep 1
        rss=$(( $(ps -o rss= -p "$pid" 2>/dev/null || echo 0) / 1024 ))
        [ "$rss" -gt "$peak" ] && peak=$rss
        case "$t" in 10) at10=$rss;; 30) at30=$rss;; 60) at60=$rss;; esac
        live="$(curl -s -o /dev/null -m 1 -w '%{http_code} %{time_total}' "http://127.0.0.1:$2/plaintext" || true)"
        if [ "${live%% *}" = 200 ]; then
          ok=$((ok + 1))
          ms=$(awk -v s="${live##* }" 'BEGIN{printf "%d", s*1000}')
          [ "$ms" -gt "$worst" ] && worst=$ms
        fi
        if [ "$rss" -gt "$RSS_LIMIT_MB" ]; then end=$t; break; fi
      done
      stats="$(curl -s -m 2 "http://127.0.0.1:$2/stats" || echo 'no answer')"
      kill "$cpid" 2>/dev/null || true; wait "$cpid" 2>/dev/null || true
      stop_port "$2"; sleep 2
      [ "$end" -lt "$HOLD" ] && end="${end}!"
      printf '%-6s %-10s %-12s %8s %8s %8s %8s %8s %7s %9s %8s  %s\n' \
        "$r" "$1" "$route" "$base" "$at10" "$at30" "$at60" "$peak" "$end" "$ok/$t" "$worst" "$stats"
    done
  done
done
echo "END_S with ! means the run stopped early at the RSS limit. load-after='$(loadavg)'"
