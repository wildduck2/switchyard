# ms_ref writes the finished mini string library of the mini-string lesson
ms_ref() {
force ms.h <<'X'
#ifndef MS_H
#define MS_H
#include <stddef.h>

size_t ms_strlen(const char *s);
int ms_strcmp(const char *a, const char *b);
char *ms_strcpy(char *dst, const char *src);
char *ms_strchr(const char *s, int c);
void *ms_memset(void *dst, int c, size_t n);
void *ms_memcpy(void *dst, const void *src, size_t n);
void *ms_memmove(void *dst, const void *src, size_t n);
int ms_memcmp(const void *a, const void *b, size_t n);
#endif
X
force ms.c <<'X'
#include "ms.h"

size_t ms_strlen(const char *s) {
    size_t n = 0;
    while (s[n] != '\0')
        n++;
    return n;
}

int ms_strcmp(const char *a, const char *b) {
    while (*a != '\0' && *a == *b) {
        a++;
        b++;
    }
    return (unsigned char)*a - (unsigned char)*b;
}

char *ms_strcpy(char *dst, const char *src) {
    char *start = dst;
    while ((*dst++ = *src++) != '\0')
        ;
    return start;
}

char *ms_strchr(const char *s, int c) {
    for (;; s++) {
        if (*s == (char)c)
            return (char *)s;
        if (*s == '\0')
            return nullptr;
    }
}

void *ms_memset(void *dst, int c, size_t n) {
    unsigned char *p = dst;
    for (size_t i = 0; i < n; i++)
        p[i] = (unsigned char)c;
    return dst;
}

void *ms_memcpy(void *dst, const void *src, size_t n) {
    unsigned char *d = dst;
    const unsigned char *s = src;
    for (size_t i = 0; i < n; i++)
        d[i] = s[i];
    return dst;
}

void *ms_memmove(void *dst, const void *src, size_t n) {
    unsigned char *d = dst;
    const unsigned char *s = src;
    if (d < s) {
        for (size_t i = 0; i < n; i++)
            d[i] = s[i];
    } else {
        for (size_t i = n; i > 0; i--)
            d[i - 1] = s[i - 1];
    }
    return dst;
}

int ms_memcmp(const void *a, const void *b, size_t n) {
    const unsigned char *p = a;
    const unsigned char *q = b;
    for (size_t i = 0; i < n; i++)
        if (p[i] != q[i])
            return p[i] - q[i];
    return 0;
}
X
}
