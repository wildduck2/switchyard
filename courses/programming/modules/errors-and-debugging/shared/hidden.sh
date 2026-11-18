# hidden DIR: runs the tests on standard input against the functions in DIR/src/main.rs, by
# compiling a copy of that file with the tests added, so a program that only prints the right
# lines for the inputs in main does not pass. Prints ok, or the tests that failed
hidden() {
  [ -e "$1/src/main.rs" ] || { echo "There is no $1/src/main.rs"; return 1; }
  t=$(mktemp -d)
  cp "$1/src/main.rs" "$t/main.rs"
  cat >> "$t/main.rs"
  if ! rustc --edition 2024 --test -o "$t/tests" "$t/main.rs" 2>"$t/err"; then
    echo "the tests could not be built: $(grep -m 1 '^error' "$t/err")"
    rm -rf "$t"
    return 1
  fi
  if out=$("$t/tests" -q 2>&1); then
    echo ok
  else
    printf '%s\n' "$out" | awk '/^---- /{p=1} /^failures:$/{n++; if(n==2)exit} p' | grep -v -e '^note:' -e '^$' | head -20
  fi
  rm -rf "$t"
}
