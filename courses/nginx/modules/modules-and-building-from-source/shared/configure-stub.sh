# args SCRIPT: run SCRIPT with bash in a scratch folder whose ./configure only prints its
# arguments, one per line, so a configure line can be checked without a source tree or a compiler
args() {
  d=$(mktemp -d)
  printf '#!/bin/sh\nfor a in "$@"; do echo "$a"; done\n' > "$d/configure"
  chmod +x "$d/configure"
  (cd "$d" && bash "$1") 2>&1
  rm -rf "$d"
}
