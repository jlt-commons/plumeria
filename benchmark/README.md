# Benchmarks

Compares plumeria against three minimal JVM Ring servers running the identical
handler, [Undertow](https://undertow.io/) (`minimal-ring-undertow/`),
[Jetty](https://jetty.org) (`minimal-ring-jetty/`) and
[http-kit](https://github.com/http-kit/http-kit) 2.9.0
(`minimal-ring-httpkit/`), each with its shipped defaults, and optionally against
[jolt-lang/ring-chez-adapter](https://github.com/jolt-lang/ring-chez-adapter),
the other HTTP server on Jolt. Endpoints are `GET /plaintext` and `GET /json`,
both fixed `Hello, World!` bodies. Workload is
[ApacheBench](https://httpd.apache.org/docs/2.4/programs/ab.html) (`ab`),
colocated with the servers.

Every server runs the **bare handler with no middleware**. What is measured is
the server; a middleware stack on one side would put its cost in that server's
column. The handler is `case` on `[:request-method :uri]` in all four
(`examples/bench_server.clj` for plumeria), and the cells, ports and settle
rules are the same as in ring-chez-adapter's benchmark. Rows measured in one run on one
machine compare with each other; a row here against a row in ring-chez's
README does not, since the two machines differ (see the host caveat under
Findings). Its `run.sh` and drop probe are reused under the EPL-2.0, trimmed
of the SSE and WebSocket routes plumeria doesn't serve yet.

## Run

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

Requires `ab`, `curl`, `timeout`, `lsof`, the Clojure CLI with a JDK (for the
JVM references), and `jolt`. Defaults: undertow on :8080, plumeria on :8081,
jetty on :8082, ring-chez on :8083, http-kit on :8085 (a port that already has a listener is
refused up front, and only listeners this run started are killed on exit),
`N=20000` requests (ring-chez's default; on stock macOS use `N=10000`, see
"Ephemeral ports"), concurrency 10 and 100, plain and keep-alive (`-k`)
modes. Each line prints req/s plus
p50/p99/max latency, and a `ka` line also prints how many of the requests ab
counted as keep-alive: every one short of `N` opened a new connection. Before
each cell the script waits (up to `SETTLE_MAX`, 90 s) for the machine's
TIME_WAIT entries to drain below `SETTLE_TW` (500).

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

## wrk, in http-kit's own shape

`benchmark/wrk.sh` repeats http-kit's server benchmark
(`test/org/httpkit/benchmark/server.clj` in its repo) against plumeria. It
uses `wrk` with keep-alive and a 1280-byte body, and two loads: `/wrk` with
no handler work, and `/wrk-work`, which sleeps 10-70 ms and then busy-loops
0-20 ms, http-kit's "work" profile. The servers are `examples/wrk_server.clj`
and `minimal-ring-httpkit/src/bench/wrk_server.clj`, one handler on each.
http-kit gets the fixed pool its benchmark picks for the core count (16
threads per core, queue 65536), and `wrk` gets a third of the cores as
threads, also http-kit's formula. plumeria runs with its defaults.

```sh
benchmark/wrk.sh                                  # conns 32 64 96, 10 s warm-up, 41 s runs
SERVERS="plumeria" CONNS="64" benchmark/wrk.sh
CONNS="64" WARMUP=3s DURATION=8s benchmark/wrk.sh # quick look
```

`benchmark/wrk-report.lua` prints one line per run with p99.9, which `wrk
--latency` doesn't show. Needs `wrk` (`brew install wrk`).

## WebSocket: echo and slow consumers

`benchmark/ws.sh` runs `benchmark/ws_server.clj` (a script, run with `jolt
run` against any plumeria checkout) and `minimal-ring-httpkit`'s
`bench.ws-server` on http-kit 2.9.0. The client is `benchmark/wsbench`, a Go
port of http-kit's `test/go/wsbench.go` from the retired
`code.google.com/p/go.net/websocket` to `golang.org/x/net/websocket`, with its
`-c`, `-n` and `-m` flags kept.

```sh
benchmark/ws.sh echo    # 100 conns, 200000 messages of 512 bytes, /ws/echo and /ws/echo-async
benchmark/ws.sh flood   # 10 clients that never read; 64 KiB pushed to each every ms for 60 s

# compare plumeria builds, e.g. before :max-queued-bytes
git worktree add --detach /tmp/plumeria-precap 59afabb
PLUMERIA_DIRS="precap=/tmp/plumeria-precap plumeria=$PWD" benchmark/ws.sh flood
```

`echo` starts every server once and rotates their order each round. `flood`
starts a fresh server per cell, samples its RSS and a `/plaintext` request
every second, and stops a server early once its RSS passes `RSS_LIMIT_MB`
(4096), so an unbounded queue can't take the machine down. http-kit runs the
flood twice: as is, and with the guard its `queued-bytes` docstring
recommends (skip a push while more than 16 MiB wait).

The flood sends a new 64 KiB array each time, as an app making a fresh
update would. Before the cap plumeria queued the message object itself, so
a reused buffer would have hidden its growth.

Needs Go 1.22 or later: Go 1.21 links binaries that macOS 26 refuses to load
(`missing LC_UUID`). `GO=/path/to/go` picks the toolchain.

## On a hosted runner

`.github/workflows/bench-httpkit.yml` runs `run.sh` (http-kit and plumeria
only), `wrk.sh` and both `ws.sh` modes on one ubuntu-24.04 runner, by hand:

```sh
gh workflow run bench-httpkit
gh workflow run bench-httpkit -f suites="wrk" -f pools="64 160 360"
gh workflow run bench-httpkit -f ws-base=59afabb -f rounds=5
```

Each table goes on the run's summary page and every log, the servers' own
included, is kept as an artifact. A hosted runner's absolute numbers move
between jobs, so compare servers within one job, and run it more than once.

## Micro

`jolt bench-micro` (`benchmark/micro.clj`) times the parser and renderer on the
exact head ab sends with `-k`, warmed, microseconds per call. `run.sh` says
how fast a whole request is; this says where the time goes. Baseline
(2026-11-04, jolt v0.8.23-320 nightly, before the first request-path pass):

| fn | us per call |
|---|---:|
| `parse/parse-head` | 10.57 |
| `parse/frame-body` | 18.77 |
| `parse/connection-tokens` | 9.73 |
| `response/render-bytes` | 5.86 |
| `response/dropped-headers` | 1.62 |

A request runs all five, so about 46 us of single-core work; with ten
connections spread over several carriers that is consistent with the 44 us
of 1/throughput the `ka c=10` cell measures.

After that pass (same date, same jolt): `analyze` 11.60 us in place of
the first three rows (parse-head 5.62, frame-body 6.75, connection-tokens
4.69 as separate views), `render-bytes` 3.47, `dropped-headers` 1.04.

On jolt v0.8.24 (2026-11-08, two runs, host load 18 throughout, so an upper
bound): `analyze` 13.6-13.8 us (parse-head 6.2-6.3, frame-body 7.9-8.0,
connection-tokens 6.5-6.8), `render-bytes` 3.7-3.9, `dropped-headers` 1.08.
`micro.clj` uses `jolt.profile`, new in v0.8.24, so it doesn't run on v0.8.23
and there is no same-day baseline.

## Ephemeral ports: read a `plain` failure here before blaming the server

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

## Findings, 2026-12-10 later: http-kit pool sizes and WebSocket (jolt v0.8.34)

Same 10-core M-series Mac, client and servers together. These are early
numbers too, and need more runs on other machines. Host load was 3.5 when
the wrk runs started and 11.6-18.8 at the end of each, much of it the busy
loops of `/wrk-work` itself.

### wrk with http-kit at 160, 240 and 360 threads

`HTTPKIT_POOLS="160 240 360" benchmark/wrk.sh`, three runs. Every cell had
zero errors except one timeout for http-kit at 160 threads on `/wrk`
with 32 connections, in runs 1 and 2.

`/wrk-work` (sleep 10-70 ms, then busy-loop 0-20 ms), req/s as run 1 / run 2 / run 3:

| server | 32 conns | 64 conns | 96 conns |
|---|---:|---:|---:|
| http-kit, 160 threads | 572 / 568 / 545 | 1,067 / 1,060 / 1,012 | 1,398 / 1,351 / 1,279 |
| http-kit, 240 threads | 573 / 568 / 543 | 1,013 / 1,061 / 1,027 | 1,358 / 1,354 / 1,287 |
| http-kit, 360 threads | 570 / 572 / 545 | 1,061 / 1,066 / 1,012 | 1,340 / 1,360 / 1,273 |
| plumeria | 594 / 600 / 593 | 1,151 / 1,204 / 1,199 | 1,699 / 1,743 / 1,734 |

`/wrk` (no handler work), req/s as run 1 / run 2 / run 3:

| server | 32 conns | 64 conns | 96 conns |
|---|---:|---:|---:|
| http-kit, 160 threads | 100,350 / 81,635 / 97,671 | 101,820 / 85,094 / 101,702 | 97,409 / 97,674 / 91,149 |
| http-kit, 240 threads | 93,304 / 90,258 / 92,724 | 93,845 / 88,921 / 89,338 | 89,195 / 87,151 / 90,896 |
| http-kit, 360 threads | 82,678 / 84,774 / 79,598 | 85,024 / 78,837 / 80,374 | 80,812 / 82,728 / 80,549 |
| plumeria | 44,095 / 42,052 / 44,340 | 38,982 / 38,782 / 37,396 | 36,750 / 35,548 / 32,664 |

p99 on `/wrk-work` with 96 connections, ms, across the three runs:

| server | p99 |
|---|---:|
| http-kit, 160 threads | 127.8-141.4 |
| http-kit, 240 threads | 130.1-134.1 |
| http-kit, 360 threads | 127.2-134.4 |
| plumeria | 91.6-95.2 |

- The pool size made no difference on the work load. At every connection
  count the three http-kit pools landed within 5.3% of each other in a run,
  and plumeria stayed ahead: 1,699-1,743 req/s at 96 connections against
  1,273-1,398, with a p99 of 92-95 ms against 127-141 ms. So the earlier
  guess, that a sleeping request holding a pool thread explains the gap, is
  wrong at these connection counts, where even 160 threads aren't all busy.
  The cause isn't measured.
- More threads made http-kit slower on `/wrk`: 95k req/s on average at 160
  threads, 91k at 240 and 82k at 360.

### WebSocket echo

`PLUMERIA_DIRS="precap=<a 59afabb worktree> plumeria=$PWD" benchmark/ws.sh echo`,
three rounds with the order rotated. No echo came back the wrong size.

Echo, 100 connections, 200,000 messages of 512 bytes, msgs/s as round 1 / 2 / 3:

| server | blocking send (`/ws/echo`) | async send (`/ws/echo-async`) |
|---|---:|---:|
| plumeria before the cap (`59afabb`) | 42,218 / 42,328 / 42,809 | 27,120 / 27,350 / 26,877 |
| plumeria with the cap | 42,265 / 43,390 / 41,744 | 27,893 / 27,850 / 27,807 |
| http-kit | 105,095 / 105,285 / 108,069 | 106,348 / 105,832 / 106,322 |

- The send cap from #62 costs nothing measurable here: plumeria with and
  without it are within 3.5% of each other in every round, and the build
  with the cap was the faster one on async sends in all three.
- http-kit echoes about 2.5 times as many messages as plumeria with
  blocking sends, and its `send!` is always async, so its two rows are the
  same handler.

### Slow consumers

`ws.sh flood` with the same two plumeria builds, three rounds, one server at
a time, each stopped once its RSS passed 4096 MB.

Slow consumers, 10 clients that never read, 64 KiB pushed to each every ms for 60 s, stopped at 4096 MB RSS:

| round | server | peak RSS (MB) | RSS at 60 s | stopped at | /plaintext answered | pushes |
|---:|---|---:|---:|---:|---:|---|
| 1 | plumeria before the cap | 4,347 | - | 7 s (limit) | 7/7 | 51,583 queued, 89 written |
| 1 | plumeria with the cap | 405 | 404 | ran 60 s | 60/60 | 230,840 refused |
| 1 | http-kit | 4,599 | - | 7 s (limit) | 7/7 | 55,452 queued |
| 1 | http-kit with the `queued-bytes` guard | 516 | 516 | ran 60 s | 60/60 | 502,094 skipped |
| 2 | plumeria before the cap | 4,339 | - | 16 s (limit) | 16/16 | 118,313 queued, 80 written |
| 2 | plumeria with the cap | 405 | 405 | ran 60 s | 60/60 | 226,103 refused |
| 2 | http-kit | 4,628 | - | 7 s (limit) | 7/7 | 55,122 queued |
| 2 | http-kit with the `queued-bytes` guard | 525 | 525 | ran 60 s | 60/60 | 502,247 skipped |
| 3 | plumeria before the cap | 4,538 | - | 7 s (limit) | 7/7 | 54,122 queued, 89 written |
| 3 | plumeria with the cap | 405 | 405 | ran 60 s | 60/60 | 222,272 refused |
| 3 | http-kit | 4,364 | - | 7 s (limit) | 7/7 | 53,096 queued |
| 3 | http-kit with the `queued-bytes` guard | 522 | 521 | ran 60 s | 60/60 | 477,179 skipped |

- Without a bound, the queue grew about as fast on both servers: plumeria
  before the cap and http-kit as shipped passed 4 GB in 7 s. The 16 s in
  round 2 for plumeria before the cap overlapped another test suite running
  on the same Mac, which likely slowed the pushes.
- plumeria with the cap held 403-405 MB from 10 s to the end of every round
  (169 MB at start, so about 23 MB per client, near its 16 MiB cap plus
  frames in flight) and refused the pushes past the cap. http-kit with the
  `queued-bytes` guard held 516-525 MB and skipped them.
- Every server answered every `/plaintext` probe while it ran.
- The `failed` counts in the raw stats for capped plumeria (about 2,600 per
  round) are pushes made after the clients disconnected at the end of the
  hold, not failures during the run.

### Second source: a hosted runner

A short smoke run of `bench-httpkit` (4-core ubuntu-24.04 runner, 5 s wrk
cells, one round) showed the same shapes: http-kit 142k req/s against
plumeria's 30k on `ab` keep-alive with 100 clients, both at 607-609 req/s on
`/wrk-work` with 32 connections, and the same flat-versus-growing split on
the flood. One short run, so shapes only.

## Findings, 2026-12-10: wrk in http-kit's shape (jolt v0.8.34)

These comparisons with http-kit are early: three runs each on one shared
Mac, with client and server on the same machine. They need more runs, on
other machines and with other http-kit settings, before anyone leans on them.

Three runs of `benchmark/wrk.sh` back to back on the same 10-core M-series
Mac, `wrk` 4.2.0 with 3 threads, 10 s warm-up, 41 s per cell, http-kit 2.9.0
on a fixed pool of 160 threads. Host load was 10.1 at the start and 15-18 by
the end, partly the busy loops of `/wrk-work` itself, so these numbers are
noisier than the `ab` runs below. Every cell had zero connect, read, write,
status and timeout errors.

`/wrk`, no handler work, req/s as run 1 / run 2 / run 3, and p99 / p99.9 across the three runs in ms:

| server | conns | req/s | p99 | p99.9 |
|---|---:|---:|---:|---:|
| http-kit | 32 | 92,740 / 94,653 / 98,662 | 0.7-2.0 | 2.4-8.3 |
| plumeria | 32 | 46,497 / 41,772 / 44,102 | 2.7-7.5 | 10.2-17.1 |
| http-kit | 64 | 87,675 / 96,809 / 90,717 | 1.4-2.9 | 3.6-47.8 |
| plumeria | 64 | 40,247 / 40,570 / 38,260 | 6.7-9.3 | 12.6-37.0 |
| http-kit | 96 | 98,500 / 82,817 / 95,235 | 1.9-7.4 | 2.7-25.3 |
| plumeria | 96 | 36,076 / 30,920 / 35,363 | 11.4-23.6 | 17.0-42.1 |

`/wrk-work`, sleep 10-70 ms then busy-loop 0-20 ms, req/s as run 1 / run 2 / run 3, and p99 / p99.9 across the three runs in ms:

| server | conns | req/s | p99 | p99.9 |
|---|---:|---:|---:|---:|
| http-kit | 32 | 571 / 570 / 565 | 88.0-91.6 | 92.1-133.6 |
| plumeria | 32 | 598 / 599 / 595 | 85.2-86.0 | 89.1-89.3 |
| http-kit | 64 | 1,070 / 1,065 / 1,070 | 101.0-103.6 | 117.3-125.4 |
| plumeria | 64 | 1,195 / 1,197 / 1,202 | 88.5-89.0 | 94.2-100.1 |
| http-kit | 96 | 1,412 / 1,393 / 1,381 | 126.3-133.3 | 150.4-173.6 |
| plumeria | 96 | 1,655 / 1,738 / 1,728 | 91.8-100.5 | 99.0-131.0 |

- With no handler work, plumeria ran at 0.42-0.50 of http-kit's rate with 32
  and 64 connections and 0.37 with 96, and its rate fell as connections were
  added (46.5k to 30.9k across the cells) while http-kit's stayed at
  82.8k-98.7k. That matches the `ab` keep-alive cells below.
- With handler work the order flips against http-kit's 160-thread pool.
  plumeria answered more requests at
  every connection count in every run: 1.05x http-kit with 32 connections,
  1.12x with 64 and 1.17-1.25x with 96, with a shorter p99 in each cell.
- Each `/wrk-work` request takes 50 ms on average, so N connections can't go
  past N / 0.05 req/s. plumeria reached 0.93-0.94 of that ceiling with 32 and
  64 connections and 0.86-0.91 with 96; http-kit reached 0.88-0.89, 0.83-0.84
  and 0.72-0.74.
- Why isn't measured yet. The likely difference is where the sleep happens:
  plumeria's `Thread/sleep` parks the connection's fiber, while http-kit
  holds one of its 160 pool threads for the whole request. Profile before
  treating that as the cause. (A later run with 240 and 360 threads, above,
  gave http-kit the same rates, so the pool size isn't it.)
- The busy loop counts wall-clock time, as in http-kit's original, so under
  CPU contention a request burns less CPU than its nominal 0-20 ms. That
  holds for both servers.

## Findings, 2026-12-09 evening: http-kit added (jolt v0.8.34)

Three runs of `N=10000 SERVERS="undertow jetty httpkit plumeria" jolt bench`
back to back on the same 10-core M-series Mac, JDK 25 for the references,
http-kit 2.9.0 with its shipped defaults. Host load was 3.2-6.1 across the
three runs. plumeria is `main` at the merge of #61. Each cell is run 1 / run 2
/ run 3, in req/s:

| server | plain c=10 | ka c=10 | plain c=100 | ka c=100 |
|---|---:|---:|---:|---:|
| undertow | 22.8k / 21.3k / 22.7k | 65.2k / 56.6k / 53.5k | 24.8k / 29.3k / 21.9k | 87.0k / 91.1k / 88.1k |
| jetty | 19.8k / 14.8k / 18.9k | 50.7k / 46.4k / 53.7k | 24.9k / 21.4k / 25.3k | 96.0k / 90.6k / 98.5k |
| http-kit | 24.6k / 19.6k / 25.7k | 59.2k / 41.9k / 57.4k | 29.1k / 29.6k / 28.9k | 101.7k / 107.9k / 104.9k |
| plumeria | 16.9k / 21.8k / 21.3k | 41.6k / 42.0k / 40.6k | 27.3k / 26.3k / 26.8k | 29.1k / 30.7k / 29.9k |

- http-kit had the fastest keep-alive cell with 100 clients in all three runs,
  101.7k-107.9k req/s, ahead of jetty (90.6k-98.5k) and undertow
  (87.0k-91.1k). plumeria ran at 0.28-0.29 of http-kit's rate there, and the
  ratio held in every run.
- Keep-alive with 10 clients was closer: plumeria at 40.6k-42.0k against
  http-kit at 57.4k and 59.2k, about 0.70. http-kit's 41.9k in run 2 is the
  low outlier of its row, so that run's 1.00 ratio is the noise, not a tie.
- On new connections (plain) every server lands between 14.8k and 29.6k, as
  before, so those cells still mostly measure the host's connect rate.
  plumeria's tail there was the shortest of the four with 100 clients: p99 of
  9-14 ms against http-kit's 32-33 ms and jetty's 34-35 ms (max 226 ms for
  http-kit in run 1).
- plumeria's keep-alive c=10 cells count 9,994-9,995 of 10,000 requests on
  kept connections. That's `:max-requests` (1000 per connection by default):
  10 clients at 1000 requests each reach it, and the response that does
  closes the connection.
- Port 8084, http-kit's first pick, is taken on this Mac by a daemon run by
  another user, which `lsof` doesn't list. `run.sh`'s preflight now asks
  `netstat` too, and http-kit moved to 8085.

## Findings, 2026-12-09 (jolt v0.8.34, ring-chez-adapter v0.9.1-2)

Two runs of `N=10000 RCA=... jolt bench` on the same M-series Mac, back to
back, with JDK 25 for the references. Host load was 3.4-3.8 through the first
run and climbed to 8.0 by the end of the second, when other work on the
machine picked up. plumeria is `main` at the merge of #59. Each cell is
first run / second run, in req/s:

| server | plain c=10 | ka c=10 | plain c=100 | ka c=100 |
|---|---:|---:|---:|---:|
| undertow | 23.9k / 21.4k | 71.0k / 73.9k | 24.6k / 24.8k | 94.3k / 87.7k |
| jetty | 19.6k / 20.0k | 58.4k / 53.2k | 25.8k / 26.2k | 101.2k / 82.3k |
| plumeria | 21.7k / 21.3k | 39.3k / 43.6k | 26.0k / 26.0k | 30.0k / 38.4k |
| ring-chez `:threads` | 22.8k / 24.2k | 85.4k / 96.8k | 24.7k / 25.8k | 3.4k / 1.1k |

- plumeria keep-alive with 10 clients read 39.3k and 43.6k, up from 35.5k on
  2026-11-29, and its share of undertow's rate went from 0.54 to 0.55-0.59.
  With 100 clients the two runs disagree too much to call (30.0k and 38.4k,
  against 32.1k before), so that cell needs more runs on a quiet host.
- The JVM servers read higher than on 2026-11-29 as well (jetty ka c=10 53-58k
  against 40.6k), which fits the lower host load more than any change of
  theirs. Compare plumeria with the same run's undertow, not with older rows.
- The plain cells all fall between 19.6k and 26.2k. They still mostly measure
  the host's connect rate, though plumeria no longer trails there.
- ring-chez `:threads` ka c=100 is still the outlier (3.4k and 1.1k, max
  latency 2.8 s and 8.6 s, about 2,000 of 10,000 requests on new
  connections), while its ka c=10 cell is again the fastest in the table.

## Findings, 2026-11-29 (jolt v0.8.31, ring-chez-adapter v0.9.1-2)

One run of `N=10000 RCA=... BIG=1 GZIP=1 TLS=1 jolt bench` on the same
M-series Mac, host load 6.0 at the start and 12.8 at the end (other
sessions' work), so treat it as one sample, not a range. plumeria here is
`main` after the first cuts of the second request-path pass, which went in after the 2026-11-11 rounds,
so the change against those rows is plumeria's and jolt's together.

| server | plain c=10 | ka c=10 | plain c=100 | ka c=100 |
|---|---:|---:|---:|---:|
| undertow | 24.3k | 65.7k | 24.0k | 90.9k |
| jetty | 19.6k | 40.6k | 23.7k | 74.5k |
| plumeria | 16.9k | 35.5k | 16.0k | 32.1k |
| ring-chez `:threads` | 20.2k | 82.7k | 22.1k | 3.7k |

- plumeria keep-alive read 35.5k / 32.1k req/s, against 27.0k / 26.4k in the
  quiet 2026-11-07 run and 19-28k in the busier 2026-11-11 rounds.
- ring-chez `:threads` ka c=100 is still the outlier it was (3.7k, max
  latency 2.5 s, 2,005 of 10,000 requests on new connections), while its
  c=10 cell is the fastest in the table.
- HTTPS keep-alive ran at 0.75 of the same run's plaintext with 10 clients
  (27.0k against 36.2k) and 0.56 with 100 (17.6k against 31.6k). The c=100
  ratio was 0.76 on 2026-11-08; this run's load climbed during the TLS cells,
  so it needs a quieter re-run before it counts as a change. Ten parallel
  `openssl s_time` clients opened 3,812 new connections a second, inside the
  earlier 2,883-4,319.
- gzip: the 12.8 KB page ran at 23.0k / 23.9k bare, 22.7k / 24.3k through
  `wrap-gzip` for a client without gzip, and 10.9k / 15.8k compressed to
  1,317 bytes.
- 32 MB over loopback: GET 0.021-0.034 s, streamed POST 0.029-0.031 s,
  buffered POST 0.047-0.068 s.

## Findings, 2026-11-11 (jolt v0.8.26, ring-chez-adapter v0.9.1)

ring-chez-adapter went from v0.8.0 to v0.9.1 since the table below. Its
changelog names the work: typed copies with `read-into!` and `write-array`
(#56), no more zeroing a 64 KB buffer per request and framing decided in one
pass (#58), less repeated work on the response path and a `:handler-on-fiber`
option (#61), and a carrier-count section in its README (#64).

The host was busy: the 1-minute load was 12.9 at the start of the matrix run and 9.8 at the end (15 in between),
from another session's jolt build, and the JVM keep-alive cells read 33-47k (32.6k to 46.6k)
against their usual 58-69k. So this run is one snapshot, and the rotated
comparison after it is the better evidence. plumeria at `main` (`fd0ff0a`)
plus the 0.8.26 pin.

| server | plain c=10 | ka c=10 | plain c=100 | ka c=100 |
|---|---:|---:|---:|---:|
| undertow | 3.2k | 34.6k | 3.1k | 46.6k |
| jetty | 2.9k | 36.5k | 3.3k | 32.6k |
| plumeria | 2.3k | 18.0k | 3.1k | 12.2k |
| ring-chez `:threads` | 2.6k | 75.4k | 3.0k | 0.9k |

**Rotated keep-alive comparison.** Six servers up at once, `ab -k -n 20000
/plaintext`, three rounds with the order rotated each round, so the load hit
every server about equally. The load went from 7.9 to 15.4 during it, so
these are ranges over the three rounds:

| server | ka c=10 | ka c=100 |
|---|---:|---:|
| plumeria, jolt v0.8.26, 10 carriers (default) | 19.2-26.4k | 19.7-28.4k |
| plumeria, jolt v0.8.25, 10 carriers | 22.8-29.7k | 18.8-30.5k |
| plumeria, jolt v0.8.26, 4 carriers | 21.7-23.3k | 20.3-22.0k |
| plumeria, jolt v0.8.26, 2 carriers | 13.2-13.5k | 12.9-13.6k |
| ring-chez `:threads` | 48.7-75.9k | 1.7k (37-39 failed) |
| ring-chez `:fibers`, `:handler-on-fiber` | 13.1-40.3k | 26.1-28.0k |

What it says:

- **ring-chez `:threads` is now the fastest server on this host at c=10.**
  75.4k in the matrix run beat both JVM references in the same run, and it
  read 48.7-75.9k rotated. Its c=100 cell is still the pathology described
  below (0.9-1.7k, with reconnects and failed requests).
- **ring-chez's carrier advice doesn't carry over to plumeria.** Its README
  shows `:fibers` with `:handler-on-fiber` going from 38k to 40k req/s on 4
  carriers instead of 10. plumeria on 4 carriers was no faster than on 10
  here, and on 2 it was about half. `PLUMERIA_CARRIERS=n` sets the count in
  `examples/bench_server.clj`.
- **jolt v0.8.26 changes nothing measurable.** Its changelog has no runtime
  performance entry, and the v0.8.25 and v0.8.26 rows overlap.
- **The gap is plumeria's request path, not fibers.** This section first
  said threads against fibers, because ring-chez `:fibers` with the handler
  on the connection fiber came out in plumeria's range. Server CPU per request
  says otherwise (`ps` CPU time over 40,000 keep-alive requests at c=10, three
  rotated rounds, load 20-22):

  | server | CPU per request |
  |---|---:|
  | bare `jolt.socket` loop, a fiber per connection | 67-70 us |
  | bare `jolt.socket` loop, a thread per connection | 62-86 us |
  | ring-chez `:threads` | 61-67 us |
  | ring-chez `:fibers` + `:handler-on-fiber` | 98-105 us |
  | plumeria | 167-173 us |

  A fiber per connection costs what a thread does. plumeria's extra 100 us
  is user time (134 us against the bare loop's 37 us; system time is about
  45 us for both) in its own request path, and it shows at c=1 too (139-149
  us against 45-48 us), so it isn't contention between carriers. Timing each
  step with thread CPU time spread it over a dozen of them, a few us each:
  parsing the head, rendering the response, the read buffer's copies, the
  meter. Allocation is part of it (38 KB per request against 11 KB, the
  collector at 9-19% of the time against under 1%). The second request-path
  pass made the cuts.

## Findings (M-series Mac, jolt v0.8.24, JDK 25, colocated, `ab -n 10000`, 2026-11-07)

One run per cell, after the TIME_WAIT entries from the cell before had
drained (no settle ran out). `N=10000` rather than ring-chez's 20000 because
stock macOS's port table can't hold a 20000-request `plain` cell (above).
ring-chez-adapter at its `fa0674e` checkout (v0.8.0), the same as last time.
plumeria at `main` after the privilege drop went in (`0e021ef`). Each part started once the
1-minute load was under 6; it was 5.8 to 8.7 during the runs, a little above
the previous table's 5 to 7, from a VM and another session's jolt build.

**Host caveat.** This machine measures every server's `plain` cells at about
3k req/s, undertow included, where ring-chez's README reports 22 to 26k for
undertow, 19 to 26k for jetty and 16k for its own adapter on an M-series Mac
with the same `ab` setup. Something on this host caps connects at about 3k/s.
So rows in this table compare with each other, not with ring-chez's table,
and the `plain` column says nothing about the servers. The JVM keep-alive
cells have read 55-63k, 68-71k, 58-70k and now 58-69k with no change to
them, which is how much the host itself varies.

| server | plain c=10 | ka c=10 | plain c=100 | ka c=100 |
|---|---:|---:|---:|---:|
| undertow | 2.7k | 63.4k | 3.1k | 68.9k |
| jetty | 3.0k | 58.1k | 3.1k | 65.8k |
| plumeria | 2.9k | 27.0k | 3.0k | 26.4k |
| ring-chez `:threads` | 1.3k | 33.5k | 3.4k | 1.1k |
| ring-chez `:fibers` | 2.7k | 12.4k | 2.5k | 14.4k |

The previous table (jolt v0.8.23-320 nightly, 2026-11-05, plumeria at
`f82467b`) had plumeria at 31.8k / 29.1k, ring-chez `:threads` at 45.3k /
0.9k and `:fibers` at 17.5k / 18.9k. plumeria's own `/plaintext` keep-alive
cell ran six times in this session (the main run and each section below):
27.0-31.2k at c=10 and 24.6-32.4k at c=100, so it hasn't measurably moved.

**The drops in ring-chez and in gzip may not be jolt's.** An interleaved
A/B on the same plumeria `main`, jolt v0.8.23 against v0.8.24, `ka c=10`,
had one clean round (load 5.7 to 6.5; the second round's load jumped to 18
and is discarded): plumeria 23.8k / 25.6k (v0.8.23 / v0.8.24), the bare
gzip page 24.8k / 19.5k, a compressed one 12.3k / 11.3k, ring-chez
`:threads` 34.6k / 26.7k. Compressed responses are as slow on v0.8.23 today,
so their drop from the earlier 20-23k is the host, not jolt. ring-chez
`:threads` is the one row where v0.8.24 may be slower, on one round.

`/json`, plain: undertow 3.3k / 3.7k, jetty 3.4k / 3.3k, plumeria 3.1k /
2.9k, ring-chez `:threads` 3.0k / 3.1k (c=10 / c=100; the `:fibers` pass ran
the plaintext cells only). The body is 27 bytes instead of 13 and nothing
else differs.

What the table says:

- **`plain` measures this host's connect ceiling.** Every server
  falls between 2.5k and 3.4k, except ring-chez `:threads` at c=10 (1.3k,
  p99 46 ms), which ran 3.1k last time; see the caveat above.
- **`ka` is where the servers differ.** Read as 1/throughput at c=10 (ten
  connections across several carriers, so a budget of server time per
  request rather than a latency): about 37 us for plumeria (27.0k req/s;
  32-37 us over this session's six runs), 30 us for ring-chez `:threads`
  (its handler runs on a worker thread), 16 to 17 us for the JVM servers,
  and 81 us for ring-chez `:fibers`, whose handler runs on the connection
  fiber as plumeria's does. Earlier runs had plumeria at 31.8k / 29.1k and
  28.3k / 29.2k, and the first run at 22.7k and 18.2k, before the first
  request-path pass (parser, renderer, a read buffer per connection).
- **The `ka=` column shows the `:max-requests` default of 1000.** 5 of
  10000 requests reconnected at c=10 and none at c=100.
- **ring-chez `:threads` at `ka c=100` is still unexplained.** 1.1k req/s
  with an 8.0 s max and 41% of requests reconnecting, as in every earlier run
  (894, 1.1k, 948 and 1.2k req/s). Its README reports 40.8 to 43.5k for this
  cell, and the multi-second maxima look like SYN retransmit backoff on
  reconnects. Reported as measured, cause not established; it is not a
  plumeria result.

### gzip (`GZIP=1`, plumeria only)

The same 12,863-byte JSON page three ways (see Run), `ka` only. The
"before" column is the main run above, on `main` at `f82467b`, before the
decline-path fix. The "after" column is two rounds on `main` at `776a2c8`
(PR #22), run once the host had quietened (load 4.1 to 7.0 throughout),
given as the range of the two.

| variant | bytes | ka c=10 before | ka c=10 after | ka c=10 v0.8.24 | ka c=100 before | ka c=100 after | ka c=100 v0.8.24 |
|---|---:|---:|---:|---:|---:|---:|---:|
| `/plaintext` (for scale) | 13 | 31.8k | 29.9-33.2k | 28.0k | 29.1k | 25.8-30.2k | 25.3k |
| `page`: bare handler | 12,863 | 27.3k | 26.0-29.0k | 29.6k | 27.7k | 27.7-28.8k | 26.6k |
| `page-gz no-ae`: `wrap-gzip`, no `Accept-Encoding` | 12,863 | 22.7k | 27.8-29.4k | 27.3k | 22.5k | 25.2-25.9k | 23.3k |
| `page-gz gzip`: `wrap-gzip`, gzip client | 1,317 | 19.2k | 20.0-23.2k | 14.2k | 17.7k | 17.8-20.5k | 12.1k |

The "v0.8.24" columns are one run on 2026-11-07 (jolt v0.8.24, `main` at
`0e021ef`, load 5.8 to 7.4). Compressing now costs about half the bare
page's rate where it cost 11 to 36%. The A/B under Findings ran the
compressed cell at 12.3k on jolt v0.8.23 the same night, so that is the host
on the day, not jolt; the declined path still sits within noise of the bare
page (0.92 and 0.88).

**The gzip rows show CPU cost.** ab and the
server share one machine and talk over loopback, where moving 12.8 KB costs
almost nothing. So the 10x smaller response saves no time here, and what
the table shows is the price of compressing on every request: 11 to 36%
fewer requests per second than the bare page in the same round, with the
p99 at c=100 about double (56-62 ms against 23-26 ms after the fix). Over
a real network, and above all a slow or metered one, sending 1.3 KB in
place of 12.8 KB is usually the bigger effect. The page is also compressed
fresh on every request, since nothing caches it.

**Declining used to cost about 17%; it is now within the noise.** Before
the fix, a single-core probe of the handler alone (`(w req)` called in a
loop, after a warmup) gave 0.03 us for the bare handler, 24.5 us through
`wrap-gzip` for a client with no `Accept-Encoding`, and 98 us for a gzip
client. Of the 24.5 us, 21 us was `.getBytes` turning the 12.8 KB String
into UTF-8, only to compare its length with `:min-size` before adding
`Vary`. PR #22 sizes a String without encoding
it (`utf8-at-least?`), and the same probe now gives 2.6 us for the decline
path, with the gzip client unchanged at about 100 us.

End to end, declined/bare throughput in the same round went from 0.83
(c=10) and 0.81 (c=100) before the fix to 0.96 and 1.13 at c=10 and 0.94
and 0.87 at c=100 after it. The bare page itself moved 10% between the two
quiet rounds (29.0k, then 26.0k at c=10), so read the "after" ratios as "no
cost this host can resolve" rather than as exact figures. An earlier A/B,
taken while another session's work held the load at 8 to 17, was too noisy
to use and isn't quoted here.

### Static files (`STATIC=1`, plumeria only)

2026-11-06, jolt v0.8.23-429 on the PATH, 10 cores, `ab -n 20000`
(`N` was left at its default), two rounds for each `:file-threads`
setting. Every run waited for load below 6 (1 min) and 7 (5 min). The one
exception is round 2 with 2 threads, which gave up waiting and started at
12.5, so read that row with care. Ranges are the two rounds.

| `:file-threads` | `static-css` c=10 / c=100 | `static-304` c=10 / c=100 | 64 MiB, c=10 | `/plaintext` alone | `/plaintext` + 20 downloads | ratio |
|---|---:|---:|---:|---:|---:|---:|
| 2 | 20.1-24.0k / 20.7-22.8k | 19.2-22.0k / 16.4-25.0k | 2,799-2,911 MB/s | 19.4k, 27.8k | 9.8k, 14.5k | 0.51, 0.52 |
| 10 (default, one per core) | 23.5-26.9k / 22.2-25.7k | 25.5-26.3k / 25.1-28.1k | 3,267-3,318 MB/s | 33.1k, 34.5k | 3.5k, 3.8k | 0.11, 0.11 |
| 20 | 24.6-25.4k / 20.4-23.1k | 19.8-25.0k / 17.0-25.1k | 2,263-2,936 MB/s | 28.3k, 33.7k | 3.1k, 2.8k | 0.11, 0.08 |
| 10, jolt v0.8.24 (2026-11-07, one round, load 5.9-6.5) | 23.3k / 24.9k | 27.6k / 25.7k | 2,924 MB/s | 29.4k | 3.1k | 0.10 |

With the default pool, a cached stylesheet runs at 22-27k requests per second
and its 304 at 25-28k, against 26-33k for the bare `/plaintext` in the same
runs: a cached file ran at 0.68 to 1.03 of the bare handler's rate in the
same run and cell. A cache hit reads no file, so the pool size shouldn't
move these; the lower cells at 2 and 20 threads sit inside the spread one
setting shows between its own two rounds (16.4k to 25.0k for the 304 at
c=100 with 2 threads).

**Large downloads do slow everything else, and the pool size decides by how
much.** With 20 clients pulling the 64 MiB file, `/plaintext` keeps about a
tenth of its throughput at the default size and about half with 2 threads.
The 2-thread pool sends the big file 11 to 16% slower, so it trades download
speed for everyone else's latency. The downloads also lasted longer with 2
threads (they were still running when the cell ended), while at 10 and 20
they finished a little before it, which flatters those rows if anything.
Over loopback, ab and the server share the 10 cores and the bytes move at
about 3 GB/s, so this is the worst case for CPU contention. A real network
link caps a download far lower, and it hasn't been measured there.

The default stays at one thread per core. The rule set before measuring
was to change it only for a size at least 10% faster on the big file in
both rounds without hurting contended `/plaintext`, and none was. Limiting
how many transfers run at once, or yielding between slices, would be the
next step if contended latency matters more than raw download speed (a
follow-up, not part of the static-files work).

32 MB over loopback, plumeria only (`BIG=1`), three curls each. On jolt
v0.8.24 (2026-11-08, load 5.8-5.9): `GET /big` 0.026 to 0.030 s; `POST
/upload`, the streamed path, 0.029 to 0.036 s; `POST /upload-buffered`,
read whole through `read-body!` (the in-place body read), 0.042 to 0.061 s. v0.8.24
ships the socket read fix (jolt-lang/jolt#1503), so the POSTs are 14 to 32
times faster than the 0.88 to 0.94 s they took on v0.8.23 (2026-11-04), when
each 64 KB chunk was copied out one element at a time. The buffered POST was
2.3 to 2.5 s before the in-place body read. Those runs had measured 0.024 to 0.037 s on a
branch build of the fix, which matches.

**After the first request-path pass** (2026-11-04, same host, load under 4, plumeria alone, two
back-to-back rounds against `main` at `1472160`): `ka c=10` 17.8-20.1k on
`main`, 24.8-27.6k after; `ka c=100` 20.2-20.8k on `main`, 25.5-26.3k after,
p99 29-36 ms down to 18-21 ms. The bare `jolt.socket` + fibers floor
measured 42-45k in the same rounds. 32 MB GET and POST cells unchanged
(GET 0.019-0.026 s, POST 0.88-0.91 s streamed and buffered).

### HTTPS (`TLS=1`, plumeria only)

`TLS=1` starts bench_server's second listener (HTTPS only, the test
certificate `a.test`, ECDSA P-256) and adds keep-alive `/plaintext` cells over
TLS 1.2 (`ab -k -f TLS1.2`), each next to a plaintext keep-alive cell from the
same run, plus one new-connection cell (no `-k`), which is one handshake per
request. The last line is ten parallel `openssl s_time -new` clients (8 s
each, TLS 1.2, one `GET /plaintext` per connection; `OPENSSL=` picks the
binary, Homebrew's `openssl@3` by default), since ab's own client is the limit
on that cell (below).

2026-11-06, jolt v0.8.24, OpenSSL 3 (Homebrew), 10 cores, `ab -n 20000`, one
run. Load was 6.9 at the start and 10.9 at the end (1 min), above the usual
bar, so read the c=100 cells with care.

| cell | http | https | ratio | http, 2026-11-07 | https, 2026-11-07 | ratio |
|---|---:|---:|---:|---:|---:|---:|
| ka c=10 | 29.6k | 25.3k | 0.85 | 28.4k | 24.4k | 0.86 |
| ka c=100 | 24.8k | 18.9k | 0.76 | 30.8k | 21.2k | 0.69 |
| new connection c=10 | 2.9k (main table's `plain`) | 299 | | 3.0k | 336 | |

The 2026-11-07 columns are one run on `main` at `0e021ef` (after the
per-connection lock, PR #27, and the privilege drop), jolt v0.8.24, load 5.7 to 7.5. At
c=10 the ratio is unchanged; c=100 came out lower (0.69 against 0.76) on one
run each, which this host's spread can't separate. Handshakes are still about
300 a second.

Once a connection is open, TLS costs 15 to 25% of keep-alive throughput over
loopback, where nothing but CPU separates the two. New connections are the
expensive part, but the ~300 a second in the new-connection row is ab's
limit, not the server's (measured 2026-11-10). ab is a single-threaded client,
and timing each phase of `tls/handshake!` showed the server waiting on it:

- OpenSSL's `SSL_do_handshake` took about 0.11 ms a call, two calls per
  handshake.
- With one ab client, the one long wait (2.1 ms p50) is the read right after
  the server sends its flight, while ab does its side of the handshake.
- With ten, each of the three reads per connection waited 5 to 8 ms at p50,
  which is ten connections queueing inside one client process. ab used about
  22% of a core meanwhile, so why it's that slow is ab's question.

A client that runs in parallel gets an order of magnitude more through the
same server. Same host, jolt v0.8.25, TLS 1.2, one `/plaintext`
request per connection:

| client | new connections/s | load |
|---|---:|---|
| `ab -c 10 -f TLS1.2` (no `-k`) | 275 to 393 | 6 to 13 |
| one `openssl s_time -new` | 341 to 516 | 6 to 13 |
| ten `openssl s_time -new` at once | 2,883 to 4,319 | 6 to 13 |

In the ten-process run that measured 2,931/s, the server's CPU went up 22.7 s
for 26,381 connections, about 0.86 ms per connection (handshake and request)
and about 2.5 of the 10 cores, so the server still wasn't the limit; the
clients shared those cores. Plain HTTP new connections peak around 3,000/s
on this host under ab, which puts TLS in the same range. Browsers reuse
connections anyway, so most traffic rides the keep-alive rows.

### Handler pools (`PLUMERIA_HANDLER_POOL=n`, plumeria only)

`examples/bench_server.clj` reads `PLUMERIA_HANDLER_POOL`: set to a number, it
starts with `:handler-pool {:size n}`, so every request's handler runs on a
pool of `n` carriers and the connection fiber parks until it answers. The A/B
runs three servers at once: `main` at `51eee65`, the handler-pool branch with the
option off, and the branch with `PLUMERIA_HANDLER_POOL=10` (one per core).
Keep-alive `/plaintext`, `ab -k -n 10000`, six rounds with the server order
rotated each round, after a 5,000-request warm-up of each.

2026-11-10, jolt v0.8.25, 10 cores, load 7.9 at the start. Medians, with the
ratio to `main`:

| cell | main | off | ratio | pool on every request | ratio |
|---|---:|---:|---:|---:|---:|
| ka c=10 | 29.9k | 30.4k | 1.02 | 24.2k | 0.81 |
| ka c=100 | 25.8k | 29.9k | 1.16 | 24.3k | 0.94 |

The option off costs nothing this host can measure. An earlier three-round
run in a fixed order (always `main` first) put the off column at 0.91 / 0.81,
which the rotated run didn't reproduce, so that gap was the order. With every
request on the pool, c=10 loses about 8 µs a request (41 against 33 µs), in
line with a spawn plus a join, measured alone at 10 to 12 µs. For a handler
that blocks in C for milliseconds that is noise, and `:when` keeps it off the
requests that don't need the pool.
