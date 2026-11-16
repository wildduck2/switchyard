# bt WHAT DIR ARGS...: builds the package DIR, then runs its program with ARGS in an empty folder,
# where standard input, when there is any, is first written to budget.txt. WHAT is what to print:
# out, the program's standard output; err, its standard error, then "exit" and its exit code; or
# file, budget.txt as the program left it, or "no budget.txt"
bt() {
  b_what=$1
  b_dir=$2
  shift 2
  [ -e "$b_dir/Cargo.toml" ] || { cat >/dev/null; echo "There is no Cargo.toml in $b_dir"; return 1; }
  (cd "$b_dir" && cargo build --offline -q 2>/dev/null) || { cat >/dev/null; echo "build failed: $(sy-build "$b_dir")"; return 1; }
  b_name=$(sed -n 's/^name *= *"\(.*\)"/\1/p' "$b_dir/Cargo.toml" | head -n 1)
  b_w=$(mktemp -d)
  cat > "$b_w/budget.txt"
  [ -s "$b_w/budget.txt" ] || rm "$b_w/budget.txt"
  (cd "$b_w" && "$b_dir/target/debug/$b_name" "$@" > "$b_w/.out" 2> "$b_w/.err")
  b_code=$?
  case $b_what in
    out) cat "$b_w/.out" ;;
    err) cat "$b_w/.err"; echo "exit $b_code" ;;
    file) if [ -e "$b_w/budget.txt" ]; then cat "$b_w/budget.txt"; else echo "no budget.txt"; fi ;;
  esac
  rm -rf "$b_w"
}
