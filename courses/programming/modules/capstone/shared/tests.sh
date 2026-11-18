# tests DIR MIN: runs the package DIR's own tests. Prints ok when at least MIN ran and all of them
# passed; else which failed, how many ran, or the error codes the tests did not build with
tests() {
  [ -e "$1/Cargo.toml" ] || { echo "There is no Cargo.toml in $1"; return 1; }
  t_out=$(cd "$1" && cargo test --offline --no-fail-fast --all-targets --color never 2>&1)
  if ! printf '%s\n' "$t_out" | grep -q '^test result:'; then
    t_codes=$(printf '%s\n' "$t_out" | grep -oE '^error\[E[0-9]+\]' | sed 's/error\[\(.*\)\]/\1/' | sort -u | tr '\n' ' ')
    echo "build failed: ${t_codes:-error}" | sed 's/ $//'
    return 1
  fi
  set -- "$1" "$2" $(printf '%s\n' "$t_out" | awk '/^test result:/ { p += $4; f += $6 } END { print p + 0, f + 0 }')
  if [ "$4" -gt 0 ]; then
    t_names=$(printf '%s\n' "$t_out" | sed -n 's/^test \(.*\) \.\.\. FAILED$/\1/p' | tr '\n' ' ')
    echo "$4 of $(($3 + $4)) tests failed: $t_names" | sed 's/ $//'
    return 1
  fi
  [ "$3" -ge "$2" ] || { echo "$3 tests passed, and the task asks for at least $2"; return 1; }
  echo ok
}

# swapped DIR FILE AFTER NAME: runs the package DIR's own tests on a copy in which the function
# NAME in src/FILE, the first after a line that matches the pattern AFTER (empty: from the top),
# is replaced by standard input. Prints "P passed, F failed", or why the tests could not run.
# A function ends at the first line that is its own indentation and a closing brace. Like sy-test,
# the copy is made by content, so a changed file always gets a new time and is built again
swapped() {
  s_file=$1/src/$2
  [ -f "$s_file" ] || { cat >/dev/null; echo "There is no $s_file"; return 1; }
  s_w=/tmp/sy-swap/$(printf %s "$1" | tr / _)
  mkdir -p "$s_w/target" && rsync -rlpD --checksum --delete --exclude /target --exclude /.git "$1/" "$s_w/copy/" || return 1
  cat > "$s_w/new.rs"
  awk -v after="$3" -v name="$4" '
    FNR == NR { new = new $0 "\n"; next }
    skip { if ($0 == ind "}") skip = 0; next }
    !armed && (after == "" || $0 ~ after) { armed = 1 }
    armed && !done && $0 ~ "^ *(pub )?fn " name "\\(" {
      match($0, /^ */); ind = substr($0, 1, RLENGTH); printf "%s", new; done = 1
      if ($0 !~ /}$/) skip = 1
      next
    }
    { print }
    END { if (!done) exit 3 }' "$s_w/new.rs" "$s_file" > "$s_w/copy/src/$2" || { echo "There is no function $4 after \"$3\" in $s_file"; return 1; }
  s_out=$(cd "$s_w/copy" && CARGO_TARGET_DIR=$s_w/target cargo test --offline --no-fail-fast --all-targets --color never 2>&1)
  if ! printf '%s\n' "$s_out" | grep -q '^test result:'; then
    s_codes=$(printf '%s\n' "$s_out" | grep -oE '^error\[E[0-9]+\]' | sed 's/error\[\(.*\)\]/\1/' | sort -u | tr '\n' ' ')
    echo "the tests do not build with this version: ${s_codes:-error}" | sed 's/ $//'
    return 1
  fi
  printf '%s\n' "$s_out" | awk '/^test result:/ { p += $4; f += $6 } END { print p + 0 " passed, " f + 0 " failed" }'
}
