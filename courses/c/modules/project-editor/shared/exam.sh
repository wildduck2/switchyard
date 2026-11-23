# shared/exam.sh: the finished editor in the exam folder, with three new features left as stubs for the practical.
# Writes every file fresh and unconditionally, so a setup is a reset to the exam's starting state.
L=/home/learner/lab/project-editor/exam/editor

prepare_exam() {
  mkdir -p "$L"
  cat > "$L/editor.h" <<'CY_FILE'
#ifndef EDITOR_H
#define EDITOR_H

#include <stddef.h>

/* editor.h: the interface of the editor's pure core. The core is four files behind this
 * header: buffer.c (the text, an array of rows, and the edits on it), row.c (one row and
 * its rendered form), highlight.c (classifying a row's bytes into coloured spans) and
 * undo.c (edits recorded as reversible operations). main.c is the interactive shell around
 * the core: raw mode, the screen, the keyboard. It is the one file the tests leave out, so
 * everything a test checks lives behind this header. Every public name is prefixed by the
 * part it belongs to, so none collides with a caller's. */

/* ---- row: a line of text without its trailing newline ---- */
typedef struct {
    char          *chars;    /* the row's bytes, NUL-terminated, no newline */
    size_t         len;      /* bytes before the NUL */
    char          *render;   /* the row with tabs expanded, what the screen draws */
    size_t         rlen;     /* bytes in render */
    unsigned char *hl;       /* one highlight code per render byte (see hl_kind) */
} erow;

void   row_render(erow *r);                     /* (re)build render and hl from chars */
size_t row_cx_to_rx(const erow *r, size_t cx);  /* the render column a chars column sits at */
void   row_free(erow *r);

/* ---- buffer: an array of rows ---- */
typedef struct {
    erow  *rows;
    size_t nrows;
    size_t cap;
} buffer;

buffer      buf_new(void);
void        buf_free(buffer *b);
size_t      buf_nrows(const buffer *b);
const char *buf_text(const buffer *b, size_t row);   /* row's chars, or nullptr */
size_t      buf_len(const buffer *b, size_t row);    /* row's length, or 0 */

void  buf_load(buffer *b, const char *data, size_t len);   /* replace with the lines of data */
char *buf_to_text(const buffer *b, size_t *len_out);       /* every row + '\n', fresh block */

/* the editing primitives: every change to the text goes through one of these */
void buf_insert_row(buffer *b, size_t at, const char *s, size_t len);
void buf_delete_row(buffer *b, size_t at);
void buf_insert_char(buffer *b, size_t row, size_t col, int c);  /* insert c at index col */
void buf_delete_char(buffer *b, size_t row, size_t col);         /* delete the char at index col */
void buf_split_row(buffer *b, size_t row, size_t col);           /* newline: split row at col */
void buf_join_row(buffer *b, size_t row);                        /* append row+1 onto row */

/* ---- search: the next or previous match of needle from a position ---- */
typedef struct {
    bool   found;
    size_t row;
    size_t col;
} match;

#define FIND_FORWARD  1
#define FIND_BACKWARD (-1)
match buf_find(const buffer *b, const char *needle,
               size_t from_row, size_t from_col, int dir);

/* ---- highlight: a code per rendered byte of a row ---- */
typedef enum {
    HL_NORMAL = 0,
    HL_NUMBER,
    HL_STRING,
    HL_COMMENT,
    HL_KEYWORD,
} hl_kind;

/* classify r->render into r->hl for C source. in_comment says whether the row begins inside
 * a block comment left open by an earlier row; the return says whether it ends inside one. */
int hl_row(erow *r, int in_comment);

/* ---- undo: edits recorded so they can be walked back and forward ---- */
typedef struct undo undo;   /* defined in undo.c; callers never look inside */

undo *undo_new(void);
void  undo_free(undo *u);

/* each wraps a buffer primitive and records how to invert it */
void undo_insert_char(undo *u, buffer *b, size_t row, size_t col, int c);
void undo_delete_char(undo *u, buffer *b, size_t row, size_t col);
void undo_split_row(undo *u, buffer *b, size_t row, size_t col);
void undo_join_row(undo *u, buffer *b, size_t row);

bool undo_undo(undo *u, buffer *b);   /* undo the last edit; false if there is none */
bool undo_redo(undo *u, buffer *b);   /* redo the last undone edit; false if there is none */
bool undo_can_undo(const undo *u);
bool undo_can_redo(const undo *u);

/* ---- exam extensions ---- */
size_t buf_count_matches(const buffer *b, const char *needle);  /* non-overlapping matches in all rows */
size_t row_rx_to_cx(const erow *r, size_t rx);                  /* the chars index for a render column */

#endif
CY_FILE
  cat > "$L/row.c" <<'CY_FILE'
#include <stdlib.h>
#include <string.h>
#include "editor.h"

#define TAB_STOP 8

/* Expand the row's chars into render, turning each tab into spaces up to the next tab stop,
 * and give hl one byte per rendered byte, all HL_NORMAL until the highlighter runs. */
void row_render(erow *r) {
    size_t tabs = 0;
    for (size_t i = 0; i < r->len; i++)
        if (r->chars[i] == '\t') tabs++;

    free(r->render);
    r->render = malloc(r->len + tabs * (TAB_STOP - 1) + 1);
    size_t k = 0;
    for (size_t i = 0; i < r->len; i++) {
        if (r->chars[i] == '\t') {
            r->render[k++] = ' ';
            while (k % TAB_STOP != 0) r->render[k++] = ' ';
        } else {
            r->render[k++] = r->chars[i];
        }
    }
    r->render[k] = '\0';
    r->rlen = k;

    free(r->hl);
    r->hl = malloc(k ? k : 1);
    memset(r->hl, HL_NORMAL, k);
}

/* A tab counts for one byte in chars but up to TAB_STOP columns on screen, so the cursor's
 * chars index and its screen column are not the same number once a line holds a tab. */
size_t row_cx_to_rx(const erow *r, size_t cx) {
    size_t rx = 0;
    for (size_t i = 0; i < cx && i < r->len; i++) {
        if (r->chars[i] == '\t') rx += (TAB_STOP - 1) - (rx % TAB_STOP);
        rx++;
    }
    return rx;
}

void row_free(erow *r) {
    free(r->chars);
    free(r->render);
    free(r->hl);
    r->chars = r->render = nullptr;
    r->hl = nullptr;
    r->len = r->rlen = 0;
}

size_t row_rx_to_cx(const erow *r, size_t rx) {
    /* TODO: walk chars, tracking the render column, and return the chars index at rx. */
    (void)r; (void)rx;
    return 0;
}
CY_FILE
  cat > "$L/buffer.c" <<'CY_FILE'
#include <stdlib.h>
#include <string.h>
#include "editor.h"

buffer buf_new(void) {
    return (buffer){ .rows = nullptr, .nrows = 0, .cap = 0 };
}

void buf_free(buffer *b) {
    for (size_t i = 0; i < b->nrows; i++) row_free(&b->rows[i]);
    free(b->rows);
    *b = buf_new();
}

size_t buf_nrows(const buffer *b) { return b->nrows; }

const char *buf_text(const buffer *b, size_t row) {
    return row < b->nrows ? b->rows[row].chars : nullptr;
}

size_t buf_len(const buffer *b, size_t row) {
    return row < b->nrows ? b->rows[row].len : 0;
}

void buf_insert_row(buffer *b, size_t at, const char *s, size_t len) {
    if (at > b->nrows) return;
    if (b->nrows == b->cap) {
        b->cap = b->cap ? b->cap * 2 : 8;
        b->rows = realloc(b->rows, b->cap * sizeof(erow));
    }
    memmove(&b->rows[at + 1], &b->rows[at], (b->nrows - at) * sizeof(erow));

    erow *r = &b->rows[at];
    r->len = len;
    r->chars = malloc(len + 1);
    memcpy(r->chars, s, len);
    r->chars[len] = '\0';
    r->render = nullptr;
    r->rlen = 0;
    r->hl = nullptr;
    row_render(r);

    b->nrows++;
}

void buf_delete_row(buffer *b, size_t at) {
    if (at >= b->nrows) return;
    row_free(&b->rows[at]);
    memmove(&b->rows[at], &b->rows[at + 1], (b->nrows - at - 1) * sizeof(erow));
    b->nrows--;
}

void buf_insert_char(buffer *b, size_t row, size_t col, int c) {
    if (row >= b->nrows) return;
    erow *r = &b->rows[row];
    if (col > r->len) col = r->len;
    r->chars = realloc(r->chars, r->len + 2);
    memmove(&r->chars[col + 1], &r->chars[col], r->len - col + 1);   /* move the NUL too */
    r->chars[col] = (char)c;
    r->len++;
    row_render(r);
}

void buf_delete_char(buffer *b, size_t row, size_t col) {
    if (row >= b->nrows) return;
    erow *r = &b->rows[row];
    if (col >= r->len) return;
    memmove(&r->chars[col], &r->chars[col + 1], r->len - col);       /* move the NUL too */
    r->len--;
    row_render(r);
}

void buf_split_row(buffer *b, size_t row, size_t col) {
    if (row >= b->nrows) return;
    erow *r = &b->rows[row];
    if (col > r->len) col = r->len;
    buf_insert_row(b, row + 1, &r->chars[col], r->len - col);
    r = &b->rows[row];   /* insert_row may have moved the array */
    r->len = col;
    r->chars[col] = '\0';
    row_render(r);
}

void buf_join_row(buffer *b, size_t row) {
    if (row + 1 >= b->nrows) return;
    erow *r = &b->rows[row];
    erow *n = &b->rows[row + 1];
    r->chars = realloc(r->chars, r->len + n->len + 1);
    memcpy(&r->chars[r->len], n->chars, n->len);
    r->len += n->len;
    r->chars[r->len] = '\0';
    row_render(r);
    buf_delete_row(b, row + 1);
}

void buf_load(buffer *b, const char *data, size_t len) {
    buf_free(b);
    size_t start = 0;
    for (size_t i = 0; i < len; i++) {
        if (data[i] == '\n') {
            size_t l = i - start;
            if (l > 0 && data[start + l - 1] == '\r') l--;
            buf_insert_row(b, b->nrows, &data[start], l);
            start = i + 1;
        }
    }
    if (start < len) {
        size_t l = len - start;
        if (l > 0 && data[start + l - 1] == '\r') l--;
        buf_insert_row(b, b->nrows, &data[start], l);
    }
}

char *buf_to_text(const buffer *b, size_t *len_out) {
    size_t total = 0;
    for (size_t i = 0; i < b->nrows; i++) total += b->rows[i].len + 1;
    char *out = malloc(total ? total : 1);
    size_t k = 0;
    for (size_t i = 0; i < b->nrows; i++) {
        memcpy(&out[k], b->rows[i].chars, b->rows[i].len);
        k += b->rows[i].len;
        out[k++] = '\n';
    }
    if (len_out) *len_out = total;
    return out;
}

match buf_find(const buffer *b, const char *needle,
               size_t from_row, size_t from_col, int dir) {
    if (needle[0] == '\0' || b->nrows == 0)
        return (match){ .found = false, .row = 0, .col = 0 };

    if (dir >= 0) {
        for (size_t row = from_row; row < b->nrows; row++) {
            const char *s = b->rows[row].chars;
            size_t start = (row == from_row) ? from_col : 0;
            if (start > b->rows[row].len) start = b->rows[row].len;
            const char *hit = strstr(s + start, needle);
            if (hit) return (match){ .found = true, .row = row, .col = (size_t)(hit - s) };
        }
    } else {
        for (size_t row = from_row + 1; row-- > 0; ) {
            const char *s = b->rows[row].chars;
            size_t limit = (row == from_row) ? from_col : b->rows[row].len + 1;
            const char *best = nullptr;
            for (const char *p = s; (p = strstr(p, needle)); p++) {
                if ((size_t)(p - s) < limit) best = p;
                else break;
            }
            if (best) return (match){ .found = true, .row = row, .col = (size_t)(best - s) };
        }
    }
    return (match){ .found = false, .row = 0, .col = 0 };
}

size_t buf_count_matches(const buffer *b, const char *needle) {
    /* TODO: count non-overlapping occurrences of needle across every row. */
    (void)b; (void)needle;
    return 0;
}
CY_FILE
  cat > "$L/highlight.c" <<'CY_FILE'
#include <ctype.h>
#include <string.h>
#include "editor.h"

/* A small C keyword set, enough to colour real source. The list ends at nullptr. */
static const char *keywords[] = {
    "auto", "break", "case", "char", "const", "continue", "default", "do", "double",
    "else", "enum", "extern", "float", "for", "goto", "if", "inline", "int", "long",
    "register", "restrict", "return", "short", "signed", "sizeof", "static", "struct",
    "switch", "typedef", "union", "unsigned", "void", "volatile", "while",
    "bool", "true", "false", "nullptr", "size_t", nullptr
};

/* A separator is where one token ends and another begins: a keyword or number is only
 * recognised when a separator (or the start of the line) comes just before it. */
static int is_sep(int c) {
    return c == '\0' || isspace(c) || strchr(",.()+-/*=~%<>[]{};:&|!?^", c) != nullptr;
}

int hl_row(erow *r, int in_comment) {
    unsigned char *hl = r->hl;
    const char   *s = r->render;
    size_t         n = r->rlen;
    if (!hl) return in_comment;

    int    prev_sep = 1;      /* the start of a line counts as a separator */
    int    in_string = 0;
    char   quote = 0;
    size_t i = 0;

    while (i < n) {
        unsigned char c = (unsigned char)s[i];
        unsigned char prev_hl = (i > 0) ? hl[i - 1] : HL_NORMAL;

        if (in_comment) {
            hl[i] = HL_COMMENT;
            if (c == '*' && i + 1 < n && s[i + 1] == '/') {
                hl[i + 1] = HL_COMMENT;
                i += 2;
                in_comment = 0;
                prev_sep = 1;
            } else {
                i++;
            }
            continue;
        }

        if (in_string) {
            hl[i] = HL_STRING;
            if (c == '\\' && i + 1 < n) { hl[i + 1] = HL_STRING; i += 2; continue; }
            if (c == quote) in_string = 0;
            i++;
            prev_sep = 1;
            continue;
        }

        if (c == '/' && i + 1 < n && s[i + 1] == '/') {   /* line comment to end of row */
            memset(&hl[i], HL_COMMENT, n - i);
            break;
        }
        if (c == '/' && i + 1 < n && s[i + 1] == '*') {   /* block comment opens */
            hl[i] = HL_COMMENT;
            hl[i + 1] = HL_COMMENT;
            i += 2;
            in_comment = 1;
            continue;
        }
        if (c == '"' || c == '\'') {
            in_string = 1;
            quote = (char)c;
            hl[i] = HL_STRING;
            i++;
            prev_sep = 0;
            continue;
        }
        if (isdigit(c) && (prev_sep || prev_hl == HL_NUMBER)) {
            hl[i] = HL_NUMBER;
            i++;
            prev_sep = 0;
            continue;
        }
        if (c == '.' && prev_hl == HL_NUMBER) {   /* the dot in 3.14 */
            hl[i] = HL_NUMBER;
            i++;
            prev_sep = 0;
            continue;
        }
        if (prev_sep && !is_sep(c)) {             /* a word: keyword or not */
            size_t j = i;
            while (j < n && !is_sep((unsigned char)s[j])) j++;
            size_t wlen = j - i;
            for (int k = 0; keywords[k]; k++) {
                if (strlen(keywords[k]) == wlen && strncmp(&s[i], keywords[k], wlen) == 0) {
                    memset(&hl[i], HL_KEYWORD, wlen);
                    break;
                }
            }
            i = j;
            prev_sep = (i < n) ? is_sep((unsigned char)s[i]) : 1;
            continue;
        }

        prev_sep = is_sep(c);
        i++;
    }

    return in_comment;
}
CY_FILE
  cat > "$L/undo.c" <<'CY_FILE'
#include <stdlib.h>
#include "editor.h"

/* Each edit is recorded as the small fact needed to undo it, and to redo it after an undo.
 * An inserted char undoes by deleting at the same place; a deleted char undoes by inserting
 * the byte back; a split undoes by joining; a join undoes by splitting at the old boundary. */
typedef enum { OP_INSERT, OP_DELETE, OP_SPLIT, OP_JOIN } op_kind;

typedef struct {
    op_kind kind;
    size_t  row;
    size_t  col;
    int     ch;
} op;

struct undo {
    op    *done;   size_t ndone; size_t cap_done;   /* edits that have happened */
    op    *redo;   size_t nredo; size_t cap_redo;   /* edits undone, waiting to redo */
};

static void push(op **arr, size_t *n, size_t *cap, op o) {
    if (*n == *cap) {
        *cap = *cap ? *cap * 2 : 16;
        *arr = realloc(*arr, *cap * sizeof(op));
    }
    (*arr)[(*n)++] = o;
}

undo *undo_new(void) { return calloc(1, sizeof(struct undo)); }

void undo_free(undo *u) {
    if (!u) return;
    free(u->done);
    free(u->redo);
    free(u);
}

/* A fresh edit clears the redo stack: once you type after undoing, there is nothing to redo. */
static void record(undo *u, op o) {
    push(&u->done, &u->ndone, &u->cap_done, o);
    u->nredo = 0;
}

void undo_insert_char(undo *u, buffer *b, size_t row, size_t col, int c) {
    buf_insert_char(b, row, col, c);
    record(u, (op){ OP_INSERT, row, col, c });
}

void undo_delete_char(undo *u, buffer *b, size_t row, size_t col) {
    int ch = (unsigned char)buf_text(b, row)[col];
    buf_delete_char(b, row, col);
    record(u, (op){ OP_DELETE, row, col, ch });
}

void undo_split_row(undo *u, buffer *b, size_t row, size_t col) {
    buf_split_row(b, row, col);
    record(u, (op){ OP_SPLIT, row, col, 0 });
}

void undo_join_row(undo *u, buffer *b, size_t row) {
    size_t col = buf_len(b, row);
    buf_join_row(b, row);
    record(u, (op){ OP_JOIN, row, col, 0 });
}

static void apply_inverse(buffer *b, op o) {
    switch (o.kind) {
        case OP_INSERT: buf_delete_char(b, o.row, o.col); break;
        case OP_DELETE: buf_insert_char(b, o.row, o.col, o.ch); break;
        case OP_SPLIT:  buf_join_row(b, o.row); break;
        case OP_JOIN:   buf_split_row(b, o.row, o.col); break;
    }
}

static void apply_forward(buffer *b, op o) {
    switch (o.kind) {
        case OP_INSERT: buf_insert_char(b, o.row, o.col, o.ch); break;
        case OP_DELETE: buf_delete_char(b, o.row, o.col); break;
        case OP_SPLIT:  buf_split_row(b, o.row, o.col); break;
        case OP_JOIN:   buf_join_row(b, o.row); break;
    }
}

bool undo_undo(undo *u, buffer *b) {
    if (u->ndone == 0) return false;
    op o = u->done[--u->ndone];
    apply_inverse(b, o);
    push(&u->redo, &u->nredo, &u->cap_redo, o);
    return true;
}

bool undo_redo(undo *u, buffer *b) {
    if (u->nredo == 0) return false;
    op o = u->redo[--u->nredo];
    apply_forward(b, o);
    push(&u->done, &u->ndone, &u->cap_done, o);
    return true;
}

bool undo_can_undo(const undo *u) { return u->ndone > 0; }
bool undo_can_redo(const undo *u) { return u->nredo > 0; }
CY_FILE
  cat > "$L/main.c" <<'CY_FILE'
#define _GNU_SOURCE
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <termios.h>
#include <unistd.h>
#include <sys/ioctl.h>
#include "editor.h"

#define EDITOR_VERSION "0.9"
#define TAB_STOP 8
#define QUIT_TIMES 1   /* extra Ctrl-Q presses needed to quit a modified file */

enum key {
    KEY_BACKSPACE = 127,
    KEY_LEFT = 1000, KEY_RIGHT, KEY_UP, KEY_DOWN,
    KEY_DEL, KEY_HOME, KEY_END, KEY_PAGE_UP, KEY_PAGE_DOWN
};
#define CTRL(k) ((k) & 0x1f)

struct editor {
    buffer buf;
    undo  *hist;
    size_t cx, cy;             /* cursor in chars: column, row */
    size_t rx;                 /* cursor's render column */
    size_t rowoff, coloff;     /* scroll offsets */
    int    rows, cols;         /* screen size (text area excludes 2 lines) */
    char  *filename;
    int    dirty;
    char   msg[120];
    struct termios orig;
};
static struct editor E;

/* ---- a growable output string, so a whole frame is one write() ---- */
struct abuf { char *b; size_t len; };
static void ab_append(struct abuf *a, const char *s, size_t n) {
    char *nb = realloc(a->b, a->len + n);
    if (!nb) return;
    memcpy(&nb[a->len], s, n);
    a->b = nb;
    a->len += n;
}
static void ab_free(struct abuf *a) { free(a->b); }

/* ---- terminal ---- */
static void disable_raw(void) { tcsetattr(STDIN_FILENO, TCSAFLUSH, &E.orig); }

static void die(const char *s) {
    write(STDOUT_FILENO, "\x1b[2J\x1b[H", 7);
    perror(s);
    exit(1);
}

static void enable_raw(void) {
    if (tcgetattr(STDIN_FILENO, &E.orig) == -1) die("tcgetattr");
    atexit(disable_raw);
    struct termios raw = E.orig;
    raw.c_iflag &= ~(BRKINT | ICRNL | INPCK | ISTRIP | IXON);
    raw.c_oflag &= ~(OPOST);
    raw.c_cflag |= (CS8);
    raw.c_lflag &= ~(ECHO | ICANON | IEXTEN | ISIG);
    raw.c_cc[VMIN] = 0;
    raw.c_cc[VTIME] = 1;
    if (tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw) == -1) die("tcsetattr");
}

