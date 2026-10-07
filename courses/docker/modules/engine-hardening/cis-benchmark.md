---
id: cis-benchmark
title: The CIS Docker Benchmark
summary: "The CIS Docker Benchmark is a checklist for a Docker host, from audit rules to the flags of each container, and docker-bench-security runs most of it as a shell script. Run it, learn what a WARN and a PASS really mean, fix the daemon section, harden a service until its container checks pass, and leave out the checks you have decided against."
minutes: 24
objectives:
  - Run docker-bench-security, a group of checks or single checks, and save a JSON report
  - Tell a real finding from a check that does not apply to the host or that tests less than its title says
  - Fix the daemon section's warnings in `daemon.json`, and know which checks pass before the restart that applies them
  - Harden a Compose service until its container checks pass, and leave documented exceptions out with `-e`
sources:
  - title: CIS Docker Benchmark
    url: https://www.cisecurity.org/benchmark/docker
  - title: docker-bench-security
    url: https://github.com/docker/docker-bench-security
  - title: "Docker Content Trust: Retirement and Migration Guidance"
    url: https://www.docker.com/blog/docker-content-trust-retirement-and-migration-guidance/
resources:
  - title: "docker-bench-security checks"
    url: https://github.com/docker/docker-bench-security/tree/master/tests
    kind: reference
    note: "One shell function per check. Read the one behind a result before you trust it."
---

## A checklist for a Docker host

The Center for Internet Security (CIS) publishes **benchmarks**, checklists for configuring a system securely that are agreed on by volunteers and vendors and free to download as a PDF. The Docker one has seven sections, and docker-bench-security, Docker's script for it, gives each one a group name:

| Section | What it checks | Group |
| --- | --- | --- |
| 1 Host configuration | a partition for `/var/lib/docker`, audit rules for Docker's files | `host_configuration` |
| 2 Daemon configuration | `daemon.json` and the flags of `dockerd` | `docker_daemon_configuration` |
| 3 Daemon configuration files | owners and modes of the unit files, the socket, certificates, `daemon.json` | `docker_daemon_files` |
| 4 Images and build files | a user, a health check, what goes into images | `container_images` |
| 5 Container runtime | the flags of every running container | `container_runtime` |
| 6 Security operations | too many images and containers | `docker_security_operations` |
| 7 Swarm | managers, encrypted overlays, auto-lock | `docker_swarm_configuration` |

Each recommendation is **Automated**, something a tool can test, or **Manual**, something a person has to judge, like "containers use only trusted base images". Older editions said Scored and Not Scored, and the script uses both words. The PDF also gives each one a **level**: Level 1 is what any host should do at little cost, Level 2 is defense in depth that can get in the way.

The script lags the benchmark. Its current release, 1.6.0, follows CIS Docker Benchmark 1.6.0, and CIS has published 1.8.0 since, so the PDF has recommendations the script does not test, and a few of the script's remedies are out of date.

## Running docker-bench-security

The sandbox has the script in `/opt/docker-bench-security`, at a fixed commit; on another host, `git clone https://github.com/docker/docker-bench-security.git`. It reads its checks from the folder it is in and writes its log there, so run it from that folder, as root, with bash:

```console
# cd /opt/docker-bench-security
# bash docker-bench-security.sh -b
# Docker Bench for Security v1.6.0
# Based on the CIS Docker Benchmark 1.6.0.
...
[INFO] 2 - Docker daemon configuration
[NOTE] 2.1 - Run the Docker daemon as a non-root user, if possible (Manual)
[WARN] 2.2 - Ensure network traffic is restricted between containers on the default bridge (Scored)
[PASS] 2.3 - Ensure the logging level is set to 'info' (Scored)
...
[INFO] Checks: 86
[INFO] Score: 3
```

A whole run takes about a second. Each line has one of four results:

| Result | Means | Score |
| --- | --- | --- |
| `PASS` | the check found nothing wrong | +1 |
| `WARN` | it found something, or did not find what it wanted | −1 |
| `INFO` | a heading, or a fact without a verdict, like a file that does not exist | 0 |
| `NOTE` | a manual recommendation, for a person to judge | 0 |

The score counts only the checks marked as scored, so it is for comparing two runs of the same host, not two hosts. The options that matter:

