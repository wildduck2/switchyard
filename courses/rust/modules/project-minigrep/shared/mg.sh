# mg ARGS...: builds ~/lab/minigrep and runs it there with ARGS; when it doesn't build, prints the
# compiler's first errors instead
mg() {
  cd /home/learner/lab/minigrep || return 1
  cargo build -q 2>/dev/null || { cargo build 2>&1 | grep -E -A5 '^error' | head -12; return 1; }
  ./target/debug/minigrep "$@"
}
# mgunit < tests.rs: adds the tests on standard input to the end of src/main.rs in a copy of
# ~/lab/minigrep, so the learner's folder is never written to, and runs them. Prints ok, or the
# tests that failed with their messages, or the build's errors. The copy's files get the time they
# are copied (tar -m): with the learner's times, a file older than the last build of the copy
# would not be rebuilt
mgunit() {
  w=/var/cache/sy-grade/minigrep-unit
  [ -f /home/learner/lab/minigrep/Cargo.toml ] || { echo "There is no ~/lab/minigrep/Cargo.toml"; return 1; }
  rm -rf $w/copy && mkdir -p $w/copy $w/target || return 1
  (cd /home/learner/lab/minigrep && tar cf - --exclude=./target --exclude=./.git .) | (cd $w/copy && tar xmf -)
  cat >> $w/copy/src/main.rs
  out=$(cd $w/copy && CARGO_TARGET_DIR=$w/target cargo test --offline -q --color never --message-format short --bin minigrep zz_grade 2>&1)
  if [ $? -eq 0 ]; then echo ok; return 0; fi
  fails=$(printf '%s\n' "$out" | awk '/^---- /{p=1} /^failures:$/{n++; if(n==2)exit} p')
  if [ -n "$fails" ]; then printf '%s\n' "$fails" | head -20; else printf '%s\n' "$out" | grep -E '^error|: error' | head -10; fi
  return 1
}
# mgmutants FN < bugs: plants each bug in a copy of ~/lab/minigrep and runs the library's tests on
# it. A bug is a line "#### what it does" and a whole function that replaces pub fn FN in
# src/lib.rs, from its first line to the first line that is "}". Prints ok when the tests pass on
# the code and fail on every bug, else what they missed
mgmutants() {
  w=/var/cache/sy-grade/minigrep-mutants
  [ -f /home/learner/lab/minigrep/Cargo.toml ] || { echo "There is no ~/lab/minigrep/Cargo.toml"; return 1; }
  grep -q "^pub fn $1[<(]" /home/learner/lab/minigrep/src/lib.rs 2>/dev/null || { echo "There is no pub fn $1 in src/lib.rs"; return 1; }
  rm -rf $w/copy $w/bugs && mkdir -p $w/copy $w/target $w/bugs || return 1
  (cd /home/learner/lab/minigrep && tar cf - --exclude=./target --exclude=./.git .) | (cd $w/copy && tar xmf -)
  cp $w/copy/src/lib.rs $w/lib.rs
  awk -v d=$w/bugs '/^#### /{n++; print substr($0, 6) > (d "/" n ".what"); next} n {print > (d "/" n ".rs")}'
  (cd $w/copy && CARGO_TARGET_DIR=$w/target cargo test --offline -q --lib >/dev/null 2>&1) || { echo "The tests fail on the code as it is"; return 1; }
  missed=0
  for f in $w/bugs/*.what; do
    awk -v fn="$1" -v bug="${f%.what}.rs" '
      !done && $0 ~ "^pub fn " fn "[<(]" {skip = 1; while ((getline l < bug) > 0) print l; next}
      skip && /^}/ {skip = 0; done = 1; next}
      !skip {print}' $w/lib.rs > $w/copy/src/lib.rs
    if (cd $w/copy && CARGO_TARGET_DIR=$w/target cargo test --offline -q --lib >/dev/null 2>&1); then
      echo "The tests pass when $(cat $f)"; missed=1
    fi
  done
  [ $missed = 0 ] && echo ok
}
