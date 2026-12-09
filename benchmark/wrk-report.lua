-- One summary line per wrk run, for benchmark/wrk.sh: request rate,
-- latency percentiles in microseconds (wrk's --latency stops at p99) and
-- every error count wrk keeps.
done = function(summary, latency, requests)
  local secs = summary.duration / 1e6
  local e = summary.errors
  io.write(string.format(
    "RESULT reqs=%d rps=%.0f p50=%d p99=%d p999=%d max=%d err_connect=%d err_read=%d err_write=%d err_status=%d err_timeout=%d\n",
    summary.requests, summary.requests / secs,
    latency:percentile(50), latency:percentile(99), latency:percentile(99.9), latency.max,
    e.connect, e.read, e.write, e.status, e.timeout))
end
