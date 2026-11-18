/* cy/assert.h: the tiny test harness the hidden grading tests include. A test file writes cases
 * with CY_TEST(name){ ... } and assertions, and includes this header. The header provides main, so
 * the test is linked with the project's library sources but not its main.c. On any failed
 * assertion the case prints "FAIL <file>:<line> <message>" and the run exits non-zero; when every
 * case passes it prints "ok". Kept deliberately small: the course teaches test frameworks in its
 * own module, and this header is only the grader's own harness. */
#ifndef CY_ASSERT_H
#define CY_ASSERT_H
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef void (*cy_fn)(void);
struct cy_case { const char *name; cy_fn fn; };
/* up to 256 cases, registered by CY_TEST via a constructor */
static struct cy_case cy_cases[256];
static int cy_n_cases = 0;
static int cy_failed = 0;

static void cy_register(const char *name, cy_fn fn) {
  if (cy_n_cases < 256) { cy_cases[cy_n_cases].name = name; cy_cases[cy_n_cases].fn = fn; cy_n_cases++; }
}

/* define a case and register it before main runs */
#define CY_TEST(name)                                                          \
  static void name(void);                                                      \
  __attribute__((constructor)) static void cy_reg_##name(void) {               \
    cy_register(#name, name);                                                  \
  }                                                                            \
  static void name(void)

#define CY_FAIL(...)                                                            \
  do {                                                                         \
    printf("FAIL %s:%d ", __FILE__, __LINE__);                                 \
    printf(__VA_ARGS__);                                                       \
    printf("\n");                                                              \
    cy_failed = 1;                                                             \
    return;                                                                    \
  } while (0)

#define CY_ASSERT(cond)                                                        \
  do {                                                                         \
    if (!(cond)) CY_FAIL("expected %s", #cond);                                \
  } while (0)

#define CY_ASSERT_EQ(a, b)                                                     \
  do {                                                                         \
    long long cy_a = (long long)(a), cy_b = (long long)(b);                    \
    if (cy_a != cy_b) CY_FAIL("%s == %s, got %lld vs %lld", #a, #b, cy_a, cy_b); \
  } while (0)

#define CY_ASSERT_STR(a, b)                                                    \
  do {                                                                         \
    const char *cy_sa = (a), *cy_sb = (b);                                     \
    if (!cy_sa || !cy_sb || strcmp(cy_sa, cy_sb) != 0)                         \
      CY_FAIL("%s == %s, got \"%s\" vs \"%s\"", #a, #b, cy_sa ? cy_sa : "(null)", \
              cy_sb ? cy_sb : "(null)");                                       \
  } while (0)

int main(void) {
  for (int i = 0; i < cy_n_cases; i++) cy_cases[i].fn();
  if (cy_failed) return 1;
  printf("ok\n");
  return 0;
}
#endif
