# shared/snapshot.sh: the project-server checkpoint for the 'snapshot' lesson.
# prepare_snapshot writes the whole server as this lesson starts (prior lessons done,
# this lesson's piece stubbed). solve_snapshot writes the files this lesson completes.
# Both write unconditionally, so a setup is a reset and the module verifies in sequence.

prepare_snapshot() {
  mkdir -p /home/learner/lab/project-server/server
  cat > /home/learner/lab/project-server/server/server.h <<'SRV_EOF'
#ifndef SERVER_H
#define SERVER_H

#include <stddef.h>
#include <stdint.h>

/* server.h: the public interface of the Redis-compatible server, built across this project.
 * The parser (resp.c), the keyspace (db.c) and the skip list (skiplist.c) are a library the
 * unit tests link against; main.c is only the epoll loop that drives them on a socket. */

/* ---- a growable byte buffer: client input, reply output, the snapshot writer ---- */
typedef struct {
    char  *data;
    size_t len;
    size_t cap;
} buffer;

bool  buf_reserve(buffer *b, size_t need);
bool  buf_append(buffer *b, const char *p, size_t n);
void  buf_consume(buffer *b, size_t n);   /* drop the first n bytes, keep the rest */
void  buf_free(buffer *b);

/* ---- RESP2: parse one client frame, write replies ---- */
/* A parsed command is an array of bulk strings, each with its own length (binary-safe). */
typedef struct {
    char  **argv;   /* argc owned, NUL-terminated byte strings */
    size_t *argl;   /* the length of each, not counting the NUL */
    int     argc;
} command;

/* Parse one inline or array frame from the front of buf[0..len).
 * Returns the number of bytes consumed and fills *cmd, 0 if the frame is incomplete,
 * or -1 on a protocol error. The caller frees a filled command with command_free. */
long resp_parse(const char *buf, size_t len, command *cmd);
void command_free(command *cmd);

/* Reply writers append RESP2 to a buffer. */
void reply_simple(buffer *b, const char *s);               /* +s\r\n     */
void reply_error(buffer *b, const char *s);                /* -s\r\n     */
void reply_int(buffer *b, long long v);                    /* :v\r\n     */
void reply_bulk(buffer *b, const char *s, size_t n);       /* $n\r\n s \r\n */
void reply_nil(buffer *b);                                 /* $-1\r\n    */
void reply_array(buffer *b, long n);                       /* *n\r\n or *-1\r\n for n<0 */

/* ---- dict: an open-addressing hash from a sized byte key to a value ---- */
/* One table serves the keyspace (value is a robj*), a hash object (value is a sized string),
 * a set (the key is the member), and a sorted set's member->score (value is a double). */
typedef union {
    void  *p;
    double d;
} dictval;

typedef struct {
    char   *key;    /* a private copy of the key bytes, NUL-terminated for convenience */
    size_t  klen;   /* the key length, so keys with an embedded NUL still work */
    dictval val;
    uint8_t state;  /* EMPTY, LIVE or TOMB */
} dictentry;

typedef struct {
    dictentry *tab;
    size_t     cap;    /* a power of two */
    size_t     len;    /* live entries */
    size_t     tombs;  /* deleted slots awaiting reuse */
} dict;

dict    *dict_new(void);
void     dict_free(dict *d, void (*free_val)(dictval));
bool     dict_set(dict *d, const char *key, size_t klen, dictval v);
bool     dict_get(const dict *d, const char *key, size_t klen, dictval *out);
bool     dict_del(dict *d, const char *key, size_t klen, dictval *removed);
size_t   dict_len(const dict *d);
/* Iterate: start cursor at 0; returns true and fills key/klen/val while entries remain. */
bool     dict_next(const dict *d, size_t *cursor, const char **key, size_t *klen, dictval *val);

/* ---- objects held in the keyspace ---- */
typedef enum { OBJ_STRING, OBJ_LIST, OBJ_HASH, OBJ_SET, OBJ_ZSET } objtype;

/* a list node: a sized byte string, doubly linked */
typedef struct litem {
    struct litem *prev, *next;
    size_t len;
    char   buf[];   /* len bytes then a NUL */
} litem;

typedef struct {
    litem *head, *tail;
    size_t len;
} list;

typedef struct zset zset;   /* skip list + member->score dict; defined in db.c */

typedef struct robj {
    objtype type;
    union {
        struct { char *buf; size_t len; } str;   /* OBJ_STRING */
        list *l;                                  /* OBJ_LIST   */
        dict *h;                                  /* OBJ_HASH: field -> sized string (val.p) */
        dict *set;                                /* OBJ_SET: member -> nullptr marker */
        zset *zs;                                 /* OBJ_ZSET   */
    };
} robj;

/* ---- the keyspace: keys to objects, with per-key expiry ---- */
typedef struct {
    dict *keys;      /* key -> robj* */
    dict *expires;   /* key -> expire time in ms since the epoch (val.d), only for keys with a TTL */
} db;

db   *db_new(void);
void  db_free(db *d);
robj *db_lookup(db *d, const char *key, size_t klen);   /* nullptr if absent or expired (lazy) */
void  db_set_obj(db *d, const char *key, size_t klen, robj *o);
bool  db_delete(db *d, const char *key, size_t klen);
void  db_set_expire(db *d, const char *key, size_t klen, long long at_ms);
void  db_clear_expire(db *d, const char *key, size_t klen);     /* PERSIST: drop the TTL, keep the key */
long long db_get_expire(db *d, const char *key, size_t klen);   /* -1 if none */
int   db_active_expire(db *d, long long now_ms, int max_scan);   /* sweep some keys, return how many expired */
long long now_ms(void);

/* object constructors and the universal destructor */
robj *obj_string(const char *s, size_t n);
robj *obj_list(void);
robj *obj_hash(void);
robj *obj_set(void);
robj *obj_zset(void);
void  obj_free(robj *o);

/* list helpers */
litem *litem_new(const char *s, size_t n);
void   list_push_head(list *l, litem *it);
void   list_push_tail(list *l, litem *it);
litem *list_pop_head(list *l);
litem *list_pop_tail(list *l);

/* ---- zset: a skip list ordered by (score, member) with a member->score dict ---- */
#define SKIP_MAXLEVEL 16

typedef struct skipnode {
    char   *member;
    size_t  mlen;
    double  score;
    struct skipnode *backward;
    struct skipnode *level[];   /* forward pointers, one per level */
} skipnode;

typedef struct skiplist {
    skipnode *head;      /* a sentinel with SKIP_MAXLEVEL forward pointers */
    skipnode *tail;
    size_t    len;
    int       level;     /* the highest level in use */
} skiplist;

struct zset {
    skiplist *sl;
    dict     *bymember;   /* member -> score (val.d), so a score lookup is O(1) */
};

skiplist *skiplist_new(void);
void      skiplist_free(skiplist *sl);
/* insert (score, member); the caller guarantees the member is not already present */
skipnode *skiplist_insert(skiplist *sl, double score, const char *member, size_t mlen);
bool      skiplist_delete(skiplist *sl, double score, const char *member, size_t mlen);
/* the 0-based rank of (score, member), or -1 if absent */
long      skiplist_rank(const skiplist *sl, double score, const char *member, size_t mlen);
/* the node at a 0-based rank, or nullptr */
skipnode *skiplist_at(const skiplist *sl, long rank);

/* ---- persistence ---- */
bool db_save_snapshot(db *d, const char *path);   /* serialise the dataset to a file */
bool db_load_snapshot(db *d, const char *path);   /* replace the dataset from a file; false if absent */

/* ---- the append-only file ---- */
typedef struct {
    int   fd;        /* -1 when AOF is off */
    char *path;
} aof;

bool aof_open(aof *a, const char *path);          /* open for append, create if missing */
void aof_close(aof *a);
bool aof_feed(aof *a, command *cmd);              /* append one write command in RESP */
long aof_replay(db *d, const char *path, void (*apply)(db *, command *));   /* returns commands applied, -1 if absent */

/* ---- clients and the event loop ---- */
/* One connection: its fd, the bytes read but not yet parsed, the reply bytes not yet written, and
 * the channels it has subscribed to. The loop owns these; a command reaches them through the hub. */
typedef struct client {
    int    fd;
    buffer in;          /* received, awaiting a complete frame */
    buffer out;         /* replies and pushed messages, awaiting the socket */
    dict  *channels;    /* subscribed channel names (member -> marker); nullptr until SUBSCRIBE */
    bool   want_write;  /* the loop arms EPOLLOUT when out has unsent bytes */
    bool   closing;     /* set on error or QUIT; the loop drops it after flushing */
} client;

/* The registry of live connections, indexed by fd, so PUBLISH can reach every subscriber. */
typedef struct hub {
    client **by_fd;
    int      cap;
} hub;

client *hub_get(hub *h, int fd);
void    hub_put(hub *h, client *c);
void    hub_remove(hub *h, int fd);

/* ---- command dispatch ---- */
/* Everything a command needs: the parsed command, the client it came from (for its reply buffer and
 * subscriptions), the hub (for PUBLISH), the db, and the AOF hook. dirty rises on every change. */
typedef struct {
    command *cmd;
    client  *self;      /* the connection that sent the command; reply goes to self->out */
    hub     *hub;       /* all connections, for delivering published messages */
    db      *d;
    aof     *a;
    long long *dirty;   /* changes since the last save, for SAVE heuristics and tests */
    bool      is_write; /* set by a write command so the loop feeds the AOF */
} client_ctx;

void command_dispatch(client_ctx *c);
bool command_is_write(const char *name, size_t n);   /* for AOF replay and feeding */
const char *server_rdb_path(void);                    /* where SAVE writes; set by main */
void        server_set_rdb_path(const char *p);

#endif
SRV_EOF
  cat > /home/learner/lab/project-server/server/resp.c <<'SRV_EOF'
#define _GNU_SOURCE
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include "server.h"

/* ---- the growable byte buffer ---- */

bool buf_reserve(buffer *b, size_t need) {
    if (b->len + need <= b->cap) return true;
    size_t ncap = b->cap ? b->cap : 64;
    while (b->len + need > ncap) ncap *= 2;
    char *nd = realloc(b->data, ncap);
    if (!nd) return false;
    b->data = nd;
    b->cap = ncap;
    return true;
}

bool buf_append(buffer *b, const char *p, size_t n) {
    if (!buf_reserve(b, n)) return false;
    memcpy(b->data + b->len, p, n);
    b->len += n;
    return true;
}

void buf_consume(buffer *b, size_t n) {
    if (n >= b->len) { b->len = 0; return; }
    memmove(b->data, b->data + n, b->len - n);
    b->len -= n;
}

void buf_free(buffer *b) {
    free(b->data);
    b->data = nullptr;
    b->len = b->cap = 0;
}

/* ---- parsing ----
 * A real client sends an array of bulk strings: *3\r\n$3\r\nSET\r\n$1\r\nk\r\n$1\r\nv\r\n.
 * The interactive redis-cli and tools like redis-benchmark also send inline commands
 * (a bare line of space-separated words), so the parser accepts both. */

/* parse a CRLF-terminated line of digits after a type byte; sets *val and the index past CRLF */
[[maybe_unused]] static long parse_len(const char *buf, size_t len, size_t i, long *val) {
    long n = 0;
    bool neg = false, any = false;
    if (i < len && buf[i] == '-') { neg = true; i++; }
    while (i < len && buf[i] >= '0' && buf[i] <= '9') {
        n = n * 10 + (buf[i] - '0');
        any = true;
        i++;
    }
    if (i + 1 >= len) return 0;            /* need the CRLF */
    if (buf[i] != '\r' || buf[i + 1] != '\n') return -1;
    if (!any) return -1;
    *val = neg ? -n : n;
    return (long)(i + 2);
}

[[maybe_unused]] static long parse_inline(const char *buf, size_t len, command *cmd) {
    size_t eol = 0;
    while (eol < len && buf[eol] != '\n') eol++;
    if (eol == len) return 0;                        /* no newline yet */
    size_t line = eol;
    if (line > 0 && buf[line - 1] == '\r') line--;   /* drop a trailing CR */

    /* split the line on runs of spaces */
    int cap = 8, argc = 0;
    char **argv = malloc((size_t)cap * sizeof *argv);
    size_t *argl = malloc((size_t)cap * sizeof *argl);
    if (!argv || !argl) { free(argv); free(argl); return -1; }
    size_t i = 0;
    while (i < line) {
        while (i < line && buf[i] == ' ') i++;
        if (i >= line) break;
        size_t start = i;
        while (i < line && buf[i] != ' ') i++;
        size_t wlen = i - start;
        if (argc == cap) {
            cap *= 2;
            char **na = realloc(argv, (size_t)cap * sizeof *argv);
            size_t *nl = realloc(argl, (size_t)cap * sizeof *argl);
            if (!na || !nl) { free(na ? na : argv); free(nl ? nl : argl); return -1; }
            argv = na; argl = nl;
        }
        char *w = malloc(wlen + 1);
        if (!w) return -1;
        memcpy(w, buf + start, wlen);
        w[wlen] = '\0';
        argv[argc] = w;
        argl[argc] = wlen;
        argc++;
    }
    cmd->argv = argv;
    cmd->argl = argl;
    cmd->argc = argc;
    return (long)(eol + 1);
}

long resp_parse(const char *buf, size_t len, command *cmd) {
    cmd->argv = nullptr;
    cmd->argl = nullptr;
    cmd->argc = 0;
    if (len == 0) return 0;
    if (buf[0] != '*') return parse_inline(buf, len, cmd);

    long argc = 0;
    long i = parse_len(buf, len, 1, &argc);
    if (i <= 0) return i;                 /* 0 incomplete, -1 malformed */
    if (argc < 0) return -1;
    if (argc == 0) { cmd->argc = 0; return i; }

    char **argv = calloc((size_t)argc, sizeof *argv);
    size_t *argl = calloc((size_t)argc, sizeof *argl);
    if (!argv || !argl) { free(argv); free(argl); return -1; }

    for (long a = 0; a < argc; a++) {
        if ((size_t)i >= len || buf[i] != '$') { goto incomplete_or_bad; }
        long blen = 0;
        long j = parse_len(buf, len, (size_t)i + 1, &blen);
        if (j == 0) goto incomplete;
        if (j < 0 || blen < 0) goto bad;
        if ((size_t)j + (size_t)blen + 2 > len) goto incomplete;   /* body + CRLF */
        if (buf[j + blen] != '\r' || buf[j + blen + 1] != '\n') goto bad;
        char *w = malloc((size_t)blen + 1);
        if (!w) goto bad;
        memcpy(w, buf + j, (size_t)blen);
        w[blen] = '\0';
        argv[a] = w;
        argl[a] = (size_t)blen;
        i = j + blen + 2;
    }
    cmd->argv = argv;
    cmd->argl = argl;
    cmd->argc = (int)argc;
    return i;

incomplete_or_bad:
    if ((size_t)i >= len) goto incomplete;
    goto bad;
incomplete:
    for (long a = 0; a < argc; a++) free(argv[a]);
    free(argv); free(argl);
    return 0;
bad:
    for (long a = 0; a < argc; a++) free(argv[a]);
    free(argv); free(argl);
    return -1;
}

void command_free(command *cmd) {
    if (!cmd->argv) { free(cmd->argl); cmd->argl = nullptr; cmd->argc = 0; return; }
    for (int a = 0; a < cmd->argc; a++) free(cmd->argv[a]);
    free(cmd->argv);
    free(cmd->argl);
    cmd->argv = nullptr;
    cmd->argl = nullptr;
    cmd->argc = 0;
}

/* ---- reply writers ---- */

void reply_simple(buffer *b, const char *s) {
    buf_append(b, "+", 1);
    buf_append(b, s, strlen(s));
    buf_append(b, "\r\n", 2);
}

void reply_error(buffer *b, const char *s) {
    buf_append(b, "-", 1);
    buf_append(b, s, strlen(s));
    buf_append(b, "\r\n", 2);
}

void reply_int(buffer *b, long long v) {
    char tmp[32];
    int n = snprintf(tmp, sizeof tmp, ":%lld\r\n", v);
    buf_append(b, tmp, (size_t)n);
}

void reply_bulk(buffer *b, const char *s, size_t n) {
    char hdr[32];
    int h = snprintf(hdr, sizeof hdr, "$%zu\r\n", n);
    buf_append(b, hdr, (size_t)h);
    buf_append(b, s, n);
    buf_append(b, "\r\n", 2);
}

void reply_nil(buffer *b) {
    buf_append(b, "$-1\r\n", 5);
}

void reply_array(buffer *b, long n) {
    char hdr[32];
    int h = snprintf(hdr, sizeof hdr, "*%ld\r\n", n);
    buf_append(b, hdr, (size_t)h);
}
SRV_EOF
  cat > /home/learner/lab/project-server/server/db.c <<'SRV_EOF'
#define _GNU_SOURCE
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <time.h>
#include "server.h"

/* db.c: the dict (open addressing), the objects a key can hold, the keyspace with lazy and active
 * expiry, and persistence (a forked snapshot's file format and the append-only file). */

enum { SLOT_EMPTY = 0, SLOT_LIVE = 1, SLOT_TOMB = 2 };

static size_t fnv1a(const char *s, size_t n) {
    size_t h = 14695981039346656037u;
    for (size_t i = 0; i < n; i++) {
        h ^= (unsigned char)s[i];
        h *= 1099511628211u;
    }
    return h;
}

dict *dict_new(void) {
    dict *d = malloc(sizeof *d);
    if (!d) return nullptr;
    d->cap = 8;
    d->len = 0;
    d->tombs = 0;
    d->tab = calloc(d->cap, sizeof *d->tab);
    if (!d->tab) { free(d); return nullptr; }
    return d;
}

static bool key_eq(const dictentry *e, const char *key, size_t klen) {
    return e->klen == klen && memcmp(e->key, key, klen) == 0;
}

/* find the slot for key: the live slot holding it, or the first slot to insert into */
static dictentry *dict_slot(const dict *d, const char *key, size_t klen, bool for_insert) {
    size_t mask = d->cap - 1;
    size_t i = fnv1a(key, klen) & mask;
    dictentry *first_tomb = nullptr;
    for (size_t probes = 0; probes < d->cap; probes++) {
        dictentry *e = &d->tab[i];
        if (e->state == SLOT_EMPTY) return (for_insert && first_tomb) ? first_tomb : e;
        if (e->state == SLOT_TOMB) { if (for_insert && !first_tomb) first_tomb = e; }
        else if (key_eq(e, key, klen)) return e;
        i = (i + 1) & mask;
    }
    return first_tomb;   /* table full of tombs: reuse one */
}

static bool dict_grow(dict *d) {
    size_t ncap = d->cap * 2;
    dictentry *nt = calloc(ncap, sizeof *nt);
    if (!nt) return false;
    dict nd = { .tab = nt, .cap = ncap, .len = 0, .tombs = 0 };
    for (size_t i = 0; i < d->cap; i++) {
        dictentry *e = &d->tab[i];
        if (e->state != SLOT_LIVE) continue;
        dictentry *s = dict_slot(&nd, e->key, e->klen, true);
        *s = *e;
        s->state = SLOT_LIVE;
        nd.len++;
    }
    free(d->tab);
    d->tab = nt;
    d->cap = ncap;
    d->tombs = 0;
    return true;
}

bool dict_set(dict *d, const char *key, size_t klen, dictval v) {
    if ((d->len + d->tombs + 1) * 10 >= d->cap * 7 && !dict_grow(d)) return false;
    dictentry *e = dict_slot(d, key, klen, true);
    if (!e) return false;
    if (e->state == SLOT_LIVE) { e->val = v; return true; }   /* update */
    char *k = malloc(klen + 1);
    if (!k) return false;
    memcpy(k, key, klen);
    k[klen] = '\0';
    if (e->state == SLOT_TOMB) d->tombs--;
    e->key = k;
    e->klen = klen;
    e->val = v;
    e->state = SLOT_LIVE;
    d->len++;
    return true;
}

bool dict_get(const dict *d, const char *key, size_t klen, dictval *out) {
    dictentry *e = dict_slot(d, key, klen, false);
    if (!e || e->state != SLOT_LIVE) return false;
    if (out) *out = e->val;
    return true;
}

bool dict_del(dict *d, const char *key, size_t klen, dictval *removed) {
    dictentry *e = dict_slot(d, key, klen, false);
    if (!e || e->state != SLOT_LIVE) return false;
    if (removed) *removed = e->val;
    free(e->key);
    e->key = nullptr;
    e->state = SLOT_TOMB;
    d->len--;
    d->tombs++;
    return true;
}

size_t dict_len(const dict *d) { return d->len; }

bool dict_next(const dict *d, size_t *cursor, const char **key, size_t *klen, dictval *val) {
    for (size_t i = *cursor; i < d->cap; i++) {
        dictentry *e = &d->tab[i];
        if (e->state == SLOT_LIVE) {
            if (key) *key = e->key;
            if (klen) *klen = e->klen;
            if (val) *val = e->val;
            *cursor = i + 1;
            return true;
        }
    }
    *cursor = d->cap;
    return false;
}

void dict_free(dict *d, void (*free_val)(dictval)) {
    if (!d) return;
    for (size_t i = 0; i < d->cap; i++) {
        dictentry *e = &d->tab[i];
        if (e->state == SLOT_LIVE) {
            free(e->key);
            if (free_val) free_val(e->val);
        }
    }
    free(d->tab);
    free(d);
}

/* ---- objects ---- */

robj *obj_string(const char *s, size_t n) {
    robj *o = malloc(sizeof *o);
    if (!o) return nullptr;
    o->type = OBJ_STRING;
    o->str.buf = malloc(n + 1);
    if (!o->str.buf) { free(o); return nullptr; }
    memcpy(o->str.buf, s, n);
    o->str.buf[n] = '\0';
    o->str.len = n;
    return o;
}

robj *obj_list(void) {
    robj *o = malloc(sizeof *o);
    if (!o) return nullptr;
    o->type = OBJ_LIST;
    o->l = calloc(1, sizeof *o->l);
    if (!o->l) { free(o); return nullptr; }
    return o;
}

robj *obj_hash(void) {
    robj *o = malloc(sizeof *o);
    if (!o) return nullptr;
    o->type = OBJ_HASH;
    o->h = dict_new();
    if (!o->h) { free(o); return nullptr; }
    return o;
}

robj *obj_set(void) {
    robj *o = malloc(sizeof *o);
    if (!o) return nullptr;
    o->type = OBJ_SET;
    o->set = dict_new();
    if (!o->set) { free(o); return nullptr; }
    return o;
}

robj *obj_zset(void) {
    robj *o = malloc(sizeof *o);
    if (!o) return nullptr;
    o->type = OBJ_ZSET;
    o->zs = malloc(sizeof *o->zs);
    if (!o->zs) { free(o); return nullptr; }
    o->zs->sl = skiplist_new();
    o->zs->bymember = dict_new();
    if (!o->zs->sl || !o->zs->bymember) {
        if (o->zs->sl) skiplist_free(o->zs->sl);
        if (o->zs->bymember) dict_free(o->zs->bymember, nullptr);
        free(o->zs); free(o);
        return nullptr;
    }
    return o;
}

static void free_strptr(dictval v) { free(v.p); }

void obj_free(robj *o) {
    if (!o) return;
    switch (o->type) {
    case OBJ_STRING:
        free(o->str.buf);
        break;
    case OBJ_LIST: {
        litem *it = o->l->head;
        while (it) { litem *n = it->next; free(it); it = n; }
        free(o->l);
        break;
    }
    case OBJ_HASH:
        dict_free(o->h, free_strptr);   /* each field's value is a malloc'd sized string */
        break;
    case OBJ_SET:
        dict_free(o->set, nullptr);     /* members are the keys; no separate value to free */
        break;
    case OBJ_ZSET:
        skiplist_free(o->zs->sl);
        dict_free(o->zs->bymember, nullptr);
        free(o->zs);
        break;
    }
    free(o);
}

/* ---- list helpers ---- */

litem *litem_new(const char *s, size_t n) {
    litem *it = malloc(sizeof *it + n + 1);
    if (!it) return nullptr;
    it->prev = it->next = nullptr;
    it->len = n;
    memcpy(it->buf, s, n);
    it->buf[n] = '\0';
    return it;
}

void list_push_head(list *l, litem *it) {
    it->prev = nullptr;
    it->next = l->head;
    if (l->head) l->head->prev = it; else l->tail = it;
    l->head = it;
    l->len++;
}

void list_push_tail(list *l, litem *it) {
    it->next = nullptr;
    it->prev = l->tail;
    if (l->tail) l->tail->next = it; else l->head = it;
    l->tail = it;
    l->len++;
}

litem *list_pop_head(list *l) {
    litem *it = l->head;
    if (!it) return nullptr;
    l->head = it->next;
    if (l->head) l->head->prev = nullptr; else l->tail = nullptr;
    l->len--;
    return it;
}

litem *list_pop_tail(list *l) {
    litem *it = l->tail;
    if (!it) return nullptr;
    l->tail = it->prev;
    if (l->tail) l->tail->next = nullptr; else l->head = nullptr;
    l->len--;
    return it;
}

/* ---- the keyspace ---- */

long long now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    return (long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

db *db_new(void) {
    db *d = malloc(sizeof *d);
    if (!d) return nullptr;
    d->keys = dict_new();
    d->expires = dict_new();
    if (!d->keys || !d->expires) {
        if (d->keys) dict_free(d->keys, nullptr);
        if (d->expires) dict_free(d->expires, nullptr);
        free(d);
        return nullptr;
    }
    return d;
}

static void free_robj(dictval v) { obj_free(v.p); }

void db_free(db *d) {
    if (!d) return;
    dict_free(d->keys, free_robj);
    dict_free(d->expires, nullptr);
    free(d);
}

/* drop a key and any expire entry; frees the object */
bool db_delete(db *d, const char *key, size_t klen) {
    dictval removed;
    if (!dict_del(d->keys, key, klen, &removed)) return false;
    obj_free(removed.p);
    dict_del(d->expires, key, klen, nullptr);
    return true;
}

robj *db_lookup(db *d, const char *key, size_t klen) {
    dictval ev;
    if (dict_get(d->expires, key, klen, &ev)) {
        if (now_ms() >= (long long)ev.d) {   /* lazy expiry: gone the moment it is touched */
            db_delete(d, key, klen);
            return nullptr;
        }
    }
    dictval v;
    if (!dict_get(d->keys, key, klen, &v)) return nullptr;
    return v.p;
}

void db_set_obj(db *d, const char *key, size_t klen, robj *o) {
    dictval old;
    if (dict_get(d->keys, key, klen, &old)) obj_free(old.p);   /* overwrite frees the old object */
    dict_del(d->expires, key, klen, nullptr);                  /* SET clears any TTL */
    dict_set(d->keys, key, klen, (dictval){ .p = o });
}

void db_set_expire(db *d, const char *key, size_t klen, long long at_ms) {
    dict_set(d->expires, key, klen, (dictval){ .d = (double)at_ms });
}

void db_clear_expire(db *d, const char *key, size_t klen) {
    dict_del(d->expires, key, klen, nullptr);
}

long long db_get_expire(db *d, const char *key, size_t klen) {
    dictval ev;
    if (dict_get(d->expires, key, klen, &ev)) return (long long)ev.d;
    return -1;
}

/* active expiry: walk a bounded slice of the expires table and drop what is due */
int db_active_expire(db *d, long long now, int max_scan) {
    static size_t cursor = 0;          /* where the last sweep stopped, so each tick moves on */
    size_t start = cursor;
    bool wrapped = false;
    const char *key;
    size_t klen;
    dictval ev;
    int expired = 0, scanned = 0;
    /* collect due keys first, since deleting mutates the table we iterate */
    char   *due[256];
    size_t  duel[256];
    int     ndue = 0;
    while (scanned < max_scan && ndue < 256) {
        if (!dict_next(d->expires, &cursor, &key, &klen, &ev)) {
            if (wrapped) break;
            cursor = 0;                        /* the end of the table: go on from slot 0 */
            wrapped = true;
            continue;
        }
        if (wrapped && cursor > start) break;  /* back where this sweep began */
        scanned++;
        if (now >= (long long)ev.d) {
            char *copy = malloc(klen);
            if (!copy) break;
            memcpy(copy, key, klen);
            due[ndue] = copy;
            duel[ndue] = klen;
            ndue++;
        }
    }
    for (int i = 0; i < ndue; i++) {
        if (db_delete(d, due[i], duel[i])) expired++;
        free(due[i]);
    }
    return expired;
}

/* ---- snapshot persistence (built in the persistence lesson) ---- */

bool db_save_snapshot(db *d, const char *path) {
    (void)d; (void)path;
    return false;   /* not built yet */
}

bool db_load_snapshot(db *d, const char *path) {
    (void)d; (void)path;
    return false;   /* not built yet */
}
SRV_EOF
  cat > /home/learner/lab/project-server/server/skiplist.c <<'SRV_EOF'
#define _GNU_SOURCE
#include <stdlib.h>
#include <string.h>
#include "server.h"

/* skiplist.c: a skip list ordered by (score, then member bytes), the structure a sorted set is
 * built on. A node carries a stack of forward pointers; a search drops a level whenever the next
 * node at this level would overshoot, so it skips over most nodes instead of walking them all.
 * Insert and delete are O(log n) on average, and the same walk yields a member's rank. */

/* compare (score, member) pairs the way a sorted set orders them: by score, ties broken by bytes */
static int cmp(double sa, const char *ma, size_t la, double sb, const char *mb, size_t lb) {
    if (sa < sb) return -1;
    if (sa > sb) return 1;
    size_t n = la < lb ? la : lb;
    int c = memcmp(ma, mb, n);
    if (c) return c;
    if (la < lb) return -1;
    if (la > lb) return 1;
    return 0;
}

static skipnode *node_new(int level, double score, const char *member, size_t mlen) {
    skipnode *n = malloc(sizeof *n + (size_t)level * sizeof(skipnode *));
    if (!n) return nullptr;
    n->member = nullptr;
    if (member) {
        n->member = malloc(mlen + 1);
        if (!n->member) { free(n); return nullptr; }
        memcpy(n->member, member, mlen);
        n->member[mlen] = '\0';
    }
    n->mlen = mlen;
    n->score = score;
    n->backward = nullptr;
    for (int i = 0; i < level; i++) n->level[i] = nullptr;
    return n;
}

/* a geometric level: each extra level with probability 1/4, capped at SKIP_MAXLEVEL */
static int random_level(void) {
    int level = 1;
    while (level < SKIP_MAXLEVEL && (rand() & 0x3) == 0) level++;
    return level;
}

skiplist *skiplist_new(void) {
    skiplist *sl = malloc(sizeof *sl);
    if (!sl) return nullptr;
    sl->head = node_new(SKIP_MAXLEVEL, 0, nullptr, 0);
    if (!sl->head) { free(sl); return nullptr; }
    sl->tail = nullptr;
    sl->len = 0;
    sl->level = 1;
    return sl;
}

void skiplist_free(skiplist *sl) {
    skipnode *n = sl->head->level[0];
    free(sl->head);
    while (n) {
        skipnode *next = n->level[0];
        free(n->member);
        free(n);
        n = next;
    }
    free(sl);
}

skipnode *skiplist_insert(skiplist *sl, double score, const char *member, size_t mlen) {
    skipnode *update[SKIP_MAXLEVEL];
    skipnode *x = sl->head;
    for (int i = sl->level - 1; i >= 0; i--) {
        while (x->level[i] &&
               cmp(x->level[i]->score, x->level[i]->member, x->level[i]->mlen,
                   score, member, mlen) < 0)
            x = x->level[i];
        update[i] = x;
    }

    int level = random_level();
    if (level > sl->level) {
        for (int i = sl->level; i < level; i++) update[i] = sl->head;
        sl->level = level;
    }
    skipnode *n = node_new(level, score, member, mlen);
    if (!n) return nullptr;
    for (int i = 0; i < level; i++) {
        n->level[i] = update[i]->level[i];
        update[i]->level[i] = n;
    }
    n->backward = (update[0] == sl->head) ? nullptr : update[0];
    if (n->level[0]) n->level[0]->backward = n;
    else sl->tail = n;
    sl->len++;
    return n;
}

bool skiplist_delete(skiplist *sl, double score, const char *member, size_t mlen) {
    skipnode *update[SKIP_MAXLEVEL];
    skipnode *x = sl->head;
    for (int i = sl->level - 1; i >= 0; i--) {
        while (x->level[i] &&
               cmp(x->level[i]->score, x->level[i]->member, x->level[i]->mlen,
                   score, member, mlen) < 0)
            x = x->level[i];
        update[i] = x;
    }
    x = x->level[0];
    if (!x || cmp(x->score, x->member, x->mlen, score, member, mlen) != 0) return false;
    for (int i = 0; i < sl->level; i++)
        if (update[i]->level[i] == x) update[i]->level[i] = x->level[i];
    if (x->level[0]) x->level[0]->backward = x->backward;
    else sl->tail = x->backward;
    while (sl->level > 1 && sl->head->level[sl->level - 1] == nullptr) sl->level--;
    sl->len--;
    free(x->member);
    free(x);
    return true;
}

long skiplist_rank(const skiplist *sl, double score, const char *member, size_t mlen) {
    const skipnode *x = sl->head;
    long rank = 0;
    for (int i = sl->level - 1; i >= 0; i--) {
        while (x->level[i] &&
               cmp(x->level[i]->score, x->level[i]->member, x->level[i]->mlen,
                   score, member, mlen) < 0) {
            rank++;
            x = x->level[i];
        }
    }
    x = x->level[0];
    if (x && cmp(x->score, x->member, x->mlen, score, member, mlen) == 0) return rank;
    return -1;
}

skipnode *skiplist_at(const skiplist *sl, long rank) {
    if (rank < 0 || (size_t)rank >= sl->len) return nullptr;
    skipnode *x = sl->head->level[0];     /* the lowest level is the full in-order chain */
    for (long i = 0; i < rank && x; i++) x = x->level[0];
    return x;
}
SRV_EOF
  cat > /home/learner/lab/project-server/server/commands.c <<'SRV_EOF'
#define _GNU_SOURCE
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <strings.h>
#include <sys/wait.h>
#include <unistd.h>
#include "server.h"

/* commands.c: the command table and every command's behaviour. A handler reads the parsed command
 * from the context, works on the keyspace, and writes a RESP reply into the sending client's output
 * buffer. One table maps a name to a handler, its arity, and whether it is a write (so the loop can
 * feed the AOF). This is where GET, LPUSH, ZADD and the rest actually live. */

#define OUT(c) (&(c)->self->out)

/* where SAVE and BGSAVE write; set by main from the --rdb argument. Kept here, in the library, so
 * the unit tests link commands.c without needing main.c. */
static const char *g_rdb_path = nullptr;
const char *server_rdb_path(void) { return g_rdb_path; }
void server_set_rdb_path(const char *p) { g_rdb_path = p; }

[[maybe_unused]] static bool eqi(const char *a, size_t al, const char *b) {
    return al == strlen(b) && strncasecmp(a, b, al) == 0;
}

[[maybe_unused]] static bool arg_is(client_ctx *c, int i, const char *name) {
    return eqi(c->cmd->argv[i], c->cmd->argl[i], name);
}

[[maybe_unused]] static void wrongargs(client_ctx *c, const char *name) {
    char msg[128];
    snprintf(msg, sizeof msg, "ERR wrong number of arguments for '%s' command", name);
    reply_error(OUT(c), msg);
}

/* ---- connection ---- */

[[maybe_unused]] static void cmd_ping(client_ctx *c) {
    if (c->cmd->argc == 1) reply_simple(OUT(c), "PONG");
    else reply_bulk(OUT(c), c->cmd->argv[1], c->cmd->argl[1]);
}

[[maybe_unused]] static void cmd_echo(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "echo"); return; }
    reply_bulk(OUT(c), c->cmd->argv[1], c->cmd->argl[1]);
}

