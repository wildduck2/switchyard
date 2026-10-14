# mg ARGS...: builds ~/lab/minigrep and runs it there with ARGS; when it doesn't build, prints the
# compiler's first errors instead
mg() {
  cd /home/learner/lab/minigrep || return 1
  cargo build -q 2>/dev/null || { cargo build 2>&1 | grep -E -A5 '^error' | head -12; return 1; }
  ./target/debug/minigrep "$@"
}