static int read_key(void) {
    char c;
    ssize_t n;
    while ((n = read(STDIN_FILENO, &c, 1)) != 1)
        if (n == -1 && errno != EAGAIN) die("read");

    if (c != '\x1b') return (unsigned char)c;

    char seq[3];
    if (read(STDIN_FILENO, &seq[0], 1) != 1) return '\x1b';
    if (read(STDIN_FILENO, &seq[1], 1) != 1) return '\x1b';
    if (seq[0] == '[') {
        if (seq[1] >= '0' && seq[1] <= '9') {
            if (read(STDIN_FILENO, &seq[2], 1) != 1) return '\x1b';
            if (seq[2] == '~') switch (seq[1]) {
                case '1': return KEY_HOME;
                case '3': return KEY_DEL;
                case '4': return KEY_END;
                case '5': return KEY_PAGE_UP;
                case '6': return KEY_PAGE_DOWN;
                case '7': return KEY_HOME;
                case '8': return KEY_END;
            }
        } else switch (seq[1]) {
            case 'A': return KEY_UP;
            case 'B': return KEY_DOWN;
            case 'C': return KEY_RIGHT;
            case 'D': return KEY_LEFT;
            case 'H': return KEY_HOME;
            case 'F': return KEY_END;
        }
    } else if (seq[0] == 'O') {
        switch (seq[1]) { case 'H': return KEY_HOME; case 'F': return KEY_END; }
    }
    return '\x1b';
}

