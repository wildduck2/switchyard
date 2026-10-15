# sweep_bin: copies ~/lab/sweep, without its target, to /var/tmp/sweep-probe/sweep, goes there and
# builds it, with T the target directory and b the binary. When it doesn't build, prints the first
# error and returns 1
sweep_bin() {
  [ -f /home/learner/lab/sweep/Cargo.toml ] || { echo "there is no ~/lab/sweep/Cargo.toml"; return 1; }
  T=/var/tmp/sweep-target
  cd /var/tmp && rm -rf /var/tmp/sweep-probe && mkdir -p /var/tmp/sweep-probe
  rsync -a --exclude target --exclude .git /home/learner/lab/sweep/ /var/tmp/sweep-probe/sweep/
  cd /var/tmp/sweep-probe/sweep
  log=$(cargo build --offline -q --target-dir $T 2>&1) || { printf '%s\n' "$log" | grep -m 1 -E '^error'; return 1; }
  b=$T/debug/sweep
}
# flat: what's on stdin without its spaces, newlines and trailing commas, so a field of sweep's
# {:#?} output reads as one word, like smaller_than:Some(5242880)
flat() { tr -d ' \n' | sed 's/,\([])}]\)/\1/g'; }
