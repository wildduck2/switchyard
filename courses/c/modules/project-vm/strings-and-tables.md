---
id: strings-and-tables
title: "Strings and hash tables"
summary: "Write an open-addressing hash table with tombstones, intern every string so equal strings are one object, and store global variables in a table."
minutes: 30
objectives:
  - "Build an open-addressing hash table with linear probing, a load factor and tombstones"
  - "Intern strings so that two equal strings are the same object and equality is a pointer compare"
  - "Explain how global variables become table lookups keyed by interned names"
sources:
  - title: "Crafting Interpreters: Hash Tables"
    url: https://craftinginterpreters.com/hash-tables.html
  - title: "Crafting Interpreters: Global Variables"
    url: https://craftinginterpreters.com/global-variables.html
  - title: "Wikipedia: Open addressing"
    url: https://en.wikipedia.org/wiki/Open_addressing
resources:
  - title: "Crafting Interpreters: Optimization"
    url: https://craftinginterpreters.com/optimization.html
    kind: book
    note: "Measures the table and string choices made here, and what they cost."
---

Locals are stack slots because the compiler can count them. Global variables cannot be counted
that way: a global can be defined by code that runs far away from the code that uses it, in
any order, so the VM has to find it **by name at run time**. That is a lookup from a string to
a value, which is the job of a **hash table**. This lesson writes one, uses it for globals, and
uses it a second time to make strings cheap to compare.

## Open addressing

A hash table keeps an array of **entries**. To store a key, hash it to a number, reduce that
number to an index into the array, and put the entry there. Two keys can land on the same index, a
**collision**, and the table needs a rule for what to do. **Open addressing** says: look at the
next slot, and the next, until you find a free one. That is **linear probing**.

```c
typedef struct {
  ObjString *key;   /* nullptr: empty, or a tombstone when value is true */
  Value value;
} Entry;

typedef struct {
  int count;        /* live entries plus tombstones */
  int capacity;
  Entry *entries;
} Table;
```

The capacity is always a power of two, so turning a hash into an index is a bitwise AND with
`capacity - 1` instead of a slow remainder. `find_entry` is the heart of the table. It walks
from the key's index until it finds the key or an empty slot, and returns that slot:

```c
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
```

The comparison `e->key == key` is a **pointer** compare. That is correct only because every key
is an **interned** string, which comes below. Because the loop only ends at an empty slot, the
table must never be completely full. It grows when it is three-quarters full: that fraction is the
**load factor**, 0.75. Growing allocates a bigger array and **re-inserts** every live entry, because
each entry's index depends on the capacity.

```console
$ gcc -std=c23 -Wall -Wextra ../m6.c $(ls *.c | grep -v main.c) -I. -o m6 && ./m6
after key0  count= 1 capacity= 8
after key1  count= 2 capacity= 8
after key2  count= 3 capacity= 8
after key3  count= 4 capacity= 8
after key4  count= 5 capacity= 8
after key5  count= 6 capacity= 8
after key6  count= 7 capacity=16
after key7  count= 8 capacity=16
after key8  count= 9 capacity=16
after key9  count=10 capacity=16
after delete key3: count=10 capacity=16 (a tombstone still counts)
```

The seventh key arrives when `count + 1 = 7` exceeds `8 * 0.75 = 6`, so the table doubles.

## Deleting needs tombstones

Deleting an entry by emptying its slot would break lookups. Suppose `a` and `b` collide, and `b`
was placed one slot after `a`. Remove `a`, and a search for `b` starts at `a`'s slot, finds it
empty, and concludes `b` is absent, although it is one step further on. So a deleted slot is not
emptied: it becomes a **tombstone**, a marker that says "something was here, keep probing".
This table marks one by setting `key` to `nullptr` and `value` to `true`; a real empty slot has
a `nil` value. `find_entry` returns the first tombstone it passed if the key is absent, so an
insert reuses dead slots. Tombstones count toward the load factor, which is why the count in the
output above did not drop on delete: they still lengthen probe chains, and the next growth
rebuilds the table without them.

## Interning

Strings are compared constantly: globals are looked up by name, and `==` can compare two. Comparing
bytes each time is slow. **Interning** makes the comparison free: the VM keeps one table of
**every string it has ever made**, and `string_copy` consults it first. If the string already
exists, it returns that object; if not, it creates one and records it. Afterward two strings with
the same characters are **the same object**, so equality is a pointer compare and a table key is
just a pointer.

```c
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
```

This is the one lookup that compares **bytes**, because it runs before the string exists as an
object. It checks length and hash first so `memcmp` rarely runs. The intern table is a `Table`
used as a set: the keys are the strings and the values are `nil`. `string_copy` now looks the
text up, and `values_equal` for two objects becomes `AS_OBJ(a) == AS_OBJ(b)`.

