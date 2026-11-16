# cases DIR CASE...: runs DIR's program once per CASE and prints one line per case. A CASE is
# name=value, or several joined by commas; each gives the first "let name = ...;" in a copy of
# src/main.rs that value, so a check can try inputs a program keeps in its code
cases() {
  [ -f "$1/src/main.rs" ] || { echo "There is no $1/src/main.rs"; return 1; }
  c_dir=$1; shift
  c_tmp=$(mktemp -d)
  for c_case in "$@"; do
    cp "$c_dir/src/main.rs" "$c_tmp/main.rs"
    c_rest=$c_case
    while [ -n "$c_rest" ]; do
      c_pair=${c_rest%%,*}
      if [ "$c_pair" = "$c_rest" ]; then c_rest=; else c_rest=${c_rest#*,}; fi
      c_name=${c_pair%%=*} c_val=${c_pair#*=}
      c_re="let +(mut +)?$c_name *(: *[A-Za-z0-9_]+ *)?=[^;]*;"
      if ! grep -q -E "$c_re" "$c_tmp/main.rs"; then
        echo "There is no line \"let $c_name = ...;\" in $c_dir/src/main.rs"; rm -rf "$c_tmp"; return 1
      fi
      sed -i -E "0,/$c_re/s//let \\1$c_name\\2= $c_val;/" "$c_tmp/main.rs"
    done
    c_when="when $(echo "$c_case" | sed 's/=/ is /g; s/,/, /g'):"
    if rustc --edition 2024 -o "$c_tmp/program" "$c_tmp/main.rs" 2>/dev/null; then
      c_out=$(timeout 10 "$c_tmp/program" 2>/dev/null | awk 'NR > 1 { printf " / " } { printf "%s", $0 }')
      echo "$c_when ${c_out:-it prints nothing}"
    else
      echo "$c_when it does not build"
    fi
  done
  rm -rf "$c_tmp"
}
