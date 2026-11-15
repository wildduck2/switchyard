# Helpers for this module's task setups. Every one is safe to run twice.
#   mm2_stop             stop every MirrorMaker 2 started from ~/lab, and wait until it has gone
#   mm2_fresh            stop MirrorMaker 2, delete every topic it made on the primary, and start a
#                        new, empty second cluster on localhost:9392, so no old offsets or syncs remain
#   ptopic NAME OPTS...  on the primary (localhost:9092): delete NAME, wait until it is gone, create it
#                        with the kafka-topics.sh options given, and wait until every partition answers
#   pread GROUP TOPIC N  on the primary: read N records of TOPIC from the start in GROUP, which commits N
#   labdir DIR           make /home/learner/lab/DIR (the reset leaves ~/lab empty)
# The [M] in the patterns keeps pkill and pgrep from matching the shell that runs this script.
P=localhost:9092
S=localhost:9392
mm2_stop() {
  pkill -f '[M]irrorMaker /home/learner/lab/' 2>/dev/null || true
  timeout 60 sh -c 'while pgrep -f "[M]irrorMaker /home/learner/lab/" >/dev/null; do sleep 1; done' \
    || pkill -KILL -f '[M]irrorMaker /home/learner/lab/' 2>/dev/null || true
}
mm2_fresh() {
  mm2_stop
  if klab status | grep -q '^second cluster'; then klab stop >/dev/null; fi
  for t in $(kafka-topics.sh --bootstrap-server $P --list 2>/dev/null | grep -E '^(mm2-.*|heartbeats|secondary\..*)$'); do
    kafka-topics.sh --bootstrap-server $P --delete --topic "$t" >/dev/null 2>&1 || true
  done
  i=0
  while [ "$i" -lt 30 ] && kafka-topics.sh --bootstrap-server $P --list 2>/dev/null | grep -qE '^(mm2-.*|heartbeats|secondary\..*)$'; do
    i=$((i + 1)); sleep 1
  done
  klab second >/dev/null
}
ptopic() {
  t=$1; shift
  kafka-topics.sh --bootstrap-server $P --delete --if-exists --topic "$t" >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && kafka-topics.sh --bootstrap-server $P --list 2>/dev/null | grep -qx "$t"; do
    i=$((i + 1)); sleep 1
  done
  kafka-topics.sh --bootstrap-server $P --create --if-not-exists --topic "$t" "$@" >/dev/null 2>&1 || true
  i=0
  until kafka-get-offsets.sh --bootstrap-server $P --topic "$t" 2>/dev/null | grep -q "^$t:" || [ "$i" -ge 30 ]; do
    i=$((i + 1)); sleep 1
  done
}
pread() {
  kafka-console-consumer.sh --bootstrap-server $P --topic "$2" --group "$1" --from-beginning \
    --max-messages "$3" --timeout-ms 15000 >/dev/null 2>&1 || true
}
labdir() { mkdir -p "/home/learner/lab/$1"; }