[[maybe_unused]] static void cmd_quit(client_ctx *c) {
    reply_simple(OUT(c), "OK");
    c->self->closing = true;
}

/* ---- strings and expiry ---- */

static robj *typed(client_ctx *c, objtype type) {   /* lookup with a type check; writes an error if wrong */
    robj *o = db_lookup(c->d, c->cmd->argv[1], c->cmd->argl[1]);
    if (o && o->type != type) {
        reply_error(OUT(c), "WRONGTYPE Operation against a key holding the wrong kind of value");
        return (robj *)-1;   /* sentinel: a type error was already answered */
    }
    return o;
}

[[maybe_unused]] static void cmd_set(client_ctx *c) {
    if (c->cmd->argc < 3) { wrongargs(c, "set"); return; }
    long long ttl_ms = -1;
    for (int i = 3; i + 1 < c->cmd->argc; i += 2) {
        if (arg_is(c, i, "EX")) ttl_ms = strtoll(c->cmd->argv[i + 1], nullptr, 10) * 1000;
        else if (arg_is(c, i, "PX")) ttl_ms = strtoll(c->cmd->argv[i + 1], nullptr, 10);
        else { reply_error(OUT(c), "ERR syntax error"); return; }
    }
    robj *o = obj_string(c->cmd->argv[2], c->cmd->argl[2]);
    db_set_obj(c->d, c->cmd->argv[1], c->cmd->argl[1], o);
    if (ttl_ms >= 0) db_set_expire(c->d, c->cmd->argv[1], c->cmd->argl[1], now_ms() + ttl_ms);
    (*c->dirty)++;
    c->is_write = true;
    reply_simple(OUT(c), "OK");
}

