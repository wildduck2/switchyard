# trace.sh ORDER: every event of one order, from the three topics, in the order they were
# written (by record timestamp), each with the topic it is in.
for t in orders payments shipments; do
  kcat -b localhost:9092 -C -t $t -o beginning -e -q -f "%T $t %k %s\n" 2>/dev/null
done | awk -v o="$1" '$3 == o' | sort -s -n -k1,1 | cut -d' ' -f2,4-
