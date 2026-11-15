# handler.sh: the write side, one pass. It folds account-events into the balances and the
# ids of the commands already decided, then decides every command in account-commands that
# has not been decided yet: a Deposit always succeeds; a Withdraw succeeds only if the
# balance covers it, and is rejected otherwise. Each decision is appended to account-events,
# keyed by account, with the id of the command that caused it. A second run decides nothing
# twice.
dir=$HOME/lab/cqrs
mkdir -p "$dir/work"
read_topic() {
  kcat -b localhost:9092 -C -t "$1" -o beginning -e -q -f '%s\n' 2>/dev/null
}
read_topic account-events > "$dir/work/events.jsonl"
read_topic account-commands > "$dir/work/commands.jsonl"
jq -n -r --slurpfile ev "$dir/work/events.jsonl" --slurpfile cmd "$dir/work/commands.jsonl" '
  def apply($e):
    if $e.type == "MoneyDeposited" then .bal[$e.account] = (.bal[$e.account] // 0) + $e.amount
    elif $e.type == "MoneyWithdrawn" then .bal[$e.account] = (.bal[$e.account] // 0) - $e.amount
    else . end
    | if $e.command then .done[$e.command] = true else . end;
  reduce $ev[] as $e ({bal: {}, done: {}, out: []}; apply($e))
  | reduce $cmd[] as $c (.;
      if .done[$c.id] then .
      else
        (if $c.type == "Deposit" then
           {type: "MoneyDeposited", account: $c.account, amount: $c.amount, command: $c.id}
         elif (.bal[$c.account] // 0) >= $c.amount then
           {type: "MoneyWithdrawn", account: $c.account, amount: $c.amount, command: $c.id}
         else
           {type: "WithdrawalRejected", account: $c.account, amount: $c.amount, command: $c.id, reason: "insufficient funds"}
         end) as $e
        | apply($e) | .out += [$e]
      end)
  | .out[] | "\(.account)|\(tojson)"' > "$dir/work/decided.txt"
sed 's/^[^|]*|/decided: /' "$dir/work/decided.txt"
kcat -b localhost:9092 -P -t account-events -K'|' < "$dir/work/decided.txt" 2>/dev/null
