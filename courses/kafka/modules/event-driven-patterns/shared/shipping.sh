# shipping.sh: the shipping service, one pass. For each PaymentAccepted it has not acted on,
# it takes the order's item from OrderPlaced (the order carries it) and ships it, unless the
# item is out of stock, as lamps are: Shipped or ShipmentFailed goes to shipments, keyed by
# order. A second run adds nothing.
dir=$HOME/lab/saga/work
mkdir -p "$dir"
for t in orders payments shipments; do
  kcat -b localhost:9092 -C -t $t -o beginning -e -q -f '%s\n' 2>/dev/null > "$dir/shipping.$t.jsonl"
done
jq -n -r --slurpfile o "$dir/shipping.orders.jsonl" --slurpfile p "$dir/shipping.payments.jsonl" --slurpfile s "$dir/shipping.shipments.jsonl" '
  ($o | map(select(.type == "OrderPlaced") | {key: .order, value: .}) | from_entries) as $orders
  | ($s | map({key: .order, value: true}) | from_entries) as $done
  | $p[] | select(.type == "PaymentAccepted") | select($done[.order] | not)
  | $orders[.order].sku as $sku
  | if $sku == "lamp" then {type: "ShipmentFailed", order, sku: $sku, reason: "out of stock"}
    else {type: "Shipped", order, sku: $sku, tracking: "trk-\(.order)"} end
  | "\(.order)|\(tojson)"' > "$dir/shipping.out"
sed 's/^[^|]*|/shipping: /' "$dir/shipping.out"
kcat -b localhost:9092 -P -t shipments -K'|' < "$dir/shipping.out" 2>/dev/null
