# capstone.sh: the capstone's order pipeline, stage by stage. Source it (. ~/lab/capstone/capstone.sh),
# then run cap_upto STAGE. Every function is safe to run twice: it looks at what is there and does
# only what is missing. Every wait gives up after 90 seconds.
#   cap_model           the tables customers, orders and fulfilments in shop, three customers, five topics
#   cap_connect         klab's Connect in distributed mode, REST on localhost:8083
#   cap_cdc             the Debezium connector capstone-cdc, RUNNING, its snapshot in Kafka
#   cap_orders          the first five orders, 1001 to 1005, in Kafka
#   cap_build_enrich    Enrich.java written and compiled into ~/lab/capstone/out, not started
#   cap_streams         Enrich compiled and running, every order enriched
#   cap_group           the share group fulfil's settings: start, isolation, delivery limit, DLQ
#   cap_build_worker    Worker.java written and compiled, not started
#   cap_worker          cap_group, then Worker compiled and running, every good order fulfilled
#   cap_sink            the FileStreamSink capstone-sink, RUNNING, every fulfilment in fulfilled.txt
#   cap_problem_orders  order 1006 (fails once) and order 1007 (quantity 0), through to the end
#   cap_upto STAGE      everything up to STAGE: model, cdc, orders, streams, worker, sink or all
#   cap_status          one count per stage, from PostgreSQL to the sink file
#   cap_enriched        the enriched orders, committed ones only, sorted
#   cap_stop CLASS      stops the Java program CLASS (Enrich or Worker) and waits until it is gone
# The running pipeline writes some files all the time: Enrich's and the worker's logs, the sink's
# fulfilled.txt and the Streams state folder. A task's setup must leave ~/lab the same when it runs
# twice, so they live in /var/lib/klab/capstone, and ~/lab/capstone holds links to them under the
# names the lessons use. klab stop leaves /var/lib/klab/capstone alone; the sandbox reset empties it.
K=/opt/kafka/bin
CAP=/home/learner/lab/capstone
CR=/var/lib/klab/capstone

# cap_dirs: ~/lab/capstone, and each link unless something is there already (a link whose file does
# not exist yet counts: the program that writes it creates the file through the link)
cap_dirs() {
  mkdir -p "$CAP" "$CR/state"
  for f in enrich.log worker.log fulfilled.txt state; do
    [ -e "$CAP/$f" ] || [ -L "$CAP/$f" ] || ln -s "$CR/$f" "$CAP/$f"
  done
}

