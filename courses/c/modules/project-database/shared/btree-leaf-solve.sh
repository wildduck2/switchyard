solve_btree_leaf() {
  D=${PD_DIR:-/home/learner/lab/project-database/db}
  mkdir -p "$D"
  cat > "$D/leaf.c" <<'DB_EOF'
#include <string.h>
#include "node.h"

void leaf_init(uint8_t *pg, bool root) {
    memset(pg, 0, PAGE_SIZE);
    pg[0] = NODE_LEAF;
    node_set_root(pg, root);
}

/* The index of the first row whose key is >= key; node_count if every key is smaller. */
uint32_t leaf_lower_bound(const uint8_t *pg, uint32_t key) {
    uint32_t lo = 0, hi = node_count(pg);
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2;
        if (leaf_key(pg, mid) < key) lo = mid + 1;
        else hi = mid;
    }
    return lo;
}

/* Insert r at index i, sliding the rows from i on one slot to the right. The caller has
 * checked that the leaf has room and that i is the right place. */
void leaf_insert_at(uint8_t *pg, uint32_t i, const row *r) {
    uint32_t n = node_count(pg);
    memmove(leaf_cell(pg, i + 1), leaf_cell(pg, i), (n - i) * LEAF_CELL);
    row_encode(r, leaf_cell(pg, i));
    node_set_count(pg, n + 1);
}
DB_EOF
}
