# shared/exam.sh: the exam setup (include shared/benchmarking.sh first). exam_prepare NAME copies
# the finished server into exam/NAME, routes the command NAME to extra_cmd, and stubs it in extra.c.

exam_prepare() {
  name="$1"
  X=/home/learner/lab/project-server/exam/$name
  mkdir -p "$X"
  if [ ! -f "$X/commands.c" ]; then
    prepare_benchmarking
    solve_benchmarking
    cp /home/learner/lab/project-server/server/*.c /home/learner/lab/project-server/server/*.h "$X/"
    w=false
    [ "$name" = append ] && w=true
    sed -i "/^#define OUT/i void extra_cmd(client_ctx *c);" "$X/commands.c"
    sed -i "/^static const entry table\[\] = {/a\\    { \"$name\", extra_cmd, $w }," "$X/commands.c"
    cat > "$X/extra.c" <<'EXTRA_EOF'
#include "server.h"

/* extra.c: the one command this exercise adds. The table in commands.c already routes it here. */
void extra_cmd(client_ctx *c) {
    reply_error(&c->self->out, "ERR this command is not built yet");
}
EXTRA_EOF
  fi
}
