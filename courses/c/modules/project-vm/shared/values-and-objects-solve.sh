# shared/values-and-objects-solve.sh: the finished object.c for the 'values-and-objects' lesson.
L=/home/learner/lab/project-vm/vm

solve_values_and_objects() {
  cat > $L/object.c <<'QL_EOF'
#include "object.h"

#include "memory.h"
#include "vm.h"

Obj *allocate_object(size_t size, ObjType type) {
  Obj *o = (Obj *)reallocate(nullptr, 0, size);
  o->type = type;
  o->is_marked = false;
  o->next = vm.objects;
  vm.objects = o;
  return o;
}

/* FNV-1a */
uint32_t hash_string(const char *chars, int length) {
  uint32_t hash = 2166136261u;
  for (int i = 0; i < length; i++) {
    hash ^= (uint8_t)chars[i];
    hash *= 16777619;
  }
  return hash;
}

static ObjString *make_string(const char *chars, int length, uint32_t hash) {
  ObjString *s = (ObjString *)allocate_object(sizeof(ObjString) + length + 1, OBJ_STRING);
  s->length = length;
  s->hash = hash;
  memcpy(s->chars, chars, length);
  s->chars[length] = '\0';
  return s;
}

ObjString *string_copy(const char *chars, int length) {
  uint32_t hash = hash_string(chars, length);
  return make_string(chars, length, hash);
}

ObjString *string_concat(ObjString *a, ObjString *b) {
  int length = a->length + b->length;
  ObjString *s = (ObjString *)allocate_object(sizeof(ObjString) + length + 1, OBJ_STRING);
  s->length = length;
  memcpy(s->chars, a->chars, a->length);
  memcpy(s->chars + a->length, b->chars, b->length);
  s->chars[length] = '\0';
  s->hash = hash_string(s->chars, length);
  return s;
}
QL_EOF
}
