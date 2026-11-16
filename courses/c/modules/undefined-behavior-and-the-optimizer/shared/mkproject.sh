# mkproject <name> <header-decl> <stub-body>: lay down a lab project skeleton once.
# Writes <name>.h, a thin main.c and a <name>.c stub, and never overwrites a file the
# learner has already edited, so a second run changes nothing.
mkproject() {
    dir="/home/learner/lab/undefined-behavior-and-the-optimizer/$1"
    mkdir -p "$dir"
    [ -f "$dir/$1.h" ] || printf '%s\n' "$2" > "$dir/$1.h"
    [ -f "$dir/main.c" ] || printf '#include "%s.h"\nint main(void){return 0;}\n' "$1" > "$dir/main.c"
    [ -f "$dir/$1.c" ] || printf '#include "%s.h"\n%s\n' "$1" "$3" > "$dir/$1.c"
}
