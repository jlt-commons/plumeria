# Changelog

Notable changes to plumeria. There are no releases yet, so everything so far
sits under Unreleased; pin a commit until the first tag.

## [Unreleased]

### Added

- A keep-alive HTTP/1.1 server on Jolt's sockets and fibers, one fiber per
  connection: `run-server` (the Ring adapter shape) and `http-listen`.
- Ring requests and responses: String, byte array, File, InputStream and seq
  bodies, ring-core middleware, cookies and sessions.
- A router with path params, catch-all routes, HEAD, 405 and OPTIONS.
- Streamed responses and Server-Sent Events, chunked request bodies, and
  request bodies streamed to the handler (`:stream-body`).
- Request framing hardened against smuggling, with 400, 408, 413, 431 and 505
  answers; an idle window, a request deadline and a write deadline.
- A connection cap, a draining stop, keep accepting after running out of
  file descriptors, an `:on-error` hook, an access log and live stats.
- Async (three-argument) handlers, handler pools for code that blocks in C,
  and per-request handler deadlines (`:handler-ms`, a number or a function of
  the request).
- WebSocket (RFC 6455, Ring 1.11's listener API), multipart uploads, gzip, and
  static files with caching, ETags, conditional requests and ranges.
- HTTPS over OpenSSL 3 with SNI and certificate reload, automatic Let's
  Encrypt certificates over ACME, an HTTP-to-HTTPS redirect, HSTS, and
  binding as root then dropping to another user (`:run-as`).
- Proxy headers (`Forwarded`, `X-Forwarded-*`) from trusted proxies only.
- `plumeria.ensemble`: a server as a child of a jlt-commons/ensemble
  supervisor, and a supervised pool of stateful gen_server workers.
- The guide in `docs/guide/`, a benchmark against Undertow and Jetty, and a
  docs site built with jlt-commons/docs-engine (`jolt site:serve`).

### Fixed

- A response `:status` outside 100-599, or one that isn't an integer, now
  answers 500 and reaches `:on-error` as `:render-failed`. Before, a number
  like 99999 went out as an invalid status line.
- A WebSocket's async send queue is bounded by `:max-queued-bytes` (16 MiB).
  Before, a handler sending faster than a slow client read grew it until
  `:write-ms` closed the socket. This changes behaviour: past the cap a send
  is refused and calls its `fail`, where before it waited. The first
  refusal per socket reaches `:on-error` as `:websocket-send-refused`, and
  `plumeria.websocket/queued-bytes` reads the backlog.