static void get_window_size(void) {
    struct winsize ws;
    if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == -1 || ws.ws_col == 0) {
        E.cols = 80;   /* fall back so a pipe or odd terminal still works */
        E.rows = 24;
    } else {
        E.cols = ws.ws_col;
        E.rows = ws.ws_row;
    }
    E.rows -= 2;   /* leave room for the status bar and the message line */
}

/* ---- status message ---- */
static void set_status_message(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(E.msg, sizeof(E.msg), fmt, ap);
    va_end(ap);
}

/* ---- rendering ---- */
static void scroll(void) {
    E.rx = 0;
    if (E.cy < buf_nrows(&E.buf)) {
        erow r = { .chars = (char *)buf_text(&E.buf, E.cy), .len = buf_len(&E.buf, E.cy) };
        E.rx = row_cx_to_rx(&r, E.cx);
    }
    if (E.cy < E.rowoff) E.rowoff = E.cy;
    if (E.cy >= E.rowoff + (size_t)E.rows) E.rowoff = E.cy - E.rows + 1;
    if (E.rx < E.coloff) E.coloff = E.rx;
    if (E.rx >= E.coloff + (size_t)E.cols) E.coloff = E.rx - E.cols + 1;
}

static const char *hl_colour(unsigned char h) {
    switch (h) {
        case HL_NUMBER:  return "\x1b[31m";   /* red */
        case HL_STRING:  return "\x1b[35m";   /* magenta */
        case HL_COMMENT: return "\x1b[36m";   /* cyan */
        case HL_KEYWORD: return "\x1b[33m";   /* yellow */
        default:         return "\x1b[39m";   /* default */
    }
}