## Globals

The VM owns a second table, `vm.globals`, from names to values. The compiler turns a top-level
`var x = 1;` into a constant holding the **interned name** `"x"` and `OP_DEFINE_GLOBAL`; a read
is `OP_GET_GLOBAL`; an assignment is `OP_SET_GLOBAL`. A top-level `var` is no longer an error.
Assignment is the subtle one. `table_set` returns true when the key is new, and assigning to a
global that was never defined must be an error, so `OP_SET_GLOBAL` deletes the accidental entry
and reports it:

```console
$ printf 'var a = 1;\nvar b = 2;\na = a + b;\nprint a;\nvar i = 0; var total = 0;\nwhile (i < 5) { total = total + i; i = i + 1; }\nprint total;\nprint "a" + "b" == "ab";\n' | ./prog
3
10
true
$ printf 'x = 1;\n' | ./prog
Undefined variable 'x'.
[line 1] in script
```

`"a" + "b" == "ab"` is now true by pointer identity: the concatenation builds `ab` aside, and
`string_copy` finds the existing `"ab"` from the literal and returns that object.

```quiz
id: table-growth
question: "A new table has capacity 8 and max load 0.75. Which insert of a new key makes it grow?"
options:
  - text: "The 7th: `count + 1 = 7` is more than `8 * 0.75 = 6`"
    correct: true
    why: "The check runs before inserting. With six entries, adding a seventh would pass the 6-entry limit, so it doubles to 16 first."
  - text: "The 8th, when the table is full"
    why: "A full table has no empty slot, and the probe loop would never end. The load factor keeps it from getting there."
  - text: "The 6th: 6 equals 6"
    why: "The condition is strictly greater: `count + 1 > capacity * 0.75`. Six entries fit; the seventh does not."
  - text: "It never grows, entries chain in a list"
    why: "That describes separate chaining. This table uses open addressing in one array and must grow."
explain: "Before inserting, the table asks whether `count + 1` would exceed `capacity * 0.75`. For capacity 8 that limit is 6, so the 7th insert triggers a doubling."
```

```quiz
id: table-tombstone
question: "Keys `a` and `b` hash to the same slot; `b` sits one slot after `a`. If `table_delete` simply emptied `a`'s slot, what would go wrong?"
options:
  - text: "A lookup of `b` would start at `a`'s slot, see it empty, and wrongly report `b` as missing"
    correct: true
    why: "Probing stops at the first empty slot. A tombstone says keep going; an empty slot says stop."
  - text: "The table would crash because the slot has a null key"
    why: "A null key is the normal state of an empty slot; nothing crashes. The problem is a wrong answer."
  - text: "`a` could never be inserted again"
    why: "It could: the slot would be free. The harm is to `b`, which is stuck behind it."
  - text: "The load factor would be miscounted"
    why: "That is a bookkeeping detail; the correctness bug is the broken probe chain."
explain: "Open addressing relies on the invariant that every key's probe path has no empty slot before it. Emptying a slot would break the path of any key that was placed after it. A tombstone keeps the path intact."
```

