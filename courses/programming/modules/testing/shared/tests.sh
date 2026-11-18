# tests DIR MIN: runs DIR's own tests with cargo test. Prints ok when at least MIN ran and all of them
# passed; else how many passed, which failed, or the error codes the tests did not build with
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
    t_names=$(printf '%s\n' "$t_out" | awk '/^running / { n = 0 } /^failures:$/ { n++; next } /^test result:/ { n = 0 } n == 2 && /^    [^ ]/ { printf " %s", $1 }')
    echo "$4 of $(($3 + $4)) tests failed:$t_names"
    return 1
  fi
  [ "$3" -ge "$2" ] || { echo "$3 tests passed, and the task asks for at least $2"; return 1; }
  echo ok
}

# caught DIR FN: runs DIR's tests on a copy in which the function FN is swapped for the one on
# standard input, a version with a bug. Prints caught when a test fails, missed when they all pass
caught() {
  c_file=$(grep -l -E "^ *(pub )?fn $2\(" "$1/src/main.rs" "$1/src/lib.rs" 2>/dev/null | head -n 1)
  [ -n "$c_file" ] || { cat >/dev/null; echo "There is no function $2 in $1/src"; return 1; }
  c_w=/tmp/sy-caught/$(printf %s "$1" | tr / _)
  rm -rf "$c_w/copy" && mkdir -p "$c_w/copy" "$c_w/target" && cp -r "$1/Cargo.toml" "$1/src" "$c_w/copy/" || return 1
  cat > "$c_w/bug.rs"
  # the function ends at the first line that is its own indentation and a closing brace
  awk -v name="$2" '
    FNR == NR { bug = bug $0 "\n"; next }
    skip { if ($0 == ind "}") skip = 0; next }
    $0 ~ "^ *(pub )?fn " name "\\(" {
      match($0, /^ */); ind = substr($0, 1, RLENGTH); printf "%s", bug
      if ($0 !~ /}$/) skip = 1
      next
    }
    { print }' "$c_w/bug.rs" "$c_file" > "$c_w/copy/src/${c_file##*/}"
  c_out=$(cd "$c_w/copy" && CARGO_TARGET_DIR=$c_w/target cargo test --offline --no-fail-fast --all-targets --color never 2>&1)
  if ! printf '%s\n' "$c_out" | grep -q '^test result:'; then
    c_codes=$(printf '%s\n' "$c_out" | grep -oE '^error\[E[0-9]+\]' | sed 's/error\[\(.*\)\]/\1/' | sort -u | tr '\n' ' ')
    echo "the tests do not build against this version: ${c_codes:-error}" | sed 's/ $//'
    return 1
  fi
  set -- $(printf '%s\n' "$c_out" | awk '/^test result:/ { p += $4; f += $6 } END { print p + 0, f + 0 }')
  if [ "$2" -gt 0 ]; then echo caught; return 0; fi
  if [ "$1" -eq 0 ]; then echo "missed: no tests ran"; else echo "missed: all $1 tests still pass"; fi
  return 1
}

# hidden DIR: runs the tests on standard input against the functions in DIR's src/main.rs, in a module
# at the end of a copy of it, so the learner's folder is never written to and only these tests run.
# Prints ok, or the tests that failed with their messages, or why they could not build
hidden() {
  [ -f "$1/src/main.rs" ] || { cat >/dev/null; echo "There is no $1/src/main.rs"; return 1; }
  h_w=/tmp/sy-hidden/$(printf %s "$1" | tr / _)
  rm -rf "$h_w/copy" && mkdir -p "$h_w/copy/src" "$h_w/target" && cp "$1/Cargo.toml" "$h_w/copy/" || return 1
  { cat "$1/src/main.rs"; printf '\n#[cfg(test)]\nmod zz_grade {\n    #[allow(unused_imports)]\n    use super::*;\n'; cat; printf '}\n'; } > "$h_w/copy/src/main.rs"
  h_out=$(cd "$h_w/copy" && CARGO_TARGET_DIR=$h_w/target cargo test --offline --quiet --color never \
    --message-format short -- zz_grade:: 2>&1) && { echo ok; return 0; }
  h_fails=$(printf '%s\n' "$h_out" | awk '/^---- /{p=1} /^failures:$/{n++; if(n==2)exit} p')
  if [ -n "$h_fails" ]; then printf '%s\n' "$h_fails" | grep -v -e '^note: run with' -e '^$' | head -30; return 1; fi
  h_codes=$(printf '%s\n' "$h_out" | grep -oE 'error\[E[0-9]+\]' | sed 's/error\[\(.*\)\]/\1/' | sort -u | tr '\n' ' ')
  echo "build failed: ${h_codes:-error}" | sed 's/ $//'
  return 1
}
