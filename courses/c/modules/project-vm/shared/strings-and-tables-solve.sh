# shared/strings-and-tables-solve.sh: the finished table.c for the 'strings-and-tables' lesson.
L=/home/learner/lab/project-vm/vm

solve_strings_and_tables() {
  cat > $L/table.c <<'QL_EOF'
#include "table.h"

#include "memory.h"

#define TABLE_MAX_LOAD 0.75

void table_init(Table *t) {
  t->count = 0;
  t->capacity = 0;
  t->entries = nullptr;
}

void table_free(Table *t) {
  FREE_ARRAY(Entry, t->entries, t->capacity);
  table_init(t);
}

/* The slot for key: its own, or the first tombstone/empty slot on its probe path. */
static Entry *find_entry(Entry *entries, int capacity, ObjString *key) {
  uint32_t index = key->hash & (capacity - 1);
  Entry *tombstone = nullptr;
  for (;;) {
    Entry *e = &entries[index];
    if (e->key == nullptr) {
      if (IS_NIL(e->value)) return tombstone != nullptr ? tombstone : e;
      if (tombstone == nullptr) tombstone = e;
    } else if (e->key == key) {
      return e;
    }
    index = (index + 1) & (capacity - 1);
  }
}

static void adjust_capacity(Table *t, int capacity) {
  Entry *entries = ALLOCATE(Entry, capacity);
  for (int i = 0; i < capacity; i++) {
    entries[i].key = nullptr;
    entries[i].value = NIL_VAL;
  }
  t->count = 0;
  for (int i = 0; i < t->capacity; i++) {
    Entry *e = &t->entries[i];
    if (e->key == nullptr) continue;
    Entry *dest = find_entry(entries, capacity, e->key);
    dest->key = e->key;
    dest->value = e->value;
    t->count++;
  }
  FREE_ARRAY(Entry, t->entries, t->capacity);
  t->entries = entries;
  t->capacity = capacity;
}

bool table_get(Table *t, ObjString *key, Value *out) {
  if (t->count == 0) return false;
  Entry *e = find_entry(t->entries, t->capacity, key);
  if (e->key == nullptr) return false;
  *out = e->value;
  return true;
}

bool table_set(Table *t, ObjString *key, Value value) {
  if (t->count + 1 > t->capacity * TABLE_MAX_LOAD) adjust_capacity(t, GROW_CAPACITY(t->capacity));
  Entry *e = find_entry(t->entries, t->capacity, key);
  bool is_new = e->key == nullptr;
  if (is_new && IS_NIL(e->value)) t->count++; /* reusing a tombstone keeps the count */
  e->key = key;
  e->value = value;
  return is_new;
}

bool table_delete(Table *t, ObjString *key) {
  if (t->count == 0) return false;
  Entry *e = find_entry(t->entries, t->capacity, key);
  if (e->key == nullptr) return false;
  e->key = nullptr;
  e->value = BOOL_VAL(true); /* the tombstone */
  return true;
}

ObjString *table_find_string(Table *t, const char *chars, int length, uint32_t hash) {
  if (t->count == 0) return nullptr;
  uint32_t index = hash & (t->capacity - 1);
  for (;;) {
    Entry *e = &t->entries[index];
    if (e->key == nullptr) {
      if (IS_NIL(e->value)) return nullptr;
    } else if (e->key->length == length && e->key->hash == hash &&
               memcmp(e->key->chars, chars, length) == 0) {
      return e->key;
    }
    index = (index + 1) & (t->capacity - 1);
  }
}
QL_EOF
}