```task
id: write-the-table
title: Write the hash table
goal: |
  In `~/lab/project-vm/vm`, interning and the global-variable instructions are wired up; the
  compiler accepts top-level `var`, and `string_copy` interns through `vm.strings`. `table.c` is a
  stub with the right signatures and no logic. Write:

  - `find_entry`, `adjust_capacity` (re-inserting live entries, dropping tombstones), `table_get`,
    `table_set` (returns true when the key is new), and `table_delete` (leaves a tombstone);
  - `table_find_string`, the lookup by characters, length and hash;
  - growth at a 0.75 load factor, capacity a power of two starting at 8.

  The checks drive the table directly with a thousand keys, deletes and re-inserts, test that equal
  strings are one object, and run global variables.
hints:
  - "Index with `hash & (capacity - 1)`; with a power-of-two capacity that is the same as a modulo."
  - "A tombstone is `key == nullptr` with a non-nil value; only a nil value is truly empty."
  - "In `table_set`, only a slot that was truly empty (not a tombstone) adds to `count`."
folder: /home/learner/lab/project-vm/vm
setup: |
  @include shared/strings-and-tables.sh
  prepare_strings_and_tables
checks:
  - name: Set, overwrite, get and miss
    run: |
      cy-test /home/learner/lab/project-vm/vm <<'C'
      #include <cy/assert.h>
      #include "object.h"
      #include "table.h"
      #include "vm.h"
      CY_TEST(basic) {
        vm_init();
        Table t;
        table_init(&t);
        ObjString *a = string_copy("a", 1);
        Value v;
        CY_ASSERT(table_set(&t, a, NUMBER_VAL(1)));
        CY_ASSERT(!table_set(&t, a, NUMBER_VAL(2)));
        CY_ASSERT(table_get(&t, a, &v));
        CY_ASSERT_EQ(AS_NUMBER(v), 2);
        CY_ASSERT(!table_get(&t, string_copy("b", 1), &v));
        CY_ASSERT(table_delete(&t, a));
        CY_ASSERT(!table_get(&t, a, &v));
        CY_ASSERT(!table_delete(&t, a));
        table_free(&t);
        vm_free();
      }
      C
    expect: ok
  - name: A thousand keys survive growth, deletes and re-inserts
    run: |
      cy-test /home/learner/lab/project-vm/vm <<'C'
      #include <cy/assert.h>
      #include "object.h"
      #include "table.h"
      #include "vm.h"
      CY_TEST(many) {
        vm_init();
        Table t;
        table_init(&t);
        char name[16];
        Value v;
        for (int i = 0; i < 1000; i++) {
          snprintf(name, sizeof name, "k%d", i);
          table_set(&t, string_copy(name, (int)strlen(name)), NUMBER_VAL(i));
        }
        for (int i = 0; i < 1000; i += 2) {
          snprintf(name, sizeof name, "k%d", i);
          CY_ASSERT(table_delete(&t, string_copy(name, (int)strlen(name))));
        }
        for (int i = 0; i < 1000; i++) {
          snprintf(name, sizeof name, "k%d", i);
          bool found = table_get(&t, string_copy(name, (int)strlen(name)), &v);
          CY_ASSERT_EQ(found, i % 2);
          if (found) CY_ASSERT_EQ(AS_NUMBER(v), i);
        }
        for (int i = 0; i < 1000; i += 2) {
          snprintf(name, sizeof name, "k%d", i);
          CY_ASSERT(table_set(&t, string_copy(name, (int)strlen(name)), NUMBER_VAL(-i)));
        }
        CY_ASSERT(t.capacity >= 1024 && (t.capacity & (t.capacity - 1)) == 0);
        table_free(&t);
        vm_free();
      }
      C
    expect: ok
  - name: Equal strings are one object
    run: |
      cy-test /home/learner/lab/project-vm/vm <<'C'
      #include <cy/assert.h>
      #include "object.h"
      #include "vm.h"
      CY_TEST(intern) {
        vm_init();
        ObjString *a = string_copy("hello", 5);
        ObjString *b = string_copy("hello", 5);
        CY_ASSERT(a == b);
        ObjString *c = string_concat(string_copy("hel", 3), string_copy("lo", 2));
        CY_ASSERT(c == a);
        CY_ASSERT(string_copy("hellO", 5) != a);
        vm_free();
      }
      C
    expect: ok
  - name: Global variables, assignment, and an undefined name
    run: |
      D=/home/learner/lab/project-vm/vm
      printf 'var a = 1;\nvar b = 2;\na = a + b;\nprint a;\nvar i = 0; var total = 0;\nwhile (i < 5) { total = total + i; i = i + 1; }\nprint total;\nprint "a" + "b" == "ab";\n' | cy-run "$D"
      printf 'x = 1;\n' | "$D/prog" 2>&1; echo "exit $?"
    expect: |
      3
      10
      true
      Undefined variable 'x'.
      [line 1] in script
      exit 70
solution: |
  @include shared/strings-and-tables-solve.sh
  solve_strings_and_tables
  cd /home/learner/lab/project-vm/vm && printf 'var greeting = "hi";\nprint greeting + "!";\n' | cy-run .
```

````mistakes
`& (capacity - 1)` is the line to be careful with. Write `& capacity` and for capacity 8
the mask is `0b1000`, so the index is either 0 or 8, and 8 is one past the end of the array.
AddressSanitizer sees the read the first time a variable is defined:

```console
$ gcc -std=c23 -g -fsanitize=address,undefined *.c -o bad
$ printf 'var a = 1;\nprint a;\n' | ./bad
==118458==ERROR: AddressSanitizer: heap-buffer-overflow on address 0x7c8af1be0100 at pc 0x55601404f0ee bp 0x7fff3ba39cb0 sp 0x7fff3ba39ca0
READ of size 8 at 0x7c8af1be0100 thread T0
    #0 0x55601404f0ed in find_entry /home/learner/cap/m6b/table.c:24
    #1 0x5560140501e2 in table_set /home/learner/cap/m6b/table.c:64
    #2 0x55601404a1ce in string_copy /home/learner/cap/m6b/object.c:40
```

The mask works only because the capacity is a power of two: `capacity - 1` is all ones in the
low bits. That is a **precondition** the table relies on silently, so `GROW_CAPACITY` doubles
from 8 and nothing ever sets the capacity to another value. The report also shows the chain: the
bug is in `find_entry`, reached from `table_set`, reached by `string_copy` interning the name
`a`, before the program has done anything with it.
````
