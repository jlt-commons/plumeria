(ns ws-bench-server
  "The plumeria server for benchmark/ws.sh.

    /ws/echo        echoes each message with a blocking send
    /ws/echo-async  echoes each message with an async send
    /ws/flood       pushes 64 KiB with an async send every millisecond
                    from the moment the socket opens until it closes
    /plaintext      liveness while a flood runs
    /stats          the flood's counters, one line

  A script, not on the classpath: benchmark/ws.sh runs it with `jolt run`
  and JOLT_PWD set to any plumeria checkout, including ones from before
  :max-queued-bytes.

    PORT=8096 JOLT_PWD=$PWD jolt run benchmark/ws_server.clj"
  (:require [plumeria.core :as http]
            [ring.websocket.protocols :as p])
  (:import (java.nio ByteBuffer)))

;; a fresh 64 KiB message per push, as an app making a new update each time
;; would send; a shared buffer would let a queue hold only small headers
(def payload (byte-array 65536 (byte 66)))

(def stats (atom {:opened 0 :closed 0 :attempts 0 :sent 0 :refused 0 :failed 0}))

(defn- bump! [k] (swap! stats update k inc))

(defn- flood! [socket open?]
  (let [t0 (System/currentTimeMillis)]
    (loop []
      (when (and @open? (< (- (System/currentTimeMillis) t0) 120000))
        (bump! :attempts)
        (p/-send-async socket (ByteBuffer/wrap (aclone ^bytes payload))
                       (fn [] (bump! :sent))
                       (fn [e] (bump! (if (:max-queued-bytes (ex-data e)) :refused :failed))))
        (Thread/sleep 1)
        (recur)))))

(defn- echo-listener [async?]
  {:on-message (fn [socket message]
                 (if async?
                   (p/-send-async socket message (fn []) (fn [_]))
                   (p/-send socket message)))})

(defn- flood-listener []
  (let [open? (atom true)]
    {:on-open (fn [socket]
                (bump! :opened)
                (.start (Thread. ^Runnable (fn [] (flood! socket open?)))))
     :on-close (fn [_ _ _] (reset! open? false) (bump! :closed))}))

(defn app [request]
  (case (:uri request)
    "/ws/echo" {:ring.websocket/listener (echo-listener false)}
    "/ws/echo-async" {:ring.websocket/listener (echo-listener true)}
    "/ws/flood" {:ring.websocket/listener (flood-listener)}
    "/plaintext" {:status 200 :headers {"Content-Type" "text/plain"} :body "Hello, World!"}
    "/stats" {:status 200 :headers {"Content-Type" "text/plain"}
              :body (let [{:keys [opened closed attempts sent refused failed]} @stats]
                      (str "opened=" opened " closed=" closed " attempts=" attempts " sent=" sent
                           " refused=" refused " failed=" failed "\n"))}
    {:status 404 :headers {"Content-Type" "text/plain"} :body "not found"}))

(defn- on-error
  "Refusals are counted in /stats, so they stay off stderr; anything else is
  printed."
  [event]
  (when-not (= :websocket-send-refused (:type event))
    (binding [*out* *err*] (prn (dissoc event :request)))))

(let [port (Long/parseLong (or (System/getenv "PORT") "8096"))]
  (http/run-server app {:port port :host "127.0.0.1" :on-error on-error})
  (println "listening on 127.0.0.1:" port)
  @(promise))
