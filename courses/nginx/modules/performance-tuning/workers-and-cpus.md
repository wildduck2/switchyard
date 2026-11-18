---
id: workers-and-cpus
title: "Workers and CPUs"
summary: "How many workers, on which CPUs, at what priority. Recall the connection processing methods and why use is almost never needed, see that worker_processes auto counts the CPUs online while a container's quota is the CPU time it may actually use, watch the quota throttle the node during a run, compare worker counts the way the last lesson measured, pin workers with worker_cpu_affinity and lower their priority with worker_priority, coarsen the clock with timer_resolution, turn on pcre_jit, and know google_perftools_profiles is for nginx's developers."
minutes: 40
objectives:
  - "Name the connection processing methods, the one nginx picks on Linux, and when `use` is needed"
  - "Explain what `worker_processes auto` counts, compare it with a container's CPU quota, and read `cpu.max` and `cpu.stat`"
  - "Compare worker counts with h2load against the spread between runs"
  - "Pin workers with `worker_cpu_affinity` and read `Cpus_allowed_list`, and say when pinning helps"
  - "Lower the workers' priority with `worker_priority` and say why raising it needs a capability"
  - "Say what `timer_resolution` saves and what it costs, and see it in `$msec`"
  - "Turn on `pcre_jit` and read its warning, and place `google_perftools_profiles`"
sources:
  - title: "nginx: Connection processing methods"
    url: https://nginx.org/en/docs/events.html
  - title: "nginx: Core functionality (worker_processes, worker_cpu_affinity, worker_priority, timer_resolution, pcre_jit, use)"
    url: https://nginx.org/en/docs/ngx_core_module.html
  - title: "nginx: ngx_google_perftools_module"
    url: https://nginx.org/en/docs/ngx_google_perftools_module.html
  - title: "nginx source: ngx_posix_init.c (ngx_ncpu from sysconf)"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_posix_init.c
  - title: "nginx source: ngx_process_cycle.c (ngx_worker_process_init)"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_process_cycle.c
  - title: "nginx source: ngx_event.c (timer_resolution and setitimer)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event.c
  - title: "nginx source: ngx_regex.c (pcre_jit)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_regex.c
  - title: "Linux kernel: Control Group v2 (cpu.max, cpu.stat)"
    url: https://docs.kernel.org/admin-guide/cgroup-v2.html
  - title: "setpriority(2)"
    url: https://man7.org/linux/man-pages/man2/setpriority.2.html
  - title: "Go 1.25 release notes (container-aware GOMAXPROCS)"
    url: https://go.dev/doc/go1.25
---

## The method, briefly