[[maybe_unused]] static void cmd_get(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "get"); return; }
    robj *o = typed(c, OBJ_STRING);
    if (o == (robj *)-1) return;
    if (!o) { reply_nil(OUT(c)); return; }
    reply_bulk(OUT(c), o->str.buf, o->str.len);
}

/* set and read several keys in one round trip: the benchmarking lesson's motivation */
[[maybe_unused]] static void cmd_mset(client_ctx *c) {
    (void)c;
    reply_error(OUT(c), "ERR this command is not built yet in this lesson");
}

[[maybe_unused]] static void cmd_mget(client_ctx *c) {
    (void)c;
    reply_error(OUT(c), "ERR this command is not built yet in this lesson");
}

[[maybe_unused]] static void cmd_del(client_ctx *c) {
    if (c->cmd->argc < 2) { wrongargs(c, "del"); return; }
    long long n = 0;
    for (int i = 1; i < c->cmd->argc; i++)
        if (db_delete(c->d, c->cmd->argv[i], c->cmd->argl[i])) n++;
    if (n) { (*c->dirty)++; c->is_write = true; }
    reply_int(OUT(c), n);
}

[[maybe_unused]] static void cmd_exists(client_ctx *c) {
    if (c->cmd->argc < 2) { wrongargs(c, "exists"); return; }
    long long n = 0;
    for (int i = 1; i < c->cmd->argc; i++)
        if (db_lookup(c->d, c->cmd->argv[i], c->cmd->argl[i])) n++;
    reply_int(OUT(c), n);
}

[[maybe_unused]] static void cmd_incrby(client_ctx *c, long long by) {
    robj *o = typed(c, OBJ_STRING);
    if (o == (robj *)-1) return;
    long long v = 0;
    if (o) {
        char *end;
        v = strtoll(o->str.buf, &end, 10);
        if (*end != '\0' || o->str.len == 0) {
            reply_error(OUT(c), "ERR value is not an integer or out of range");
            return;
        }
    }
    v += by;
    char tmp[32];
    int n = snprintf(tmp, sizeof tmp, "%lld", v);
    long long keep = db_get_expire(c->d, c->cmd->argv[1], c->cmd->argl[1]);
    db_set_obj(c->d, c->cmd->argv[1], c->cmd->argl[1], obj_string(tmp, (size_t)n));
    if (keep >= 0) db_set_expire(c->d, c->cmd->argv[1], c->cmd->argl[1], keep);
    (*c->dirty)++;
    c->is_write = true;
    reply_int(OUT(c), v);
}

[[maybe_unused]] static void cmd_incr(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "incr"); return; }
    cmd_incrby(c, 1);
}

[[maybe_unused]] static void cmd_decr(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "decr"); return; }
    cmd_incrby(c, -1);
}

[[maybe_unused]] static void cmd_expire(client_ctx *c) {
    if (c->cmd->argc != 3) { wrongargs(c, "expire"); return; }
    if (!db_lookup(c->d, c->cmd->argv[1], c->cmd->argl[1])) { reply_int(OUT(c), 0); return; }
    long long secs = strtoll(c->cmd->argv[2], nullptr, 10);
    db_set_expire(c->d, c->cmd->argv[1], c->cmd->argl[1], now_ms() + secs * 1000);
    (*c->dirty)++;
    c->is_write = true;
    reply_int(OUT(c), 1);
}

[[maybe_unused]] static void cmd_persist(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "persist"); return; }
    if (!db_lookup(c->d, c->cmd->argv[1], c->cmd->argl[1])) { reply_int(OUT(c), 0); return; }
    if (db_get_expire(c->d, c->cmd->argv[1], c->cmd->argl[1]) < 0) { reply_int(OUT(c), 0); return; }
    db_clear_expire(c->d, c->cmd->argv[1], c->cmd->argl[1]);
    (*c->dirty)++;
    c->is_write = true;
    reply_int(OUT(c), 1);
}

[[maybe_unused]] static void cmd_ttl(client_ctx *c, bool ms) {
    if (c->cmd->argc != 2) { wrongargs(c, ms ? "pttl" : "ttl"); return; }
    if (!db_lookup(c->d, c->cmd->argv[1], c->cmd->argl[1])) { reply_int(OUT(c), -2); return; }
    long long ex = db_get_expire(c->d, c->cmd->argv[1], c->cmd->argl[1]);
    if (ex < 0) { reply_int(OUT(c), -1); return; }
    long long left = ex - now_ms();
    if (left < 0) left = 0;
    reply_int(OUT(c), ms ? left : (left + 999) / 1000);
}

static void cmd_ttl_s(client_ctx *c) { cmd_ttl(c, false); }
static void cmd_pttl(client_ctx *c)  { cmd_ttl(c, true); }

/* ---- lists ---- */

[[maybe_unused]] static void cmd_push(client_ctx *c, bool head) {
    if (c->cmd->argc < 3) { wrongargs(c, head ? "lpush" : "rpush"); return; }
    robj *o = typed(c, OBJ_LIST);
    if (o == (robj *)-1) return;
    if (!o) { o = obj_list(); db_set_obj(c->d, c->cmd->argv[1], c->cmd->argl[1], o); }
    for (int i = 2; i < c->cmd->argc; i++) {
        litem *it = litem_new(c->cmd->argv[i], c->cmd->argl[i]);
        if (head) list_push_head(o->l, it); else list_push_tail(o->l, it);
    }
    (*c->dirty)++;
    c->is_write = true;
    reply_int(OUT(c), (long long)o->l->len);
}

static void cmd_lpush(client_ctx *c) { cmd_push(c, true); }
static void cmd_rpush(client_ctx *c) { cmd_push(c, false); }

[[maybe_unused]] static void cmd_llen(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "llen"); return; }
    robj *o = typed(c, OBJ_LIST);
    if (o == (robj *)-1) return;
    reply_int(OUT(c), o ? (long long)o->l->len : 0);
}

[[maybe_unused]] static void cmd_pop(client_ctx *c, bool head) {
    if (c->cmd->argc != 2) { wrongargs(c, head ? "lpop" : "rpop"); return; }
    robj *o = typed(c, OBJ_LIST);
    if (o == (robj *)-1) return;
    if (!o || o->l->len == 0) { reply_nil(OUT(c)); return; }
    litem *it = head ? list_pop_head(o->l) : list_pop_tail(o->l);
    reply_bulk(OUT(c), it->buf, it->len);
    free(it);
    if (o->l->len == 0) db_delete(c->d, c->cmd->argv[1], c->cmd->argl[1]);   /* empty key disappears */
    (*c->dirty)++;
    c->is_write = true;
}

static void cmd_lpop(client_ctx *c) { cmd_pop(c, true); }
static void cmd_rpop(client_ctx *c) { cmd_pop(c, false); }

