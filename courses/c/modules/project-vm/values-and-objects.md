---
id: values-and-objects
title: "Values and objects"
summary: "Represent numbers, booleans, nil and heap objects in one tagged value type, build strings as objects with a shared header, and free them all at exit."
minutes: 26
objectives:
  - "Explain a tagged union and read the layout of the Value type"
  - "Give heap objects a common header so one pointer type can name any of them"
  - "Allocate a string as one block with a flexible array member and keep every object on a list"
sources:
  - title: "Crafting Interpreters: Types of Values"
    url: https://craftinginterpreters.com/types-of-values.html
  - title: "Crafting Interpreters: Strings"
    url: https://craftinginterpreters.com/strings.html
  - title: "cppreference: Struct declaration (flexible array member)"
    url: https://en.cppreference.com/w/c/language/struct
resources:
  - title: "NaN boxing in clox"
    url: https://craftinginterpreters.com/optimization.html#nan-boxing
    kind: book
    note: "The optimisation that squeezes a Value into 8 bytes, once you understand the 16-byte version."
---

The machine so far has computed with numbers and booleans, and the stack holds a `Value`. This
lesson looks at that type properly and adds the first thing that cannot live inside it: a
string. A string has no fixed size, so it cannot be stored in the stack slot itself. It lives
on the heap, and the value holds a pointer to it. The same split, a small fixed-size value that
may point at a bigger object, will carry functions, closures and everything else.

## One value type

A dynamically typed language needs every value to say what it is, because a variable can hold
a number now and a string later. In C that is a **tagged union**: a struct with a **tag**
that names the kind and a **union** that holds the payload.

```c
typedef enum { VAL_BOOL, VAL_NIL, VAL_NUMBER, VAL_OBJ } ValueType;

typedef struct {
  ValueType type;
  union {
    bool boolean;
    double number;
    Obj *obj;
  } as;
} Value;
```

A union's members overlap in memory, so the size of the union is the size of its biggest
member, and only the one the tag names is meaningful. Reading `as.number` when the tag says
`VAL_BOOL` is not an error the compiler can see; it silently reinterprets bytes. That is why the
code reaches the payload only through macros that pair a check with an access:

```c
#define IS_NUMBER(v)   ((v).type == VAL_NUMBER)
#define AS_NUMBER(v)   ((v).as.number)
#define NUMBER_VAL(n)  ((Value){VAL_NUMBER, {.number = (n)}})
```

`NUMBER_VAL` builds a value with a **compound literal** and a designated initializer, so the
right union member is set. You always write `IS_NUMBER(v)` first and `AS_NUMBER(v)` after.
The layout, measured:

```console
$ gcc -std=c23 ../m5.c -I. -o m5 && ./m5
sizeof(Value)=16  offsetof(as)=8
sizeof(Obj)=16  sizeof(ObjString)=24  offsetof(chars)=24
```

```text
Value, 16 bytes
+--------------------+--------------------+
| type  (4 bytes)    | as (8 bytes)       |
| + 4 bytes padding  | number | bool | obj|   <- one of these, the tag says which
+--------------------+--------------------+
 offset 0              offset 8
```

The tag is 4 bytes, but the union needs 8-byte alignment because of the `double` and the
pointer, so the compiler leaves 4 bytes of **padding** and the union starts at offset 8.
Sixteen bytes per stack slot is the price of a plain, readable representation. Real engines
pack it into 8 bytes with NaN boxing; you can read about that once this one works.

## Objects share a header

Every heap object begins with the same small header, and each concrete object type puts its
own fields after it:

```c
struct Obj {
  ObjType type;
  bool is_marked;  /* used by the collector in a later lesson */
  Obj *next;       /* the VM's list of every object */
};

typedef struct ObjString {
  Obj obj;
  int length;
  uint32_t hash;
  char chars[];    /* flexible array member */
} ObjString;
```

C guarantees that a pointer to a struct, suitably converted, points to its **first member**,
and there is no padding before the first member. So an `ObjString *` can be cast to an `Obj *`
and back. Code that handles "any object" takes an `Obj *`, reads `type`, and casts to the
right struct. That is inheritance written out by hand. `IS_STRING(v)` checks the value tag
and then the object tag; `AS_STRING(v)` is the cast.