| Option | Does |
| --- | --- |
| `-c container_runtime,check_2_2` | runs only these groups and checks |
| `-e check_5_9` | runs everything, or everything in `-c`, but these |
| `-i web` / `-x web` | only containers and images whose names match a pattern, or those that do not |
| `-l FILE` | logs to `FILE` and `FILE.json` instead of `log/docker-bench-security.log` |
| `-p` | adds each warning's remedy after the results |
| `-b` | no colors, for logs and pipes |

The README runs the script with `sh`. It is written for bash, though, and under a `sh` that is not bash, like Alpine's busybox, check 2.12 misreads a list in `daemon.json` and warns. Use `bash`.

## Reading the report

A WARN is not always a finding and a PASS is not always safety. Three kinds of result need a second look.

**Checks that do not apply to this host.** The sandbox has no audit daemon and no systemd, so section 1 warns about audit rules (1.1.3 to 1.1.11) and section 3 prints `File not found` for `docker.service` and `docker.socket`. On a real host these are findings: add `auditctl` rules such as `-w /usr/bin/dockerd -k docker`, and check the owners and modes of the unit files. 5.2 warns about AppArmor on every container, and the kernel the sandbox runs on has no AppArmor. 5.9 warns about every published port, asking a person to confirm each one is needed.

**Checks that test less than their title says.** Each check is a short shell function in `tests/`, and some pass on less than you would expect:

| Check | Title | Passes when |
| --- | --- | --- |
| 2.13 | centralized and remote logging is configured | the log driver is anything but `json-file`, `local` included |
| 5.3 | SELinux security options are set | the container has any `--security-opt`, `no-new-privileges` included |
| 5.12 | CPU priority is set | the container has `--cpu-shares` or `--cpus` |
| 5.15 | the `on-failure` restart policy is set to 5 | the retry count is 5 or less, so no restart policy at all passes |
| 2.2, 2.14, 2.16 | `icc`, `no-new-privileges`, userland proxy | `daemon.json` says so, whether or not the daemon has restarted |

A check with nothing to look at passes too: `-i` with a pattern that matches no image checks no image.

**Checks the script gets wrong.** On Engine 29 a run starts with lines like `error: no such object: 13.4MB`. The script takes image IDs from the third column of `docker images`, which Engine 29 turned into DISK USAGE. A plain run lists images with `docker images -q` and checks them properly; with `-i` or `-x` it reads the sizes and checks no image at all. The Docker CLI's `imagesFormat` setting gives it the old columns back, for one run:

```sh
mkdir -p /root/lab/cis/cli
cat > /root/lab/cis/cli/config.json <<'EOF'
{ "imagesFormat": "table {{.Repository}}:{{.Tag}}\t{{.Size}}\t{{.ID}}" }
EOF
DOCKER_CONFIG=/root/lab/cis/cli bash docker-bench-security.sh -b -c check_4_6 -i unprivileged
```

## A real report, read against this host

### The Engine 29 bug, at its root

The claim is that the script reads image IDs from the third column of `docker images`. That column,
on this Engine:

```console
$ docker images
IMAGE                           ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:latest                   294b683cb724       13.6MB         4.28MB
```

Third field is `DISK USAGE`, and the script hands each one to `docker inspect`. Six times in one
run:

```console
error: no such object: 13.6MB
error: no such object: 12.9MB
error: no such object: 2.21MB
error: no such object: 358MB
```

Those are sizes where object IDs should be. Nothing in the message says so, which is what makes
the bug expensive: the run continues and section 4 reports on no images at all.

### Sections 1 and 3, and the difference between WARN and File not found

The lesson above says section 1 warns about audit rules. More precisely, the ones that **warn** are
the paths that exist and have no audit rule, while the ones that report `File not found` are the
systemd units a sandbox does not have - and those come out as `[INFO]`, not `[WARN]`:

```console
[WARN] 1.1.3 - Ensure auditing is configured for the Docker daemon (Automated)
[WARN] 1.1.4 - Ensure auditing is configured for Docker files and directories -/run/containerd (Automated)
[WARN] 1.1.5 - Ensure auditing is configured for Docker files and directories - /var/lib/docker (Automated)
[WARN] 1.1.6 - Ensure auditing is configured for Docker files and directories - /etc/docker (Automated)
[INFO] 1.1.7 - Ensure auditing is configured for Docker files and directories - docker.service (Automated)
[INFO]        * File not found
[WARN] 1.1.8 - Ensure auditing is configured for Docker files and directories - containerd.sock (Automated)
[INFO] 1.1.9 - Ensure auditing is configured for Docker files and directories - docker.socket (Automated)
[INFO]        * File not found
```

