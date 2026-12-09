(ns bench.ws-server
  "benchmark/ws_server.clj's routes on http-kit 2.9.0, with its shipped
  defaults, plus /ws/flood-guard: the flood with the guard http-kit's
  queued-bytes docstring recommends, skipping a push while more than 16 MiB
  wait for that client.

    cd benchmark/minimal-ring-httpkit && clojure -M:ws   ; PORT=8099"
  (:require [org.httpkit.server :as hk]))

(def payload (byte-array 65536 (byte 66)))

(def guard-bytes 16777216)

(def stats (atom {:opened 0 :closed 0 :attempts 0 :sent 0 :skipped 0 :failed 0}))

(defn- bump! [k] (swap! stats update k inc))

(defn- flood! [ch open? guard?]
  (let [t0 (System/currentTimeMillis)]
    (loop []
      (when (and @open? (< (- (System/currentTimeMillis) t0) 120000))
        (bump! :attempts)
        (cond
          (and guard? (> (hk/queued-bytes ch) guard-bytes)) (bump! :skipped)
          ;; send! queues and answers at once; false means the channel closed
          (hk/send! ch (aclone ^bytes payload)) (bump! :sent)
          :else (bump! :failed))
        (Thread/sleep 1)
        (recur)))))

(defn- flood [req guard?]
  (let [open? (atom true)]
    (hk/as-channel req
                   {:on-open (fn [ch]
                               (bump! :opened)
                               (.start (Thread. ^Runnable (fn [] (flood! ch open? guard?)))))
                    :on-close (fn [_ _] (reset! open? false) (bump! :closed))})))

(defn- echo [req]
  (hk/as-channel req {:on-receive (fn [ch message] (hk/send! ch message))}))

(defn app [req]
  (case (:uri req)
    ;; http-kit's send! is always async, so both echo routes are the same
    ("/ws/echo" "/ws/echo-async") (echo req)
    "/ws/flood" (flood req false)
    "/ws/flood-guard" (flood req true)
    "/plaintext" {:status 200 :headers {"Content-Type" "text/plain"} :body "Hello, World!"}
    "/stats" {:status 200 :headers {"Content-Type" "text/plain"}
              :body (let [{:keys [opened closed attempts sent skipped failed]} @stats]
                      (str "opened=" opened " closed=" closed " attempts=" attempts " sent=" sent
                           " skipped=" skipped " failed=" failed "\n"))}
    {:status 404 :headers {"Content-Type" "text/plain"} :body "not found"}))

(defn -main [& _]
  (let [port (Long/parseLong (or (System/getenv "PORT") "8099"))]
    (hk/run-server app {:ip "127.0.0.1" :port port :legacy-return-value? false})
    (println "listening on 127.0.0.1:" port)))
