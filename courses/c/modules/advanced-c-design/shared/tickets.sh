# put FILE: writes standard input to FILE unless it already exists (the learner's work is kept)
put() {
  mkdir -p "${1%/*}"
  if [ -e "$1" ]; then cat >/dev/null; else cat > "$1"; fi
}

# prepare_tickets: an opaque ticket table whose issue and redeem functions are stubs
prepare_tickets() {
  d=/home/learner/lab/advanced-c-design/tickets
  put "$d/tickets.h" <<'H'
#ifndef TICKETS_H
#define TICKETS_H

#include <stdbool.h>
#include <stdint.h>

typedef struct tickets tickets;                    /* opaque */
typedef struct { uint32_t slot, gen; } ticket_id;  /* generation 0 is never valid */

tickets  *tickets_new(void);
void      tickets_free(tickets *t);
ticket_id ticket_issue(tickets *t, int value);     /* {0,0} when the table is full */
bool      ticket_redeem(tickets *t, ticket_id id, int *out);

#endif
H
  put "$d/tickets.c" <<'C'
#include "tickets.h"

#include <stdlib.h>

#define NSLOTS 4

struct tickets {
    struct { int value; uint32_t gen; bool used; } slot[NSLOTS];
};

tickets *tickets_new(void) {
    tickets *t = calloc(1, sizeof *t);
    if (t)
        for (int i = 0; i < NSLOTS; i++) t->slot[i].gen = 1;
    return t;
}

void tickets_free(tickets *t) { free(t); }

/* TODO: take a free slot, store the value, return {slot, its current generation} */
ticket_id ticket_issue(tickets *t, int value) {
    (void)t;
    (void)value;
    return (ticket_id){ 0, 0 };
}

/* TODO: succeed only for a live ticket of the matching generation, then retire it */
bool ticket_redeem(tickets *t, ticket_id id, int *out) {
    (void)t;
    (void)id;
    (void)out;
    return false;
}
C
  put "$d/main.c" <<'C'
#include <stdio.h>
#include "tickets.h"

int main(void) {
    tickets *t = tickets_new();
    ticket_id a = ticket_issue(t, 42);
    int v = 0;
    printf("redeem: %s\n", ticket_redeem(t, a, &v) ? "ok" : "refused");
    printf("again:  %s\n", ticket_redeem(t, a, &v) ? "ok" : "refused");
    tickets_free(t);
    return 0;
}
C
}
