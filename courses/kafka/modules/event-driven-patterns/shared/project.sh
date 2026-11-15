# project.sh: a read side, one pass. It applies the account-events from the offset saved in
# projector.json to the balances saved there, writes the new balance of every account that
# changed to the compacted topic account-balances, then saves the balances and the next
# offset, in one rename. A crash before the rename writes the same balances again next
# time, which is harmless: a balance is a set, not an add.
dir=$HOME/lab/cqrs
st=$dir/projector.json
mkdir -p "$dir/work"
[ -f "$st" ] || echo '{"next":0,"bal":{}}' > "$st"
next=$(jq .next "$st")
kcat -b localhost:9092 -C -t account-events -p 0 -o "$next" -e -q -f '{"offset":%o,"event":%s}\n' 2>/dev/null > "$dir/work/batch.jsonl"
jq -n -c --slurpfile s "$st" --slurpfile batch "$dir/work/batch.jsonl" '
  reduce $batch[] as $r ($s[0] + {changed: []};
    .next = $r.offset + 1
    | $r.event as $e
    | if $e.type == "MoneyDeposited" then
        .bal[$e.account] = (.bal[$e.account] // 0) + $e.amount | .changed += [$e.account]
      elif $e.type == "MoneyWithdrawn" then
        .bal[$e.account] = (.bal[$e.account] // 0) - $e.amount | .changed += [$e.account]
      else . end)' > "$dir/work/projector.new"
jq -r '. as $s | .changed | unique[] | "\(.)|\({account: ., balance: $s.bal[.]} | tojson)"' "$dir/work/projector.new" |
  kcat -b localhost:9092 -P -t account-balances -K'|' 2>/dev/null
jq -c 'del(.changed)' "$dir/work/projector.new" > "$dir/work/projector.tmp" && mv "$dir/work/projector.tmp" "$st"
echo "projected $(wc -l < "$dir/work/batch.jsonl") events, next offset $(jq .next "$st")"
