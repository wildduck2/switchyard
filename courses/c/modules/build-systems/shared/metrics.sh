# metrics_src DIR: writes the three-file metrics project into DIR, keeping any file
# the learner has already changed, so a task's build tool is the only thing missing.
metrics_src() {
  mkdir -p "$1"
  [ -f "$1/metrics.h" ] || cat > "$1/metrics.h" <<'C'
#ifndef METRICS_H
#define METRICS_H
#include <stddef.h>

double metrics_mean(const int *data, size_t n);
int    metrics_max(const int *data, size_t n);

#endif
C
  [ -f "$1/metrics.c" ] || cat > "$1/metrics.c" <<'C'
#include "metrics.h"

double metrics_mean(const int *data, size_t n) {
    long sum = 0;
    for (size_t i = 0; i < n; i++) sum += data[i];
    return n ? (double)sum / (double)n : 0.0;
}

int metrics_max(const int *data, size_t n) {
    int m = data[0];
    for (size_t i = 1; i < n; i++) if (data[i] > m) m = data[i];
    return m;
}
C
  [ -f "$1/main.c" ] || cat > "$1/main.c" <<'C'
#include <stdio.h>
#include "metrics.h"

int main(void) {
    int latency[] = { 12, 45, 9, 30, 18 };
    size_t n = sizeof latency / sizeof latency[0];
    printf("mean %.1f\n", metrics_mean(latency, n));
    printf("max %d\n", metrics_max(latency, n));
    return 0;
}
C
}