That split is worth noticing, because `[INFO] File not found` is not a pass. The check had nothing
to look at and said so, and a host that really does use systemd would get a WARN there instead.
Section 3 is the same story for the whole section:

```console
[INFO] 3.1 - Ensure that the docker.service file ownership is set to root:root (Automated)
[INFO]      * File not found
[INFO] 3.2 - Ensure that docker.service file permissions are appropriately set (Automated)
[INFO]      * File not found
[PASS] 3.5 - Ensure that the /etc/docker directory ownership is set to root:root (Automated)
```

### The daemon section against a known daemon.json

This node's configuration is small enough to hold in your head, which makes section 2 readable:

```console
{"hosts":["unix:///var/run/docker.sock"],"registry-mirrors":["http://mirror:5000"]}
```

```console
[WARN] 2.2 - Ensure network traffic is restricted between containers on the default bridge (Scored)
[PASS] 2.5 - Ensure insecure registries are not used (Scored)
[INFO] 2.7 - Ensure TLS authentication for Docker daemon is configured (Scored)
[INFO]      * Docker daemon not listening on TCP
[WARN] 2.9 - Enable user namespace support (Scored)
[WARN] 2.14 - Ensure containers are restricted from acquiring new privileges (Scored)
[WARN] 2.15 - Ensure live restore is enabled (Scored)
[WARN] 2.16 - Ensure Userland Proxy is Disabled (Scored)
[INFO] Checks: 18
[INFO] Score: -1
```

2.2, 2.14 and 2.16 warn because the file above does not mention `icc`, `no-new-privileges` or
`userland-proxy` - exactly the table's point that these read the file and not the daemon. 2.5
passes even though `registry-mirrors` names a plain-HTTP registry, because it reads
`insecure-registries` and nothing else. And a negative score is normal: warnings subtract.

### 5.3 is one line for the whole host

The check does not print a verdict per container. It prints one line, and names only the containers
that failed it. Two containers, one with `--security-opt no-new-privileges` and one with nothing:

```console
cis-nnp    SecurityOpt=[no-new-privileges]
cis-plain  SecurityOpt=[]
```

```console
[WARN] 5.3 - Ensure that, if applicable, SELinux security options are set (Automated)
[WARN]      * No SecurityOptions Found: cis-plain
```

`cis-nnp` satisfied the check and is simply absent from the list - which is how a container with no
SELinux anything on a kernel with no SELinux at all "passes" it:

```console
$ docker info --format '{{.SecurityOptions}}'
[name=seccomp,profile=builtin name=cgroupns]
```

A host whose every container carried some `--security-opt` would show `[PASS] 5.3` on that one
line. 5.12 behaves the same way and flagged both, neither having been given `--cpus` or
`--cpu-shares`:

```console
[WARN] 5.12 - Ensure that CPU priority is set appropriately on containers (Automated)
[WARN]       * Container running without CPU restrictions: cis-plain
[WARN]       * Container running without CPU restrictions: cis-nnp
```

### A check with nothing to look at

With no images for it to read, 4.6 does not warn or skip:

```console
[PASS] 4.6 - Ensure that HEALTHCHECK instructions have been added to container images (Automated)
[INFO] Checks: 1
[INFO] Score: 1
```

A pass worth exactly nothing, and scored as a point. This is the same shape as the table above: the
score counts checks that ran, not risks that were ruled out.

### The JSON report

`-l` writes a log and, alongside it, a JSON report whose top level is:

```console
["checks","dockerbenchsecurity","end","score","start","tests"]
```

`score` is the same number the run prints, and `tests` holds the per-section results, so a pipeline
can diff two runs instead of reading them.