static void draw_rows(struct abuf *a) {
    int in_comment = 0;
    for (int y = 0; y < E.rows; y++) {
        size_t filerow = E.rowoff + (size_t)y;
        if (filerow >= buf_nrows(&E.buf)) {
            if (buf_nrows(&E.buf) == 0 && y == E.rows / 3) {
                char welcome[80];
                int wl = snprintf(welcome, sizeof(welcome),
                                  "editor -- version %s", EDITOR_VERSION);
                if (wl > E.cols) wl = E.cols;
                int pad = (E.cols - wl) / 2;
                if (pad) { ab_append(a, "~", 1); pad--; }
                while (pad--) ab_append(a, " ", 1);
                ab_append(a, welcome, (size_t)wl);
            } else {
                ab_append(a, "~", 1);
            }
        } else {
            /* render this row, highlight it (threading the block-comment state), draw the
             * visible slice with colour runs */
            erow r = { .chars = (char *)buf_text(&E.buf, filerow),
                       .len = buf_len(&E.buf, filerow) };
            row_render(&r);
            in_comment = hl_row(&r, in_comment);
            size_t len = r.rlen > E.coloff ? r.rlen - E.coloff : 0;
            if (len > (size_t)E.cols) len = (size_t)E.cols;
            const char *rp = r.render + E.coloff;
            unsigned char *hp = r.hl + E.coloff;
            int cur = -1;
            for (size_t j = 0; j < len; j++) {
                if ((int)hp[j] != cur) {
                    cur = hp[j];
                    const char *col = hl_colour(hp[j]);
                    ab_append(a, col, strlen(col));
                }
                ab_append(a, &rp[j], 1);
            }
            ab_append(a, "\x1b[39m", 5);
            free(r.render);   /* chars is borrowed from the buffer; free only what render made */
            free(r.hl);
        }
        ab_append(a, "\x1b[K", 3);   /* clear to end of line */
        ab_append(a, "\r\n", 2);
    }
}

