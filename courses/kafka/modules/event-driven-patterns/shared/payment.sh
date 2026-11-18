# payment.sh: the payment service, one pass. It reads orders, payments and shipments and
# acts on what it has not acted on yet:
#   - each OrderPlaced without a payment decision: PaymentAccepted if the amount is at most
#     500, PaymentDeclined if it is more;
#   - each ShipmentFailed for an accepted payment that is not refunded yet: PaymentRefunded,
#     the compensation.
# Its events go to payments, keyed by order. A second run adds nothing.
dir=$HOME/lab/saga/work
mkdir -p "$dir"
for t in orders payments shipments; do
  kcat -b localhost:9092 -C -t $t -o beginning -e -q -f '%s\n' 2>/dev/null > "$dir/payment.$t.jsonl"
done
jq -n -r --slurpfile o "$dir/payment.orders.jsonl" --slurpfile p "$dir/payment.payments.jsonl" --slurpfile s "$dir/payment.shipments.jsonl" '
  ($p | map({key: "\(.order) \(.type)", value: .}) | from_entries) as $done
  | ( $o | map(select(.type == "OrderPlaced")) | unique_by(.order) | .[]
      | select(($done["\(.order) PaymentAccepted"] or $done["\(.order) PaymentDeclined"]) | not)
      | if .amount <= 500 then {type: "PaymentAccepted", order, amount}
        else {type: "PaymentDeclined", order, amount, reason: "over the limit of 500"} end ),
    ( $s[] | select(.type == "ShipmentFailed")
      | select($done["\(.order) PaymentAccepted"] and ($done["\(.order) PaymentRefunded"] | not))
      | {type: "PaymentRefunded", order, amount: $done["\(.order) PaymentAccepted"].amount} )
  | "\(.order)|\(tojson)"' > "$dir/payment.out"
sed 's/^[^|]*|/payment: /' "$dir/payment.out"
kcat -b localhost:9092 -P -t payments -K'|' < "$dir/payment.out" 2>/dev/null