[[maybe_unused]] static void cmd_lrange(client_ctx *c) {
    if (c->cmd->argc != 4) { wrongargs(c, "lrange"); return; }
    robj *o = typed(c, OBJ_LIST);
    if (o == (robj *)-1) return;
    long len = o ? (long)o->l->len : 0;
    long start = strtol(c->cmd->argv[2], nullptr, 10);
    long stop  = strtol(c->cmd->argv[3], nullptr, 10);
    if (start < 0) start += len;
    if (stop < 0)  stop += len;
    if (start < 0) start = 0;
    if (stop >= len) stop = len - 1;
    if (!o || start > stop) { reply_array(OUT(c), 0); return; }
    reply_array(OUT(c), stop - start + 1);
    long idx = 0;
    for (litem *it = o->l->head; it; it = it->next, idx++)
        if (idx >= start && idx <= stop) reply_bulk(OUT(c), it->buf, it->len);
}

/* ---- hashes ---- */

[[maybe_unused]] static void cmd_hset(client_ctx *c) {
    if (c->cmd->argc < 4 || (c->cmd->argc % 2) != 0) { wrongargs(c, "hset"); return; }
    robj *o = typed(c, OBJ_HASH);
    if (o == (robj *)-1) return;
    if (!o) { o = obj_hash(); db_set_obj(c->d, c->cmd->argv[1], c->cmd->argl[1], o); }
    long long added = 0;
    for (int i = 2; i + 1 < c->cmd->argc; i += 2) {
        dictval old;
        bool had = dict_get(o->h, c->cmd->argv[i], c->cmd->argl[i], &old);
        char *val = malloc(c->cmd->argl[i + 1] + 1);
        memcpy(val, c->cmd->argv[i + 1], c->cmd->argl[i + 1]);
        val[c->cmd->argl[i + 1]] = '\0';
        if (had) free(old.p); else added++;
        dict_set(o->h, c->cmd->argv[i], c->cmd->argl[i], (dictval){ .p = val });
    }
    (*c->dirty)++;
    c->is_write = true;
    reply_int(OUT(c), added);
}

[[maybe_unused]] static void cmd_hget(client_ctx *c) {
    if (c->cmd->argc != 3) { wrongargs(c, "hget"); return; }
    robj *o = typed(c, OBJ_HASH);
    if (o == (robj *)-1) return;
    dictval v;
    if (!o || !dict_get(o->h, c->cmd->argv[2], c->cmd->argl[2], &v)) { reply_nil(OUT(c)); return; }
    reply_bulk(OUT(c), v.p, strlen(v.p));
}

[[maybe_unused]] static void cmd_hdel(client_ctx *c) {
    if (c->cmd->argc < 3) { wrongargs(c, "hdel"); return; }
    robj *o = typed(c, OBJ_HASH);
    if (o == (robj *)-1) return;
    long long n = 0;
    if (o) for (int i = 2; i < c->cmd->argc; i++) {
        dictval removed;
        if (dict_del(o->h, c->cmd->argv[i], c->cmd->argl[i], &removed)) { free(removed.p); n++; }
    }
    if (o && dict_len(o->h) == 0) db_delete(c->d, c->cmd->argv[1], c->cmd->argl[1]);
    if (n) { (*c->dirty)++; c->is_write = true; }
    reply_int(OUT(c), n);
}

[[maybe_unused]] static void cmd_hlen(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "hlen"); return; }
    robj *o = typed(c, OBJ_HASH);
    if (o == (robj *)-1) return;
    reply_int(OUT(c), o ? (long long)dict_len(o->h) : 0);
}

[[maybe_unused]] static void cmd_hgetall(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "hgetall"); return; }
    robj *o = typed(c, OBJ_HASH);
    if (o == (robj *)-1) return;
    if (!o) { reply_array(OUT(c), 0); return; }
    reply_array(OUT(c), (long)dict_len(o->h) * 2);
    size_t cur = 0; const char *k; size_t kl; dictval v;
    while (dict_next(o->h, &cur, &k, &kl, &v)) {
        reply_bulk(OUT(c), k, kl);
        reply_bulk(OUT(c), v.p, strlen(v.p));
    }
}

/* ---- sets ---- */

[[maybe_unused]] static void cmd_sadd(client_ctx *c) {
    if (c->cmd->argc < 3) { wrongargs(c, "sadd"); return; }
    robj *o = typed(c, OBJ_SET);
    if (o == (robj *)-1) return;
    if (!o) { o = obj_set(); db_set_obj(c->d, c->cmd->argv[1], c->cmd->argl[1], o); }
    long long added = 0;
    for (int i = 2; i < c->cmd->argc; i++) {
        dictval ignore;
        if (!dict_get(o->set, c->cmd->argv[i], c->cmd->argl[i], &ignore)) {
            dict_set(o->set, c->cmd->argv[i], c->cmd->argl[i], (dictval){ .p = nullptr });
            added++;
        }
    }
    if (added) { (*c->dirty)++; c->is_write = true; }
    reply_int(OUT(c), added);
}

[[maybe_unused]] static void cmd_srem(client_ctx *c) {
    if (c->cmd->argc < 3) { wrongargs(c, "srem"); return; }
    robj *o = typed(c, OBJ_SET);
    if (o == (robj *)-1) return;
    long long n = 0;
    if (o) for (int i = 2; i < c->cmd->argc; i++)
        if (dict_del(o->set, c->cmd->argv[i], c->cmd->argl[i], nullptr)) n++;
    if (o && dict_len(o->set) == 0) db_delete(c->d, c->cmd->argv[1], c->cmd->argl[1]);
    if (n) { (*c->dirty)++; c->is_write = true; }
    reply_int(OUT(c), n);
}

[[maybe_unused]] static void cmd_sismember(client_ctx *c) {
    if (c->cmd->argc != 3) { wrongargs(c, "sismember"); return; }
    robj *o = typed(c, OBJ_SET);
    if (o == (robj *)-1) return;
    dictval v;
    reply_int(OUT(c), (o && dict_get(o->set, c->cmd->argv[2], c->cmd->argl[2], &v)) ? 1 : 0);
}

[[maybe_unused]] static void cmd_scard(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "scard"); return; }
    robj *o = typed(c, OBJ_SET);
    if (o == (robj *)-1) return;
    reply_int(OUT(c), o ? (long long)dict_len(o->set) : 0);
}

[[maybe_unused]] static void cmd_smembers(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "smembers"); return; }
    robj *o = typed(c, OBJ_SET);
    if (o == (robj *)-1) return;
    if (!o) { reply_array(OUT(c), 0); return; }
    reply_array(OUT(c), (long)dict_len(o->set));
    size_t cur = 0; const char *k; size_t kl;
    while (dict_next(o->set, &cur, &k, &kl, nullptr)) reply_bulk(OUT(c), k, kl);
}

/* ---- sorted sets ---- */

[[maybe_unused]] static void zset_fmt_score(buffer *b, double score) {
    char tmp[64];
    int n;
    if (score == (long long)score) n = snprintf(tmp, sizeof tmp, "%lld", (long long)score);
    else n = snprintf(tmp, sizeof tmp, "%.17g", score);
    reply_bulk(b, tmp, (size_t)n);
}

[[maybe_unused]] static void cmd_zadd(client_ctx *c) {
    if (c->cmd->argc < 4 || (c->cmd->argc % 2) != 0) { wrongargs(c, "zadd"); return; }
    robj *o = typed(c, OBJ_ZSET);
    if (o == (robj *)-1) return;
    if (!o) { o = obj_zset(); db_set_obj(c->d, c->cmd->argv[1], c->cmd->argl[1], o); }
    long long added = 0;
    for (int i = 2; i + 1 < c->cmd->argc; i += 2) {
        char *end;
        double score = strtod(c->cmd->argv[i], &end);
        if (*end != '\0') { reply_error(OUT(c), "ERR value is not a valid float"); return; }
        const char *m = c->cmd->argv[i + 1];
        size_t ml = c->cmd->argl[i + 1];
        dictval old;
        if (dict_get(o->zs->bymember, m, ml, &old)) {
            if (old.d == score) continue;
            skiplist_delete(o->zs->sl, old.d, m, ml);   /* move it to the new score */
        } else added++;
        skiplist_insert(o->zs->sl, score, m, ml);
        dict_set(o->zs->bymember, m, ml, (dictval){ .d = score });
    }
    (*c->dirty)++;
    c->is_write = true;
    reply_int(OUT(c), added);
}

[[maybe_unused]] static void cmd_zcard(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "zcard"); return; }
    robj *o = typed(c, OBJ_ZSET);
    if (o == (robj *)-1) return;
    reply_int(OUT(c), o ? (long long)o->zs->sl->len : 0);
}

[[maybe_unused]] static void cmd_zscore(client_ctx *c) {
    if (c->cmd->argc != 3) { wrongargs(c, "zscore"); return; }
    robj *o = typed(c, OBJ_ZSET);
    if (o == (robj *)-1) return;
    dictval v;
    if (!o || !dict_get(o->zs->bymember, c->cmd->argv[2], c->cmd->argl[2], &v)) { reply_nil(OUT(c)); return; }
    zset_fmt_score(OUT(c), v.d);
}

[[maybe_unused]] static void cmd_zrank(client_ctx *c) {
    if (c->cmd->argc != 3) { wrongargs(c, "zrank"); return; }
    robj *o = typed(c, OBJ_ZSET);
    if (o == (robj *)-1) return;
    dictval v;
    if (!o || !dict_get(o->zs->bymember, c->cmd->argv[2], c->cmd->argl[2], &v)) { reply_nil(OUT(c)); return; }
    reply_int(OUT(c), skiplist_rank(o->zs->sl, v.d, c->cmd->argv[2], c->cmd->argl[2]));
}

[[maybe_unused]] static void cmd_zrem(client_ctx *c) {
    if (c->cmd->argc < 3) { wrongargs(c, "zrem"); return; }
    robj *o = typed(c, OBJ_ZSET);
    if (o == (robj *)-1) return;
    long long n = 0;
    if (o) for (int i = 2; i < c->cmd->argc; i++) {
        dictval v;
        if (dict_get(o->zs->bymember, c->cmd->argv[i], c->cmd->argl[i], &v)) {
            skiplist_delete(o->zs->sl, v.d, c->cmd->argv[i], c->cmd->argl[i]);
            dict_del(o->zs->bymember, c->cmd->argv[i], c->cmd->argl[i], nullptr);
            n++;
        }
    }
    if (o && o->zs->sl->len == 0) db_delete(c->d, c->cmd->argv[1], c->cmd->argl[1]);
    if (n) { (*c->dirty)++; c->is_write = true; }
    reply_int(OUT(c), n);
}

[[maybe_unused]] static void cmd_zrange(client_ctx *c) {
    if (c->cmd->argc < 4) { wrongargs(c, "zrange"); return; }
    bool withscores = c->cmd->argc == 5 && arg_is(c, 4, "WITHSCORES");
    if (c->cmd->argc == 5 && !withscores) { reply_error(OUT(c), "ERR syntax error"); return; }
    robj *o = typed(c, OBJ_ZSET);
    if (o == (robj *)-1) return;
    long len = o ? (long)o->zs->sl->len : 0;
    long start = strtol(c->cmd->argv[2], nullptr, 10);
    long stop  = strtol(c->cmd->argv[3], nullptr, 10);
    if (start < 0) start += len;
    if (stop < 0)  stop += len;
    if (start < 0) start = 0;
    if (stop >= len) stop = len - 1;
    if (!o || start > stop) { reply_array(OUT(c), 0); return; }
    long count = stop - start + 1;
    reply_array(OUT(c), withscores ? count * 2 : count);
    skipnode *x = skiplist_at(o->zs->sl, start);
    for (long i = 0; i < count && x; i++, x = x->level[0]) {
        reply_bulk(OUT(c), x->member, x->mlen);
        if (withscores) zset_fmt_score(OUT(c), x->score);
    }
}

/* ---- pub/sub ---- */

[[maybe_unused]] static void cmd_subscribe(client_ctx *c) {
    if (c->cmd->argc < 2) { wrongargs(c, "subscribe"); return; }
    if (!c->self->channels) c->self->channels = dict_new();
    for (int i = 1; i < c->cmd->argc; i++) {
        dict_set(c->self->channels, c->cmd->argv[i], c->cmd->argl[i], (dictval){ .p = nullptr });
        reply_array(OUT(c), 3);
        reply_bulk(OUT(c), "subscribe", 9);
        reply_bulk(OUT(c), c->cmd->argv[i], c->cmd->argl[i]);
        reply_int(OUT(c), (long long)dict_len(c->self->channels));
    }
}

[[maybe_unused]] static void cmd_unsubscribe(client_ctx *c) {
    if (!c->self->channels || dict_len(c->self->channels) == 0) {
        reply_array(OUT(c), 3);
        reply_bulk(OUT(c), "unsubscribe", 11);
        reply_nil(OUT(c));
        reply_int(OUT(c), 0);
        return;
    }
    if (c->cmd->argc == 1) {   /* unsubscribe from all */
        size_t cur = 0; const char *k; size_t kl;
        /* copy names first, since deleting mutates the dict */
        char *names[256]; size_t nl[256]; int n = 0;
        while (n < 256 && dict_next(c->self->channels, &cur, &k, &kl, nullptr)) {
            names[n] = malloc(kl); memcpy(names[n], k, kl); nl[n] = kl; n++;
        }
        for (int i = 0; i < n; i++) {
            dict_del(c->self->channels, names[i], nl[i], nullptr);
            reply_array(OUT(c), 3);
            reply_bulk(OUT(c), "unsubscribe", 11);
            reply_bulk(OUT(c), names[i], nl[i]);
            reply_int(OUT(c), (long long)dict_len(c->self->channels));
            free(names[i]);
        }
        return;
    }
    for (int i = 1; i < c->cmd->argc; i++) {
        dict_del(c->self->channels, c->cmd->argv[i], c->cmd->argl[i], nullptr);
        reply_array(OUT(c), 3);
        reply_bulk(OUT(c), "unsubscribe", 11);
        reply_bulk(OUT(c), c->cmd->argv[i], c->cmd->argl[i]);
        reply_int(OUT(c), (long long)dict_len(c->self->channels));
    }
}

[[maybe_unused]] static void cmd_publish(client_ctx *c) {
    if (c->cmd->argc != 3) { wrongargs(c, "publish"); return; }
    const char *ch = c->cmd->argv[1]; size_t cl = c->cmd->argl[1];
    long long delivered = 0;
    if (c->hub) for (int fd = 0; fd < c->hub->cap; fd++) {
        client *sub = c->hub->by_fd[fd];
        if (!sub || !sub->channels) continue;
        dictval ignore;
        if (!dict_get(sub->channels, ch, cl, &ignore)) continue;
        reply_array(&sub->out, 3);
        reply_bulk(&sub->out, "message", 7);
        reply_bulk(&sub->out, ch, cl);
        reply_bulk(&sub->out, c->cmd->argv[2], c->cmd->argl[2]);
        sub->want_write = true;
        delivered++;
    }
    reply_int(OUT(c), delivered);
}

/* ---- keyspace admin and persistence ---- */

[[maybe_unused]] static void cmd_dbsize(client_ctx *c) {
    reply_int(OUT(c), (long long)dict_len(c->d->keys));
}