static void draw_status_bar(struct abuf *a) {
    ab_append(a, "\x1b[7m", 4);
    char left[120], right[40];
    int ll = snprintf(left, sizeof(left), "%.40s - %zu lines%s",
                      E.filename ? E.filename : "[no name]",
                      buf_nrows(&E.buf), E.dirty ? " (modified)" : "");
    int rl = snprintf(right, sizeof(right), "%zu/%zu", E.cy + 1, buf_nrows(&E.buf));
    if (ll > E.cols) ll = E.cols;
    ab_append(a, left, (size_t)ll);
    for (int i = ll; i < E.cols; i++) {
        if (E.cols - i == rl) { ab_append(a, right, (size_t)rl); break; }
        ab_append(a, " ", 1);
    }
    ab_append(a, "\x1b[m", 3);
    ab_append(a, "\r\n", 2);
}

static void draw_message_bar(struct abuf *a) {
    ab_append(a, "\x1b[K", 3);
    size_t len = strlen(E.msg);
    if (len > (size_t)E.cols) len = (size_t)E.cols;
    ab_append(a, E.msg, len);
}

static void refresh_screen(void) {
    scroll();
    struct abuf a = { .b = nullptr, .len = 0 };
    ab_append(&a, "\x1b[?25l", 6);   /* hide the cursor while we redraw */
    ab_append(&a, "\x1b[H", 3);      /* home */
    draw_rows(&a);
    draw_status_bar(&a);
    draw_message_bar(&a);
    char buf[32];
    int n = snprintf(buf, sizeof(buf), "\x1b[%zu;%zuH",
                     (E.cy - E.rowoff) + 1, (E.rx - E.coloff) + 1);
    ab_append(&a, buf, (size_t)n);
    ab_append(&a, "\x1b[?25h", 6);   /* show the cursor */
    write(STDOUT_FILENO, a.b, a.len);
    ab_free(&a);
}