The last field, `char chars[]`, is a **flexible array member**: an array with no size that must
come last. It does not add to `sizeof(ObjString)` (24 above: the header's 16, then 4 for
`length` and 4 for `hash`). The characters live in the same allocation, right after the struct,
so a string is **one block**: `sizeof(ObjString) + length + 1` bytes, the `+ 1` for the
terminator. One allocation means one `free` and a string that is a single cache-friendly
object.

## Allocating objects and keeping the list

`allocate_object` is the one place every object is born. It asks `reallocate` for the bytes,
fills in the header, and links the new object into the VM's list of all objects:

```c
Obj *allocate_object(size_t size, ObjType type) {
  Obj *o = (Obj *)reallocate(nullptr, 0, size);
  o->type = type;
  o->is_marked = false;
  o->next = vm.objects;
  vm.objects = o;
  return o;
}
```

Every object is pushed on the front of an intrusive linked list through its own `next` field.
Nothing else points at all of them; the list exists so that `vm_free` can walk it at exit and
free everything, and so the collector, two lessons from now, can find every object to decide
what to keep. `string_copy` makes a string from a slice of characters; `string_concat` joins
two:

```c
static ObjString *make_string(const char *chars, int length, uint32_t hash) {
  ObjString *s = (ObjString *)allocate_object(sizeof(ObjString) + length + 1, OBJ_STRING);
  s->length = length;
  s->hash = hash;
  memcpy(s->chars, chars, length);
  s->chars[length] = '\0';
  return s;
}
```

The `hash` is computed once at creation (a small FNV-1a function is given), because the next
lesson needs it and strings never change. `OP_ADD` now checks: both operands strings means
`concatenate`, otherwise numbers. For now two strings with the same text are two different
objects, so `==` compares their **contents**. The next lesson makes equal strings the same
object, and equality becomes a pointer compare.

```console
$ printf 'print "con" + "cat" + "enate";\nprint "ab" == "a" + "b";\nprint "ab" == "ac";\nprint "a" + 1;\n' | ./prog
concatenate
true
false
Operands must be numbers.
[line 4] in script
$ echo $?
70
```

```quiz
id: values-size
question: "`sizeof(Value)` is 16 although the largest payload, a `double`, is 8 bytes. Why?"
options:
  - text: "The 4-byte tag is padded to 8 so the union that follows it is correctly aligned"
    correct: true
    why: "The union holds a double and a pointer, both 8-byte aligned, so it starts at offset 8, leaving 4 bytes of padding after the tag."
  - text: "Every Value stores both a number and a pointer"
    why: "A union overlaps its members; only one of them is stored at a time."
  - text: "The compiler adds a hidden type word to every struct"
    why: "C adds nothing hidden. The tag is a field the program declared."
  - text: "`bool` is 8 bytes on this platform"
    why: "`bool` is one byte. Sharing a union does not enlarge it beyond the biggest member."
explain: "A struct's size includes padding to satisfy alignment. With a 4-byte enum then an 8-aligned union, the union lands at offset 8, so the struct is 16 bytes."
```

```quiz
id: objects-cast
question: "Why is it valid to cast an `ObjString *` to an `Obj *` and read `type` through it?"
options:
  - text: "`Obj obj` is the first member of `ObjString`, and a struct pointer points at its first member"
    correct: true
    why: "There is no padding before the first member, so both pointers refer to the same address and the same bytes."
  - text: "Every pointer in C can be cast to any other pointer type safely"
    why: "Not so: converting a pointer to a type it does not point at and reading through it is undefined behavior. This case is safe only because of the first-member rule."
  - text: "`Obj` and `ObjString` have the same size"
    why: "ObjString is bigger: it adds length, hash and the characters."
  - text: "The compiler inserts a runtime type check"
    why: "C does no checking. The safety comes from the layout guarantee."
explain: "The header is the first member. C guarantees a pointer to a struct, converted, points to its first member, so `(Obj *)string` is the header of that string."
```

