# mg ARGS...: builds ~/lab/minigrep and runs it there with ARGS; when it doesn't build, prints the
# compiler's first errors instead
mg() {
  cd /home/learner/lab/minigrep || return 1
  cargo build -q 2>/dev/null || { cargo build 2>&1 | grep -E -A5 '^error' | head -12; return 1; }
  ./target/debug/minigrep "$@"
}
# mgunit < tests.rs: adds the tests on standard input to the end of src/main.rs in a copy of
# ~/lab/minigrep, so the learner's folder is never written to, and runs them. Prints ok, or the
# tests that failed with their messages, or the build's errors
mgunit() {
  w=/var/cache/sy-grade/minigrep-unit
  [ -f /home/learner/lab/minigrep/Cargo.toml ] || { echo "There is no ~/lab/minigrep/Cargo.toml"; return 1; }
  rm -rf $w/copy && mkdir -p $w/copy $w/target || return 1
  (cd /home/learner/lab/minigrep && tar cf - --exclude=./target --exclude=./.git .) | (cd $w/copy && tar xf -)
  cat >> $w/copy/src/main.rs
  out=$(cd $w/copy && CARGO_TARGET_DIR=$w/target cargo test --offline -q --color never --message-format short --bin minigrep zz_grade 2>&1)
  if [ $? -eq 0 ]; then echo ok; return 0; fi
  fails=$(printf '%s\n' "$out" | awk '/^---- /{p=1} /^failures:$/{n++; if(n==2)exit} p')
  if [ -n "$fails" ]; then printf '%s\n' "$fails" | head -20; else printf '%s\n' "$out" | grep -E '^error|: error' | head -10; fi
  return 1
}