```quiz
id: selinux-pass
question: "On a host without SELinux, a container run with `--security-opt no-new-privileges` gets `[PASS] 5.3 - Ensure that, if applicable, SELinux security options are set`. Why?"
options:
  - "Docker adds SELinux labels to every container, whatever the host runs"
  - text: "The check passes when a container has any security option, and no-new-privileges is one"
    correct: true
  - "The check is skipped on hosts without SELinux, and a skipped check shows PASS"
  - "no-new-privileges turns on SELinux confinement for the container"
explain: "5.3 only checks that `HostConfig.SecurityOpt` is not empty. Reading the function in `tests/5_container_runtime.sh` shows what a PASS proves; here, nothing about SELinux."
```

## Fixing the daemon section

Most of section 2 is `daemon.json`, and earlier lessons covered every key it asks for:

| Check | Key | Covered in |
| --- | --- | --- |
| 2.2 | `"icc": false` | Daemon security defaults |
| 2.9 | `"userns-remap": "default"` | User namespace remapping |
| 2.12 | `"authorization-plugins"` | Authorization plugins |
| 2.13 | a `log-driver` that ships logs off the host | [[debugging]] |
| 2.14 | `"no-new-privileges": true` | Daemon security defaults |
| 2.15 | `"live-restore": true` | [[engine-administration]] |
| 2.16 | `"userland-proxy": false` | [[advanced-networking]] |

On a fresh node the section scores −1. Merge four of the keys in, and run the four checks before restarting:

```sh
jq '. + {"icc": false, "no-new-privileges": true, "live-restore": true, "userland-proxy": false}' \
  /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json
```

```console
# bash docker-bench-security.sh -b -c check_2_2,check_2_14,check_2_15,check_2_16
[PASS] 2.2 - Ensure network traffic is restricted between containers on the default bridge (Scored)
[PASS] 2.14 - Ensure containers are restricted from acquiring new privileges (Scored)
[WARN] 2.15 - Ensure live restore is enabled (Scored)
[PASS] 2.16 - Ensure Userland Proxy is Disabled (Scored)
```

Three pass although the daemon has not changed: they read `daemon.json`. 2.15 asks `docker info`, which knows only what the running daemon does. After `sandbox-dockerd restart` all four pass and the section scores 7, with 2.9, 2.12 and 2.13 left. Run the bench after the restart, and check what the daemon really does with `docker info` and `docker network inspect bridge`.

```quiz
id: pass-before-restart
question: "You add `\"no-new-privileges\": true` to `daemon.json` and run the bench without restarting the daemon. 2.14 shows PASS. Do new containers get no-new-privileges?"
options:
  - "Yes: the bench reloads the daemon before it runs"
  - "Yes: the daemon reads `daemon.json` for every new container"
  - text: "No: 2.14 read the file, and the daemon applies the key only when it restarts"
    correct: true
  - "No: the key only works as a `dockerd` flag"
