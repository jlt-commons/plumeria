<p align="center"><img src="docs/images/logo.svg" alt="Plumeria logo: a five-petalled plumeria flower, cream with pink edges and a yellow centre" width="160"></p>

<h1 align="center">Plumeria</h1>

Plumeria is a keep-alive HTTP/1.1 server for Clojure on
[Jolt](https://github.com/jolt-lang/jolt), the Clojure runtime built on Chez
Scheme. Each connection runs on its own Jolt fiber and makes ordinary blocking
socket calls. The sockets underneath are non-blocking, though: when a read or
write would have to wait, Jolt parks the fiber and wakes it once the socket is
ready. Your handlers stay plain, straight-line code, and no OS thread sits
blocked for each open connection.

```clojure
(require '[plumeria.core :as http])

(def server
  (http/run-server
    (fn [req]
      {:status 200
       :headers {"Content-Type" "text/plain"}
       :body (str "you asked for " (:uri req) "\n")})
    {:port 18090}))
;; curl http://127.0.0.1:18090/hi   ->   you asked for /hi

(http/stop-server server)
```

Handlers speak [Ring](https://github.com/ring-clojure/ring/blob/master/SPEC.md),
and ring-core's middleware runs on it. Plumeria itself handles routing, streamed
responses and Server-Sent Events, chunked and streamed request bodies, async
handlers, handler pools for code that blocks in C, WebSocket, multipart
uploads, gzip, static files with caching and ranges, an access log, and HTTPS
with SNI, certificate reload and automatic Let's Encrypt certificates. It can
also bind 443 as root and then drop to another user before it serves anything,
and it can run under an ensemble supervisor with a pool of stateful workers.

Plumeria is early and still changing. There are no releases yet, and options,
defaults and namespaces may still change between commits, so pin a commit if
you depend on it. Most of the testing has been on macOS. If something breaks
or doesn't fit your use, please open an issue.

## Requirements

- **Jolt 0.8.15 or newer**, tested on 0.8.34. Plain HTTP needs nothing else.
- **OpenSSL 3**, only for HTTPS: Homebrew's `openssl@3` on macOS, or
  `libssl.so.3` on Linux.

## Documentation

The guide is online at https://jlt-commons.github.io/plumeria/, and in
[docs/guide](docs/guide/README.md). It has a page per feature:
[getting started](docs/guide/getting-started.md),
[requests and responses](docs/guide/requests-and-responses.md),
[limits and timeouts](docs/guide/limits-and-timeouts.md),
[HTTPS](docs/guide/https.md), [WebSocket](docs/guide/websocket.md),
[static files](docs/guide/static-files.md),
[supervision with ensemble](docs/guide/ensemble.md) and the rest, plus the
[architecture](docs/guide/architecture.md) for anyone reading the code.
HTTP/2 and HTTP/3 aren't planned: a reverse proxy in front covers them.

## Performance

Keep-alive `/plaintext` with `ab -k` on one M-series Mac, against minimal
Undertow, Jetty and http-kit servers in the same runs (2026-12-09, jolt
0.8.34, three runs back to back):

| | c=10 | c=100 |
|---|---:|---:|
| undertow | 65.2k / 56.6k / 53.5k req/s | 87.0k / 91.1k / 88.1k req/s |
| jetty | 50.7k / 46.4k / 53.7k req/s | 96.0k / 90.6k / 98.5k req/s |
| http-kit | 59.2k / 41.9k / 57.4k req/s | 101.7k / 107.9k / 104.9k req/s |
| plumeria | 41.6k / 42.0k / 40.6k req/s | 29.1k / 30.7k / 29.9k req/s |

It's slower than the JVM servers with keep-alive, most of all with 100
clients, where it runs at about 0.29 of http-kit's rate. The gap sits in
plumeria's own request path, not in fibers. When the handler does work (http-kit's
own benchmark, a 10-70 ms sleep plus a short busy loop), plumeria answered 5-25%
more requests than http-kit running a fixed pool of 160 threads, with a shorter
p99. Giving http-kit 240 or 360 threads didn't close that gap, so the pool
size isn't the reason, and the cause isn't measured yet. On WebSocket echo
http-kit is about 2.5 times faster. With clients that stop reading, plumeria's
send cap held memory near 405 MB for ten of them, while an unbounded queue
passed 4 GB within seconds. These http-kit numbers are early and need more
runs. [docs/guide/performance.md](docs/guide/performance.md)
has the rest of the numbers and the method.

## Running the checks

The tasks live in `deps.edn`:

```sh
jolt doctor    # is this jolt new enough?
jolt test      # the test suite
jolt smoke     # end-to-end check with curl
jolt info      # every task, grouped
jolt site:serve  # the guide as a local site (needs jlt-commons/docs-engine)
```

[Contributing](docs/guide/contributing.md) has the rest, including what a
pull request needs. Changes written with an LLM's help are welcome on the same
terms as any other ([AI_POLICY.md](https://github.com/jlt-commons/plumeria/blob/main/AI_POLICY.md)).

## Acknowledgements

Plumeria grew out of [Igropyr](https://github.com/guenchi/Igropyr) by guenchi,
a fault-tolerant, high-concurrency backend framework for Chez Scheme
(Apache-2.0). Igropyr's `libuv.sc` and `http.sc` were the reference for this
project's first version, and its request-framing rules are a reference for
the parser hardening. No Igropyr code is included.

It runs on [Jolt](https://github.com/jolt-lang/jolt) (EPL-2.0), whose
`jolt.socket` and `jolt.fibers` do the non-blocking work. The first version
ran on libuv through a branch build of Jolt, and in October 2026 it moved to
the sockets and fibers Jolt ships, with the HTTP layer unchanged.
[ring-chez-adapter](https://github.com/jolt-lang/ring-chez-adapter) (EPL-2.0)
is a reference for parser hardening, and parts of the static-file handler and
the benchmark runner are adapted from it.

## The name

A plumeria, or frangipani, is a tropical tree with thick, fragrant flowers of
five waxy petals that overlap in a pinwheel. The petals are often cream with a
yellow centre, and *Plumeria rubra* blushes pink to red toward the edges.

<p align="center"><img src="docs/images/plumeria-1794.jpg" alt="Botanical plate of Plumeria rubra: clusters of pink and white five-petalled flowers with yellow centres above a long green leaf" width="240"></p>

*Plumeria rubra* by Sydenham Edwards, from William Curtis's *Botanical
Magazine*, plate 279 (1794). Public domain, via
[Wikimedia Commons](https://commons.wikimedia.org/wiki/File:The_Botanical_Magazine,_Plate_279_(Volume_8,_1794).png).
The logo in `docs/images/logo.svg` was drawn for this project.

## License

Copyright © 2026 Burin Choomnuan

This program and the accompanying materials are made available under the
terms of the Eclipse Public License 2.0 which is available at
http://www.eclipse.org/legal/epl-2.0. See [LICENSE](https://github.com/jlt-commons/plumeria/blob/main/LICENSE) and
[NOTICE](https://github.com/jlt-commons/plumeria/blob/main/NOTICE).