[[maybe_unused]] static void cmd_flushall(client_ctx *c) {
    size_t cur = 0; const char *k; size_t kl;
    char *names[4096]; size_t nl[4096]; int n = 0;
    while (n < 4096 && dict_next(c->d->keys, &cur, &k, &kl, nullptr)) {
        names[n] = malloc(kl); memcpy(names[n], k, kl); nl[n] = kl; n++;
    }
    for (int i = 0; i < n; i++) { db_delete(c->d, names[i], nl[i]); free(names[i]); }
    (*c->dirty)++;
    c->is_write = true;
    reply_simple(OUT(c), "OK");
}

[[maybe_unused]] static void cmd_save(client_ctx *c) {
    (void)c;
    reply_error(OUT(c), "ERR this command is not built yet in this lesson");
}

[[maybe_unused]] static void cmd_bgsave(client_ctx *c) {
    (void)c;
    reply_error(OUT(c), "ERR this command is not built yet in this lesson");
}

static void cmd_config(client_ctx *c) {   /* a stub so redis-cli/redis-benchmark probes do not fail */
    reply_array(OUT(c), 0);
}

[[maybe_unused]] static void cmd_command(client_ctx *c) {
    reply_array(OUT(c), 0);
}

/* ---- the table ---- */

typedef void (*handler)(client_ctx *);
typedef struct { const char *name; handler fn; bool write; } entry;

static const entry table[] = {
    { "ping", cmd_ping, false }, { "echo", cmd_echo, false }, { "quit", cmd_quit, false },
    { "set", cmd_set, true }, { "get", cmd_get, false }, { "del", cmd_del, true },
    { "mset", cmd_mset, true }, { "mget", cmd_mget, false },
    { "exists", cmd_exists, false }, { "incr", cmd_incr, true }, { "decr", cmd_decr, true },
    { "expire", cmd_expire, true }, { "persist", cmd_persist, true },
    { "ttl", cmd_ttl_s, false }, { "pttl", cmd_pttl, false },
    { "lpush", cmd_lpush, true }, { "rpush", cmd_rpush, true },
    { "lpop", cmd_lpop, true }, { "rpop", cmd_rpop, true },
    { "llen", cmd_llen, false }, { "lrange", cmd_lrange, false },
    { "hset", cmd_hset, true }, { "hget", cmd_hget, false }, { "hdel", cmd_hdel, true },
    { "hlen", cmd_hlen, false }, { "hgetall", cmd_hgetall, false },
    { "sadd", cmd_sadd, true }, { "srem", cmd_srem, true }, { "sismember", cmd_sismember, false },
    { "scard", cmd_scard, false }, { "smembers", cmd_smembers, false },
    { "zadd", cmd_zadd, true }, { "zcard", cmd_zcard, false }, { "zscore", cmd_zscore, false },
    { "zrank", cmd_zrank, false }, { "zrem", cmd_zrem, true }, { "zrange", cmd_zrange, false },
    { "subscribe", cmd_subscribe, false }, { "unsubscribe", cmd_unsubscribe, false },
    { "publish", cmd_publish, false },
    { "dbsize", cmd_dbsize, false }, { "flushall", cmd_flushall, true },
    { "save", cmd_save, false }, { "bgsave", cmd_bgsave, false },
    { "config", cmd_config, false }, { "command", cmd_command, false },
};

bool command_is_write(const char *name, size_t n) {
    for (size_t i = 0; i < sizeof table / sizeof *table; i++)
        if (eqi(name, n, table[i].name)) return table[i].write;
    return false;
}

void command_dispatch(client_ctx *c) {
    c->is_write = false;
    if (c->cmd->argc == 0) return;
    const char *name = c->cmd->argv[0];
    size_t nlen = c->cmd->argl[0];
    for (size_t i = 0; i < sizeof table / sizeof *table; i++) {
        if (eqi(name, nlen, table[i].name)) { table[i].fn(c); return; }
    }
    char msg[160];
    snprintf(msg, sizeof msg, "ERR unknown command '%.*s'", (int)nlen, name);
    reply_error(OUT(c), msg);
}
SRV_EOF
  cat > /home/learner/lab/project-server/server/main.c <<'SRV_EOF'
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <signal.h>
#include <errno.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <sys/epoll.h>
#include "server.h"

/* main.c: the event loop. One thread, one epoll instance, every socket nonblocking. A client's
 * bytes are buffered until a whole RESP frame is present, each frame is dispatched, and the reply
 * is buffered back and written when the socket is ready. This is the reactor the data types and
 * the commands hang off; it is the only file the unit tests do not link. */

static hub  g_hub;
static db  *g_db;
static long long g_dirty = 0;

client *hub_get(hub *h, int fd) {
    return (fd >= 0 && fd < h->cap) ? h->by_fd[fd] : nullptr;
}

void hub_put(hub *h, client *c) {
    if (c->fd >= h->cap) {
        int ncap = h->cap ? h->cap : 16;
        while (c->fd >= ncap) ncap *= 2;
        client **nb = realloc(h->by_fd, (size_t)ncap * sizeof *nb);
        for (int i = h->cap; i < ncap; i++) nb[i] = nullptr;
        h->by_fd = nb;
        h->cap = ncap;
    }
    h->by_fd[c->fd] = c;
}

void hub_remove(hub *h, int fd) {
    if (fd >= 0 && fd < h->cap) h->by_fd[fd] = nullptr;
}

static void set_nonblock(int fd) {
    int fl = fcntl(fd, F_GETFL, 0);
    fcntl(fd, F_SETFL, fl | O_NONBLOCK);
}

static int listen_on(int port) {
    int lfd = socket(AF_INET, SOCK_STREAM, 0);
    if (lfd < 0) return -1;
    int yes = 1;
    setsockopt(lfd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof yes);   /* rebind without TIME_WAIT waits */
    struct sockaddr_in addr = { .sin_family = AF_INET, .sin_port = htons((uint16_t)port) };
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(lfd, (struct sockaddr *)&addr, sizeof addr) < 0) { close(lfd); return -1; }
    if (listen(lfd, 128) < 0) { close(lfd); return -1; }
    set_nonblock(lfd);
    return lfd;
}

static void client_close(int epfd, client *c) {
    epoll_ctl(epfd, EPOLL_CTL_DEL, c->fd, nullptr);
    close(c->fd);
    hub_remove(&g_hub, c->fd);
    buf_free(&c->in);
    buf_free(&c->out);
    if (c->channels) dict_free(c->channels, nullptr);
    free(c);
}

/* arm or disarm EPOLLOUT depending on whether the client has bytes to send */
static void update_events(int epfd, client *c) {
    struct epoll_event ev = { .data.fd = c->fd };
    ev.events = EPOLLIN | (c->out.len ? EPOLLOUT : 0);
    epoll_ctl(epfd, EPOLL_CTL_MOD, c->fd, &ev);
}


/* parse and run every complete frame now buffered on the client */
static void process_input(client *c) {
    size_t off = 0;
    while (off < c->in.len) {
        command cmd;
        long used = resp_parse(c->in.data + off, c->in.len - off, &cmd);
        if (used == 0) break;                 /* a partial frame: wait for more bytes */
        if (used < 0) { c->closing = true; command_free(&cmd); break; }
        if (cmd.argc > 0) {
            client_ctx ctx = { .cmd = &cmd, .self = c, .hub = &g_hub,
                               .d = g_db, .dirty = &g_dirty };
            command_dispatch(&ctx);
        }
        command_free(&cmd);
        off += (size_t)used;
    }
    buf_consume(&c->in, off);
}

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: %s PORT [--rdb FILE] \n", argv[0]); return 1; }
    int port = atoi(argv[1]);
    const char *rdb_path = nullptr;
    for (int i = 2; i + 1 < argc; i += 2) {
        if (strcmp(argv[i], "--rdb") == 0) rdb_path = argv[i + 1];
    }
    server_set_rdb_path(rdb_path);

    signal(SIGPIPE, SIG_IGN);   /* a write to a hung-up client returns EPIPE, never a signal */
    signal(SIGCHLD, SIG_IGN);   /* a finished BGSAVE child is reaped automatically, no zombie */

    g_db = db_new();
    if (rdb_path) db_load_snapshot(g_db, rdb_path);

    int lfd = listen_on(port);
    if (lfd < 0) { fprintf(stderr, "cannot listen on %d: %s\n", port, strerror(errno)); return 1; }

    int epfd = epoll_create1(0);
    struct epoll_event ev = { .events = EPOLLIN, .data.fd = lfd };
    epoll_ctl(epfd, EPOLL_CTL_ADD, lfd, &ev);

    printf("listening on 127.0.0.1:%d\n", port);
    fflush(stdout);

    struct epoll_event events[64];
    long long last_sweep = now_ms();
    for (;;) {
        int n = epoll_wait(epfd, events, 64, 100);
        if (n < 0 && errno == EINTR) continue;
        for (int i = 0; i < n; i++) {
            int fd = events[i].data.fd;
            if (fd == lfd) {
                for (;;) {
                    int cfd = accept(lfd, nullptr, nullptr);
                    if (cfd < 0) break;                 /* EAGAIN: no more pending connections */
                    set_nonblock(cfd);
                    client *c = calloc(1, sizeof *c);
                    c->fd = cfd;
                    hub_put(&g_hub, c);
                    struct epoll_event cev = { .events = EPOLLIN, .data.fd = cfd };
                    epoll_ctl(epfd, EPOLL_CTL_ADD, cfd, &cev);
                }
                continue;
            }
            client *c = hub_get(&g_hub, fd);
            if (!c) continue;
            if (events[i].events & (EPOLLHUP | EPOLLERR)) { client_close(epfd, c); continue; }
            if (events[i].events & EPOLLIN) {
                char tmp[16384];
                bool closed = false;
                for (;;) {
                    ssize_t r = read(fd, tmp, sizeof tmp);
                    if (r > 0) buf_append(&c->in, tmp, (size_t)r);
                    else if (r == 0) { closed = true; break; }
                    else break;                         /* EAGAIN: drained for now */
                }
                process_input(c);
                if (closed) { client_close(epfd, c); continue; }
            }
            if (events[i].events & EPOLLOUT) {
                while (c->out.len) {
                    ssize_t w = write(fd, c->out.data, c->out.len);
                    if (w > 0) buf_consume(&c->out, (size_t)w);
                    else break;
                }
            }
            if (c->closing && c->out.len == 0) { client_close(epfd, c); continue; }
            update_events(epfd, c);
        }

        /* flush clients that a PUBLISH wrote to, and clients still mid-reply */
        for (int fd = 0; fd < g_hub.cap; fd++) {
            client *c = g_hub.by_fd[fd];
            if (!c) continue;
            if (c->want_write) {
                while (c->out.len) {
                    ssize_t w = write(fd, c->out.data, c->out.len);
                    if (w > 0) buf_consume(&c->out, (size_t)w);
                    else break;
                }
                c->want_write = false;
                update_events(epfd, c);
            }
        }

        long long t = now_ms();
        if (t - last_sweep >= 100) {                    /* active expiry, a bounded slice each tick */
            db_active_expire(g_db, t, 20);
            last_sweep = t;
        }
    }
}
SRV_EOF
}