```task
id: write-objects
title: Write heap objects and strings
goal: |
  In `~/lab/project-vm/vm`, the value type, `object.h` and `OP_ADD` (which concatenates two
  strings) are done, and string literals compile. `object.c` has only the hash function. Write:

  - `allocate_object(size, type)`: allocate with `reallocate`, fill the header, push the object on
    `vm.objects`;
  - `string_copy(chars, length)`: a string object in one block holding a NUL-terminated copy, with
    its `length` and `hash` set;
  - `string_concat(a, b)`: a new string that is `a` followed by `b`, leaving `a` and `b` untouched.

  `vm_free` frees every object through the list, so a program that makes strings must end with
  no leak.
hints:
  - "Allocate `sizeof(ObjString) + length + 1` bytes and copy `length` bytes, then write the `'\\0'`."
  - "`hash_string` is given; call it once when you build the string."
  - "`allocate_object` must set `o->next = vm.objects;` before it sets `vm.objects = o;`."
folder: /home/learner/lab/project-vm/vm
setup: |
  @include shared/values-and-objects.sh
  prepare_values_and_objects
checks:
  - name: Strings are one NUL-terminated block with a length and a hash
    run: |
      cy-test /home/learner/lab/project-vm/vm <<'C'
      #include <cy/assert.h>
      #include "object.h"
      #include "vm.h"
      CY_TEST(copy) {
        vm_init();
        ObjString *s = string_copy("hello world", 5);
        CY_ASSERT_EQ(s->length, 5);
        CY_ASSERT_STR(s->chars, "hello");
        CY_ASSERT_EQ(s->hash, hash_string("hello", 5));
        CY_ASSERT_EQ(s->obj.type, OBJ_STRING);
        vm_free();
      }
      C
    expect: ok
  - name: Every object is on the VM's list, and concat leaves its inputs alone
    run: |
      cy-test /home/learner/lab/project-vm/vm <<'C'
      #include <cy/assert.h>
      #include "object.h"
      #include "vm.h"
      CY_TEST(list_and_concat) {
        vm_init();
        ObjString *a = string_copy("foo", 3);
        ObjString *b = string_copy("bar", 3);
        CY_ASSERT(vm.objects == (Obj *)b);
        CY_ASSERT(vm.objects->next == (Obj *)a);
        ObjString *c = string_concat(a, b);
        CY_ASSERT_STR(c->chars, "foobar");
        CY_ASSERT_EQ(c->length, 6);
        CY_ASSERT_STR(a->chars, "foo");
        CY_ASSERT_STR(b->chars, "bar");
        vm_free();
      }
      C
    expect: ok
  - name: String programs run, and unequal types are a runtime error
    run: |
      printf 'print "con" + "cat" + "enate";\nprint "ab" == "a" + "b";\nprint "ab" == "ac";\nprint "a" + 1;\n' | cy-run /home/learner/lab/project-vm/vm 2>&1 | head -4
    expect: |
      Operands must be numbers.
      [line 4] in script
      concatenate
      true
  - name: A program that builds strings leaves no leak
    run: printf 'print "x" + "y";\nprint "x" + "y" + "z";\n' | cy-mem /home/learner/lab/project-vm/vm
    expect: ok
solution: |
  @include shared/values-and-objects-solve.sh
  solve_values_and_objects
  cd /home/learner/lab/project-vm/vm && printf 'print "con" + "cat";\n' | cy-run .
```

````mistakes
The `+ 1` in the allocation size is for the terminator, and nothing else checks it. Leave it
out and the allocation is exactly one byte too short; the write of `'\0'` lands past the end
of the block. The compiler cannot see it, but AddressSanitizer does, the first time any
string is made:

```console
$ gcc -std=c23 -g -fsanitize=address,undefined *.c -o bad
$ printf 'print "hello";\n' | ./bad
==114801==ERROR: AddressSanitizer: heap-buffer-overflow on address 0x7be249fe005d at pc 0x559dab184f25 bp 0x7ffffbfea680 sp 0x7ffffbfea670
WRITE of size 1 at 0x7be249fe005d thread T0
    #0 0x559dab184f24 in make_string /home/learner/cap/m5b/object.c:30
    #1 0x559dab184f7a in string_copy /home/learner/cap/m5b/object.c:36
    #2 0x559dab182144 in string /home/learner/cap/m5b/compiler.c:294
```

`WRITE of size 1` and `make_string` point straight at the `s->chars[length] = '\0'` line. A
flexible array member makes the size arithmetic yours: `sizeof` gives the struct without the
characters, so the characters, and the terminator, must be added by hand.
````
