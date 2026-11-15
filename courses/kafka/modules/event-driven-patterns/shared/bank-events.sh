# The ten events of bank-events, offsets 0 to 9. Final balances: a-1 150, a-2 50, a-3 10.
# After offset 6: a-1 175, a-2 80, a-3 0.
printf '%s\n' \
  'a-1|{"type":"AccountOpened","account":"a-1","owner":"ada"}' \
  'a-1|{"type":"MoneyDeposited","account":"a-1","amount":200}' \
  'a-2|{"type":"AccountOpened","account":"a-2","owner":"grace"}' \
  'a-2|{"type":"MoneyDeposited","account":"a-2","amount":80}' \
  'a-1|{"type":"MoneyWithdrawn","account":"a-1","amount":50}' \
  'a-3|{"type":"AccountOpened","account":"a-3","owner":"linus"}' \
  'a-1|{"type":"MoneyDeposited","account":"a-1","amount":25}' \
  'a-2|{"type":"MoneyWithdrawn","account":"a-2","amount":30}' \
  'a-3|{"type":"MoneyDeposited","account":"a-3","amount":10}' \
  'a-1|{"type":"DepositReversed","account":"a-1","amount":25,"reverses":6}' \
  | kcat -b localhost:9092 -P -t bank-events -K'|' 2>/dev/null
