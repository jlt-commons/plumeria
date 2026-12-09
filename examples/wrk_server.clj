(ns wrk-server
  "The server for benchmark/wrk.sh, which repeats http-kit's own server
  benchmark: GET /wrk answers a 1280-byte body, and GET /wrk-work first
  sleeps 10-70 ms and then busy-loops 0-20 ms, as http-kit's
  test/org/httpkit/benchmark/server.clj does for its \"work\" profile.
  benchmark/minimal-ring-httpkit/src/bench/wrk_server.clj is the same
  handler on http-kit.

  Thread/sleep parks the connection's fiber here (jolt.fibers), where on
  http-kit it holds a worker pool thread: that difference is part of what
  the /wrk-work cells measure.

    jolt -m wrk-server        ; PORT=8081 to override"
  (:require [jolt.fibers :as fib]
            [plumeria.core :as http]))

;; 1280 digits, as http-kit's bench body (it draws them at random once)
(def body (apply str (take 1280 (cycle "0123456789"))))

(def response
  {:status 200
   :headers {"Content-Type" "text/plain"}
   :body body})

(defn- rand-msecs [min-ms max-ms]
  (+ min-ms (long (* (Math/random) (- max-ms min-ms)))))

;; http-kit's hot-work (Apache-2.0): spin on the CPU for `ms`
(defn- hot-work [ms]
  (let [t0 (System/currentTimeMillis)]
    (loop [n 0.0]
      (when (< (- (System/currentTimeMillis) t0) ms)
        (recur (+ n (Math/random)))))))

(defn app [request]
  (case [(:request-method request) (:uri request)]
    [:get "/wrk"] response
    [:get "/wrk-work"] (do (Thread/sleep (rand-msecs 10 70))
                           (hot-work (rand-msecs 0 20))
                           response)
    {:status 404 :headers {"Content-Type" "text/plain"} :body "not found"}))

(defn -main [& _]
  ;; PLUMERIA_CARRIERS=n: the fiber carrier count, read once at the first
  ;; spawn, so it is set before the server starts any fiber
  (when-let [n (some-> (System/getenv "PLUMERIA_CARRIERS") not-empty Long/parseLong)]
    (fib/set-carrier-count! n))
  (let [port (Long/parseLong (or (System/getenv "PORT") "8081"))]
    (http/run-server app {:port port :host "127.0.0.1"})
    (println "listening on 127.0.0.1:" port "with" (fib/carrier-count) "carriers")
    @(promise)))
