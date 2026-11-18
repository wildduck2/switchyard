# balance.sh ACCOUNT: the query side. It answers from the read model, the compacted topic
# account-balances, never from the events: the last balance written for ACCOUNT, or
# "unknown" if the read side has none yet.
kcat -b localhost:9092 -C -t account-balances -o beginning -e -q -f '%s\n' 2>/dev/null |
  jq -s -r --arg a "$1" '"\($a) " + (map(select(.account == $a)) | last | .balance // "unknown" | tostring)'
