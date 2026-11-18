# put FILE: writes standard input to FILE unless it already exists (the learner's work is kept)
put() {
  mkdir -p "${1%/*}"
  if [ -e "$1" ]; then cat >/dev/null; else cat > "$1"; fi
}

# prepare_mr: a small Redis-shaped server to read, and an answer sheet to fill in
prepare_mr() {
  d=/home/learner/lab/advanced-c-design/mini-redis
  put "$d/dict.h" <<'X'
#ifndef DICT_H
#define DICT_H

#include <stddef.h>

typedef struct dictEntry {
    char *key;
    char *val;
    struct dictEntry *next;       /* the next entry in the same bucket */
} dictEntry;

typedef struct dict {
    dictEntry **table;            /* an array of bucket heads */
    size_t size;                  /* how many buckets */
    size_t used;                  /* how many entries are stored */
} dict;

dict *dictCreate(void);
dictEntry *dictFind(dict *d, const char *key);
int dictReplace(dict *d, const char *key, const char *val);
int dictDelete(dict *d, const char *key);
void dictRelease(dict *d);

#endif
X
  put "$d/dict.c" <<'X'
#include "dict.h"

#include <stdlib.h>
#include <string.h>

#define DICT_BUCKETS 16

static unsigned long dictHashKey(const char *key) {
    unsigned long h = 5381;
    while (*key) h = h * 33 + (unsigned char)*key++;
    return h;
}

dict *dictCreate(void) {
    dict *d = malloc(sizeof *d);
    d->size = DICT_BUCKETS;
    d->used = 0;
    d->table = calloc(d->size, sizeof *d->table);
    return d;
}

dictEntry *dictFind(dict *d, const char *key) {
    dictEntry *e = d->table[dictHashKey(key) % d->size];
    while (e) {
        if (strcmp(e->key, key) == 0) return e;
        e = e->next;
    }
    return NULL;
}

int dictReplace(dict *d, const char *key, const char *val) {
    dictEntry *e = dictFind(d, key);
    if (e) {
        free(e->val);
        e->val = strdup(val);
        return 0;
    }
    size_t i = dictHashKey(key) % d->size;
    e = malloc(sizeof *e);
    e->key = strdup(key);
    e->val = strdup(val);
    e->next = d->table[i];
    d->table[i] = e;
    d->used++;
    return 1;
}

int dictDelete(dict *d, const char *key) {
    dictEntry **link = &d->table[dictHashKey(key) % d->size];
    while (*link) {
        dictEntry *e = *link;
        if (strcmp(e->key, key) == 0) {
            *link = e->next;
            free(e->key);
            free(e->val);
            free(e);
            d->used--;
            return 1;
        }
        link = &e->next;
    }
    return 0;
}

void dictRelease(dict *d) {
    for (size_t i = 0; i < d->size; i++) {
        dictEntry *e = d->table[i];
        while (e) {
            dictEntry *next = e->next;
            free(e->key);
            free(e->val);
            free(e);
            e = next;
        }
    }
    free(d->table);
    free(d);
}
X
  put "$d/server.h" <<'X'
#ifndef SERVER_H
#define SERVER_H

#include "dict.h"

#define MAX_ARGS 8

typedef struct client {
    int argc;
    char *argv[MAX_ARGS];
    char reply[128];
} client;

typedef void commandProc(client *c);

typedef struct redisCommand {
    const char *name;
    commandProc *proc;
    int arity;                    /* the exact number of words, command name included */
} redisCommand;

extern dict *db;

void addReply(client *c, const char *fmt, ...);

void setCommand(client *c);
void getCommand(client *c);
void delCommand(client *c);
void incrCommand(client *c);

#endif
X
  put "$d/server.c" <<'X'
#include "server.h"

#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>

dict *db;

static const redisCommand commandTable[] = {
    { "set",  setCommand,  3 },
    { "get",  getCommand,  2 },
    { "del",  delCommand,  2 },
    { "incr", incrCommand, 2 },
};

void addReply(client *c, const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(c->reply, sizeof c->reply, fmt, ap);
    va_end(ap);
}

static const redisCommand *lookupCommand(const char *name) {
    for (size_t i = 0; i < sizeof commandTable / sizeof commandTable[0]; i++)
        if (strcasecmp(commandTable[i].name, name) == 0) return &commandTable[i];
    return NULL;
}

static void processCommand(client *c) {
    const redisCommand *cmd = lookupCommand(c->argv[0]);
    if (!cmd) {
        addReply(c, "-ERR unknown command '%s'", c->argv[0]);
    } else if (c->argc != cmd->arity) {
        addReply(c, "-ERR wrong number of arguments for '%s'", cmd->name);
    } else {
        cmd->proc(c);
    }
}

int main(void) {
    char line[256];
    db = dictCreate();
    while (fgets(line, sizeof line, stdin)) {
        client c = { 0 };
        for (char *w = strtok(line, " \n"); w && c.argc < MAX_ARGS; w = strtok(NULL, " \n"))
            c.argv[c.argc++] = w;
        if (c.argc == 0) continue;
        processCommand(&c);
        printf("%s\n", c.reply);
    }
    dictRelease(db);
    return 0;
}
X
  put "$d/t_string.c" <<'X'
#include "server.h"

#include <stdio.h>
#include <stdlib.h>

void setCommand(client *c) {
    dictReplace(db, c->argv[1], c->argv[2]);
    addReply(c, "+OK");
}

void getCommand(client *c) {
    dictEntry *e = dictFind(db, c->argv[1]);
    if (e)
        addReply(c, "$%s", e->val);
    else
        addReply(c, "$-1");
}

void delCommand(client *c) {
    addReply(c, ":%d", dictDelete(db, c->argv[1]));
}

void incrCommand(client *c) {
    dictEntry *e = dictFind(db, c->argv[1]);
    long n = 0;
    if (e) {
        char *end;
        n = strtol(e->val, &end, 10);
        if (*end != '\0') {
            addReply(c, "-ERR value is not an integer");
            return;
        }
    }
    char buf[32];
    snprintf(buf, sizeof buf, "%ld", n + 1);
    dictReplace(db, c->argv[1], buf);
    addReply(c, ":%ld", n + 1);
}
X
  put "$d/script.txt" <<'X'
SET greeting hello
GET greeting
INCR hits
INCR hits
INCR hits
GET missing
DEL greeting
GET greeting
FLY away
GET
X
  put "$d/answers.txt" <<'X'
q1=
q2=
q3=
q4=
q5=
q6=
X
}