solve_snapshot() {
  mkdir -p /home/learner/lab/project-server/server
  cat > /home/learner/lab/project-server/server/db.c <<'SRV_EOF'
#define _GNU_SOURCE
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <time.h>
#include "server.h"

/* db.c: the dict (open addressing), the objects a key can hold, the keyspace with lazy and active
 * expiry, and persistence (a forked snapshot's file format and the append-only file). */

enum { SLOT_EMPTY = 0, SLOT_LIVE = 1, SLOT_TOMB = 2 };

static size_t fnv1a(const char *s, size_t n) {
    size_t h = 14695981039346656037u;
    for (size_t i = 0; i < n; i++) {
        h ^= (unsigned char)s[i];
        h *= 1099511628211u;
    }
    return h;
}

dict *dict_new(void) {
    dict *d = malloc(sizeof *d);
    if (!d) return nullptr;
    d->cap = 8;
    d->len = 0;
    d->tombs = 0;
    d->tab = calloc(d->cap, sizeof *d->tab);
    if (!d->tab) { free(d); return nullptr; }
    return d;
}

static bool key_eq(const dictentry *e, const char *key, size_t klen) {
    return e->klen == klen && memcmp(e->key, key, klen) == 0;
}

/* find the slot for key: the live slot holding it, or the first slot to insert into */
static dictentry *dict_slot(const dict *d, const char *key, size_t klen, bool for_insert) {
    size_t mask = d->cap - 1;
    size_t i = fnv1a(key, klen) & mask;
    dictentry *first_tomb = nullptr;
    for (size_t probes = 0; probes < d->cap; probes++) {
        dictentry *e = &d->tab[i];
        if (e->state == SLOT_EMPTY) return (for_insert && first_tomb) ? first_tomb : e;
        if (e->state == SLOT_TOMB) { if (for_insert && !first_tomb) first_tomb = e; }
        else if (key_eq(e, key, klen)) return e;
        i = (i + 1) & mask;
    }
    return first_tomb;   /* table full of tombs: reuse one */
}

static bool dict_grow(dict *d) {
    size_t ncap = d->cap * 2;
    dictentry *nt = calloc(ncap, sizeof *nt);
    if (!nt) return false;
    dict nd = { .tab = nt, .cap = ncap, .len = 0, .tombs = 0 };
    for (size_t i = 0; i < d->cap; i++) {
        dictentry *e = &d->tab[i];
        if (e->state != SLOT_LIVE) continue;
        dictentry *s = dict_slot(&nd, e->key, e->klen, true);
        *s = *e;
        s->state = SLOT_LIVE;
        nd.len++;
    }
    free(d->tab);
    d->tab = nt;
    d->cap = ncap;
    d->tombs = 0;
    return true;
}

bool dict_set(dict *d, const char *key, size_t klen, dictval v) {
    if ((d->len + d->tombs + 1) * 10 >= d->cap * 7 && !dict_grow(d)) return false;
    dictentry *e = dict_slot(d, key, klen, true);
    if (!e) return false;
    if (e->state == SLOT_LIVE) { e->val = v; return true; }   /* update */
    char *k = malloc(klen + 1);
    if (!k) return false;
    memcpy(k, key, klen);
    k[klen] = '\0';
    if (e->state == SLOT_TOMB) d->tombs--;
    e->key = k;
    e->klen = klen;
    e->val = v;
    e->state = SLOT_LIVE;
    d->len++;
    return true;
}

bool dict_get(const dict *d, const char *key, size_t klen, dictval *out) {
    dictentry *e = dict_slot(d, key, klen, false);
    if (!e || e->state != SLOT_LIVE) return false;
    if (out) *out = e->val;
    return true;
}

bool dict_del(dict *d, const char *key, size_t klen, dictval *removed) {
    dictentry *e = dict_slot(d, key, klen, false);
    if (!e || e->state != SLOT_LIVE) return false;
    if (removed) *removed = e->val;
    free(e->key);
    e->key = nullptr;
    e->state = SLOT_TOMB;
    d->len--;
    d->tombs++;
    return true;
}

size_t dict_len(const dict *d) { return d->len; }

bool dict_next(const dict *d, size_t *cursor, const char **key, size_t *klen, dictval *val) {
    for (size_t i = *cursor; i < d->cap; i++) {
        dictentry *e = &d->tab[i];
        if (e->state == SLOT_LIVE) {
            if (key) *key = e->key;
            if (klen) *klen = e->klen;
            if (val) *val = e->val;
            *cursor = i + 1;
            return true;
        }
    }
    *cursor = d->cap;
    return false;
}

void dict_free(dict *d, void (*free_val)(dictval)) {
    if (!d) return;
    for (size_t i = 0; i < d->cap; i++) {
        dictentry *e = &d->tab[i];
        if (e->state == SLOT_LIVE) {
            free(e->key);
            if (free_val) free_val(e->val);
        }
    }
    free(d->tab);
    free(d);
}

/* ---- objects ---- */

robj *obj_string(const char *s, size_t n) {
    robj *o = malloc(sizeof *o);
    if (!o) return nullptr;
    o->type = OBJ_STRING;
    o->str.buf = malloc(n + 1);
    if (!o->str.buf) { free(o); return nullptr; }
    memcpy(o->str.buf, s, n);
    o->str.buf[n] = '\0';
    o->str.len = n;
    return o;
}

robj *obj_list(void) {
    robj *o = malloc(sizeof *o);
    if (!o) return nullptr;
    o->type = OBJ_LIST;
    o->l = calloc(1, sizeof *o->l);
    if (!o->l) { free(o); return nullptr; }
    return o;
}

robj *obj_hash(void) {
    robj *o = malloc(sizeof *o);
    if (!o) return nullptr;
    o->type = OBJ_HASH;
    o->h = dict_new();
    if (!o->h) { free(o); return nullptr; }
    return o;
}

robj *obj_set(void) {
    robj *o = malloc(sizeof *o);
    if (!o) return nullptr;
    o->type = OBJ_SET;
    o->set = dict_new();
    if (!o->set) { free(o); return nullptr; }
    return o;
}

robj *obj_zset(void) {
    robj *o = malloc(sizeof *o);
    if (!o) return nullptr;
    o->type = OBJ_ZSET;
    o->zs = malloc(sizeof *o->zs);
    if (!o->zs) { free(o); return nullptr; }
    o->zs->sl = skiplist_new();
    o->zs->bymember = dict_new();
    if (!o->zs->sl || !o->zs->bymember) {
        if (o->zs->sl) skiplist_free(o->zs->sl);
        if (o->zs->bymember) dict_free(o->zs->bymember, nullptr);
        free(o->zs); free(o);
        return nullptr;
    }
    return o;
}

static void free_strptr(dictval v) { free(v.p); }

void obj_free(robj *o) {
    if (!o) return;
    switch (o->type) {
    case OBJ_STRING:
        free(o->str.buf);
        break;
    case OBJ_LIST: {
        litem *it = o->l->head;
        while (it) { litem *n = it->next; free(it); it = n; }
        free(o->l);
        break;
    }
    case OBJ_HASH:
        dict_free(o->h, free_strptr);   /* each field's value is a malloc'd sized string */
        break;
    case OBJ_SET:
        dict_free(o->set, nullptr);     /* members are the keys; no separate value to free */
        break;
    case OBJ_ZSET:
        skiplist_free(o->zs->sl);
        dict_free(o->zs->bymember, nullptr);
        free(o->zs);
        break;
    }
    free(o);
}

/* ---- list helpers ---- */

litem *litem_new(const char *s, size_t n) {
    litem *it = malloc(sizeof *it + n + 1);
    if (!it) return nullptr;
    it->prev = it->next = nullptr;
    it->len = n;
    memcpy(it->buf, s, n);
    it->buf[n] = '\0';
    return it;
}

void list_push_head(list *l, litem *it) {
    it->prev = nullptr;
    it->next = l->head;
    if (l->head) l->head->prev = it; else l->tail = it;
    l->head = it;
    l->len++;
}

void list_push_tail(list *l, litem *it) {
    it->next = nullptr;
    it->prev = l->tail;
    if (l->tail) l->tail->next = it; else l->head = it;
    l->tail = it;
    l->len++;
}

litem *list_pop_head(list *l) {
    litem *it = l->head;
    if (!it) return nullptr;
    l->head = it->next;
    if (l->head) l->head->prev = nullptr; else l->tail = nullptr;
    l->len--;
    return it;
}

litem *list_pop_tail(list *l) {
    litem *it = l->tail;
    if (!it) return nullptr;
    l->tail = it->prev;
    if (l->tail) l->tail->next = nullptr; else l->head = nullptr;
    l->len--;
    return it;
}

/* ---- the keyspace ---- */

long long now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    return (long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

db *db_new(void) {
    db *d = malloc(sizeof *d);
    if (!d) return nullptr;
    d->keys = dict_new();
    d->expires = dict_new();
    if (!d->keys || !d->expires) {
        if (d->keys) dict_free(d->keys, nullptr);
        if (d->expires) dict_free(d->expires, nullptr);
        free(d);
        return nullptr;
    }
    return d;
}

static void free_robj(dictval v) { obj_free(v.p); }

void db_free(db *d) {
    if (!d) return;
    dict_free(d->keys, free_robj);
    dict_free(d->expires, nullptr);
    free(d);
}

/* drop a key and any expire entry; frees the object */
bool db_delete(db *d, const char *key, size_t klen) {
    dictval removed;
    if (!dict_del(d->keys, key, klen, &removed)) return false;
    obj_free(removed.p);
    dict_del(d->expires, key, klen, nullptr);
    return true;
}

robj *db_lookup(db *d, const char *key, size_t klen) {
    dictval ev;
    if (dict_get(d->expires, key, klen, &ev)) {
        if (now_ms() >= (long long)ev.d) {   /* lazy expiry: gone the moment it is touched */
            db_delete(d, key, klen);
            return nullptr;
        }
    }
    dictval v;
    if (!dict_get(d->keys, key, klen, &v)) return nullptr;
    return v.p;
}

void db_set_obj(db *d, const char *key, size_t klen, robj *o) {
    dictval old;
    if (dict_get(d->keys, key, klen, &old)) obj_free(old.p);   /* overwrite frees the old object */
    dict_del(d->expires, key, klen, nullptr);                  /* SET clears any TTL */
    dict_set(d->keys, key, klen, (dictval){ .p = o });
}

void db_set_expire(db *d, const char *key, size_t klen, long long at_ms) {
    dict_set(d->expires, key, klen, (dictval){ .d = (double)at_ms });
}

void db_clear_expire(db *d, const char *key, size_t klen) {
    dict_del(d->expires, key, klen, nullptr);
}

long long db_get_expire(db *d, const char *key, size_t klen) {
    dictval ev;
    if (dict_get(d->expires, key, klen, &ev)) return (long long)ev.d;
    return -1;
}

/* active expiry: walk a bounded slice of the expires table and drop what is due */
int db_active_expire(db *d, long long now, int max_scan) {
    static size_t cursor = 0;          /* where the last sweep stopped, so each tick moves on */
    size_t start = cursor;
    bool wrapped = false;
    const char *key;
    size_t klen;
    dictval ev;
    int expired = 0, scanned = 0;
    /* collect due keys first, since deleting mutates the table we iterate */
    char   *due[256];
    size_t  duel[256];
    int     ndue = 0;
    while (scanned < max_scan && ndue < 256) {
        if (!dict_next(d->expires, &cursor, &key, &klen, &ev)) {
            if (wrapped) break;
            cursor = 0;                        /* the end of the table: go on from slot 0 */
            wrapped = true;
            continue;
        }
        if (wrapped && cursor > start) break;  /* back where this sweep began */
        scanned++;
        if (now >= (long long)ev.d) {
            char *copy = malloc(klen);
            if (!copy) break;
            memcpy(copy, key, klen);
            due[ndue] = copy;
            duel[ndue] = klen;
            ndue++;
        }
    }
    for (int i = 0; i < ndue; i++) {
        if (db_delete(d, due[i], duel[i])) expired++;
        free(due[i]);
    }
    return expired;
}

/* ---- snapshot persistence ----
 * A tiny binary format: for each key, [klen key][has_expire expire_ms][type][payload].
 * Enough to survive a restart; not Redis's RDB on the wire. */

static void wr(FILE *f, const void *p, size_t n) { fwrite(p, 1, n, f); }
static void wr_sized(FILE *f, const char *s, size_t n) { wr(f, &n, sizeof n); wr(f, s, n); }

static bool rd(FILE *f, void *p, size_t n) { return fread(p, 1, n, f) == n; }
static char *rd_sized(FILE *f, size_t *n) {
    if (!rd(f, n, sizeof *n)) return nullptr;
    char *s = malloc(*n + 1);
    if (!s) return nullptr;
    if (*n && !rd(f, s, *n)) { free(s); return nullptr; }
    s[*n] = '\0';
    return s;
}

static void save_obj(FILE *f, robj *o) {
    uint8_t t = (uint8_t)o->type;
    wr(f, &t, 1);
    switch (o->type) {
    case OBJ_STRING:
        wr_sized(f, o->str.buf, o->str.len);
        break;
    case OBJ_LIST: {
        size_t n = o->l->len;
        wr(f, &n, sizeof n);
        for (litem *it = o->l->head; it; it = it->next) wr_sized(f, it->buf, it->len);
        break;
    }
    case OBJ_HASH: {
        size_t n = dict_len(o->h), cur = 0;
        const char *k; size_t kl; dictval v;
        wr(f, &n, sizeof n);
        while (dict_next(o->h, &cur, &k, &kl, &v)) {
            wr_sized(f, k, kl);
            char *val = v.p;
            wr_sized(f, val, strlen(val));
        }
        break;
    }
    case OBJ_SET: {
        size_t n = dict_len(o->set), cur = 0;
        const char *k; size_t kl;
        wr(f, &n, sizeof n);
        while (dict_next(o->set, &cur, &k, &kl, nullptr)) wr_sized(f, k, kl);
        break;
    }
    case OBJ_ZSET: {
        size_t n = o->zs->sl->len;
        wr(f, &n, sizeof n);
        for (skipnode *x = o->zs->sl->head->level[0]; x; x = x->level[0]) {
            wr_sized(f, x->member, x->mlen);
            wr(f, &x->score, sizeof x->score);
        }
        break;
    }
    }
}

static robj *load_obj(FILE *f) {
    uint8_t t;
    if (!rd(f, &t, 1)) return nullptr;
    switch (t) {
    case OBJ_STRING: {
        size_t n; char *s = rd_sized(f, &n);
        if (!s) return nullptr;
        robj *o = obj_string(s, n);
        free(s);
        return o;
    }
    case OBJ_LIST: {
        size_t n; if (!rd(f, &n, sizeof n)) return nullptr;
        robj *o = obj_list();
        for (size_t i = 0; i < n; i++) {
            size_t el; char *s = rd_sized(f, &el);
            if (!s) { obj_free(o); return nullptr; }
            list_push_tail(o->l, litem_new(s, el));
            free(s);
        }
        return o;
    }
    case OBJ_HASH: {
        size_t n; if (!rd(f, &n, sizeof n)) return nullptr;
        robj *o = obj_hash();
        for (size_t i = 0; i < n; i++) {
            size_t fl, vl; char *fld = rd_sized(f, &fl); char *val = rd_sized(f, &vl);
            if (!fld || !val) { free(fld); free(val); obj_free(o); return nullptr; }
            dict_set(o->h, fld, fl, (dictval){ .p = val });
            free(fld);
        }
        return o;
    }
    case OBJ_SET: {
        size_t n; if (!rd(f, &n, sizeof n)) return nullptr;
        robj *o = obj_set();
        for (size_t i = 0; i < n; i++) {
            size_t ml; char *m = rd_sized(f, &ml);
            if (!m) { obj_free(o); return nullptr; }
            dict_set(o->set, m, ml, (dictval){ .p = nullptr });
            free(m);
        }
        return o;
    }
    case OBJ_ZSET: {
        size_t n; if (!rd(f, &n, sizeof n)) return nullptr;
        robj *o = obj_zset();
        for (size_t i = 0; i < n; i++) {
            size_t ml; char *m = rd_sized(f, &ml); double sc;
            if (!m || !rd(f, &sc, sizeof sc)) { free(m); obj_free(o); return nullptr; }
            skiplist_insert(o->zs->sl, sc, m, ml);
            dict_set(o->zs->bymember, m, ml, (dictval){ .d = sc });
            free(m);
        }
        return o;
    }
    default:
        return nullptr;
    }
}

bool db_save_snapshot(db *d, const char *path) {
    char tmp[1024];
    snprintf(tmp, sizeof tmp, "%s.tmp", path);
    FILE *f = fopen(tmp, "wb");
    if (!f) return false;
    const char magic[4] = { 'C','R','D','1' };
    wr(f, magic, 4);
    size_t n = dict_len(d->keys), cur = 0;
    wr(f, &n, sizeof n);
    const char *k; size_t kl; dictval v;
    while (dict_next(d->keys, &cur, &k, &kl, &v)) {
        wr_sized(f, k, kl);
        long long ex = db_get_expire(d, k, kl);
        uint8_t has = ex >= 0;
        wr(f, &has, 1);
        if (has) wr(f, &ex, sizeof ex);
        save_obj(f, v.p);
    }
    fflush(f);
    if (fclose(f) != 0) return false;
    return rename(tmp, path) == 0;   /* atomic swap, so a crash never leaves a half file */
}

bool db_load_snapshot(db *d, const char *path) {
    FILE *f = fopen(path, "rb");
    if (!f) return false;
    char magic[4];
    if (!rd(f, magic, 4) || memcmp(magic, "CRD1", 4) != 0) { fclose(f); return false; }
    size_t n;
    if (!rd(f, &n, sizeof n)) { fclose(f); return false; }
    for (size_t i = 0; i < n; i++) {
        size_t kl; char *key = rd_sized(f, &kl);
        uint8_t has; long long ex = -1;
        if (!key || !rd(f, &has, 1)) { free(key); break; }
        if (has && !rd(f, &ex, sizeof ex)) { free(key); break; }
        robj *o = load_obj(f);
        if (!o) { free(key); break; }
        db_set_obj(d, key, kl, o);
        if (has) db_set_expire(d, key, kl, ex);
        free(key);
    }
    fclose(f);
    return true;
}
SRV_EOF
  cat > /home/learner/lab/project-server/server/commands.c <<'SRV_EOF'
#define _GNU_SOURCE
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <strings.h>
#include <sys/wait.h>
#include <unistd.h>
#include "server.h"

/* commands.c: the command table and every command's behaviour. A handler reads the parsed command
 * from the context, works on the keyspace, and writes a RESP reply into the sending client's output
 * buffer. One table maps a name to a handler, its arity, and whether it is a write (so the loop can
 * feed the AOF). This is where GET, LPUSH, ZADD and the rest actually live. */

#define OUT(c) (&(c)->self->out)

/* where SAVE and BGSAVE write; set by main from the --rdb argument. Kept here, in the library, so
 * the unit tests link commands.c without needing main.c. */
static const char *g_rdb_path = nullptr;
const char *server_rdb_path(void) { return g_rdb_path; }
void server_set_rdb_path(const char *p) { g_rdb_path = p; }

[[maybe_unused]] static bool eqi(const char *a, size_t al, const char *b) {
    return al == strlen(b) && strncasecmp(a, b, al) == 0;
}

[[maybe_unused]] static bool arg_is(client_ctx *c, int i, const char *name) {
    return eqi(c->cmd->argv[i], c->cmd->argl[i], name);
}

[[maybe_unused]] static void wrongargs(client_ctx *c, const char *name) {
    char msg[128];
    snprintf(msg, sizeof msg, "ERR wrong number of arguments for '%s' command", name);
    reply_error(OUT(c), msg);
}

/* ---- connection ---- */

[[maybe_unused]] static void cmd_ping(client_ctx *c) {
    if (c->cmd->argc == 1) reply_simple(OUT(c), "PONG");
    else reply_bulk(OUT(c), c->cmd->argv[1], c->cmd->argl[1]);
}

[[maybe_unused]] static void cmd_echo(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "echo"); return; }
    reply_bulk(OUT(c), c->cmd->argv[1], c->cmd->argl[1]);
}

