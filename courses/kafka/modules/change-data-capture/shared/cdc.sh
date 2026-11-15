# Helpers for task setups in change-data-capture. All are safe to run twice. They run as the
# learner, who reaches the shop database through the local socket with no password.
# sql 'STATEMENTS'        runs SQL in shop, quietly, and stops at the first error
# drop_slot NAME          waits up to 30 s for nothing to read the slot NAME, then drops it if it exists
# drop_topic NAME         deletes a topic, if it exists, and waits until it is gone
# fresh_connect MODE      stops klab's Connect, forgets every connector it had (the offsets file, or
#                         the three internal topics), and starts it again empty in MODE
# put_connector NAME JSON creates or replaces a connector through the REST API
# wait_running NAME       waits until a connector and every one of its tasks are RUNNING
# wait_records TOPIC N    waits until partition 0 of TOPIC holds at least N records
# wait_inactive NAME      waits until no process reads the slot NAME
kbin=/opt/kafka/bin
sql() {
  psql -d shop -v ON_ERROR_STOP=1 -Atq -c "$1" >/dev/null 2>&1 || true
}
wait_inactive() {
  n=0
  while [ "$(psql -d shop -Atqc "select count(*) from pg_replication_slots where slot_name = '$1' and active" 2>/dev/null)" = 1 ]; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
drop_slot() {
  wait_inactive "$1"
  psql -d shop -Atqc "select pg_drop_replication_slot(slot_name) from pg_replication_slots where slot_name = '$1' and not active" >/dev/null 2>&1 || true
}
drop_topic() {
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$1" >/dev/null 2>&1 || true
  n=0
  while $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qxF "$1"; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
fresh_connect() {
  klab stop >/dev/null 2>&1 || true
  for t in connect-configs connect-offsets connect-status; do drop_topic "$t"; done
  klab connect "$1" >/dev/null 2>&1 || true
  n=0
  until curl -fs -o /dev/null http://localhost:8083/connectors; do
    n=$((n+1)); [ "$n" -ge 120 ] && break
    sleep 1
  done
}
put_connector() {
  curl -s -o /dev/null -X PUT -H 'Content-Type: application/json' "http://localhost:8083/connectors/$1/config" --data "$2" || true
}
wait_running() {
  n=0
  until [ "$(curl -s "http://localhost:8083/connectors/$1/status" 2>/dev/null | jq -r '[.connector.state] + [.tasks[].state] | unique | join(",")' 2>/dev/null)" = RUNNING ]; do
    n=$((n+1)); [ "$n" -ge 90 ] && break
    sleep 1
  done
}
wait_records() {
  n=0
  until [ "$($kbin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$1" --partitions 0 2>/dev/null | cut -d: -f3)" -ge "$2" ] 2>/dev/null; do
    n=$((n+1)); [ "$n" -ge 90 ] && break
    sleep 1
  done
}
