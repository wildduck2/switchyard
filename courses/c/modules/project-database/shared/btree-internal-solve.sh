solve_btree_internal() {
  D=${PD_DIR:-/home/learner/lab/project-database/db}
  mkdir -p "$D"
  cat > "$D/internal.c" <<'DB_EOF'
#include <assert.h>
#include "tree.h"

/* Write m children and their max keys into an internal page: the last child has no key
 * of its own, it becomes the right-most pointer. */
static void fill(uint8_t *pg, const uint32_t *ch, const uint32_t *mx, uint32_t m) {
    for (uint32_t i = 0; i + 1 < m; i++) internal_set_cell(pg, i, ch[i], mx[i]);
    node_set_count(pg, m - 1);
    internal_set_right(pg, ch[m - 1]);
}

/* Page `left` split in two; `right` is the new half. Put `right` into `parent` just after left. */
st_status internal_insert(store *s, uint32_t parent, uint32_t left, uint32_t right) {
    uint8_t *p = pager_get_w(s->p, parent);
    uint32_t n = node_count(p);

    /* the parent's children with the new one after left, and the largest key under each */
    uint32_t ch[INTERNAL_MAX + 2], mx[INTERNAL_MAX + 2];
    uint32_t m = 0;
    for (uint32_t i = 0; i <= n; i++) {
        uint32_t c = internal_child(p, i);
        if (c == left) {
            ch[m] = left;
            mx[m++] = node_max_key(s, left);
            ch[m] = right;
            mx[m++] = node_max_key(s, right);
        } else {
            ch[m] = c;
            mx[m++] = i < n ? internal_key(p, i) : node_max_key(s, c);
        }
    }

    if (m <= INTERNAL_MAX + 1) { /* room: rewrite the parent with its new child */
        fill(p, ch, mx, m);
        node_set_parent(pager_get_w(s->p, right), parent);
        return ST_OK;
    }

    /* no room: the first half of the children stay, the rest move to a new internal page */
    uint32_t keep = (m + 1) / 2;
    uint32_t qno = pager_alloc(s->p);
    if (qno == PAGE_NONE) return ST_FULL;
    uint8_t *q = pager_get_w(s->p, qno);
    internal_init(q, false);
    node_set_parent(q, node_parent(p));
    fill(p, ch, mx, keep);
    fill(q, ch + keep, mx + keep, m - keep);
    for (uint32_t i = 0; i < m; i++) /* every child must point at the page that now holds it */
        node_set_parent(pager_get_w(s->p, ch[i]), i < keep ? parent : qno);
    return tree_add_split(s, parent, qno);
}
DB_EOF
}
