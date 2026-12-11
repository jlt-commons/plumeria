# Performance

`jolt bench` runs ApacheBench (`ab`) against plumeria and three minimal JVM Ring
servers, Undertow, Jetty and http-kit, all on the same bare handler, and optionally
against [ring-chez-adapter](https://github.com/jolt-lang/ring-chez-adapter),
the other HTTP server on Jolt. [`benchmark/README.md`](https://github.com/jlt-commons/plumeria/blob/main/benchmark/README.md)
has the method and the caveats, and [`benchmark/RESULTS.md`](https://github.com/jlt-commons/plumeria/blob/main/benchmark/RESULTS.md)
has every run so far.

## Latest run

2026-12-09 evening, jolt 0.8.34, one 10-core M-series Mac with `ab` on the
same machine, `ab -n 10000`, three runs back to back at host load 3.2 to 6.1,
http-kit 2.9.0 with its shipped defaults, req/s as run 1 / run 2 / run 3:

| server | plain c=10 | keep-alive c=10 | plain c=100 | keep-alive c=100 |
|---|---:|---:|---:|---:|
| undertow | 22.8k / 21.3k / 22.7k | 65.2k / 56.6k / 53.5k | 24.8k / 29.3k / 21.9k | 87.0k / 91.1k / 88.1k |
| jetty | 19.8k / 14.8k / 18.9k | 50.7k / 46.4k / 53.7k | 24.9k / 21.4k / 25.3k | 96.0k / 90.6k / 98.5k |
| http-kit | 24.6k / 19.6k / 25.7k | 59.2k / 41.9k / 57.4k | 29.1k / 29.6k / 28.9k | 101.7k / 107.9k / 104.9k |
| plumeria | 16.9k / 21.8k / 21.3k | 41.6k / 42.0k / 40.6k | 27.3k / 26.3k / 26.8k | 29.1k / 30.7k / 29.9k |

http-kit had the fastest keep-alive cell with 100 clients in every run, and
plumeria ran at 0.28-0.29 of it there. With 10 clients plumeria was at about
0.70 of http-kit. The earlier run that day, with ring-chez-adapter, is in
`benchmark/RESULTS.md`.

## Against http-kit, in its own benchmark's shape

These comparisons with http-kit are early: three runs each on one shared
Mac, with client and server on the same machine. They need more runs, on
other machines and with other http-kit settings, before anyone leans on them.

`benchmark/wrk.sh` repeats http-kit's server benchmark: `wrk` with
keep-alive, a 1280-byte body, and either no handler work or a 10-70 ms sleep
plus a 0-20 ms busy loop per request. Three runs on 2026-12-10, req/s as the
range across runs:

| load | conns | http-kit | plumeria |
|---|---:|---:|---:|
| no work | 32 | 92.7k-98.7k | 41.8k-46.5k |
| no work | 96 | 82.8k-98.5k | 30.9k-36.1k |
| work | 32 | 565-571 | 595-599 |
| work | 96 | 1,381-1,412 | 1,655-1,738 |

With no handler work plumeria runs at 0.37-0.50 of http-kit. Once the handler
sleeps and computes, plumeria answered 5-25% more requests than http-kit with a
shorter p99, and the gap grew with the connection count. http-kit ran a fixed
pool of 160 threads there, the size its own benchmark picks for 10 cores.
Three more runs gave it 240 and 360 threads, and its rate didn't move: at 96
connections every pool size answered 1,273-1,398 req/s, against plumeria's
1,699-1,743. So the pool size isn't the reason, and the cause isn't measured
yet. More threads did cost http-kit on the no-work load, 95k req/s on
average at 160 threads against 82k at 360. The 64-connection rows are in `benchmark/RESULTS.md`
and the method is in `benchmark/README.md`.

## WebSocket against http-kit

`benchmark/ws.sh` (2026-12-10, three rounds, same Mac). Echo with 100
connections: http-kit about 106k messages/s, plumeria about 42k with
blocking sends and 28k with async sends, and the send cap (#62) costs
nothing measurable there. Slow consumers, ten clients that never read while
the server pushes 64 KiB to each every millisecond: plumeria with the cap
stayed at about 405 MB for the full minute and refused the pushes past it;
plumeria before the cap and http-kit as shipped both passed 4 GB in about 7 s
and were stopped. http-kit with the guard its `queued-bytes` docstring
recommends stayed at 516-525 MB. Every server kept answering `/plaintext`
throughout. Tables in `benchmark/RESULTS.md`.

Rows compare only within one run on one machine. A plain request opens a new
connection, and every server reaches about the same rate there, so the plain
cells mostly measure the host. Read the keep-alive cells for the servers.

## Where plumeria's time goes

The keep-alive gap to the JVM servers isn't fibers. A bare `jolt.socket`
loop costs about the same server CPU per request with a fiber per connection
as with a thread per connection, and fewer fiber carriers didn't help.

Two rounds of work cut
plumeria's own request path. On jolt 0.8.32 (2026-11-30, load 7.5-9.4)
plumeria used 88 µs of server CPU per keep-alive request with one client and
about 140 µs with ten. A bare loop that reads a head and writes a fixed
response used 39 and 75-80 µs in the same runs, and undertow used 26-28 µs
with one client in an earlier run on 0.8.31. When plumeria's steps were stubbed
out one at a time (on 0.8.31), parsing the head cost about 11 µs and
rendering the response about 6. Every other step came in under 5 µs, inside
the run-to-run noise, and the head parser has been cut since.

With one client, plumeria spends about 60 µs more per request than undertow.
About 12 µs of that is the runtime's socket work, which the bare loop pays
too. The other ~50 µs is plumeria's request path, spread over many steps of
a few µs or less each. That code also runs two to three times slower inside
the server than it does in a tight loop.

## Other cells

- **HTTPS** (TLS 1.2, an ECDSA P-256 certificate): keep-alive at 0.75 of the
  same run's plaintext with 10 clients and 0.56 with 100, though host load
  climbed during those cells (an earlier, quieter run gave 0.85 and 0.76). A
  new connection costs about 0.86 ms of server CPU, handshake and request
  together. Ten parallel `openssl s_time` clients opened 3,812 new
  connections a second. `ab` alone tops out near 400 a second because its
  single client is the limit. A browser reuses its connection, so most traffic
  gets the keep-alive numbers.
- **gzip**: a 12.8 KB JSON page ran at 23.0k / 23.9k req/s bare and 10.9k /
  15.8k compressed to 1,317 bytes. Over loopback the bytes cost almost
  nothing, so that gap is compression's CPU price. A client that doesn't ask
  for gzip pays nothing measurable.
- **Large bodies**: a 32 MB GET takes 0.02-0.03 s over loopback, a streamed
  32 MB POST about 0.03 s, and a buffered one 0.05-0.07 s.
- **Static files** (2026-11-06): a cached 12 KB stylesheet at 22-27k req/s,
  and a 64 MiB file at about 3.3 GB/s; see [static-files.md](static-files.md).
- **Handler pools**: about 8 µs per request run on a pool; see
  [handlers.md](handlers.md).
- **Handler deadlines** (`:handler-ms`, 2026-12-01, jolt 0.8.32): with the
  option on, each handler runs on its own fiber and the connection fiber joins
  it. `examples/bench_server.clj` took `HANDLER_MS=30000`, and `ab -k -n 20000`
  against `/plaintext` on two servers started side by side gave, over three
  rotated rounds at host load 7, req/s with the option off then on: 13.3k
  and 10.3k at c=1 (median; off ranged 10.7k to 14.4k), 40.6k and 30.7k at
  c=10. That reads as roughly 20 µs more per request with one client and 8 µs
  with ten, in the same range as the 8 µs a handler pool costs. The off
  runs varied by 30% at c=1, so treat the c=1 figure as an upper bound.
  With the option off a request pays a nil check and a map lookup.

`jolt bench-micro` times the request parser and renderer on their own, in
microseconds per call.
