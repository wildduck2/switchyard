solve_btree_split() {
  D=${PD_DIR:-/home/learner/lab/project-database/db}
  mkdir -p "$D"
  cat > "$D/split.c" <<'DB_EOF'
#include <string.h>
#include "tree.h"

/* The old root becomes the left child of a new root page, and the root pointer moves. */
st_status tree_new_root(store *s, uint32_t left, uint32_t right) {
    uint32_t no = pager_alloc(s->p);
    if (no == PAGE_NONE) return ST_FULL;
    uint8_t *root = pager_get_w(s->p, no);
    uint8_t *l = pager_get_w(s->p, left);
    uint8_t *r = pager_get_w(s->p, right);

    internal_init(root, true);
    internal_set_cell(root, 0, left, node_max_key(s, left));
    node_set_count(root, 1);
    internal_set_right(root, right);

    node_set_root(l, false);
    node_set_parent(l, no);
    node_set_parent(r, no);
    tree_set_root(s, no);
    return ST_OK;
}

/* Page left has just split in two, and right is the new half. Tell the tree about it. */
st_status tree_add_split(store *s, uint32_t left, uint32_t right) {
    if (node_is_root(pager_get(s->p, left))) return tree_new_root(s, left, right);
    return internal_insert(s, node_parent(pager_get(s->p, left)), left, right);
}

/* Insert r at index i of a full leaf by splitting it: the lower half stays, the upper half
 * moves to a new leaf on its right. */
st_status leaf_split_insert(store *s, uint32_t leafno, uint32_t i, const row *r) {
    /* lay out the 13 rows the two leaves must hold, in order, in a scratch buffer */
    uint8_t all[(LEAF_MAX + 1) * LEAF_CELL];
    uint8_t *old = pager_get_w(s->p, leafno);
    memcpy(all, leaf_cell(old, 0), i * LEAF_CELL);
    row_encode(r, all + i * LEAF_CELL);
    memcpy(all + (i + 1) * LEAF_CELL, leaf_cell(old, i), (LEAF_MAX - i) * LEAF_CELL);

    uint32_t newno = pager_alloc(s->p);
    if (newno == PAGE_NONE) return ST_FULL;
    uint8_t *right = pager_get_w(s->p, newno);
    leaf_init(right, false);

    uint32_t keep = (LEAF_MAX + 1) / 2;
    memcpy(leaf_cell(old, 0), all, keep * LEAF_CELL);
    node_set_count(old, keep);
    memcpy(leaf_cell(right, 0), all + keep * LEAF_CELL, (LEAF_MAX + 1 - keep) * LEAF_CELL);
    node_set_count(right, LEAF_MAX + 1 - keep);

    leaf_set_next(right, leaf_next(old)); /* splice into the chain of leaves */
    leaf_set_next(old, newno);
    return tree_add_split(s, leafno, newno);
}
DB_EOF
}