/* ---- a one-line prompt in the message bar ---- */
static char *prompt(const char *fmt, void (*cb)(char *, int)) {
    size_t cap = 128, len = 0;
    char *buf = malloc(cap);
    buf[0] = '\0';
    for (;;) {
        set_status_message(fmt, buf);
        refresh_screen();
        int c = read_key();
        if (c == KEY_DEL || c == CTRL('h') || c == KEY_BACKSPACE) {
            if (len) buf[--len] = '\0';
        } else if (c == '\x1b') {
            set_status_message("");
            if (cb) cb(buf, c);
            free(buf);
            return nullptr;
        } else if (c == '\r') {
            if (len) { set_status_message(""); if (cb) cb(buf, c); return buf; }
        } else if (!iscntrl(c) && c < 128) {
            if (len + 1 >= cap) { cap *= 2; buf = realloc(buf, cap); }
            buf[len++] = (char)c;
            buf[len] = '\0';
        }
        if (cb) cb(buf, c);
    }
}

/* ---- editing, every change through the undo layer ---- */
static void insert_char(int c) {
    if (E.cy == buf_nrows(&E.buf)) buf_insert_row(&E.buf, E.cy, "", 0);
    undo_insert_char(E.hist, &E.buf, E.cy, E.cx, c);
    E.cx++;
    E.dirty = 1;
}

