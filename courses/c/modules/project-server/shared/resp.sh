# shared/resp.sh: the project-server checkpoint for the 'resp' lesson.
# prepare_resp writes the whole server as this lesson starts (prior lessons done,
# this lesson's piece stubbed). solve_resp writes the files this lesson completes.
# Both write unconditionally, so a setup is a reset and the module verifies in sequence.

prepare_resp() {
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
    /* Parse one RESP frame from the front of buf. Fill *cmd and return the bytes consumed,
     * 0 if the frame is incomplete, or -1 on a protocol error. This is the task. */
    (void)buf; (void)len;
    cmd->argv = nullptr; cmd->argl = nullptr; cmd->argc = 0;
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
  cat > /home/learner/lab/project-server/server/main.c <<'SRV_EOF'
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <signal.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include "server.h"

/* main.c: a first, blocking server. It serves one client at a time: accept a connection, read
 * bytes until a whole RESP frame is there, answer it, and loop. It is enough to prove the parser
 * against the real redis-cli; the next lesson replaces this with an epoll loop that serves many
 * clients at once. */

/* answer one parsed command: this early server knows only PING and ECHO */
static void answer(command *cmd, buffer *out) {
    if (cmd->argc == 0) return;
    if (strcasecmp(cmd->argv[0], "ping") == 0) {
        if (cmd->argc >= 2) reply_bulk(out, cmd->argv[1], cmd->argl[1]);
        else reply_simple(out, "PONG");
    } else if (strcasecmp(cmd->argv[0], "echo") == 0 && cmd->argc == 2) {
        reply_bulk(out, cmd->argv[1], cmd->argl[1]);
    } else {
        reply_error(out, "ERR unknown command");
    }
}

static void serve(int cfd) {
    buffer in = {0};
    char tmp[4096];
    for (;;) {
        ssize_t r = read(cfd, tmp, sizeof tmp);
        if (r <= 0) break;
        buf_append(&in, tmp, (size_t)r);
        size_t off = 0;
        buffer out = {0};
        for (;;) {
            command cmd;
            long used = resp_parse(in.data + off, in.len - off, &cmd);
            if (used == 0) break;                 /* wait for the rest of the frame */
            if (used < 0) { command_free(&cmd); buf_free(&out); buf_free(&in); return; }
            answer(&cmd, &out);
            command_free(&cmd);
            off += (size_t)used;
        }
        buf_consume(&in, off);
        if (out.len) { ssize_t w = write(cfd, out.data, out.len); (void)w; }
        buf_free(&out);
    }
    buf_free(&in);
}

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: %s PORT\n", argv[0]); return 1; }
    int port = atoi(argv[1]);
    signal(SIGPIPE, SIG_IGN);

    int lfd = socket(AF_INET, SOCK_STREAM, 0);
    int yes = 1;
    setsockopt(lfd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof yes);
    struct sockaddr_in addr = { .sin_family = AF_INET, .sin_port = htons((uint16_t)port) };
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(lfd, (struct sockaddr *)&addr, sizeof addr) < 0) { perror("bind"); return 1; }
    listen(lfd, 16);
    printf("listening on 127.0.0.1:%d\n", port);
    fflush(stdout);

    for (;;) {
        int cfd = accept(lfd, nullptr, nullptr);
        if (cfd < 0) continue;
        serve(cfd);                               /* one client at a time, start to finish */
        close(cfd);
    }
}
SRV_EOF
}

solve_resp() {
  mkdir -p /home/learner/lab/project-server/server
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
}
