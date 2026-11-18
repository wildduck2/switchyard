#!/bin/sh
# apply.sh SPEC: make the cluster's topics match SPEC, one topic per line:
#   name  partitions  [configs, comma-separated, no spaces]
# Creates missing topics and sets the listed configs. Never deletes a topic, never removes a
# config, never changes a partition count: those are decisions for a person.
set -u
b=localhost:9092
grep -v '^ *#' "$1" | while read -r name parts configs; do
  [ -n "$name" ] || continue
  kafka-topics.sh --bootstrap-server $b --create --if-not-exists --topic "$name" --partitions "$parts" </dev/null >/dev/null
  have=$(kafka-topics.sh --bootstrap-server $b --describe --topic "$name" </dev/null 2>/dev/null | sed -n 's/.*PartitionCount: \([0-9]*\).*/\1/p')
  if [ "$have" != "$parts" ]; then
    echo "$name: has $have partitions, the spec says $parts; not changed" >&2
  fi
  if [ -n "$configs" ]; then
    kafka-configs.sh --bootstrap-server $b --entity-type topics --entity-name "$name" --alter --add-config "$configs" </dev/null >/dev/null
  fi
  echo "$name ok"
done
