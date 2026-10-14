# expkg DIR: gives DIR the Cargo.toml of a package named after the folder, unless it has one
expkg() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src" && printf '[package]\nname = "%s"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' "${1##*/}" > "$1/Cargo.toml"
}
# exmutants DIR FN < bugs: plants each bug in a copy of the package in DIR and runs its library's
# tests on it. A bug is a line "#### what it does" and a whole function that replaces pub fn FN in
# src/lib.rs, from its first line to the first line that is "}". Prints ok when the tests pass on
# the code and fail on every bug, else what they missed
exmutants() {
  w=/var/cache/sy-grade/exam-mutants
  [ -f "$1/Cargo.toml" ] || { echo "There is no $1/Cargo.toml"; return 1; }
  grep -q "^pub fn $2[<(]" "$1/src/lib.rs" 2>/dev/null || { echo "There is no pub fn $2 in src/lib.rs"; return 1; }
  rm -rf $w/copy $w/bugs && mkdir -p $w/copy $w/target $w/bugs || return 1
  (cd "$1" && tar cf - --exclude=./target --exclude=./.git .) | (cd $w/copy && tar xmf -)
  cp $w/copy/src/lib.rs $w/lib.rs
  awk -v d=$w/bugs '/^#### /{n++; print substr($0, 6) > (d "/" n ".what"); next} n {print > (d "/" n ".rs")}'
  (cd $w/copy && CARGO_TARGET_DIR=$w/target cargo test --offline -q --lib >/dev/null 2>&1) || { echo "The tests fail on the code as it is"; return 1; }
  missed=0
  for f in $w/bugs/*.what; do
    awk -v fn="$2" -v bug="${f%.what}.rs" '
      !done && $0 ~ "^pub fn " fn "[<(]" {skip = 1; while ((getline l < bug) > 0) print l; next}
      skip && /^}/ {skip = 0; done = 1; next}
      !skip {print}' $w/lib.rs > $w/copy/src/lib.rs
    if (cd $w/copy && CARGO_TARGET_DIR=$w/target cargo test --offline -q --lib >/dev/null 2>&1); then
      echo "The tests pass when $(cat $f)"; missed=1
    fi
  done
  [ $missed = 0 ] && echo ok
}