static void insert_newline(void) {
    if (E.cy == buf_nrows(&E.buf)) buf_insert_row(&E.buf, E.cy, "", 0);
    undo_split_row(E.hist, &E.buf, E.cy, E.cx);
    E.cy++;
    E.cx = 0;
    E.dirty = 1;
}

static void del_char(void) {
    if (E.cy == buf_nrows(&E.buf)) return;
    if (E.cx == 0 && E.cy == 0) return;
    if (E.cx > 0) {
        undo_delete_char(E.hist, &E.buf, E.cy, E.cx - 1);
        E.cx--;
    } else {
        E.cx = buf_len(&E.buf, E.cy - 1);
        undo_join_row(E.hist, &E.buf, E.cy - 1);
        E.cy--;
    }
    E.dirty = 1;
}

/* ---- file i/o ---- */
static void editor_open(const char *filename) {
    free(E.filename);
    E.filename = strdup(filename);
    FILE *fp = fopen(filename, "r");
    if (!fp) { set_status_message("new file"); return; }
    if (fseek(fp, 0, SEEK_END) == 0) {
        long sz = ftell(fp);
        rewind(fp);
        if (sz > 0) {
            char *data = malloc((size_t)sz);
            size_t got = fread(data, 1, (size_t)sz, fp);
            buf_load(&E.buf, data, got);
            free(data);
        }
    }
    fclose(fp);
    E.dirty = 0;
}

static void editor_save(void) {
    if (!E.filename) {
        E.filename = prompt("Save as: %s (ESC to cancel)", nullptr);
        if (!E.filename) { set_status_message("save cancelled"); return; }
    }
    size_t len;
    char *text = buf_to_text(&E.buf, &len);
    int fd = open(E.filename, O_RDWR | O_CREAT | O_TRUNC, 0644);
    if (fd != -1) {
        if (write(fd, text, len) == (ssize_t)len) {
            close(fd);
            free(text);
            E.dirty = 0;
            set_status_message("%zu bytes written to disk", len);
            return;
        }
        close(fd);
    }
    free(text);
    set_status_message("save failed: %s", strerror(errno));
}