cap_sql() { psql -d shop -v ON_ERROR_STOP=1 -Atq -c "$1" 2>/dev/null; }
# cap_end TOPIC: the end offsets of every partition of TOPIC, added up
cap_end() { $K/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$1" 2>/dev/null | awk -F: '{s += $3} END {print s + 0}'; }
# cap_wait_eq COMMAND VALUE: until COMMAND prints VALUE
cap_wait_eq() {
  n=0
  until [ "$(eval "$1" 2>/dev/null)" = "$2" ] || [ $n -ge 90 ]; do n=$((n+1)); sleep 1; done
}
# cap_wait_offset TOPIC N: until TOPIC's end offsets add up to N or more
cap_wait_offset() {
  n=0
  until [ "$(cap_end "$1")" -ge "$2" ] || [ $n -ge 90 ]; do n=$((n+1)); sleep 1; done
}
# cap_wait_log FILE TEXT: until FILE has a line with TEXT
cap_wait_log() {
  n=0
  until grep -q "$2" "$1" 2>/dev/null || [ $n -ge 90 ]; do n=$((n+1)); sleep 1; done
}
cap_wait_running() {
  n=0
  until [ "$(curl -s "http://localhost:8083/connectors/$1/status" 2>/dev/null | jq -r '[.connector.state] + [.tasks[].state] | unique | join(",")' 2>/dev/null)" = RUNNING ] || [ $n -ge 90 ]; do
    n=$((n+1)); sleep 1
  done
}
cap_topic() {
  t=$1; p=$2; shift 2
  $K/kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic "$t" --partitions "$p" "$@" >/dev/null 2>&1
  cap_wait_eq "$K/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic $t | grep -c ." "$p"
}
# the pattern has [o] so that pgrep and pkill do not match the text of the script that runs them
cap_running() { pgrep -f "capstone/[o]ut $1" >/dev/null 2>&1; }
cap_stop() {
  pkill -f "capstone/[o]ut $1" 2>/dev/null
  n=0
  while cap_running "$1" && [ $n -lt 60 ]; do n=$((n+1)); sleep 1; done
  pkill -9 -f "capstone/[o]ut $1" 2>/dev/null
  return 0
}
# cap_start CLASS HEAP CLASSPATH LOG: start CLASS unless it already runs and has its log; a program
# left over from an earlier lesson has no log any more, and is replaced
cap_start() {
  cap_dirs
  if cap_running "$1" && [ -f "$4" ]; then return 0; fi
  cap_stop "$1"
  # started from a subshell, so it is no job of the calling shell, which then reports nothing when it ends
  ( nohup java "$2" -cp "$3" "$1" >>"$4" 2>&1 </dev/null & )
}
cap_pgjar() { ls /opt/kafka-plugins/debezium-connector-postgres/postgresql-*.jar 2>/dev/null | head -n 1; }
cap_enriched() { kcat -b localhost:9092 -C -t orders.enriched -e -q -f '%s\n' 2>/dev/null | sort; }

cap_model() {
  cap_dirs
  psql -d shop -q -v ON_ERROR_STOP=1 >/dev/null 2>&1 <<'SQL'
create table if not exists customers (id int primary key, name text not null, tier text not null);
create table if not exists orders (id int primary key, customer_id int not null, item text not null, qty int not null, price_cents int not null);
create table if not exists fulfilments (order_id int primary key, customer_id int not null, tier text not null, total_cents bigint not null, attempt int not null);
insert into customers values (1, 'Ada', 'gold'), (2, 'Grace', 'standard'), (3, 'Linus', 'standard') on conflict (id) do nothing;
SQL
  cap_topic shop.public.customers 1 --config cleanup.policy=compact
  cap_topic shop.public.orders 1
  cap_topic shop.public.fulfilments 1
  cap_topic orders.enriched 3
  cap_topic dlq.orders 1 --config errors.deadletterqueue.group.enable=true
}

cap_connect() {
  curl -fs -o /dev/null http://localhost:8083/connectors && return 0
  klab connect distributed >/dev/null 2>&1
  cap_wait_eq 'curl -s -o /dev/null -w "%{http_code}" http://localhost:8083/connectors' 200
}

cap_cdc() {
  [ -f "$CAP/capstone-cdc.json" ] || cat > "$CAP/capstone-cdc.json" <<'JSON'
@include capstone-cdc.json
JSON
  curl -fs -o /dev/null http://localhost:8083/connectors/capstone-cdc ||
    curl -s -o /dev/null -X PUT -H 'Content-Type: application/json' http://localhost:8083/connectors/capstone-cdc/config --data @$CAP/capstone-cdc.json
  cap_wait_running capstone-cdc
  cap_wait_offset shop.public.customers 3
}

cap_orders() {
  cap_sql "insert into orders values (1001, 1, 'kettle', 1, 2500), (1002, 2, 'mug', 4, 600), (1003, 3, 'teapot', 1, 1800), (1004, 1, 'mug', 2, 600), (1005, 9, 'kettle', 1, 2500) on conflict (id) do nothing"
  cap_wait_offset shop.public.orders 5
}

cap_build_enrich() {
  mkdir -p "$CAP/out"
  [ -f "$CAP/Enrich.java" ] || cat > "$CAP/Enrich.java" <<'JAVA'
@include Enrich.java
JAVA
  [ -f "$CAP/out/Enrich.class" ] || javac -cp '/opt/kafka/libs/*' -d "$CAP/out" "$CAP/Enrich.java"
}

cap_streams() {
  cap_build_enrich
  cap_start Enrich -Xmx96m "/opt/kafka/libs/*:$CAP/out" "$CAP/enrich.log"
  cap_wait_log "$CAP/enrich.log" 'state RUNNING'
  cap_wait_eq 'cap_enriched | wc -l' "$(cap_sql 'select count(*) from orders')"
}

cap_group() {
  $K/kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name fulfil --alter \
    --add-config share.auto.offset.reset=earliest,share.isolation.level=read_committed,share.delivery.count.limit=3,errors.deadletterqueue.topic.name=dlq.orders,errors.deadletterqueue.copy.record.enable=true >/dev/null 2>&1
}

cap_build_worker() {
  mkdir -p "$CAP/out"
  [ -f "$CAP/Worker.java" ] || cat > "$CAP/Worker.java" <<'JAVA'
@include Worker.java
JAVA
  [ -f "$CAP/out/Worker.class" ] || javac -cp '/opt/kafka/libs/*' -d "$CAP/out" "$CAP/Worker.java"
}

cap_worker() {
  cap_group
  cap_build_worker
  cap_start Worker -Xmx64m "/opt/kafka/libs/*:$(cap_pgjar):$CAP/out" "$CAP/worker.log"
  cap_wait_log "$CAP/worker.log" 'worker started'
  cap_wait_eq "cap_sql 'select count(*) from fulfilments'" "$(cap_sql 'select count(*) from orders where qty > 0')"
}

cap_sink() {
  cap_dirs
  [ -f "$CAP/capstone-sink.json" ] || cat > "$CAP/capstone-sink.json" <<'JSON'
@include capstone-sink.json
JSON
  curl -fs -o /dev/null http://localhost:8083/connectors/capstone-sink ||
    curl -s -o /dev/null -X PUT -H 'Content-Type: application/json' http://localhost:8083/connectors/capstone-sink/config --data @$CAP/capstone-sink.json
  cap_wait_running capstone-sink
  cap_wait_eq "wc -l < $CAP/fulfilled.txt" "$(cap_sql 'select count(*) from fulfilments')"
}

cap_problem_orders() {
  cap_sql "insert into orders values (1006, 2, 'flaky-gadget', 1, 999), (1007, 3, 'kettle', 0, 2500) on conflict (id) do nothing"
  cap_wait_eq "cap_sql 'select count(*) from fulfilments where order_id = 1006'" 1
  cap_wait_offset dlq.orders 1
  cap_wait_eq "wc -l < $CAP/fulfilled.txt" "$(cap_sql 'select count(*) from fulfilments')"
}

cap_upto() {
  cap_model
  [ "$1" = model ] && return 0
  cap_connect
  cap_cdc
  [ "$1" = cdc ] && return 0
  cap_orders
  [ "$1" = orders ] && return 0
  cap_streams
  [ "$1" = streams ] && return 0
  cap_worker
  [ "$1" = worker ] && return 0
  cap_sink
  [ "$1" = sink ] && return 0
  cap_problem_orders
}

cap_status() {
  echo "orders in PostgreSQL      $(cap_sql 'select count(*) from orders')"
  echo "order events in Kafka     $(cap_end shop.public.orders)"
  echo "enriched orders           $(cap_enriched | wc -l)"
  echo "fulfilments in PostgreSQL $(cap_sql 'select count(*) from fulfilments')"
  echo "lines in fulfilled.txt    $(cat $CAP/fulfilled.txt 2>/dev/null | wc -l)"
  echo "dead letters              $(cap_end dlq.orders)"
}
