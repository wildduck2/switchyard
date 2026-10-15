# tint_copy: copies ~/lab/tint, without its target, to /var/tmp/tint-probe/tint and goes there, with
# T the target directory checks build into. Prints why and returns 1 when there's no ~/lab/tint
tint_copy() {
  [ -f /home/learner/lab/tint/Cargo.toml ] || { echo "there is no ~/lab/tint/Cargo.toml"; return 1; }
  T=/var/tmp/tint-target
  rm -rf /var/tmp/tint-probe && mkdir -p /var/tmp/tint-probe
  rsync -a --exclude target --exclude .git /home/learner/lab/tint/ /var/tmp/tint-probe/tint/
  cd /var/tmp/tint-probe/tint
}
# tint_client [FEATURE [DEPENDENCY]] < program: builds the program on stdin against a copy of
# ~/lab/tint, with FEATURE of tint turned on and DEPENDENCY, a line like 'serde_json = "1"', in its
# own dependencies, and runs it. When it doesn't build, prints the first error instead
tint_client() {
  tint_copy || return 1
  mkdir -p /var/tmp/tint-probe/client/src && cat > /var/tmp/tint-probe/client/src/main.rs
  printf '[package]\nname = "client"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\ntint = { path = "../tint", features = [%s] }\n%s\n' "${1:+\"$1\"}" "$2" > /var/tmp/tint-probe/client/Cargo.toml
  cd /var/tmp/tint-probe/client
  log=$(cargo build --offline -q --target-dir $T 2>&1) || { printf '%s\n' "$log" | grep -m 1 -E '^error'; return 1; }
  $T/debug/client
}
