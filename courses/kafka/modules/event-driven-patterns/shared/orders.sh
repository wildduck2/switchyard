# orders.sh: the order service's part of the saga, one pass. It closes each open order once:
# OrderConfirmed when its shipment went out, OrderCancelled when its payment was declined or
# refunded. These go to orders, keyed by order. A second run adds nothing.
dir=$HOME/lab/saga/work
mkdir -p "$dir"
for t in orders payments shipments; do
  kcat -b localhost:9092 -C -t $t -o beginning -e -q -f '%s\n' 2>/dev/null > "$dir/orders.$t.jsonl"
done
jq -n -r --slurpfile o "$dir/orders.orders.jsonl" --slurpfile p "$dir/orders.payments.jsonl" --slurpfile s "$dir/orders.shipments.jsonl" '
  ($o | map(select(.type == "OrderConfirmed" or .type == "OrderCancelled") | {key: .order, value: true}) | from_entries) as $closed
  | [ ($s[] | select(.type == "Shipped") | {type: "OrderConfirmed", order}),
      ($p[] | select(.type == "PaymentDeclined" or .type == "PaymentRefunded") | {type: "OrderCancelled", order, reason: .type}) ]
  | unique_by(.order) | .[]
  | select($closed[.order] | not)
  | "\(.order)|\(tojson)"' > "$dir/orders.out"
sed 's/^[^|]*|/orders: /' "$dir/orders.out"
kcat -b localhost:9092 -P -t orders -K'|' < "$dir/orders.out" 2>/dev/null