[[what-nginx-is]] opened a worker's loop: one thread waiting in the kernel for whichever of its sockets is ready. The way a platform lets one thread wait on many sockets is the **connection processing method**, and [nginx.org's page on them](https://nginx.org/en/docs/events.html) lists `select`, `poll`, `kqueue` (the BSDs and macOS), `epoll` (Linux), `/dev/poll` and `eventport` (Solaris). "On platforms that support several methods nginx will normally select the most efficient method automatically", and the master logs its choice at `notice` level on every start and reload:

```console runnable
$ grep -m 1 'event method' /var/log/nginx/error.log || { sudo nginx -s reload; i=0; until grep -q 'event method' /var/log/nginx/error.log || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; grep -m 1 'event method' /var/log/nginx/error.log; }
2026/11/17 09:00:00 [notice] 1210#1210: using the "epoll" event method
```
<!-- capture: the epoll line; the time and PID vary -->

The reset empties the log, so the command reloads once if the line is not there yet.

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`use`](https://nginx.org/en/docs/ngx_core_module.html#use) | `use method;` | none | `events` |

`use` names a method, and "there is normally no need to specify it explicitly, because nginx will by default use the most efficient method". The one case for it is a build with several methods where the best one misbehaves on a particular kernel. On Linux, `use epoll;` changes nothing.

What makes `epoll` and `kqueue` fit thousands of connections is that the kernel keeps the list of watched sockets, so each wait costs the number of ready sockets, not the number of watched ones. That is why one worker per CPU is enough: a worker never waits for one client, it waits for all of them at once, and spends its CPU only on the ones that are ready.

## How many workers

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`worker_processes`](https://nginx.org/en/docs/ngx_core_module.html#worker_processes) | `worker_processes number \| auto;` | `worker_processes 1;` | `main` |

"The optimal value depends on many factors including (but not limited to) the number of CPU cores, the number of hard disk drives that store data, and load pattern. When one is in doubt, setting it to the number of available CPU cores would be a good start (the value 'auto' will try to autodetect it)." `auto` arrived in 1.3.8 and 1.2.5, and the stock `nginx.conf` uses it.

What `auto` detects is in nginx's source, `ngx_posix_init.c`: `ngx_ncpu = sysconf(_SC_NPROCESSORS_ONLN);`, the number of CPUs online. In a container that is the host's count, whatever the container may use:

```console runnable
$ getconf _NPROCESSORS_ONLN; nproc; cat /sys/fs/cgroup/cpu.max
10
10
200000 100000
```
<!-- capture: the first two numbers are the host's CPUs and equal; cpu.max is a quota and a period; all three values depend on the machine -->

- **`getconf _NPROCESSORS_ONLN`**: the same `sysconf()` call nginx makes, the CPUs online.
- **`nproc`**: the CPUs this process is allowed to run on, its affinity mask. The two differ when a container is given a set of CPUs (`docker run --cpuset-cpus`); here they agree, because the node may run on every CPU of the host.
- **`/sys/fs/cgroup/cpu.max`**: the container's **CPU quota**, in cgroup v2. `200000 100000` means 200,000 microseconds of CPU time in every period of 100,000 microseconds: two CPUs' worth, spread over however many CPUs. `max 100000` would mean no quota ([Control Group v2](https://docs.kernel.org/admin-guide/cgroup-v2.html)).

So `auto` starts one worker per host CPU, while the node gets two CPUs' worth of time. When the node's processes use up the quota within a period, the kernel stops all of them until the next period starts, and counts it:

```sh runnable
mkdir -p ~/lab/site; printf '%01023d\n' 0 > ~/lab/site/1k.txt
sudo tee /etc/nginx/conf.d/bench.conf > /dev/null <<'EOF'
log_format msec '$msec';

server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;
    access_log off;

    location /clock/ {
        alias /home/learner/lab/site/;
        access_log /var/log/nginx/msec.log msec;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/1k.txt)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; grep throttled /sys/fs/cgroup/cpu.stat; h2load --h1 -t2 -n 50000 -c 40 http://static.example.test/1k.txt | grep '^finished'; grep throttled /sys/fs/cgroup/cpu.stat
nr_throttled 1204
throttled_usec 51023377
finished in 3.06s, 16339.87 req/s, 19.33MB/s
nr_throttled 1233
throttled_usec 52480112
```
<!-- capture: nr_throttled and throttled_usec grow during the run; if they do not, the node has no quota or the run fit inside it, and the text must say so -->

- **`log_format msec '$msec';`**, and the `/clock/` location that uses it, are for later in this lesson; **`access_log off`** keeps the benchmark requests out of the logs.
- **`cpu.stat`**'s **`nr_throttled`** counts the periods in which the node was stopped for having used its quota, and **`throttled_usec`** the time it spent stopped. Both grew during the run: nginx's workers and h2load together wanted more than two CPUs' worth, and for part of each period, everything on the node waited.
- **`h2load -t2`**: two threads in h2load, so it can use two CPUs.

A throttled period is latency nobody asked for: a request that arrives just as the quota runs out waits for the next period. More workers than the quota allows mean more processes competing for the same CPU time, not more CPU time. In a container with a quota, set `worker_processes` to the quota rounded up, not to the host's count ([[nginx-in-containers]] returns to this). Programs built with Go 1.25 or later read the cgroup quota themselves when they size their thread pool ([Go 1.25 release notes](https://go.dev/doc/go1.25)); nginx does not.

Compare worker counts the way the last lesson measured, the same run for each:

```console runnable
$ for n in 1 2 auto; do sudo sed -i "s/^worker_processes .*/worker_processes $n;/" /etc/nginx/nginx.conf; sudo nginx -s reload; m=$(cat /run/nginx.pid); i=0; until [ "$(ps --ppid $m -o args= | grep -c 'shutting down')" -eq 0 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; printf '%-5s %2s workers  ' $n "$(ps --ppid $m -o args= | grep -cx 'nginx: worker process')"; h2load --h1 -t2 -n 50000 -c 40 http://static.example.test/1k.txt | grep '^finished'; done
1      1 workers  finished in 3.51s, 14245.01 req/s, 16.85MB/s
2      2 workers  finished in 3.01s, 16638.94 req/s, 19.68MB/s
auto  10 workers  finished in 3.12s, 16051.36 req/s, 18.99MB/s
```
<!-- capture: the worker counts (auto equals the host's CPUs) and three rates; their order may differ from this example, and the text must not depend on it -->

- The loop sets `worker_processes`, reloads, waits until no old worker is **`shutting down`**, counts the workers (**`grep -cx`** counts lines that are exactly `nginx: worker process`), and runs the same h2load.

Read the three rates against the spread you saw in the last lesson. On a node with two CPUs' worth of time and a load generator inside the same quota, the differences are often small, and their order can change from one try to the next. That is a finding too: past the CPUs you actually have, more workers buy nothing. On a dedicated machine with many cores, the same loop shows the rate climbing with the workers until the cores or the network run out.

## Pinning workers: worker_cpu_affinity

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`worker_cpu_affinity`](https://nginx.org/en/docs/ngx_core_module.html#worker_cpu_affinity) | `worker_cpu_affinity cpumask ...;` or `worker_cpu_affinity auto [cpumask];` | none | `main` |

"Binds worker processes to the sets of CPUs. Each CPU set is represented by a bitmask of allowed CPUs. There should be a separate set defined for each of the worker processes." The masks read right to left, the rightmost digit being CPU 0. The docs' examples:

```nginx
worker_processes    4;
worker_cpu_affinity 0001 0010 0100 1000;    # one worker per CPU, CPUs 0 to 3

worker_processes    2;
worker_cpu_affinity 0101 1010;              # worker 1 on CPUs 0 and 2, worker 2 on 1 and 3
```

The second suits hyper-threading, where CPUs 0 and 2 may be two threads of one core. **`auto`** (1.9.10) "allows binding worker processes automatically to available CPUs", one each, in order, and an optional mask limits which CPUs it may use: `worker_cpu_affinity auto 01010101;`. The directive is "only available on FreeBSD and Linux". Two workers, one on CPU 0 and one on CPU 1:

```console runnable
$ sudo sed -i 's/^worker_processes .*/worker_processes 2;\nworker_cpu_affinity 01 10;/' /etc/nginx/nginx.conf; grep -n '^worker' /etc/nginx/nginx.conf; sudo nginx -t && sudo nginx -s reload
3:worker_processes 2;
4:worker_cpu_affinity 01 10;
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ m=$(cat /run/nginx.pid); i=0; until [ "$(ps --ppid $m -o args= | grep -c 'shutting down')" -eq 0 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in $m $(pgrep -P $m); do printf '%-7s %-28s %s\n' $p "$(ps -o args= -p $p | cut -c1-28)" "$(grep Cpus_allowed_list /proc/$p/status)"; done
1210    nginx: master process /usr/s Cpus_allowed_list:	0-9
1650    nginx: worker process        Cpus_allowed_list:	0
1651    nginx: worker process        Cpus_allowed_list:	1
```
<!-- capture: the master on every CPU (the range depends on the host), the two workers on 0 and 1 -->

- **`sed 's/.../...\n.../'`**: GNU sed turns `\n` in the replacement into a new line, so the one line becomes two; **`grep -n`** shows them with their line numbers.
- **`/proc/PID/status`**'s **`Cpus_allowed_list`** is the process's affinity, the CPUs the kernel may run it on. The master may run anywhere; each worker on one CPU.

nginx sets the affinity in each worker as it starts, after dropping to the `nginx` user (`ngx_get_cpu_affinity()` and `ngx_setaffinity()` at the end of `ngx_worker_process_init()`).

When pinning helps: on a dedicated machine, where each worker keeps its CPU's caches warm and the network card's interrupts can be pointed at the same CPUs. When it hurts: on a shared machine or in a container with a quota, where it does not give a worker more time, only fewer places to get it, and a worker pinned to a CPU that something else keeps busy waits while others idle. On this node, leave it off.

## Priority: worker_priority

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`worker_priority`](https://nginx.org/en/docs/ngx_core_module.html#worker_priority) | `worker_priority number;` | `worker_priority 0;` | `main` |

"Defines the scheduling priority for worker processes like it is done by the nice command: a negative number means higher priority. Allowed range normally varies from -20 to 20." The docs' example is `worker_priority -10;`, for a machine where nginx should win over batch jobs. The opposite, lower priority, works anywhere:

```console runnable
$ sudo sed -i 's/^worker_cpu_affinity .*/worker_priority 5;/' /etc/nginx/nginx.conf; sudo nginx -t -q && sudo nginx -s reload; m=$(cat /run/nginx.pid); i=0; until [ "$(ps --ppid $m -o args= | grep -c 'shutting down')" -eq 0 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ps -o pid,ni,args -p $m --ppid $m
    PID  NI COMMAND
   1210   0 nginx: master process /usr/sbin/nginx -c /etc/nginx/nginx.conf
   1702   5 nginx: worker process
   1703   5 nginx: worker process
```
<!-- capture: NI 0 for the master and 5 for both workers -->

- The `sed` replaces the affinity line with the priority line. **`nginx -t -q`** tests quietly, printing only errors.
- **`ps -o pid,ni,args -p $m --ppid $m`**: the master and its children, with **`NI`**, the nice value. The workers run at 5; the master, which does no request work, stays at 0.

nginx calls `setpriority()` first thing in a new worker, while it is still root, and logs `setpriority(N) failed` at `alert` if the kernel refuses. Lowering priority is always allowed. Raising it, a negative number, needs the `CAP_SYS_NICE` capability or a high enough `RLIMIT_NICE` limit ([setpriority(2)](https://man7.org/linux/man-pages/man2/setpriority.2.html)); root has the capability on an ordinary machine and usually not in a container. Without it the call fails with `EACCES`, logged as `setpriority(-5) failed (13: Permission denied)`, and the workers simply stay at 0.

## The clock: timer_resolution

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`timer_resolution`](https://nginx.org/en/docs/ngx_core_module.html#timer_resolution) | `timer_resolution interval;` | none | `main` |

"Reduces timer resolution in worker processes, thus reducing the number of `gettimeofday()` system calls made. By default, `gettimeofday()` is called each time a kernel event is received. With reduced resolution, `gettimeofday()` is only called once per specified interval." On Linux it uses `setitimer()`: in `ngx_event_process_init()`, a `SIGALRM` every interval updates nginx's cached time, and nothing else does. Everything that reads the time reads that cache, `$msec` among them:

```console runnable
$ for i in 1 2 3 4 5; do curl -sS -m 10 -o /dev/null http://static.example.test/clock/1k.txt; done; tail -n 5 /var/log/nginx/msec.log
1763370012.204
1763370012.211
1763370012.219
1763370012.226
1763370012.233

$ sudo sed -i '1i timer_resolution 100ms;' /etc/nginx/nginx.conf; sudo nginx -t -q && sudo nginx -s reload; m=$(cat /run/nginx.pid); i=0; until [ "$(ps --ppid $m -o args= | grep -c 'shutting down')" -eq 0 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for i in 1 2 3 4 5; do curl -sS -m 10 -o /dev/null http://static.example.test/clock/1k.txt; done; tail -n 5 /var/log/nginx/msec.log
1763370013.051
1763370013.051
1763370013.051
1763370013.150
1763370013.150
```
<!-- capture: five different values a few milliseconds apart first; after the change, repeated values that step by about 0.1 s -->

- **`$msec`** is the time "in seconds with the milliseconds resolution at the time of the log write". Without the directive, each request logged a different millisecond.
- With **`timer_resolution 100ms`**, requests within the same tenth of a second logged the same time, and the next value is a tenth later.

The same coarseness applies to every timer: a timeout can fire up to one interval late, and `$request_time` moves in steps. In return the worker skips one `gettimeofday()` per wake-up. On current Linux, reading the clock usually involves no system call at all (the vDSO serves it in user space), so there is little left to save; it mattered on older systems where every call trapped into the kernel. Leave it unset unless a profile shows time-keeping.

## Regular expressions: pcre_jit

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`pcre_jit`](https://nginx.org/en/docs/ngx_core_module.html#pcre_jit) | `pcre_jit on \| off;` | `pcre_jit off;` | `main` |

`pcre_jit` (1.1.12) "enables or disables the use of 'just-in-time compilation' (PCRE JIT) for the regular expressions known by the time of configuration parsing. PCRE JIT can speed up processing of regular expressions significantly." Regular expressions are everywhere in a configuration: `location ~`, `server_name ~`, `map` with `~`, `rewrite`, `if`. The docs say what the build needs: PCRE 8.20 or later built with `--enable-jit`, or nginx's own `--with-pcre-jit` when PCRE is built with it. nginx.org's packages link the system's PCRE2, and nginx asks the library whether it can, in `ngx_regex.c`: if not, the test warns `PCRE2 library does not support JIT` and turns it off.

```console runnable
$ sudo nginx -t -g 'pcre_jit on;'
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: no warning between the two lines, so the library supports JIT -->

**`-g`** adds a directive to the main context for this one run ([[installing-and-running]]); `pcre_jit` is not in the stock file, so it is not a duplicate. No warning: JIT is available. nginx compiles every regular expression once at start-up; one that the JIT cannot take is logged at `info` as `pcre2_jit_compile() failed: ... ignored` and runs without it. Turn it on where a configuration matches many requests against regular expressions, and measure, as with everything here.

## Profiling: google_perftools_profiles

[ngx_google_perftools_module](https://nginx.org/en/docs/ngx_google_perftools_module.html) (0.6.29) "enables profiling of nginx worker processes using Google Performance Tools". Its one directive, `google_perftools_profiles file;`, writes each worker's profile to `file.<worker_pid>`. The module "is intended for nginx developers": it needs a build `--with-google_perftools_module` and the gperftools library, and nginx.org's packages do not include it:

```console runnable
$ nginx -V 2>&1 | grep -c perftools
0
```

Finding where a running nginx spends its time is [[troubleshooting]]'s subject.

```mistakes
- **Trusting `worker_processes auto` in a container.** It counts the host's CPUs online, not the quota in `cpu.max`; set the quota, rounded up.
- **Adding workers to get more CPU.** A quota is CPU time; more workers share the same time and throttle sooner.
- **Pinning workers on a shared machine.** Affinity gives a worker fewer CPUs to run on, not more time; it pays only on dedicated hosts.
- **Expecting a negative `worker_priority` to work in a container.** It needs `CAP_SYS_NICE`; without it the workers stay at 0 and the log says `setpriority(-N) failed`.
- **Setting `timer_resolution` for speed on a modern Linux.** Reading the clock is already cheap; the price is coarse times and late timeouts.
- **Setting `use epoll`.** nginx already chose it.
```

## Practice

```quiz
id: wc-auto
question: On a host with 16 CPUs, a container has a quota of 2 CPUs in cpu.max. How many workers does `worker_processes auto` start in it?
options:
  - text: 16, the CPUs online
    correct: true
  - 2, the quota
  - 1, the default
  - It refuses to start until the count is set
explain: nginx calls sysconf(_SC_NPROCESSORS_ONLN), which sees the host's CPUs; a quota limits time, not CPUs.
```

```quiz
id: wc-throttle
question: "During a load run, `nr_throttled` in `/sys/fs/cgroup/cpu.stat` grows. What happened?"
options:
  - text: The container used up its CPU quota within some periods, and everything in it waited for the next period
    correct: true
  - nginx refused connections over worker_connections
  - The network card dropped packets
  - A worker crashed and was restarted
explain: The quota is time per period; once spent, the kernel stops the container's processes until the period ends.
```

```quiz
id: wc-affinity
question: "`worker_processes 2; worker_cpu_affinity 0101 1010;` Where may the second worker run?"
options:
  - text: On CPUs 1 and 3
    correct: true
  - On CPUs 0 and 2
  - On CPU 1 only
  - On every CPU but 0
explain: Masks read right to left from CPU 0; 1010 sets bits 1 and 3.
```

```quiz
id: wc-priority
question: "Workers configured with `worker_priority -5;` show NI 0 in a container, and the error log has `setpriority(-5) failed (13: Permission denied)`. Why?"
options:
  - text: Raising priority needs CAP_SYS_NICE, which the container does not have
    correct: true
  - The value must be positive in nginx
  - worker_priority only applies after a restart
  - The master overrides the workers' priority
explain: Lowering priority is always allowed; raising it is a privilege.
```

```quiz
id: wc-timer
question: What does `timer_resolution 100ms;` cost?
options:
  - text: Times in logs and variables move in 100 ms steps, and timeouts can fire up to 100 ms late
    correct: true
  - Each request waits 100 ms before it is processed
  - Workers wake every 100 ms even when idle, using a full CPU
  - Nothing; it only saves system calls
explain: nginx's cached clock is updated only by the timer signal.
```

```task
id: wc-pinned-workers
title: Two pinned workers at a lower priority
goal: |
  Change `/etc/nginx/nginx.conf` so that nginx runs exactly two workers, the first on CPU 0 and the second on CPU 1, both at nice value 5. The master keeps its priority. Test and reload.
hints:
  - "`worker_processes 2;`, `worker_cpu_affinity 01 10;` and `worker_priority 5;`, all in the main context, outside every block."
  - "`sudo sed -i 's/^worker_processes .*/worker_processes 2;\\nworker_cpu_affinity 01 10;\\nworker_priority 5;/' /etc/nginx/nginx.conf`"
  - "Check with `ps -o pid,ni,args --ppid $(cat /run/nginx.pid)` and `grep Cpus_allowed_list /proc/PID/status`."
setup: |
  sudo sed -i -e '/^worker_cpu_affinity /d' -e '/^worker_priority /d' -e '/^timer_resolution /d' -e '/^pcre_jit /d' -e 's/^worker_processes .*/worker_processes auto;/' /etc/nginx/nginx.conf
  sudo nginx -t -q && sudo nginx -s reload
checks:
  - name: Two workers run
    run: |
      m=$(cat /run/nginx.pid)
      i=0; until { [ "$(ps --ppid $m -o args= | grep -c 'shutting down')" -eq 0 ] && [ "$(ps --ppid $m -o args= | grep -cx 'nginx: worker process')" -eq 2 ]; } || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
      echo "$(ps --ppid $m -o args= | grep -cx 'nginx: worker process') workers"
    expect: "2 workers"
    within: 40
  - name: The workers are pinned to CPU 0 and CPU 1
    run: |
      m=$(cat /run/nginx.pid)
      for w in $(ps --ppid $m -o pid=); do awk '/^Cpus_allowed_list/ {print $2}' /proc/$w/status; done | sort | paste -sd ' '
    expect: "0 1"
  - name: The workers run at nice 5 and the master at 0
    run: |
      m=$(cat /run/nginx.pid)
      echo "master $(ps -o ni= -p $m | tr -d ' ') workers $(ps --ppid $m -o ni= | tr -d ' ' | sort -u | paste -sd ' ')"
    expect: "master 0 workers 5"
solution: |
  sudo sed -i 's/^worker_processes .*/worker_processes 2;\nworker_cpu_affinity 01 10;\nworker_priority 5;/' /etc/nginx/nginx.conf
  sudo nginx -t && sudo nginx -s reload
```