[[maybe_unused]] static void cmd_quit(client_ctx *c) {
    reply_simple(OUT(c), "OK");
    c->self->closing = true;
}

/* ---- strings and expiry ---- */

static robj *typed(client_ctx *c, objtype type) {   /* lookup with a type check; writes an error if wrong */
    robj *o = db_lookup(c->d, c->cmd->argv[1], c->cmd->argl[1]);
    if (o && o->type != type) {
        reply_error(OUT(c), "WRONGTYPE Operation against a key holding the wrong kind of value");
        return (robj *)-1;   /* sentinel: a type error was already answered */
    }
    return o;
}

[[maybe_unused]] static void cmd_set(client_ctx *c) {
    if (c->cmd->argc < 3) { wrongargs(c, "set"); return; }
    long long ttl_ms = -1;
    for (int i = 3; i + 1 < c->cmd->argc; i += 2) {
        if (arg_is(c, i, "EX")) ttl_ms = strtoll(c->cmd->argv[i + 1], nullptr, 10) * 1000;
        else if (arg_is(c, i, "PX")) ttl_ms = strtoll(c->cmd->argv[i + 1], nullptr, 10);
        else { reply_error(OUT(c), "ERR syntax error"); return; }
    }
    robj *o = obj_string(c->cmd->argv[2], c->cmd->argl[2]);
    db_set_obj(c->d, c->cmd->argv[1], c->cmd->argl[1], o);
    if (ttl_ms >= 0) db_set_expire(c->d, c->cmd->argv[1], c->cmd->argl[1], now_ms() + ttl_ms);
    (*c->dirty)++;
    c->is_write = true;
    reply_simple(OUT(c), "OK");
}

[[maybe_unused]] static void cmd_get(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "get"); return; }
    robj *o = typed(c, OBJ_STRING);
    if (o == (robj *)-1) return;
    if (!o) { reply_nil(OUT(c)); return; }
    reply_bulk(OUT(c), o->str.buf, o->str.len);
}

/* set and read several keys in one round trip: the benchmarking lesson's motivation */
[[maybe_unused]] static void cmd_mset(client_ctx *c) {
    (void)c;
    reply_error(OUT(c), "ERR this command is not built yet in this lesson");
}

[[maybe_unused]] static void cmd_mget(client_ctx *c) {
    (void)c;
    reply_error(OUT(c), "ERR this command is not built yet in this lesson");
}

[[maybe_unused]] static void cmd_del(client_ctx *c) {
    if (c->cmd->argc < 2) { wrongargs(c, "del"); return; }
    long long n = 0;
    for (int i = 1; i < c->cmd->argc; i++)
        if (db_delete(c->d, c->cmd->argv[i], c->cmd->argl[i])) n++;
    if (n) { (*c->dirty)++; c->is_write = true; }
    reply_int(OUT(c), n);
}

[[maybe_unused]] static void cmd_exists(client_ctx *c) {
    if (c->cmd->argc < 2) { wrongargs(c, "exists"); return; }
    long long n = 0;
    for (int i = 1; i < c->cmd->argc; i++)
        if (db_lookup(c->d, c->cmd->argv[i], c->cmd->argl[i])) n++;
    reply_int(OUT(c), n);
}

[[maybe_unused]] static void cmd_incrby(client_ctx *c, long long by) {
    robj *o = typed(c, OBJ_STRING);
    if (o == (robj *)-1) return;
    long long v = 0;
    if (o) {
        char *end;
        v = strtoll(o->str.buf, &end, 10);
        if (*end != '\0' || o->str.len == 0) {
            reply_error(OUT(c), "ERR value is not an integer or out of range");
            return;
        }
    }
    v += by;
    char tmp[32];
    int n = snprintf(tmp, sizeof tmp, "%lld", v);
    long long keep = db_get_expire(c->d, c->cmd->argv[1], c->cmd->argl[1]);
    db_set_obj(c->d, c->cmd->argv[1], c->cmd->argl[1], obj_string(tmp, (size_t)n));
    if (keep >= 0) db_set_expire(c->d, c->cmd->argv[1], c->cmd->argl[1], keep);
    (*c->dirty)++;
    c->is_write = true;
    reply_int(OUT(c), v);
}

[[maybe_unused]] static void cmd_incr(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "incr"); return; }
    cmd_incrby(c, 1);
}

[[maybe_unused]] static void cmd_decr(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "decr"); return; }
    cmd_incrby(c, -1);
}

[[maybe_unused]] static void cmd_expire(client_ctx *c) {
    if (c->cmd->argc != 3) { wrongargs(c, "expire"); return; }
    if (!db_lookup(c->d, c->cmd->argv[1], c->cmd->argl[1])) { reply_int(OUT(c), 0); return; }
    long long secs = strtoll(c->cmd->argv[2], nullptr, 10);
    db_set_expire(c->d, c->cmd->argv[1], c->cmd->argl[1], now_ms() + secs * 1000);
    (*c->dirty)++;
    c->is_write = true;
    reply_int(OUT(c), 1);
}

[[maybe_unused]] static void cmd_persist(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "persist"); return; }
    if (!db_lookup(c->d, c->cmd->argv[1], c->cmd->argl[1])) { reply_int(OUT(c), 0); return; }
    if (db_get_expire(c->d, c->cmd->argv[1], c->cmd->argl[1]) < 0) { reply_int(OUT(c), 0); return; }
    db_clear_expire(c->d, c->cmd->argv[1], c->cmd->argl[1]);
    (*c->dirty)++;
    c->is_write = true;
    reply_int(OUT(c), 1);
}

[[maybe_unused]] static void cmd_ttl(client_ctx *c, bool ms) {
    if (c->cmd->argc != 2) { wrongargs(c, ms ? "pttl" : "ttl"); return; }
    if (!db_lookup(c->d, c->cmd->argv[1], c->cmd->argl[1])) { reply_int(OUT(c), -2); return; }
    long long ex = db_get_expire(c->d, c->cmd->argv[1], c->cmd->argl[1]);
    if (ex < 0) { reply_int(OUT(c), -1); return; }
    long long left = ex - now_ms();
    if (left < 0) left = 0;
    reply_int(OUT(c), ms ? left : (left + 999) / 1000);
}

static void cmd_ttl_s(client_ctx *c) { cmd_ttl(c, false); }
static void cmd_pttl(client_ctx *c)  { cmd_ttl(c, true); }

/* ---- lists ---- */

[[maybe_unused]] static void cmd_push(client_ctx *c, bool head) {
    if (c->cmd->argc < 3) { wrongargs(c, head ? "lpush" : "rpush"); return; }
    robj *o = typed(c, OBJ_LIST);
    if (o == (robj *)-1) return;
    if (!o) { o = obj_list(); db_set_obj(c->d, c->cmd->argv[1], c->cmd->argl[1], o); }
    for (int i = 2; i < c->cmd->argc; i++) {
        litem *it = litem_new(c->cmd->argv[i], c->cmd->argl[i]);
        if (head) list_push_head(o->l, it); else list_push_tail(o->l, it);
    }
    (*c->dirty)++;
    c->is_write = true;
    reply_int(OUT(c), (long long)o->l->len);
}

static void cmd_lpush(client_ctx *c) { cmd_push(c, true); }
static void cmd_rpush(client_ctx *c) { cmd_push(c, false); }

[[maybe_unused]] static void cmd_llen(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "llen"); return; }
    robj *o = typed(c, OBJ_LIST);
    if (o == (robj *)-1) return;
    reply_int(OUT(c), o ? (long long)o->l->len : 0);
}

[[maybe_unused]] static void cmd_pop(client_ctx *c, bool head) {
    if (c->cmd->argc != 2) { wrongargs(c, head ? "lpop" : "rpop"); return; }
    robj *o = typed(c, OBJ_LIST);
    if (o == (robj *)-1) return;
    if (!o || o->l->len == 0) { reply_nil(OUT(c)); return; }
    litem *it = head ? list_pop_head(o->l) : list_pop_tail(o->l);
    reply_bulk(OUT(c), it->buf, it->len);
    free(it);
    if (o->l->len == 0) db_delete(c->d, c->cmd->argv[1], c->cmd->argl[1]);   /* empty key disappears */
    (*c->dirty)++;
    c->is_write = true;
}

static void cmd_lpop(client_ctx *c) { cmd_pop(c, true); }
static void cmd_rpop(client_ctx *c) { cmd_pop(c, false); }

[[maybe_unused]] static void cmd_lrange(client_ctx *c) {
    if (c->cmd->argc != 4) { wrongargs(c, "lrange"); return; }
    robj *o = typed(c, OBJ_LIST);
    if (o == (robj *)-1) return;
    long len = o ? (long)o->l->len : 0;
    long start = strtol(c->cmd->argv[2], nullptr, 10);
    long stop  = strtol(c->cmd->argv[3], nullptr, 10);
    if (start < 0) start += len;
    if (stop < 0)  stop += len;
    if (start < 0) start = 0;
    if (stop >= len) stop = len - 1;
    if (!o || start > stop) { reply_array(OUT(c), 0); return; }
    reply_array(OUT(c), stop - start + 1);
    long idx = 0;
    for (litem *it = o->l->head; it; it = it->next, idx++)
        if (idx >= start && idx <= stop) reply_bulk(OUT(c), it->buf, it->len);
}

/* ---- hashes ---- */

[[maybe_unused]] static void cmd_hset(client_ctx *c) {
    if (c->cmd->argc < 4 || (c->cmd->argc % 2) != 0) { wrongargs(c, "hset"); return; }
    robj *o = typed(c, OBJ_HASH);
    if (o == (robj *)-1) return;
    if (!o) { o = obj_hash(); db_set_obj(c->d, c->cmd->argv[1], c->cmd->argl[1], o); }
    long long added = 0;
    for (int i = 2; i + 1 < c->cmd->argc; i += 2) {
        dictval old;
        bool had = dict_get(o->h, c->cmd->argv[i], c->cmd->argl[i], &old);
        char *val = malloc(c->cmd->argl[i + 1] + 1);
        memcpy(val, c->cmd->argv[i + 1], c->cmd->argl[i + 1]);
        val[c->cmd->argl[i + 1]] = '\0';
        if (had) free(old.p); else added++;
        dict_set(o->h, c->cmd->argv[i], c->cmd->argl[i], (dictval){ .p = val });
    }
    (*c->dirty)++;
    c->is_write = true;
    reply_int(OUT(c), added);
}

[[maybe_unused]] static void cmd_hget(client_ctx *c) {
    if (c->cmd->argc != 3) { wrongargs(c, "hget"); return; }
    robj *o = typed(c, OBJ_HASH);
    if (o == (robj *)-1) return;
    dictval v;
    if (!o || !dict_get(o->h, c->cmd->argv[2], c->cmd->argl[2], &v)) { reply_nil(OUT(c)); return; }
    reply_bulk(OUT(c), v.p, strlen(v.p));
}

[[maybe_unused]] static void cmd_hdel(client_ctx *c) {
    if (c->cmd->argc < 3) { wrongargs(c, "hdel"); return; }
    robj *o = typed(c, OBJ_HASH);
    if (o == (robj *)-1) return;
    long long n = 0;
    if (o) for (int i = 2; i < c->cmd->argc; i++) {
        dictval removed;
        if (dict_del(o->h, c->cmd->argv[i], c->cmd->argl[i], &removed)) { free(removed.p); n++; }
    }
    if (o && dict_len(o->h) == 0) db_delete(c->d, c->cmd->argv[1], c->cmd->argl[1]);
    if (n) { (*c->dirty)++; c->is_write = true; }
    reply_int(OUT(c), n);
}

[[maybe_unused]] static void cmd_hlen(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "hlen"); return; }
    robj *o = typed(c, OBJ_HASH);
    if (o == (robj *)-1) return;
    reply_int(OUT(c), o ? (long long)dict_len(o->h) : 0);
}

[[maybe_unused]] static void cmd_hgetall(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "hgetall"); return; }
    robj *o = typed(c, OBJ_HASH);
    if (o == (robj *)-1) return;
    if (!o) { reply_array(OUT(c), 0); return; }
    reply_array(OUT(c), (long)dict_len(o->h) * 2);
    size_t cur = 0; const char *k; size_t kl; dictval v;
    while (dict_next(o->h, &cur, &k, &kl, &v)) {
        reply_bulk(OUT(c), k, kl);
        reply_bulk(OUT(c), v.p, strlen(v.p));
    }
}

/* ---- sets ---- */

[[maybe_unused]] static void cmd_sadd(client_ctx *c) {
    if (c->cmd->argc < 3) { wrongargs(c, "sadd"); return; }
    robj *o = typed(c, OBJ_SET);
    if (o == (robj *)-1) return;
    if (!o) { o = obj_set(); db_set_obj(c->d, c->cmd->argv[1], c->cmd->argl[1], o); }
    long long added = 0;
    for (int i = 2; i < c->cmd->argc; i++) {
        dictval ignore;
        if (!dict_get(o->set, c->cmd->argv[i], c->cmd->argl[i], &ignore)) {
            dict_set(o->set, c->cmd->argv[i], c->cmd->argl[i], (dictval){ .p = nullptr });
            added++;
        }
    }
    if (added) { (*c->dirty)++; c->is_write = true; }
    reply_int(OUT(c), added);
}

