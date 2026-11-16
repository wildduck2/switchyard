# sourced by the cy-* graders: finds a project's sources and flags by convention, so a lesson
# writes plain .c files and no build file. A folder's C sources are its own *.c plus src/*.c. Extra
# compiler flags come from an optional one-line `cflags` file, extra linker flags from `ldflags`.
# A project is a library plus a thin main.c; the tests replace main.c with their own main.
CC=${CC:-gcc}
STD=-std=c23
WARN="-Wall -Wextra"

cy_dir() { # cy_dir [dir]: cd into it or fail with the learner's message
  d=${1:-.}
  cd "$d" 2>/dev/null || { echo "There is no folder $d"; exit 1; }
}

cy_sources() { # prints the project's .c files, one per line, main.c last so "all but the last" is easy
  { ls ./*.c 2>/dev/null; [ -d src ] && ls ./src/*.c 2>/dev/null; } | grep -v '/main\.c$' | grep -v '^\./main\.c$'
  { [ -f main.c ] && echo ./main.c; [ -f src/main.c ] && echo ./src/main.c; } 2>/dev/null
}

cy_cflags() { [ -f cflags ] && cat cflags; }
cy_ldflags() { [ -f ldflags ] && cat ldflags; }

cy_have_sources() {
  [ -n "$(cy_sources)" ] || { echo "There are no .c files in $(pwd -P)"; exit 1; }
}
