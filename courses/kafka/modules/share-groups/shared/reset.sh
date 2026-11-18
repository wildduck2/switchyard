# Helpers for task setups in share-groups. All are safe to run twice.
# stop_share_consumers ends every console and verifiable share consumer still running, so no share group has live members.
# fresh_topic NAME PARTITIONS [--config K=V ...] deletes and recreates a topic and waits until every partition answers.
# drop_share_group NAME [CONFIG-KEY ...] deletes a share group, if it exists and is empty, then removes the named group configs.
# drop_topic NAME deletes a topic, if it exists, and waits until it is gone.
# group_config NAME K=V[,K=V] sets dynamic group configs on a group, which need not exist yet.
# wait_share_members NAME N waits until the share group is Stable with N members.
# wait_lag NAME TOPIC PARTITION LAG waits until the share-partition's LAG is LAG. LAG, not START-OFFSET:
# kafka-share-groups.sh shows the start offset as last written, which stays behind once every record is done.
kbin=/opt/kafka/bin
stop_share_consumers() {
  pkill -f '[C]onsoleShareConsumer' 2>/dev/null || true
  pkill -f '[V]erifiableShareConsumer' 2>/dev/null || true
  n=0
  while pgrep -f '[C]onsoleShareConsumer|[V]erifiableShareConsumer' >/dev/null 2>&1; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
fresh_topic() {
  t=$1; p=$2; shift 2
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$t" >/dev/null 2>&1 || true
  n=0
  while $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qxF "$t"; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic "$t" --partitions "$p" "$@" >/dev/null 2>&1 || true
  n=0
  while [ "$($kbin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$t" 2>/dev/null | grep -cF "$t:")" != "$p" ]; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
drop_share_group() {
  g=$1; shift
  n=0
  until $kbin/kafka-share-groups.sh --bootstrap-server localhost:9092 --delete --group "$g" 2>&1 | grep -qE 'successful|not a share group|does not exist'; do
    n=$((n+1)); [ "$n" -ge 60 ] && break
    sleep 1
  done
  for k in "$@"; do
    $kbin/kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name "$g" --alter --delete-config "$k" >/dev/null 2>&1 || true
  done
}
group_config() {
  $kbin/kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name "$1" --alter --add-config "$2" >/dev/null 2>&1
}
wait_share_members() {
  n=0
  until $kbin/kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group "$1" --state 2>/dev/null | grep -Eq "Stable +$2\$"; do
    n=$((n+1)); [ "$n" -ge 60 ] && break
    sleep 1
  done
}
wait_lag() {
  n=0
  until $kbin/kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group "$1" 2>/dev/null | awk -v g="$1" -v t="$2" -v p="$3" '$1==g && $2==t && $3==p {print $5}' | grep -qx "$4"; do
    n=$((n+1)); [ "$n" -ge 60 ] && break
    sleep 1
  done
}
drop_topic() {
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$1" >/dev/null 2>&1 || true
  n=0
  while $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qxF "$1"; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