explain: "2.2, 2.14 and 2.16 pass when `daemon.json` has the value. `docker info -f '{{json .SecurityOptions}}'` shows `name=no-new-privileges` only once the restarted daemon applies it."
```

## Hardening a container

Section 5 checks every running container. A plain `nginx:alpine` published with `-p 8080:80` warns eight times, and each warning is a flag from earlier modules:

| Check | Wants | Flag | Compose |
| --- | --- | --- | --- |
| 4.1 | a user other than root | `--user`, or a `USER` in the image | `user:` |
| 5.11 | a memory limit | `-m 128m` | `mem_limit:` |
| 5.12 | a CPU share or limit | `--cpus 0.5` | `cpus:` |
| 5.13 | a read-only root filesystem | `--read-only`, and `--tmpfs` where it writes | `read_only:`, `tmpfs:` |
| 5.14 | ports on one address | `-p 127.0.0.1:8080:8080` | `ports:` |
| 5.26 | no new privileges | `--security-opt no-new-privileges` | `security_opt:` |
| 5.27 | a health check | `--health-cmd` | `healthcheck:` |
| 5.29 | a PIDs limit | `--pids-limit 100` | `pids_limit:` |

`nginx:alpine` runs as root and binds port 80. `nginxinc/nginx-unprivileged:alpine` is the same server, running as user 101 on port 8080 and writing only to `/tmp`, which makes 4.1 and 5.13 a matter of choosing the image and a tmpfs. A health check in Compose satisfies 5.27, the running container; 4.6 still warns until the image itself has a `HEALTHCHECK`. Point `-i` at one container while you work on it:

```sh
bash docker-bench-security.sh -b -c container_runtime,check_4_1 -i web
```

## Exceptions and reports

Some warnings are decisions rather than mistakes, and a run full of known warnings hides the new one. Write down why each exception exists, then leave it out with `-e`:

- **2.9, user namespace remapping.** It refuses `--privileged` and the host's PID and network namespaces unless a container opts out, and gives each range a data root of its own.
- **2.12, authorization.** It needs a plugin that you run and keep running.
- **4.5, content trust.** Docker Content Trust is being retired, and its signing service at notary.docker.io shuts down on December 8, 2026. The sandbox's Docker CLI 29 has already dropped it: there is no `docker trust`, `DOCKER_CONTENT_TRUST=1` changes nothing, and `--disable-content-trust` only warns that support was removed. Verify images with Sigstore's cosign or the Notary Project's Notation instead.
- **5.9, published ports.** It warns about every published port. Once you have confirmed each one, it only repeats itself.

`-l` writes a JSON copy of the report, which a pipeline can read:

```console
# bash docker-bench-security.sh -b -c docker_daemon_configuration -e check_2_9,check_2_12 -l /root/lab/cis/daemon.log >/dev/null 2>&1
# jq -c '{checks, score}' /root/lab/cis/daemon.log.json
{"checks":16,"score":9}
# jq -r '.tests[].results[] | select(.result == "WARN") | .id' /root/lab/cis/daemon.log.json
2.13
```

`jq -e '[.tests[].results[] | select(.result == "WARN")] | length == 0'` exits non-zero while any warning is left, which fails a CI job.

```command
id: runtime-without-ports
question: "From the script's folder, run the container runtime checks except 5.9, with bash."
accept:
  - bash docker-bench-security.sh -c container_runtime -e check_5_9
  - bash docker-bench-security.sh -e check_5_9 -c container_runtime
  - bash ./docker-bench-security.sh -c container_runtime -e check_5_9
pattern: '^bash (\./)?docker-bench-security\.sh (-b )?(-c container_runtime -e check_5_9|-e check_5_9 -c container_runtime)( -b)?$'
```

```mistakes
- **Running the script from another folder.** It reads its checks from `./tests`; `cd` into its folder first.
- **Running it with a `sh` that is not bash.** Some checks misread their input; use `bash`.
- **Trusting a PASS before the restart.** 2.2, 2.14 and 2.16 read `daemon.json`; check `docker info` after `sandbox-dockerd restart`.
- **Reading a PASS as proof.** 5.3 passes for any security option and 2.13 for any log driver but `json-file`; read the function in `tests/`.
- **Chasing a score.** Leave out the exceptions you have written down with `-e`, and look for new warnings instead.
- **Following 4.5's remedy in 2026.** Docker Content Trust is being retired; sign and verify with cosign or Notation.
```

## Practice

```task
id: daemon-section
title: A clean daemon section
goal: |
  On node 1:

  - make checks 2.2, 2.14, 2.15 and 2.16 of docker-bench-security pass, with the daemon running with the fixes, not only `daemon.json`; keep everything else in the file
  - save a report of the daemon section to `/root/lab/cis/daemon.log`, so that `daemon.log.json` sits beside it, with 2.9, 2.12 and 2.13 as its only warnings
hints:
  - "The keys are `icc`, `no-new-privileges`, `live-restore` and `userland-proxy`; merge them in with `jq '. + {...}'`, then `sandbox-dockerd restart`."
  - "Run the script from `/opt/docker-bench-security` with `bash`, `-c docker_daemon_configuration` and `-l`."
