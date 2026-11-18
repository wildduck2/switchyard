# selfcalls FILE NAME: how many times the function NAME calls itself in its own body, from its fn line
# to the next line that starts with a closing brace, with text in quotes and comments left out
selfcalls() {
  awk -v name="$2" '
    $0 ~ "^(pub )?fn " name "[(<]" { inside = 1; next }
    inside && /^}/ { inside = 0 }
    inside { line = $0; gsub(/"[^"]*"/, "", line); sub(/\/\/.*/, "", line); n += gsub("(^|[^A-Za-z0-9_])" name "[(]", "", line) }
    END { print n + 0 }' "$1"
}

# loops FILE: how many lines of FILE use for, while or loop, with text in quotes and comments left out
loops() {
  sed -e 's/"[^"]*"//g' -e 's://.*$::' "$1" | grep -c -w -E 'for|while|loop'
}

# chains FILE: how many lines of FILE call an iterator method that loops for you, such as iter,
# filter, count or any, with text in quotes and comments left out; max and min are not counted, since
# `a.max(b)` on two numbers is a fair way to finish a recursive case
chains() {
  sed -e 's/"[^"]*"//g' -e 's://.*$::' "$1" | grep -c -E '\.(iter|into_iter|map|filter|count|sum|fold|all|any|find|position|contains)\('
}