/* ---- incremental search ---- */
static void find_cb(char *query, int key) {
    static size_t last_row = 0, last_col = 0;
    static int direction = 1;
    if (key == '\r' || key == '\x1b') { last_row = 0; last_col = 0; direction = 1; return; }
    if (key == KEY_RIGHT || key == KEY_DOWN) direction = 1;
    else if (key == KEY_LEFT || key == KEY_UP) direction = -1;
    else { last_row = E.cy; last_col = E.cx; direction = 1; }
    if (query[0] == '\0') return;

    size_t fr = last_row, fc = last_col;
    if (direction == 1) fc = (key == KEY_RIGHT || key == KEY_DOWN) ? last_col + 1 : last_col;
    match m = buf_find(&E.buf, query, fr, fc, direction);
    if (!m.found && direction == 1) m = buf_find(&E.buf, query, 0, 0, 1);   /* wrap */
    if (m.found) {
        E.cy = m.row;
        E.cx = m.col;
        last_row = m.row;
        last_col = m.col;
        E.rowoff = buf_nrows(&E.buf);   /* scroll() then puts the match on the top row */
    }
}

static void editor_find(void) {
    size_t scx = E.cx, scy = E.cy, sco = E.coloff, sro = E.rowoff;
    char *q = prompt("Search: %s (arrows, ESC to cancel)", find_cb);
    if (q) free(q);
    else { E.cx = scx; E.cy = scy; E.coloff = sco; E.rowoff = sro; }
}

/* ---- keyboard ---- */
static void move_cursor(int key) {
    size_t rowlen;
    switch (key) {
        case KEY_LEFT:
            if (E.cx != 0) E.cx--;
            else if (E.cy > 0) { E.cy--; E.cx = buf_len(&E.buf, E.cy); }
            break;
        case KEY_RIGHT:
            if (E.cy < buf_nrows(&E.buf) && E.cx < buf_len(&E.buf, E.cy)) E.cx++;
            else if (E.cy < buf_nrows(&E.buf)) { E.cy++; E.cx = 0; }
            break;
        case KEY_UP:    if (E.cy > 0) E.cy--; break;
        case KEY_DOWN:  if (E.cy < buf_nrows(&E.buf)) E.cy++; break;
    }
    rowlen = E.cy < buf_nrows(&E.buf) ? buf_len(&E.buf, E.cy) : 0;
    if (E.cx > rowlen) E.cx = rowlen;
}

static void process_keypress(void) {
    static int quit_times = QUIT_TIMES;
    int c = read_key();
    switch (c) {
        case '\r':
            insert_newline();
            break;
        case CTRL('q'):
            if (E.dirty && quit_times > 0) {
                set_status_message("WARNING! Unsaved changes. Press Ctrl-Q %d more time%s to quit.",
                                   quit_times, quit_times == 1 ? "" : "s");
                quit_times--;
                return;
            }
            write(STDOUT_FILENO, "\x1b[H", 3);
            exit(0);
        case CTRL('s'):
            editor_save();
            break;
        case CTRL('f'):
            editor_find();
            break;
        case CTRL('z'):
            if (undo_undo(E.hist, &E.buf)) { E.dirty = 1; set_status_message("undid one change"); }
            else set_status_message("nothing to undo");
            break;
        case CTRL('y'):
            if (undo_redo(E.hist, &E.buf)) { E.dirty = 1; set_status_message("redid one change"); }
            else set_status_message("nothing to redo");
            break;
        case KEY_HOME: E.cx = 0; break;
        case KEY_END:  if (E.cy < buf_nrows(&E.buf)) E.cx = buf_len(&E.buf, E.cy); break;
        case KEY_BACKSPACE:
        case CTRL('h'):
            del_char();
            break;
        case KEY_DEL:
            move_cursor(KEY_RIGHT);
            del_char();
            break;
        case KEY_PAGE_UP:
        case KEY_PAGE_DOWN: {
            int times = E.rows;
            while (times--) move_cursor(c == KEY_PAGE_UP ? KEY_UP : KEY_DOWN);
            break;
        }
        case KEY_UP: case KEY_DOWN: case KEY_LEFT: case KEY_RIGHT:
            move_cursor(c);
            break;
        case CTRL('l'):
        case '\x1b':
            break;
        default:
            if (!iscntrl(c) && c < 128) insert_char(c);
            break;
    }
    quit_times = QUIT_TIMES;
}

int main(int argc, char *argv[]) {
    E.buf = buf_new();
    E.hist = undo_new();
    enable_raw();
    get_window_size();
    if (argc >= 2) editor_open(argv[1]);
    set_status_message("HELP: Ctrl-S save | Ctrl-Q quit | Ctrl-F find | Ctrl-Z undo");
    for (;;) {
        refresh_screen();
        process_keypress();
    }
}
CY_FILE
}