checks:
  - name: The four checks pass
    run: cd /opt/docker-bench-security && bash docker-bench-security.sh -b -c check_2_2,check_2_14,check_2_15,check_2_16 2>/dev/null | grep -E '^\[(PASS|WARN)\] 2' | cut -d' ' -f1,2
    expect: |-
      [PASS] 2.2
      [PASS] 2.14
      [PASS] 2.15
      [PASS] 2.16
  - name: The running daemon has them
    run: echo $(docker info -f '{{.LiveRestoreEnabled}}') $(docker info -f '{{json .SecurityOptions}}' | grep -o name=no-new-privileges) $(docker network inspect bridge -f '{{index .Options "com.docker.network.bridge.enable_icc"}}')
    expect: true name=no-new-privileges false
  - name: No userland proxy runs for a published port
    run: docker run -d --rm --name cis-probe -p 8089:80 nginx:alpine >/dev/null && sleep 1; pgrep -x docker-proxy >/dev/null && echo proxy || echo none; docker rm -f cis-probe >/dev/null 2>&1
    expect: none
  - name: daemon.json still has the mirror
    run: docker info -f '{{.RegistryConfig.Mirrors}}'
    expect: "[http://mirror:5000/]"
  - name: The report's only warnings are 2.9, 2.12 and 2.13
    run: jq -r '[.tests[].results[] | select(.result == "WARN") | .id] | join(" ")' /root/lab/cis/daemon.log.json
    expect: 2.9 2.12 2.13
solution: |
  jq '. + {"icc": false, "no-new-privileges": true, "live-restore": true, "userland-proxy": false}' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json
  sandbox-dockerd restart
  mkdir -p /root/lab/cis
  cd /opt/docker-bench-security && bash docker-bench-security.sh -b -c docker_daemon_configuration -l /root/lab/cis/daemon.log
```

```exercise
id: hardened-web
title: A web server the bench does not flag
prompt: |
  This Compose file runs `web` the quick way, and docker-bench-security warns about it eight times. Change it so that `web`:

  - passes checks 4.1, 5.11, 5.12, 5.13, 5.14, 5.26, 5.27 and 5.29 (the table in "Hardening a container")
  - serves its page on port 8080 of the node's loopback address, and nowhere else
  - has a health check that runs every 5 seconds and passes

  `nginxinc/nginx-unprivileged:alpine` serves the same page as `nginx:alpine`, as user 101 on port 8080, writing only to `/tmp`. The checker runs `docker compose up -d` in the file's folder.
file: /root/lab/web/compose.yaml
lang: yaml
starter: |
  services:
    web:
      image: nginx:alpine
      ports:
        - "8080:80"
lint:
  - name: web has a read-only root filesystem
    match: 'read_only:\s*true'
  - name: web has a health check
    match: 'healthcheck:'
before: |
  cd /root/lab/web && docker compose down >/dev/null 2>&1; true
checks:
  - name: web serves its page on 127.0.0.1:8080
    run: cd /root/lab/web && docker compose up -d >/dev/null 2>&1; sleep 2; curl -s -o /dev/null -w '%{http_code} ' http://127.0.0.1:8080/; docker compose port web 8080
    expect: 200 127.0.0.1:8080
  - name: web runs as a user other than root, read-only, without new privileges
    run: cd /opt/docker-bench-security && bash docker-bench-security.sh -b -c check_4_1,check_5_13,check_5_14,check_5_26 -i web 2>/dev/null | grep -E '^\[(PASS|WARN)\] [0-9]' | cut -d' ' -f1,2
    expect: |-
      [PASS] 4.1
      [PASS] 5.13
      [PASS] 5.14
      [PASS] 5.26
  - name: web has memory, CPU and PIDs limits and a health check
    run: cd /opt/docker-bench-security && bash docker-bench-security.sh -b -c check_5_11,check_5_12,check_5_27,check_5_29 -i web 2>/dev/null | grep -E '^\[(PASS|WARN)\] [0-9]' | cut -d' ' -f1,2
    expect: |-
      [PASS] 5.11
      [PASS] 5.12
      [PASS] 5.27
      [PASS] 5.29
  - name: The health check passes
    run: cd /root/lab/web && for i in $(seq 1 20); do s=$(docker inspect -f '{{.State.Health.Status}}' $(docker compose ps -q web) 2>/dev/null); [ "$s" = healthy ] && break; sleep 1; done; echo $s
    expect: healthy
solution: |
  services:
    web:
      image: nginxinc/nginx-unprivileged:alpine
      read_only: true
      tmpfs:
        - /tmp
      mem_limit: 128m
      cpus: 0.5
      pids_limit: 100
      security_opt:
        - no-new-privileges:true
      healthcheck:
        test: ["CMD", "wget", "-qO-", "http://127.0.0.1:8080/"]
        interval: 5s
      ports:
        - "127.0.0.1:8080:8080"
```
