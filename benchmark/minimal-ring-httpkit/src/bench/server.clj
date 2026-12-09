(ns bench.server
  "A minimal Ring server on http-kit (JVM) serving the same two endpoints as
  examples/bench_server.clj, with the handler copied from
  minimal-ring-undertow. http-kit runs with its shipped defaults (worker
  pool, queue size), as Undertow and Jetty do with theirs.

    cd benchmark/minimal-ring-httpkit && clojure -M:run   ; PORT=8085"
  (:require [org.httpkit.server :refer [run-server]]))

(def ^:const plaintext-body "Hello, World!")
(def ^:const json-body "{\"message\":\"Hello, World!\"}")

(defn app
  [{:keys [uri request-method]}]
  (case [request-method uri]
    [:get "/plaintext"] {:status 200
                         :headers {"Content-Type" "text/plain"}
                         :body plaintext-body}
    [:get "/json"] {:status 200
                    :headers {"Content-Type" "application/json"}
                    :body json-body}
    {:status 404
     :headers {"Content-Type" "text/plain"}
     :body "not found"}))

(defn -main
  [& _args]
  (let [port (Long/parseLong (or (System/getenv "PORT") "8085"))]
    (println "listening on 127.0.0.1:" port)
    (run-server app {:ip "127.0.0.1" :port port :legacy-return-value? false})))
