# place.sh ORDER CUSTOMER AMOUNT SKU: the order service takes an order and publishes
# OrderPlaced to orders, keyed by the order id, carrying what the other services need.
printf '%s|{"type":"OrderPlaced","order":"%s","customer":"%s","amount":%s,"sku":"%s"}\n' "$1" "$1" "$2" "$3" "$4" |
  kcat -b localhost:9092 -P -t orders -K'|' 2>/dev/null
echo "placed $1"
