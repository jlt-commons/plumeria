(ns bench.wrk-server
  "examples/wrk_server.clj's handler on http-kit, with the worker pool
  http-kit's own server benchmark uses on this core count: a fixed pool of
  16 threads per core and a queue of 65536. HTTPKIT_THREADS sets another
  pool size.

    cd benchmark/minimal-ring-httpkit && clojure -M:wrk   ; PORT=8085"
  (:require [org.httpkit.server :refer [run-server]])
  (:import (java.util.concurrent ArrayBlockingQueue ThreadPoolExecutor TimeUnit)))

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
    [:get "/wrk-work"] (do (Thread/sleep (long (rand-msecs 10 70)))
                           (hot-work (rand-msecs 0 20))
                           response)
    {:status 404 :headers {"Content-Type" "text/plain"} :body "not found"}))

(defn -main [& _]
  (let [port (Long/parseLong (or (System/getenv "PORT") "8085"))
        n    (or (some-> (System/getenv "HTTPKIT_THREADS") not-empty Long/parseLong)
                 (* 16 (.availableProcessors (Runtime/getRuntime))))
        pool (ThreadPoolExecutor. n n 0 TimeUnit/MILLISECONDS (ArrayBlockingQueue. 65536))]
    (println "listening on 127.0.0.1:" port " threads" n)
    (run-server app {:ip "127.0.0.1" :port port :worker-pool pool :legacy-return-value? false})))
