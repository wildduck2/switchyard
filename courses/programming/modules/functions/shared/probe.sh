# probe DIR: runs the tests on standard input against the functions in DIR's src/main.rs. They go in a
# module at the end of a copy of the file, so they can call its functions and the learner's folder is
# never written to. Prints ok, or the tests that failed with their messages, or why it could not build
probe() {
  [ -f "$1/src/main.rs" ] || { echo "There is no $1/src/main.rs"; return 1; }
  w=/tmp/sy-probe/$(printf %s "$1" | tr / _)
  rm -rf "$w/copy" && mkdir -p "$w/copy/src" "$w/target" && cp "$1/Cargo.toml" "$w/copy/" || return 1
  { cat "$1/src/main.rs"; printf '\n#[cfg(test)]\nmod zz_grade {\n    use super::*;\n'; cat; printf '}\n'; } > "$w/copy/src/main.rs"
  out=$(cd "$w/copy" && CARGO_TARGET_DIR=$w/target cargo test --offline --quiet --color never \
    --message-format short 2>&1) && { echo ok; return 0; }
  fails=$(printf '%s\n' "$out" | awk '/^---- /{p=1} /^failures:$/{n++; if(n==2)exit} p')
  if [ -n "$fails" ]; then printf '%s\n' "$fails" | grep -v '^note: run with' | head -40; return 1; fi
  codes=$(printf '%s\n' "$out" | grep -oE 'error\[E[0-9]+\]' | sed 's/error\[\(.*\)\]/\1/' | sort -u | tr '\n' ' ')
  echo "build failed: ${codes:-error}" | sed 's/ $//'
  return 1
}
