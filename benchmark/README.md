# Benchmarks

These scripts compare plumeria with three minimal JVM Ring servers running the
same handler: [Undertow](https://undertow.io/) (`minimal-ring-undertow/`),
[Jetty](https://jetty.org) (`minimal-ring-jetty/`) and
[http-kit](https://github.com/http-kit/http-kit) 2.9.0
(`minimal-ring-httpkit/`), each with its shipped defaults. They can also add
[jolt-lang/ring-chez-adapter](https://github.com/jolt-lang/ring-chez-adapter),
the other HTTP server on Jolt.

Every server runs the **bare handler with no middleware**, so what's measured
is the server. A middleware stack on one side would put its cost in that
server's column. The handler is `case` on `[:request-method :uri]` in all four
(`examples/bench_server.clj` for plumeria).

Every run so far, with its tables, host load and notes, is in
[RESULTS.md](RESULTS.md), newest first.

## Results at a glance

2026-12-09 and 2026-12-10, jolt 0.8.34, one 10-core M-series Mac with the
client on the same machine. These are early numbers from one shared Mac.
Rows compare only within one run.

| test | http-kit | plumeria |
|---|---:|---:|
| `ab` keep-alive, 100 clients, req/s | 101.7k-107.9k | 29.1k-30.7k |
| `ab` keep-alive, 10 clients, req/s | 41.9k-59.2k | 40.6k-42.0k |
| `wrk`, no handler work, 96 conns, req/s | 82.8k-98.5k | 30.9k-36.1k |
| `wrk`, handler sleeps and computes, 96 conns, req/s | 1,381-1,412 | 1,655-1,738 |
| WebSocket echo, 100 conns, msgs/s | about 106k | about 42k |
| 10 clients that never read, RSS after 60 s | passed 4 GB in 7 s | about 405 MB |

With no handler work, plumeria runs at between a quarter and a half of http-kit's rate.
When the handler sleeps and computes, plumeria answers more requests than
http-kit's 160-thread pool, with a shorter p99. The tables behind each row
are in [RESULTS.md](RESULTS.md).

## Running

| script | what it runs | quick start |
|---|---|---|
| `run.sh` (`jolt bench`) | `ab` against all servers, plain and keep-alive | `N=2000 C_LIST="10" jolt bench` |
| `wrk.sh` | `wrk` in the shape of http-kit's own benchmark | `CONNS="64" WARMUP=3s DURATION=8s benchmark/wrk.sh` |
| `ws.sh` | WebSocket echo and slow consumers, plumeria vs http-kit | `benchmark/ws.sh echo` |
| `micro.clj` (`jolt bench-micro`) | the parser and renderer alone, us per call | `jolt bench-micro` |
| `bench-httpkit` workflow | `run.sh`, `wrk.sh` and `ws.sh` on a GitHub runner | `gh workflow run bench-httpkit` |

Each needs `jolt`. The JVM servers need the Clojure CLI with a JDK, and the
scripts also use `curl`, `lsof` and `timeout`. `run.sh` needs `ab`. `wrk.sh` needs
[`wrk`](https://github.com/wg/wrk) (`brew install wrk`) and `ws.sh` needs Go
1.22 or later.

### `ab` matrix: `run.sh`

```sh
jolt bench                                        # or benchmark/run.sh
RCA=~/dev/jolt-lang/ring-chez-adapter jolt bench  # + ring-chez (:threads)
RCA=... RCA_STRATEGY=fibers jolt bench            # + ring-chez (:fibers)
SERVERS="plumeria" jolt bench                     # subset of undertow/jetty/httpkit/plumeria/rca
JSON=1 jolt bench                                 # add a /json pass
BIG=1 jolt bench                                  # add the 32 MB GET and POST cells
GZIP=1 jolt bench                                 # add the wrap-gzip ka cells
STATIC=1 jolt bench                               # add the wrap-static cells (PLUMERIA_FILE_THREADS=n)
N=2000 C_LIST="10" jolt bench                     # quick smoke run
SETTLE=0 jolt bench                               # don't wait for TIME_WAIT between cells
```

Endpoints are `GET /plaintext` and `GET /json`, both fixed `Hello, World!`
bodies, and the client is
[ApacheBench](https://httpd.apache.org/docs/2.4/programs/ab.html) (`ab`) on
the same machine. The cells, ports and settle rules are the same as in
ring-chez-adapter's benchmark, whose `run.sh` and drop probe are reused here
under the EPL-2.0, trimmed of the SSE and WebSocket routes. Rows from one
run on one machine compare with each other. A row here against a row in
ring-chez's README doesn't, since the two machines differ (see the host
caveat in [RESULTS.md](RESULTS.md)).

<details>
<summary>Defaults, ports and what the output means</summary>

Defaults: undertow on :8080, plumeria on :8081, jetty on :8082, ring-chez on
:8083, http-kit on :8085. A port that already has a listener is refused up
front, and only listeners this run started are killed on exit. `N=20000`
requests (ring-chez's default; on stock macOS use `N=10000`, see "Ephemeral
ports" below), concurrency 10 and 100, plain and keep-alive (`-k`) modes.
Each line prints req/s plus p50/p99/max latency, and a `ka` line also prints
how many of the requests ab counted as keep-alive: every one short of `N`
opened a new connection. Before each cell the script waits (up to
`SETTLE_MAX`, 90 s) for the machine's TIME_WAIT entries to drain below
`SETTLE_TW` (500).

`TIMEOUT` or a `<- client errors (stall?)` marker means the run hung or
dropped connections: a finding, not a script failure. `INCOMPLETE` means `ab`
gave up, and the marker says which: `CLIENT-PORTS` is the client running out
of ephemeral ports, a limit of the machine and not of the server (below). On
an `AB-FAILED` or `TIMEOUT` cell the script prints the server's own error
lines and, for a `plain` cell, re-runs the workload through
`probes/plain-drop-probe.py`, a raw-socket client that classifies every
connection on its own: every connection served, one accepted and never
answered (a real drop), or only connects that never completed (the client's port
table). `DIAGNOSE=0` skips it.

</details>

<details>
<summary>The plumeria-only cells: <code>BIG</code>, <code>STATIC</code> and <code>GZIP</code></summary>

`BIG=1` adds plumeria-only cells: three timed `curl`s each of a 32 MB
`GET /big` (a fixed byte array), a 32 MB `POST /upload` (a streamed body,
`:stream-body`, counted as it arrives, the streamed path) and a 32 MB
`POST /upload-buffered` (read whole before the handler, the in-place body read). A
non-200, a short body or a failed curl prints `FAILED` in place of a timing.
The references don't serve those routes.

`STATIC=1` adds plumeria-only cells for `plumeria.static/wrap-static`,
mounted at `/static` over two generated files: a 12,000-byte `app.css`
(held in the in-memory cache) and a 64 MiB `big.bin` (sent from disk through
the disk pool). It measures `ka` throughput for the stylesheet and for its
304 revalidation, a 64 MiB download at c=10 (MB/s from ab's transfer rate),
and `/plaintext` at c=10 alone and again while 20 clients download
`big.bin`. `PLUMERIA_FILE_THREADS=n` sets the server's `:file-threads`.

`GZIP=1` adds plumeria-only `ka` cells for `plumeria.gzip/wrap-gzip`,
all on the same 12,863-byte JSON page (160 records):

- `page` serves `GET /page` with the bare handler.
- `page-gz no-ae` sends `GET /page-gz`, the same handler inside `wrap-gzip`,
  with no `Accept-Encoding` header. That is the middleware's cost when it
  declines to compress.
- `page-gz gzip` sends the same request with `Accept-Encoding: gzip`, so the
  page is compressed on every request, down to 1,317 bytes.

Before the cells the runner prints each variant's status, size on the wire
and `Content-Encoding`, so a variant that stops compressing shows up there.
Only `/page-gz` goes through middleware, which leaves the main table
measuring bare handlers.

</details>

### `wrk` in http-kit's shape: `wrk.sh`

```sh
benchmark/wrk.sh                                  # conns 32 64 96, 10 s warm-up, 41 s runs
SERVERS="plumeria" CONNS="64" benchmark/wrk.sh
CONNS="64" WARMUP=3s DURATION=8s benchmark/wrk.sh # quick look
HTTPKIT_POOLS="160 360" benchmark/wrk.sh          # one http-kit per pool size
```

This repeats http-kit's server benchmark
(`test/org/httpkit/benchmark/server.clj` in its repo) against plumeria, with
keep-alive and a 1280-byte body. It has two loads: `/wrk` with no handler
work, and `/wrk-work`, which sleeps 10-70 ms and then busy-loops 0-20 ms,
http-kit's "work" profile. The servers are `examples/wrk_server.clj` and
`minimal-ring-httpkit/src/bench/wrk_server.clj`, one handler on each.
http-kit gets the fixed pool its benchmark picks for the core count (16
threads per core, queue 65536), and `wrk` gets a third of the cores as
threads, also http-kit's formula. plumeria runs with its defaults.
`benchmark/wrk-report.lua` prints one line per run with p99.9, which `wrk
--latency` doesn't show.

### WebSocket: `ws.sh`

```sh
benchmark/ws.sh echo    # 100 conns, 200000 messages of 512 bytes, /ws/echo and /ws/echo-async
benchmark/ws.sh flood   # 10 clients that never read; 64 KiB pushed to each every ms for 60 s

# compare plumeria builds, e.g. before :max-queued-bytes
git worktree add --detach /tmp/plumeria-precap 59afabb
PLUMERIA_DIRS="precap=/tmp/plumeria-precap plumeria=$PWD" benchmark/ws.sh flood
```

The servers are `benchmark/ws_server.clj` (a script, run with `jolt run`
against any plumeria checkout) and `minimal-ring-httpkit`'s `bench.ws-server`
on http-kit 2.9.0. The client is `benchmark/wsbench`, a Go port of
http-kit's `test/go/wsbench.go` from the retired
`code.google.com/p/go.net/websocket` to `golang.org/x/net/websocket`, with its
`-c`, `-n` and `-m` flags kept.

<details>
<summary>How echo and flood run</summary>

`echo` starts every server once and rotates their order each round. `flood`
starts a fresh server per cell, samples its RSS and a `/plaintext` request
every second, and stops a server early once its RSS passes `RSS_LIMIT_MB`
(4096), so an unbounded queue can't take the machine down. http-kit runs the
flood twice: as is, and with the guard its `queued-bytes` docstring
recommends (skip a push while more than 16 MiB wait).

The flood sends a new 64 KiB array each time, as an app making a fresh
update would. Before the cap plumeria queued the message object itself, so
a reused buffer would have hidden its growth.

Go 1.21 links binaries that macOS 26 refuses to load (`missing LC_UUID`),
hence 1.22 or later. `GO=/path/to/go` picks the toolchain.

</details>

### Micro: `micro.clj`

`jolt bench-micro` times the parser and renderer on the exact head ab sends
with `-k`, warmed, in microseconds per call. `run.sh` says how fast a whole
request is, and this says where the time goes. It uses `jolt.profile`, so it
needs jolt v0.8.24 or later. Past numbers are in [RESULTS.md](RESULTS.md#micro).

### On a hosted runner

`.github/workflows/bench-httpkit.yml` runs `run.sh` (http-kit and plumeria
only), `wrk.sh` and both `ws.sh` modes on one ubuntu-24.04 runner, by hand:

```sh
gh workflow run bench-httpkit
gh workflow run bench-httpkit -f suites="wrk" -f pools="64 160 360"
gh workflow run bench-httpkit -f ws-base=59afabb -f rounds=5
gh workflow run bench-httpkit -f suites="wrk" -f carriers=4
```

Each table goes on the run's summary page, and every log, the servers' own
included, is kept as an artifact. A hosted runner's absolute numbers move
between jobs, so compare servers within one job, and run it more than once.

## Caveats

Check the host's load (`sysctl -n vm.loadavg`) before a run. Another
process's build can halve every number. jetty's keep-alive cell with 100
clients has read anywhere from 32.6k to 101.2k req/s on the same Mac with no
change to jetty.
Client and server share the machine in every local run, so a busy client
lowers both columns.

<details>
<summary>Ephemeral ports: read a <code>plain</code> failure here before blaming the server</summary>

In `plain` mode every request is its own connection and the server closes it,
so each leaves a TIME_WAIT entry for 2*MSL against the server's port, pinned by
the client's ephemeral port. A run of N requests needs N distinct ports inside
that window. Stock macOS has 16384 of them (49152-65535), a 30 s TIME_WAIT
and no loopback reuse, so a `N=20000` plain cell **cannot** complete there
whatever the server does (20000 > 16384; the 2000-request warmups drain
during the settle, but with `SETTLE=0` and four servers they count too, so
even `N=10000` can run short); Linux has 28232 and recycles loopback
entries. `run.sh` prints `INCOMPLETE ... CLIENT-PORTS`
for that case. To measure the server instead of the port table: lower `N`,
raise the range (`sysctl -w net.inet.ip.portrange.first=16384` on macOS), or
read the `ka` cells, which reuse their connections. The full trace, including
why a cell run straight after a `plain` one measures low until the entries
expire, is in ring-chez-adapter's `benchmark/README.md`.

</details>