[[maybe_unused]] static void cmd_srem(client_ctx *c) {
    if (c->cmd->argc < 3) { wrongargs(c, "srem"); return; }
    robj *o = typed(c, OBJ_SET);
    if (o == (robj *)-1) return;
    long long n = 0;
    if (o) for (int i = 2; i < c->cmd->argc; i++)
        if (dict_del(o->set, c->cmd->argv[i], c->cmd->argl[i], nullptr)) n++;
    if (o && dict_len(o->set) == 0) db_delete(c->d, c->cmd->argv[1], c->cmd->argl[1]);
    if (n) { (*c->dirty)++; c->is_write = true; }
    reply_int(OUT(c), n);
}

[[maybe_unused]] static void cmd_sismember(client_ctx *c) {
    if (c->cmd->argc != 3) { wrongargs(c, "sismember"); return; }
    robj *o = typed(c, OBJ_SET);
    if (o == (robj *)-1) return;
    dictval v;
    reply_int(OUT(c), (o && dict_get(o->set, c->cmd->argv[2], c->cmd->argl[2], &v)) ? 1 : 0);
}

[[maybe_unused]] static void cmd_scard(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "scard"); return; }
    robj *o = typed(c, OBJ_SET);
    if (o == (robj *)-1) return;
    reply_int(OUT(c), o ? (long long)dict_len(o->set) : 0);
}

[[maybe_unused]] static void cmd_smembers(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "smembers"); return; }
    robj *o = typed(c, OBJ_SET);
    if (o == (robj *)-1) return;
    if (!o) { reply_array(OUT(c), 0); return; }
    reply_array(OUT(c), (long)dict_len(o->set));
    size_t cur = 0; const char *k; size_t kl;
    while (dict_next(o->set, &cur, &k, &kl, nullptr)) reply_bulk(OUT(c), k, kl);
}

/* ---- sorted sets ---- */

[[maybe_unused]] static void zset_fmt_score(buffer *b, double score) {
    char tmp[64];
    int n;
    if (score == (long long)score) n = snprintf(tmp, sizeof tmp, "%lld", (long long)score);
    else n = snprintf(tmp, sizeof tmp, "%.17g", score);
    reply_bulk(b, tmp, (size_t)n);
}

[[maybe_unused]] static void cmd_zadd(client_ctx *c) {
    if (c->cmd->argc < 4 || (c->cmd->argc % 2) != 0) { wrongargs(c, "zadd"); return; }
    robj *o = typed(c, OBJ_ZSET);
    if (o == (robj *)-1) return;
    if (!o) { o = obj_zset(); db_set_obj(c->d, c->cmd->argv[1], c->cmd->argl[1], o); }
    long long added = 0;
    for (int i = 2; i + 1 < c->cmd->argc; i += 2) {
        char *end;
        double score = strtod(c->cmd->argv[i], &end);
        if (*end != '\0') { reply_error(OUT(c), "ERR value is not a valid float"); return; }
        const char *m = c->cmd->argv[i + 1];
        size_t ml = c->cmd->argl[i + 1];
        dictval old;
        if (dict_get(o->zs->bymember, m, ml, &old)) {
            if (old.d == score) continue;
            skiplist_delete(o->zs->sl, old.d, m, ml);   /* move it to the new score */
        } else added++;
        skiplist_insert(o->zs->sl, score, m, ml);
        dict_set(o->zs->bymember, m, ml, (dictval){ .d = score });
    }
    (*c->dirty)++;
    c->is_write = true;
    reply_int(OUT(c), added);
}

[[maybe_unused]] static void cmd_zcard(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "zcard"); return; }
    robj *o = typed(c, OBJ_ZSET);
    if (o == (robj *)-1) return;
    reply_int(OUT(c), o ? (long long)o->zs->sl->len : 0);
}

[[maybe_unused]] static void cmd_zscore(client_ctx *c) {
    if (c->cmd->argc != 3) { wrongargs(c, "zscore"); return; }
    robj *o = typed(c, OBJ_ZSET);
    if (o == (robj *)-1) return;
    dictval v;
    if (!o || !dict_get(o->zs->bymember, c->cmd->argv[2], c->cmd->argl[2], &v)) { reply_nil(OUT(c)); return; }
    zset_fmt_score(OUT(c), v.d);
}

[[maybe_unused]] static void cmd_zrank(client_ctx *c) {
    if (c->cmd->argc != 3) { wrongargs(c, "zrank"); return; }
    robj *o = typed(c, OBJ_ZSET);
    if (o == (robj *)-1) return;
    dictval v;
    if (!o || !dict_get(o->zs->bymember, c->cmd->argv[2], c->cmd->argl[2], &v)) { reply_nil(OUT(c)); return; }
    reply_int(OUT(c), skiplist_rank(o->zs->sl, v.d, c->cmd->argv[2], c->cmd->argl[2]));
}

[[maybe_unused]] static void cmd_zrem(client_ctx *c) {
    if (c->cmd->argc < 3) { wrongargs(c, "zrem"); return; }
    robj *o = typed(c, OBJ_ZSET);
    if (o == (robj *)-1) return;
    long long n = 0;
    if (o) for (int i = 2; i < c->cmd->argc; i++) {
        dictval v;
        if (dict_get(o->zs->bymember, c->cmd->argv[i], c->cmd->argl[i], &v)) {
            skiplist_delete(o->zs->sl, v.d, c->cmd->argv[i], c->cmd->argl[i]);
            dict_del(o->zs->bymember, c->cmd->argv[i], c->cmd->argl[i], nullptr);
            n++;
        }
    }
    if (o && o->zs->sl->len == 0) db_delete(c->d, c->cmd->argv[1], c->cmd->argl[1]);
    if (n) { (*c->dirty)++; c->is_write = true; }
    reply_int(OUT(c), n);
}

[[maybe_unused]] static void cmd_zrange(client_ctx *c) {
    if (c->cmd->argc < 4) { wrongargs(c, "zrange"); return; }
    bool withscores = c->cmd->argc == 5 && arg_is(c, 4, "WITHSCORES");
    if (c->cmd->argc == 5 && !withscores) { reply_error(OUT(c), "ERR syntax error"); return; }
    robj *o = typed(c, OBJ_ZSET);
    if (o == (robj *)-1) return;
    long len = o ? (long)o->zs->sl->len : 0;
    long start = strtol(c->cmd->argv[2], nullptr, 10);
    long stop  = strtol(c->cmd->argv[3], nullptr, 10);
    if (start < 0) start += len;
    if (stop < 0)  stop += len;
    if (start < 0) start = 0;
    if (stop >= len) stop = len - 1;
    if (!o || start > stop) { reply_array(OUT(c), 0); return; }
    long count = stop - start + 1;
    reply_array(OUT(c), withscores ? count * 2 : count);
    skipnode *x = skiplist_at(o->zs->sl, start);
    for (long i = 0; i < count && x; i++, x = x->level[0]) {
        reply_bulk(OUT(c), x->member, x->mlen);
        if (withscores) zset_fmt_score(OUT(c), x->score);
    }
}

/* ---- pub/sub ---- */

[[maybe_unused]] static void cmd_subscribe(client_ctx *c) {
    if (c->cmd->argc < 2) { wrongargs(c, "subscribe"); return; }
    if (!c->self->channels) c->self->channels = dict_new();
    for (int i = 1; i < c->cmd->argc; i++) {
        dict_set(c->self->channels, c->cmd->argv[i], c->cmd->argl[i], (dictval){ .p = nullptr });
        reply_array(OUT(c), 3);
        reply_bulk(OUT(c), "subscribe", 9);
        reply_bulk(OUT(c), c->cmd->argv[i], c->cmd->argl[i]);
        reply_int(OUT(c), (long long)dict_len(c->self->channels));
    }
}

[[maybe_unused]] static void cmd_unsubscribe(client_ctx *c) {
    if (!c->self->channels || dict_len(c->self->channels) == 0) {
        reply_array(OUT(c), 3);
        reply_bulk(OUT(c), "unsubscribe", 11);
        reply_nil(OUT(c));
        reply_int(OUT(c), 0);
        return;
    }
    if (c->cmd->argc == 1) {   /* unsubscribe from all */
        size_t cur = 0; const char *k; size_t kl;
        /* copy names first, since deleting mutates the dict */
        char *names[256]; size_t nl[256]; int n = 0;
        while (n < 256 && dict_next(c->self->channels, &cur, &k, &kl, nullptr)) {
            names[n] = malloc(kl); memcpy(names[n], k, kl); nl[n] = kl; n++;
        }
        for (int i = 0; i < n; i++) {
            dict_del(c->self->channels, names[i], nl[i], nullptr);
            reply_array(OUT(c), 3);
            reply_bulk(OUT(c), "unsubscribe", 11);
            reply_bulk(OUT(c), names[i], nl[i]);
            reply_int(OUT(c), (long long)dict_len(c->self->channels));
            free(names[i]);
        }
        return;
    }
    for (int i = 1; i < c->cmd->argc; i++) {
        dict_del(c->self->channels, c->cmd->argv[i], c->cmd->argl[i], nullptr);
        reply_array(OUT(c), 3);
        reply_bulk(OUT(c), "unsubscribe", 11);
        reply_bulk(OUT(c), c->cmd->argv[i], c->cmd->argl[i]);
        reply_int(OUT(c), (long long)dict_len(c->self->channels));
    }
}

[[maybe_unused]] static void cmd_publish(client_ctx *c) {
    if (c->cmd->argc != 3) { wrongargs(c, "publish"); return; }
    const char *ch = c->cmd->argv[1]; size_t cl = c->cmd->argl[1];
    long long delivered = 0;
    if (c->hub) for (int fd = 0; fd < c->hub->cap; fd++) {
        client *sub = c->hub->by_fd[fd];
        if (!sub || !sub->channels) continue;
        dictval ignore;
        if (!dict_get(sub->channels, ch, cl, &ignore)) continue;
        reply_array(&sub->out, 3);
        reply_bulk(&sub->out, "message", 7);
        reply_bulk(&sub->out, ch, cl);
        reply_bulk(&sub->out, c->cmd->argv[2], c->cmd->argl[2]);
        sub->want_write = true;
        delivered++;
    }
    reply_int(OUT(c), delivered);
}

/* ---- keyspace admin and persistence ---- */

[[maybe_unused]] static void cmd_dbsize(client_ctx *c) {
    reply_int(OUT(c), (long long)dict_len(c->d->keys));
}

[[maybe_unused]] static void cmd_flushall(client_ctx *c) {
    size_t cur = 0; const char *k; size_t kl;
    char *names[4096]; size_t nl[4096]; int n = 0;
    while (n < 4096 && dict_next(c->d->keys, &cur, &k, &kl, nullptr)) {
        names[n] = malloc(kl); memcpy(names[n], k, kl); nl[n] = kl; n++;
    }
    for (int i = 0; i < n; i++) { db_delete(c->d, names[i], nl[i]); free(names[i]); }
    (*c->dirty)++;
    c->is_write = true;
    reply_simple(OUT(c), "OK");
}

[[maybe_unused]] static void cmd_save(client_ctx *c) {
    const char *path = server_rdb_path();
    if (!path) { reply_error(OUT(c), "ERR no save file configured"); return; }
    if (!db_save_snapshot(c->d, path)) { reply_error(OUT(c), "ERR snapshot failed"); return; }
    *c->dirty = 0;
    reply_simple(OUT(c), "OK");
}

[[maybe_unused]] static void cmd_bgsave(client_ctx *c) {
    const char *path = server_rdb_path();
    if (!path) { reply_error(OUT(c), "ERR no save file configured"); return; }
    pid_t pid = fork();
    if (pid < 0) { reply_error(OUT(c), "ERR fork failed"); return; }
    if (pid == 0) {
        /* the child owns a copy of the dataset frozen at the fork and writes it while the
         * parent keeps serving; it must not run the parent's atexit or touch the socket */
        _exit(db_save_snapshot(c->d, path) ? 0 : 1);
    }
    *c->dirty = 0;
    reply_simple(OUT(c), "Background saving started");
}

static void cmd_config(client_ctx *c) {   /* a stub so redis-cli/redis-benchmark probes do not fail */
    reply_array(OUT(c), 0);
}

[[maybe_unused]] static void cmd_command(client_ctx *c) {
    reply_array(OUT(c), 0);
}

/* ---- the table ---- */

typedef void (*handler)(client_ctx *);
typedef struct { const char *name; handler fn; bool write; } entry;

static const entry table[] = {
    { "ping", cmd_ping, false }, { "echo", cmd_echo, false }, { "quit", cmd_quit, false },
    { "set", cmd_set, true }, { "get", cmd_get, false }, { "del", cmd_del, true },
    { "mset", cmd_mset, true }, { "mget", cmd_mget, false },
    { "exists", cmd_exists, false }, { "incr", cmd_incr, true }, { "decr", cmd_decr, true },
    { "expire", cmd_expire, true }, { "persist", cmd_persist, true },
    { "ttl", cmd_ttl_s, false }, { "pttl", cmd_pttl, false },
    { "lpush", cmd_lpush, true }, { "rpush", cmd_rpush, true },
    { "lpop", cmd_lpop, true }, { "rpop", cmd_rpop, true },
    { "llen", cmd_llen, false }, { "lrange", cmd_lrange, false },
    { "hset", cmd_hset, true }, { "hget", cmd_hget, false }, { "hdel", cmd_hdel, true },
    { "hlen", cmd_hlen, false }, { "hgetall", cmd_hgetall, false },
    { "sadd", cmd_sadd, true }, { "srem", cmd_srem, true }, { "sismember", cmd_sismember, false },
    { "scard", cmd_scard, false }, { "smembers", cmd_smembers, false },
    { "zadd", cmd_zadd, true }, { "zcard", cmd_zcard, false }, { "zscore", cmd_zscore, false },
    { "zrank", cmd_zrank, false }, { "zrem", cmd_zrem, true }, { "zrange", cmd_zrange, false },
    { "subscribe", cmd_subscribe, false }, { "unsubscribe", cmd_unsubscribe, false },
    { "publish", cmd_publish, false },
    { "dbsize", cmd_dbsize, false }, { "flushall", cmd_flushall, true },
    { "save", cmd_save, false }, { "bgsave", cmd_bgsave, false },
    { "config", cmd_config, false }, { "command", cmd_command, false },
};

bool command_is_write(const char *name, size_t n) {
    for (size_t i = 0; i < sizeof table / sizeof *table; i++)
        if (eqi(name, n, table[i].name)) return table[i].write;
    return false;
}

void command_dispatch(client_ctx *c) {
    c->is_write = false;
    if (c->cmd->argc == 0) return;
    const char *name = c->cmd->argv[0];
    size_t nlen = c->cmd->argl[0];
    for (size_t i = 0; i < sizeof table / sizeof *table; i++) {
        if (eqi(name, nlen, table[i].name)) { table[i].fn(c); return; }
    }
    char msg[160];
    snprintf(msg, sizeof msg, "ERR unknown command '%.*s'", (int)nlen, name);
    reply_error(OUT(c), msg);
}
SRV_EOF
}
