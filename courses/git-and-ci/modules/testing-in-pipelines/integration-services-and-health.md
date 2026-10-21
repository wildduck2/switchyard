---
id: integration-services-and-health
title: "Integration services and health checks"
summary: "A unit test needs nothing but the code; an integration test needs something running. This lesson gives a project a store, starts it four different ways — by hand, declared as a workflow service, with a health check and without one — and uses each to answer a different question: when is a service actually ready, what does a client without a client library look like, what does a half-applied migration leave behind, and why did the run after a failed one refuse to start at all. Every service here is an image already on the machine, so none of it depends on reaching a hosted database."
minutes: 115
objectives:
  - "Start a service by hand with a health check, and tell the difference between the container running, the health check passing, and the service answering"
  - "Write a readiness loop that waits for the service's own protocol rather than for a port to accept a connection"
  - "Tell apart a refused connection, a port that accepts and never answers, and a ready service"
  - "Declare a service in a workflow with `services:`, ports and health options, and read what the runner does with them"
  - "Explain why the local run addressed the service by its published port while the hosted service uses its name"
  - "Apply migrations from a job, and read what a migration that fails halfway leaves in the store"
  - "Keep a teardown step that runs whether the job passed or failed"
  - "Diagnose the leftover service container that holds a port after a failed set-up, and the job that starts its own service when `services:` is not available"
sources:
  - title: "About service containers"
    url: https://docs.github.com/en/actions/using-containerized-services/about-service-containers
  - title: "Workflow syntax: jobs.<job_id>.services"
    url: https://docs.github.com/en/actions/writing-workflows/workflow-syntax-for-github-actions#jobsjob_idservices
  - title: "docker run: health checks"
    url: https://docs.docker.com/reference/cli/docker/container/run/#health-cmd
resources:
  - title: "Redis protocol specification"
    url: https://redis.io/docs/latest/develop/reference/protocol-spec/
    kind: docs
    note: "Why a client can be a page of shell: inline commands and five reply types."
  - title: "act: services support"
    url: https://github.com/nektos/act
    kind: docs
    note: "What the local runner does and does not do with a service declaration."
  - title: "Testcontainers"
    url: https://testcontainers.com/
    kind: docs
    note: "The same idea as a library: the test starts the service it needs and throws it away."
---

A test that needs nothing but the code is cheap to run and cheap to trust: it fails for one reason, and the reason is in the code. The tests in this lesson are not those. They need a store to be running, listening, and holding the right shape of data before they can make a single assertion — and every one of the ways that arrangement fails looks, from the outside, like a flaky test.

So this lesson spends its time on the arrangement rather than on the assertions. The project is small on purpose: two tools, a handful of migrations, three tests. What is not small is the number of distinct things that have to be true before the first assertion runs, and the lesson goes after them one at a time, with the service started by hand first and declared by the workflow afterwards, so that the difference between the two is visible rather than assumed.

Everything runs against images that are already on the machine. Nothing here reaches a hosted database, a managed cache or a cloud anything, which is not a limitation of the exercise but the point of it: a pipeline whose integration tests need somebody else's service to be up is a pipeline that fails for reasons you cannot fix.

## Four images and a project that needs one of them

```console runnable
$ docker image ls --format "{{.Repository}}:{{.Tag}}\t{{.Size}}"
nginx:alpine	103MB
ubuntu:24.04	141MB
redis:alpine	160MB
alpine:3.22	13.4MB

$ ls tools migrations tests .github/workflows
.github/workflows:
bare.yml
ci.yml
machine.yml
names.yml
own.yml
sick.yml

migrations:
001-the-marker-and-the-count.txt
002-the-first-release.txt

tests:
t-count.sh
t-marker.sh

tools:
migrate.sh
store.sh
suite.sh
teardown.sh
wait.sh
```

The four images are the machine's whole catalogue, and the project's tools are five short shell scripts. There are two migrations, two tests, and six workflows — each of the six exists to make one thing in this lesson visible, and they will be read as they come up.

The store is `redis:alpine` because it is already here and because its protocol is plain text, which matters more than it sounds: it means a test can talk to the service without a client library, in an image that has no client for it. [[ci-fundamentals]] closed with what local execution cannot prove, and a service is a good place to see where the line falls: this is a real server speaking its real protocol, so what the tests learn about their own arrangement is worth having, while anything the hosted service's managed database does differently is not something this run can tell you.

## Starting one by hand, and three different answers about when it is ready

```console runnable
$ docker run -d --name hand-store -p 6380:6379 --health-cmd "redis-cli ping" --health-interval 1s --health-timeout 1s --health-retries 10 redis:alpine
6cf09824ff22d3f3a1e2e597eb216ac152d37244f41f2d60a9601e4cce3a5c14

$ docker inspect --format "{{.State.Status}} {{.State.Health.Status}}" hand-store
running starting

$ bash tools/wait.sh 127.0.0.1 6380 40
wait: 127.0.0.1:6380 answered PING on try 2

$ docker inspect --format "{{.State.Status}} {{.State.Health.Status}}" hand-store
running starting

$ sleep 2; docker inspect --format "{{.State.Health.Status}} after {{len .State.Health.Log}} checks" hand-store
healthy after 2 checks

$ docker logs hand-store 2>&1 | tail -n 3
1:M 21 Oct 2026 13:45:40.333 * Server initialized
1:M 21 Oct 2026 13:45:40.333 * Ready to accept connections tcp
1:M 21 Oct 2026 13:45:40.333 # WARNING: Redis does not require authentication and is not protected by network restrictions. Redis will accept connections from any IP address on any network interface.
```

Read the middle of that block carefully, because it is the whole lesson in six lines.

The container was created and `docker inspect` immediately said `running starting`. Running is about the process: the daemon started it, and it has not exited. `starting` is about the health check — Docker's name for "I have a health command and no result from it yet". Then the readiness loop answered: the store replied to a `PING` on its second try, about a quarter of a second in. And `docker inspect`, asked again at that exact moment, still said `starting`.

Nothing was broken. The health check is a command on a timer, and the timer here is `--health-interval 1s`: the first check runs a second after the container starts, so for most of that first second Docker has no opinion to offer about a service that is already answering. Two seconds later the status is `healthy` and the log says it took two checks to get there.

That is three different statements about one service, and they become true in this order: the container is running, the service answers, the health check agrees. A test that starts when the first one is true is a race. A runner that waits for the third is correct but slow, and — as the next sections show — it is not always waiting at all.

The last command in the block is the one to remember when none of this works: `docker logs` on the service container. `Ready to accept connections tcp` is the server saying the thing the health check is trying to find out, and when a service never becomes healthy, its own log is where the reason is.

## A client that fits in a page of shell

```console runnable
$ cat tools/store.sh
#!/bin/bash
# One command, one answer, over a socket bash opens for itself. The image the
# tests run in has no client for this service, and the protocol takes plain
# lines, so the whole client fits in a page of shell.
#
#   tools/store.sh 127.0.0.1 6379 SET release:count 0
#
# It does not quote, so every argument is one word.
set -u
host=$1
port=$2
shift 2
exec 3<> "/dev/tcp/$host/$port" || exit 7
printf '%s\r\n' "$*" >&3
if ! IFS= read -r -t 2 line <&3; then
	printf 'no answer in two seconds\n' >&2
	exit 8
fi
line=${line%$'\r'}
case "$line" in
	'+'*) printf '%s\n' "${line#+}" ;;
	':'*) printf '%s\n' "${line#:}" ;;
	'$-1') printf 'nothing\n' ;;
	'$'*)
		IFS= read -r value <&3
		printf '%s\n' "${value%$'\r'}"
		;;
	'-'*)
		printf '%s\n' "${line#-}" >&2
		exit 1
		;;
	*) printf '%s\n' "$line" ;;
esac

$ bash tools/store.sh 127.0.0.1 6380 PING
PONG

$ bash tools/store.sh 127.0.0.1 6380 SET greeting hello
OK

$ bash tools/store.sh 127.0.0.1 6380 GET greeting
hello

$ bash tools/store.sh 127.0.0.1 6380 GET nothing-is-here
nothing

$ bash tools/store.sh 127.0.0.1 6380 INCR greeting; echo "client exit status $?"
ERR value is not an integer or out of range
client exit status 1

$ bash tools/store.sh 127.0.0.1 6399 PING; echo "client exit status $?"
tools/store.sh: connect: Connection refused
tools/store.sh: line 13: /dev/tcp/127.0.0.1/6399: Connection refused
client exit status 7
```

The image the tests run in has no client for this store, and installing one would mean reaching the network from inside a job, which is the thing this course keeps refusing to do. So the project ships a client: a socket bash opens for itself, one line out, one line back.

What it buys is not elegance, it is the ability to distinguish failures. Look at the last three commands. Asking for a key that was never set prints `nothing`, which is the client's rendering of the protocol's null reply — a successful answer that happens to be empty. Asking the store to increment a word gets an error reply, which the client prints on standard error and turns into a non-zero exit. And asking a port with nothing behind it produces bash's own `Connection refused` and exit 7, before any protocol happened at all.

Three failures, three different exit statuses, and each of them means something a test needs to act on differently: the data is missing, the request was wrong, the service is not there. A client library gives you the same distinctions with better names. A page of shell gives them to you with no dependencies, which in a pipeline is sometimes the better trade.

## A port that accepts and says nothing

```console runnable
$ cat tools/wait.sh
#!/bin/bash
# Wait until the service answers its own protocol, and say what happened
# either way. A port that accepts a connection is not a service that is
# ready: the accept comes from the kernel, the answer comes from the program.
#
#   tools/wait.sh 127.0.0.1 6379 [tries]
set -u
here=$(dirname "$0")
host=$1
port=$2
tries=${3:-40}
i=0
while [ "$i" -lt "$tries" ]; do
	i=$((i + 1))
	if [ "$("$here"/store.sh "$host" "$port" PING 2>/dev/null)" = PONG ]; then
		printf 'wait: %s:%s answered PING on try %s\n' "$host" "$port" "$i"
		exit 0
	fi
	sleep 0.25
done
printf 'wait: %s:%s never answered PING in %s tries\n' "$host" "$port" "$tries"
exit 1

$ (nc -lk 6383 > /dev/null &) ; sleep 1; bash tools/store.sh 127.0.0.1 6383 PING; echo "client exit status $?"
no answer in two seconds
client exit status 8

$ bash tools/wait.sh 127.0.0.1 6383 8; echo "wait exit status $?"
wait: 127.0.0.1:6383 never answered PING in 8 tries
wait exit status 1

$ pkill -x nc; echo "the listener is gone"
the listener is gone
```

Here is the failure that makes people stop trusting readiness checks. `nc -lk 6383` is a listener: it accepts connections and does nothing with them. A readiness check that connects to a port and calls that success would report this service ready. The client connected, sent its `PING`, waited two seconds for a reply that was never coming, and gave up with its own message and exit 8.

The loop in `tools/wait.sh` is built on that distinction. It does not ask whether the port accepts; it asks whether the answer to `PING` is `PONG`. Against the listener it tried eight times and said so, and the line it printed names the address, what it asked for and how many tries it made — which is what you want in a log at three in the morning, as against a bare `timed out`.

The accept comes from the kernel, which is happy to complete a handshake for any program that has called `listen`. The answer comes from the program, which is the thing you actually care about. A port that accepts is evidence the service has got far enough to bind; it is not evidence that it has loaded its data, opened its own connections, or finished whatever it does before it is willing to serve. [[debugging-and-automation]] made the general version of this point about exit statuses: a script that cannot tell "I was unable to test this" from "the test passed" sends a bisect to the wrong commit. A readiness check that tests the kernel instead of the service is the same mistake with a network in the middle.

## Migrations, and the number that says which ones are in

```console runnable
$ cat migrations/001-the-marker-and-the-count.txt migrations/002-the-first-release.txt
# What a release is called, and how many there have been.
SET schema:marker current
SET release:count 0
# The release the project already shipped before anybody wrote this down.
INCR release:count
SET release:1 first

$ bash tools/store.sh 127.0.0.1 6380 FLUSHDB
OK

$ bash tools/migrate.sh 127.0.0.1 6380
migrate: the store is at version 0
migrate: applying 001-the-marker-and-the-count.txt
migrate: 001-the-marker-and-the-count.txt is in, the version is now 1
migrate: applying 002-the-first-release.txt
migrate: 002-the-first-release.txt is in, the version is now 2

$ bash tools/migrate.sh 127.0.0.1 6380
migrate: the store is at version 2
migrate: 001-the-marker-and-the-count.txt is already in
migrate: 002-the-first-release.txt is already in

$ bash tools/store.sh 127.0.0.1 6380 GET schema:version
2

$ bash tools/suite.sh 127.0.0.1 6380
ok t-count.sh
ok t-marker.sh
suite: 2 tests, 0 failures

$ docker rm -f hand-store
hand-store
```

The migrations are lists of commands with a number at the front of the filename, and the runner keeps the number of the last one that finished in the store itself, under `schema:version`. Run it against an empty store and it applies both and says so; run it again and it applies neither, because the version it found is already at or above both numbers.

That second run is the property that makes this usable from a pipeline. A step that is safe to run twice can be run at the start of every job without anybody having to know whether it has already happened, and the log line `is already in` is a much better thing to find than an error about a key that already exists.

Then the tests. Both of them read a key the migrations set, and both would fail against a store that no migration had touched — which is the ordinary shape of an integration test: arrange the service, then assert. The suite prints one line per test and a count, the same shape as the suites in the previous two lessons, so a job's log reads the same whether the tests needed a service or not.

## The same service, declared by the workflow

```console runnable
$ cat .github/workflows/ci.yml
name: ci
on: [push, pull_request]
jobs:
  integration:
    runs-on: ubuntu-latest
    services:
      store:
        image: redis:alpine
        ports:
          - 6379:6379
        options: >-
          --health-cmd "redis-cli ping"
          --health-interval 1s
          --health-timeout 1s
          --health-retries 10
    steps:
      - name: the service, before anything asks it for data
        run: bash tools/wait.sh 127.0.0.1 6379 40
      - name: the migrations
        run: bash tools/migrate.sh 127.0.0.1 6379
      - name: the tests that need it
        run: bash tools/suite.sh 127.0.0.1 6379
      - name: what the job leaves behind
        if: always()
        run: bash tools/teardown.sh 127.0.0.1 6379

$ act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --rm 2>&1 | grep -v "docker pull"
time="2026-10-21T13:46:03Z" level=info msg="Using docker host 'unix:///var/run/docker.sock', and daemon socket 'unix:///var/run/docker.sock'"
[ci/integration] ⭐ Run Set up job
[ci/integration] 🚀  Start image=ubuntu:24.04
[ci/integration] Cleaning up services for job integration
[ci/integration] Cleaning up network for job integration, and network name is: act-ci-integration-7376ca331623da02245bf44f083f0b8ae758c03803caa8ac17b98f05575d420c-integration-network
[ci/integration]   🐳  docker create image=redis:alpine platform= entrypoint=[] cmd=[] network="act-ci-integration-7376ca331623da02245bf44f083f0b8ae758c03803caa8ac17b98f05575d420c-integration-network"
[ci/integration]   🐳  docker run image=redis:alpine platform= entrypoint=[] cmd=[] network="act-ci-integration-7376ca331623da02245bf44f083f0b8ae758c03803caa8ac17b98f05575d420c-integration-network"
[ci/integration]   🐳  docker create image=ubuntu:24.04 platform= entrypoint=["tail" "-f" "/dev/null"] cmd=[] network="host"
[ci/integration]   🐳  docker run image=ubuntu:24.04 platform= entrypoint=["tail" "-f" "/dev/null"] cmd=[] network="host"
[ci/integration] container health of 0acbea955c967c508654669b7599ed5a785ee1bf5857085f5211e2317435ea82 (redis:alpine) is starting
[ci/integration] container health of 0acbea955c967c508654669b7599ed5a785ee1bf5857085f5211e2317435ea82 (redis:alpine) is healthy
[ci/integration]   🐳  docker exec cmd=[node --no-warnings -e console.log(process.execPath)] user= workdir=
[ci/integration]   ✅  Success - Set up job
[ci/integration] ⭐ Run Main the service, before anything asks it for data
[ci/integration]   🐳  docker exec cmd=[bash -e /var/run/act/workflow/0] user= workdir=
[ci/integration]   | wait: 127.0.0.1:6379 answered PING on try 1
[ci/integration]   ✅  Success - Main the service, before anything asks it for data [24.165459ms]
[ci/integration] ⭐ Run Main the migrations
[ci/integration]   🐳  docker exec cmd=[bash -e /var/run/act/workflow/1] user= workdir=
[ci/integration]   | migrate: the store is at version 0
[ci/integration]   | migrate: applying 001-the-marker-and-the-count.txt
[ci/integration]   | migrate: 001-the-marker-and-the-count.txt is in, the version is now 1
[ci/integration]   | migrate: applying 002-the-first-release.txt
[ci/integration]   | migrate: 002-the-first-release.txt is in, the version is now 2
[ci/integration]   ✅  Success - Main the migrations [30.283ms]
[ci/integration] ⭐ Run Main the tests that need it
[ci/integration]   🐳  docker exec cmd=[bash -e /var/run/act/workflow/2] user= workdir=
[ci/integration]   | ok t-count.sh
[ci/integration]   | ok t-marker.sh
[ci/integration]   | suite: 2 tests, 0 failures
[ci/integration]   ✅  Success - Main the tests that need it [25.295459ms]
[ci/integration] ⭐ Run Main what the job leaves behind
[ci/integration]   🐳  docker exec cmd=[bash -e /var/run/act/workflow/3] user= workdir=
[ci/integration]   | teardown: 4 keys in the store
[ci/integration]   | teardown: 0 keys after the flush
[ci/integration]   ✅  Success - Main what the job leaves behind [22.202625ms]
[ci/integration] ⭐ Run Complete job
[ci/integration] Cleaning up container for job integration
[ci/integration] Cleaning up services for job integration
[ci/integration] Cleaning up network for job integration, and network name is: act-ci-integration-7376ca331623da02245bf44f083f0b8ae758c03803caa8ac17b98f05575d420c-integration-network
[ci/integration]   ✅  Success - Complete job
[ci/integration] 🏁  Job succeeded
```

Now the workflow owns the service. `services:` names it `store`, gives it the image, publishes its port, and passes health options straight through to the daemon — `--health-cmd`, `--health-interval`, `--health-timeout`, `--health-retries`, which are the same flags that were typed by hand two sections ago.

The run shows what the runner does with all that, in order. It creates a network named after the job. It creates and runs the service container on that network. It creates and runs the job container. Then it waits: `container health of … is starting`, then `is healthy`, and only then does `Set up job` succeed and the first step run. The job does not start until the service says it is up, and that is the single most valuable thing a service declaration buys.

Everything after that is the project's own work: the readiness loop answers on its first try — the service has been healthy for a moment already — the migrations run from version 0, the suite passes, and the teardown step says the job is leaving four keys behind and then leaves none.

Two details in the log are worth more than they look. The migrations found version 0: a service declared this way is created for the job and removed with it, so every run starts from an empty store, which is the strongest guarantee in this lesson and the reason to prefer a declared service to a shared one. And the teardown step carries `if: always()`, which has done nothing visible here because nothing failed. The next failure will show what it is for.

## The name and the port

```console runnable
$ act push -W .github/workflows/names.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --rm 2>&1 | grep -E "docker (create|run) image|Run Main|\| |Success - Main|Job "
[names/integration]   🐳  docker create image=redis:alpine platform= entrypoint=[] cmd=[] network="act-names-integration-176fb3bb1ecde15b895d3e70fa2e0d1dad366823428e80558bb52e89b78132df-integration-network"
[names/integration]   🐳  docker run image=redis:alpine platform= entrypoint=[] cmd=[] network="act-names-integration-176fb3bb1ecde15b895d3e70fa2e0d1dad366823428e80558bb52e89b78132df-integration-network"
[names/integration]   🐳  docker create image=ubuntu:24.04 platform= entrypoint=["tail" "-f" "/dev/null"] cmd=[] network="host"
[names/integration]   🐳  docker run image=ubuntu:24.04 platform= entrypoint=["tail" "-f" "/dev/null"] cmd=[] network="host"
[names/integration] ⭐ Run Main the two ways a job might address a service
[names/integration]   | no address for the name store
[names/integration]   | PONG
[names/integration]   ✅  Success - Main the two ways a job might address a service [31.2665ms]
[names/integration] 🏁  Job succeeded
```

On the hosted service, a container job addresses a service container by the name in the declaration: `store`, resolved by the job network's DNS. The local run says `no address for the name store`, and then reaches exactly the same service on `127.0.0.1:6379`.

The log in the previous section explains why, if you read the two `docker create` lines together. The service container was created on the network named after the job; the job container was created with `network="host"`. The job is in the machine's network namespace, where the service's name means nothing and the service's published port means everything. Both arrangements are reasonable and neither is wrong — they are different places.

The lesson for a workflow that has to run in both is to stop writing the address down twice. Take the host and port from the environment, with a default that suits the hosted runner, and pass the other one locally; or keep one variable at the top of the job and refer to it everywhere. [[github-actions]] has the mechanics for both — `env:` at the job level, inputs with defaults, and the expression syntax that reads them. What you must not do is sprinkle a literal hostname through a dozen steps and then discover, three months later, that the only way to run the suite locally is to edit the workflow.

## A service with nothing waiting for it

```console runnable
$ cat .github/workflows/bare.yml
name: bare
on: [push]
jobs:
  integration:
    runs-on: ubuntu-latest
    services:
      store:
        image: redis:alpine
        ports:
          - 6379:6379
    steps:
      - name: straight in, with nothing waiting for anything
        run: bash tools/store.sh 127.0.0.1 6379 PING
      - name: and then the wait that should have been first
        run: bash tools/wait.sh 127.0.0.1 6379 40

$ act push -W .github/workflows/bare.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --rm 2>&1 | grep -cE "health of"
0

$ act push -W .github/workflows/bare.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --rm 2>&1 | grep -E "Run Main|\| |Success - Main|Failure - Main|Job "
[bare/integration] ⭐ Run Main straight in, with nothing waiting for anything
[bare/integration]   | PONG
[bare/integration]   ✅  Success - Main straight in, with nothing waiting for anything [19.309791ms]
[bare/integration] ⭐ Run Main and then the wait that should have been first
[bare/integration]   | wait: 127.0.0.1:6379 answered PING on try 1
[bare/integration]   ✅  Success - Main and then the wait that should have been first [19.537584ms]
[bare/integration] 🏁  Job succeeded
```

The same service, declared without options. The run contains no health lines at all — the count is zero — which means nothing between "the container started" and "the first step ran" waited for anything. The service declaration still created the container and still published the port, and the run still took it away at the end exactly as the previous one did. It just made no promise about readiness.

And the first step connected anyway and got its `PONG`. That is not a reprieve; it is the shape of the problem. Between the daemon starting the service container and the first step running, the runner has its own work to do, and in this run that work took long enough for a small server on a quiet machine to be listening. On a busier machine, with a service that reads a data directory before it serves, the same workflow fails — intermittently, in a step whose output says nothing about services, which is the most expensive kind of failure a pipeline has.

Two fixes, and you want both. Declare the health options, so the runner holds the job until the service is up. Keep the readiness loop as the job's first step, so the job holds itself when the runner does not — on a runner that ignores the options, on a service whose health command is wrong, on a service somebody declared in a hurry with no options at all. One of them costs four lines of YAML and the other costs a second.

## The migration that stops in the middle

```console runnable
$ git checkout third-migration
Switched to branch 'third-migration'

$ cat migrations/003-a-prefix-for-releases.txt
# Releases are getting names: a prefix, and a number that counts up.
SET release:prefix r
INCR release:prefix

$ act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --rm 2>&1 | grep -E "Run Main|\| |Success - Main|Failure - Main|exitcode|Job "
[ci/integration] ⭐ Run Main the service, before anything asks it for data
[ci/integration]   | wait: 127.0.0.1:6379 answered PING on try 1
[ci/integration]   ✅  Success - Main the service, before anything asks it for data [23.176375ms]
[ci/integration] ⭐ Run Main the migrations
[ci/integration]   | migrate: the store is at version 0
[ci/integration]   | migrate: applying 001-the-marker-and-the-count.txt
[ci/integration]   | migrate: 001-the-marker-and-the-count.txt is in, the version is now 1
[ci/integration]   | migrate: applying 002-the-first-release.txt
[ci/integration]   | migrate: 002-the-first-release.txt is in, the version is now 2
[ci/integration]   | migrate: applying 003-a-prefix-for-releases.txt
[ci/integration]   | migrate: 003-a-prefix-for-releases.txt stopped at: INCR release:prefix
[ci/integration]   | migrate: the store said: ERR value is not an integer or out of range
[ci/integration]   | migrate: the version is still 2
[ci/integration]   ❌  Failure - Main the migrations [28.217958ms]
[ci/integration] exitcode '1': failure
[ci/integration] ⭐ Run Main what the job leaves behind
[ci/integration]   | teardown: 5 keys in the store
[ci/integration]   | teardown: 0 keys after the flush
[ci/integration]   ✅  Success - Main what the job leaves behind [22.999833ms]
[ci/integration] 🏁  Job failed
Error: Job 'integration' failed
```

The branch adds a third migration and a test for it, which is how this kind of change actually arrives: the data change and the assertion about it travel together. The migration is wrong. Its first command sets `release:prefix` to a letter, and its second asks the store to increment that same key, which is not a number.

The job fails in the migration step, and the message is three lines because a failure in a migration is three questions. Which migration — `003-a-prefix-for-releases.txt`. Which command in it — `INCR release:prefix`. What the service said about it — `ERR value is not an integer or out of range`. The suite never ran, which is correct: there is nothing to learn from tests run against a store in an unknown state.

Then the teardown step ran. It is the only step after a failing one that did, because it is the only one carrying `if: always()`, and the number it printed is the first interesting thing in the run: five keys, where the passing run on `main` had four. The extra key is the half of the migration that did get in.

```console runnable
$ docker run -d --name hand-store -p 6380:6379 --health-cmd "redis-cli ping" --health-interval 1s --health-timeout 1s --health-retries 10 redis:alpine > /dev/null; bash tools/wait.sh 127.0.0.1 6380 40
wait: 127.0.0.1:6380 answered PING on try 2

$ bash tools/migrate.sh 127.0.0.1 6380; echo "migrate exit status $?"
migrate: the store is at version 0
migrate: applying 001-the-marker-and-the-count.txt
migrate: 001-the-marker-and-the-count.txt is in, the version is now 1
migrate: applying 002-the-first-release.txt
migrate: 002-the-first-release.txt is in, the version is now 2
migrate: applying 003-a-prefix-for-releases.txt
migrate: 003-a-prefix-for-releases.txt stopped at: INCR release:prefix
migrate: the store said: ERR value is not an integer or out of range
migrate: the version is still 2
migrate exit status 1

$ bash tools/store.sh 127.0.0.1 6380 GET schema:version
2

$ bash tools/store.sh 127.0.0.1 6380 GET release:prefix
r

$ bash tools/store.sh 127.0.0.1 6380 GET release:prefix:seq
nothing

$ bash tools/suite.sh 127.0.0.1 6380; echo "suite exit status $?"
ok t-count.sh
ok t-marker.sh
not ok t-prefix.sh
    wanted 1 in release:prefix:seq, got nothing
suite: 3 tests, 1 failures
suite exit status 1
```

The same migration, run by hand against a store that is not going anywhere, so the wreckage can be examined. The version is 2, the migration that failed was 3, and `release:prefix` holds `r` — the command before the one that failed. `release:prefix:seq`, which the migration never got to and which the new test wants, is `nothing`.

A list of commands is not a transaction. The runner moves the version number after the last command in a file succeeds, which is the only honest thing it can do, and the consequence is that a failure leaves the store in a state that is neither version 2 nor version 3. Reading `schema:version` tells you which migrations finished, not what is in the store.

The suite, run against that, says what a test should say: three tests, one failure, and the failure names the key and what it wanted — `wanted 1 in release:prefix:seq, got nothing`. That message is the difference between a test that costs a minute to understand and one that costs an afternoon. It does not say "integration test failed"; it says which assertion about which key in which service.

## Fixing it, and starting from a store that is not clean

```console runnable
$ sed -i "s/^INCR release:prefix$/INCR release:prefix:seq/" migrations/003-a-prefix-for-releases.txt

$ cat migrations/003-a-prefix-for-releases.txt
# Releases are getting names: a prefix, and a number that counts up.
SET release:prefix r
INCR release:prefix:seq

$ bash tools/migrate.sh 127.0.0.1 6380
migrate: the store is at version 2
migrate: 001-the-marker-and-the-count.txt is already in
migrate: 002-the-first-release.txt is already in
migrate: applying 003-a-prefix-for-releases.txt
migrate: 003-a-prefix-for-releases.txt is in, the version is now 3

$ bash tools/suite.sh 127.0.0.1 6380
ok t-count.sh
ok t-marker.sh
ok t-prefix.sh
suite: 3 tests, 0 failures

$ docker rm -f hand-store
hand-store

$ git commit -qam "the prefix counts up on its own key"; git log --oneline -1
0a20992 the prefix counts up on its own key

$ act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --rm 2>&1 | grep -E "Run Main|\| |Success - Main|Failure - Main|Job "
[ci/integration] ⭐ Run Main the service, before anything asks it for data
[ci/integration]   | wait: 127.0.0.1:6379 answered PING on try 1
[ci/integration]   ✅  Success - Main the service, before anything asks it for data [20.734292ms]
[ci/integration] ⭐ Run Main the migrations
[ci/integration]   | migrate: the store is at version 0
[ci/integration]   | migrate: applying 001-the-marker-and-the-count.txt
[ci/integration]   | migrate: 001-the-marker-and-the-count.txt is in, the version is now 1
[ci/integration]   | migrate: applying 002-the-first-release.txt
[ci/integration]   | migrate: 002-the-first-release.txt is in, the version is now 2
[ci/integration]   | migrate: applying 003-a-prefix-for-releases.txt
[ci/integration]   | migrate: 003-a-prefix-for-releases.txt is in, the version is now 3
[ci/integration]   ✅  Success - Main the migrations [33.835084ms]
[ci/integration] ⭐ Run Main the tests that need it
[ci/integration]   | ok t-count.sh
[ci/integration]   | ok t-marker.sh
[ci/integration]   | ok t-prefix.sh
[ci/integration]   | suite: 3 tests, 0 failures
[ci/integration]   ✅  Success - Main the tests that need it [26.455334ms]
[ci/integration] ⭐ Run Main what the job leaves behind
[ci/integration]   | teardown: 6 keys in the store
[ci/integration]   | teardown: 0 keys after the flush
[ci/integration]   ✅  Success - Main what the job leaves behind [20.500375ms]
[ci/integration] 🏁  Job succeeded
```

The fix is one word in one line: the counter belongs on its own key. Then comes the part that only an integration test can teach you. The store is still holding the leftovers of the failed attempt — version 2, `release:prefix` already set — and the runner applies the corrected migration to that, not to an empty store. It works, and it works for a reason worth saying out loud: setting a key that already holds the same value changes nothing, and the command that replaced the broken one had never run at all. A migration whose first command appended to a list would have doubled the list here.

That is why the next run matters more than this one. With the fix committed, the same workflow on the branch starts from version 0 — a service created for the job — applies all three migrations, and passes three tests. The teardown counts six keys this time: two more than the two-migration run, which is the new migration's two keys. The arrangement that makes a half-applied migration a non-event is not a clever runner; it is a service that nothing else has touched.

Both of those are true at once in a real project, which is the uncomfortable bit. The pipeline gets a clean service every run and therefore never sees the half-applied state; production has exactly one store and sees nothing else. Testing the recovery path means doing deliberately what this block did by accident: apply the broken version, then apply the fix on top, and assert on the result.

## The leftover that held the port

```console runnable
$ cat .github/workflows/sick.yml | tail -n 14
    runs-on: ubuntu-latest
    services:
      store:
        image: redis:alpine
        ports:
          - 6379:6379
        options: >-
          --health-cmd "redis-cli -p 6380 ping"
          --health-interval 1s
          --health-timeout 1s
          --health-retries 3
    steps:
      - name: a step that never runs
        run: echo "the suite ran"

$ act push -W .github/workflows/sick.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --rm 2>&1 | grep -E "health of|service container|Failure|Job |Error"
[sick/integration] container health of 9c328e6ed987a744871eee78a957ed6eae94332e12e551f3a158d77ab4f8610b (redis:alpine) is starting
[sick/integration] container health of 9c328e6ed987a744871eee78a957ed6eae94332e12e551f3a158d77ab4f8610b (redis:alpine) is starting
[sick/integration] container health of 9c328e6ed987a744871eee78a957ed6eae94332e12e551f3a158d77ab4f8610b (redis:alpine) is unhealthy
[sick/integration] service container failed to start
[sick/integration]   ❌  Failure - Set up job
[sick/integration] 🏁  Job failed
Error: service container failed to start

$ docker ps --format "{{.Image}}\t{{.Status}}\t{{.Ports}}"
ubuntu:24.04	Up 3 seconds	
redis:alpine	Up 3 seconds (unhealthy)	0.0.0.0:6379->6379/tcp, [::]:6379->6379/tcp

$ act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --rm > bind.log 2>&1; echo "status $?"
status 1

$ grep -o "Bind for.*" bind.log | head -n 1
Bind for 0.0.0.0:6379 failed: port is already allocated

$ grep -E "Failure - Set up|Job " bind.log
[ci/integration]   ❌  Failure - Set up job
[ci/integration] 🏁  Job failed

$ docker rm -f $(docker ps -q --filter name=act-sick)
f4b2c8e85d3d
9c328e6ed987

$ act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --rm 2>&1 | grep -E "Success - Main|Job "
[ci/integration]   ✅  Success - Main the service, before anything asks it for data [19.607291ms]
[ci/integration]   ✅  Success - Main the migrations [27.489834ms]
[ci/integration]   ✅  Success - Main the tests that need it [26.329916ms]
[ci/integration]   ✅  Success - Main what the job leaves behind [22.679584ms]
[ci/integration] 🏁  Job succeeded
```

`sick.yml` declares a health command that asks the store a question on a port the store is not listening on. The runner does what it should: two checks saying `starting`, a third saying `unhealthy`, `service container failed to start`, and the job fails before any step runs. A suite that would have failed confusingly fails clearly instead, which is the whole argument for health options.

Then `docker ps` shows the price. Both containers from that run are still there, and the service — marked `unhealthy` — is still publishing `0.0.0.0:6379`. The runs in this lesson were all given `--rm`, which removes containers when a job finishes; this job never finished, because it died while the runner was still setting it up.

So the next run of a different workflow cannot start at all. Its service tries to publish the same host port, the daemon refuses with `Bind for 0.0.0.0:6379 failed: port is already allocated`, set-up fails, and the exit status is 1. Nothing about that message mentions the previous run, the health check, or the fact that a container from four minutes ago is the reason. Remove the two containers the failed run left and the identical command passes.

Two habits come out of this. Look before theorising: `docker ps` named the culprit in one line, with its image and its unhealthy status saying which run it came from. And prefer not to pin a host port for a service only the job talks to — the hosted service maps service ports automatically, and a port the machine chooses cannot collide with yesterday's wreckage.

## A service declared where nothing will start it

```console runnable
$ tail -n 12 .github/workflows/machine.yml
        ports:
          - 6379:6379
        options: >-
          --health-cmd "redis-cli ping"
          --health-interval 1s
          --health-timeout 1s
          --health-retries 10
    steps:
      - name: asking for a service nobody started
        run: |
          cd "$REPO"
          bash tools/store.sh 127.0.0.1 6379 PING

$ act push -W .github/workflows/machine.yml -P self-hosted=-self-hosted --env REPO="$PWD" 2>&1 | grep -E "docker (create|run) image|health of|Run Main|\| |Success|Failure|Job "
[machine/integration]   ✅  Success - Set up job
[machine/integration] ⭐ Run Main asking for a service nobody started
[machine/integration]   | tools/store.sh: connect: Connection refused
[machine/integration]   | tools/store.sh: line 13: /dev/tcp/127.0.0.1/6379: Connection refused
[machine/integration]   ❌  Failure - Main asking for a service nobody started [1.7975ms]
[machine/integration]   ✅  Success - Complete job
[machine/integration] 🏁  Job failed
Error: Job 'integration' failed
```

This job declares the store exactly as `ci.yml` does. The one difference is `runs-on: self-hosted`: the job runs on the machine rather than in a container, in a working directory of the runner's own — which is why the step begins by changing into the repository, and why the run has to pass that path in as `REPO`. Read what the runner then does, which is nothing. No network named after the job, no service container, no health lines, and `Set up job` succeeds in silence. The step that follows asks `127.0.0.1:6379` for a `PING` and gets `Connection refused`.

Nothing warned anybody. The declaration was read, accepted and ignored, because this runner creates service containers only for a job that is itself a container. That is worth knowing by name, because it is the kind of gap that wastes an afternoon: a workflow that is correct on the hosted service fails here in a step that does not mention services at all, and the only clue in the log is a refused connection.

## The job that starts its own service

```console runnable
$ cat .github/workflows/own.yml
name: own
on: [push]
jobs:
  integration:
    runs-on: self-hosted
    steps:
      - name: the service this job starts for itself
        run: |
          cd "$REPO"
          docker rm -f own-store > /dev/null 2>&1 || true
          docker run -d --name own-store -p 6382:6379 redis:alpine > /dev/null
          bash tools/wait.sh 127.0.0.1 6382 40
      - name: the migrations and the tests
        run: |
          cd "$REPO"
          bash tools/migrate.sh 127.0.0.1 6382
          bash tools/suite.sh 127.0.0.1 6382
      - name: and taking it away again
        if: always()
        run: docker rm -f own-store

$ act push -W .github/workflows/own.yml -P self-hosted=-self-hosted --env REPO="$PWD" 2>&1 | grep -E "Run Main|\| |Success - Main|Failure - Main|Job "
[own/integration] ⭐ Run Main the service this job starts for itself
[own/integration]   | wait: 127.0.0.1:6382 answered PING on try 2
[own/integration]   ✅  Success - Main the service this job starts for itself [338.379667ms]
[own/integration] ⭐ Run Main the migrations and the tests
[own/integration]   | migrate: the store is at version 0
[own/integration]   | migrate: applying 001-the-marker-and-the-count.txt
[own/integration]   | migrate: 001-the-marker-and-the-count.txt is in, the version is now 1
[own/integration]   | migrate: applying 002-the-first-release.txt
[own/integration]   | migrate: 002-the-first-release.txt is in, the version is now 2
[own/integration]   | migrate: applying 003-a-prefix-for-releases.txt
[own/integration]   | migrate: 003-a-prefix-for-releases.txt is in, the version is now 3
[own/integration]   | ok t-count.sh
[own/integration]   | ok t-marker.sh
[own/integration]   | ok t-prefix.sh
[own/integration]   | suite: 3 tests, 0 failures
[own/integration]   ✅  Success - Main the migrations and the tests [32.509208ms]
[own/integration] ⭐ Run Main and taking it away again
[own/integration]   | own-store
[own/integration]   ✅  Success - Main and taking it away again [125.344375ms]
[own/integration] 🏁  Job succeeded

$ docker ps -a --format "{{.Names}}" | grep -c own-store
0

$ git checkout -q main; git status --porcelain | wc -l
0
```

One shape left, and it is the one to reach for when `services:` cannot do what you need — which, on this machine and for this job, it cannot. So the first step starts the store with `docker run`, publishes it on a port of its own, and waits for it with the same readiness loop. The middle step migrates and runs the suite. The last step removes the container and carries `if: always()`, so a failing suite does not leave a service running to collide with the next run — which is the failure the previous section just spent twenty lines on.

The same shape is worth knowing on the hosted service, where `services:` exists but cannot express everything: a service that needs a configuration file written before it starts, two services that must come up in an order, a service whose readiness is a migration rather than a port. All of those are a `docker run`, a wait, and a teardown step, written by you in the job, where you can see them.

What it costs is the thing the declared service gave you for free. Nothing guarantees the container is removed if the runner is killed between steps; nothing stops two concurrent runs on the same machine from choosing the same name or the same port; and the readiness loop you wrote is now the only thing standing between the suite and a service that is not up. Which is a reasonable trade, as long as it is a trade you made on purpose.

The next lesson leaves the running service behind and asks a harder question about the results themselves: a pipeline's output is a claim about a particular commit, and a claim is worth something only if it can be tied to the commit it was made about, and rejected when it cannot. [[delivery]] is where those claims turn into artifacts somebody installs.
```task
id: health-three-ways-of-not-being-ready
title: Refused, silent, and ready
goal: |
  `~/lab/testing-in-pipelines/waiting` holds the lab: a project in `work` whose tests all need a store, with the client in `tools/store.sh` and the readiness loop in `tools/wait.sh`.

  Start a store by hand on port 6384, and find out what each of the three answers looks like: a port with nothing behind it, a port that accepts a connection and then says nothing, and a service that is actually ready. For the silent one, `nc -lk 6385` is a listener that accepts and never replies; `pkill -x nc` ends it.

  Write four files in the lab directory:

  - `answered.txt`: the exit status of `tools/wait.sh` against the live store, given 40 tries;
  - `refused.txt`: the exit status of `tools/store.sh` asking the dead port 6399 for a `PING`;
  - `silent.txt`: the exit status of the same question put to the listener on 6385;
  - `accepted.txt`: the line `tools/wait.sh` printed when it gave up on that listener after 4 tries.
hints:
  - 'The client takes a host, a port and then the command, and `-p` publishes a container port on one of the machine''s.'
  - 'A connection that is refused and an answer that never comes are two different failures, and the client gives each its own status.'
  - 'The readiness loop takes the number of tries as its third argument.'
  - 'Put the listener in the background, and give it a moment before asking it anything.'
checks:
  - name: A ready service answers
    run: 'cd /home/learner/lab/testing-in-pipelines/waiting && cat answered.txt'
    expect: "0"
  - name: Nothing there at all
    run: 'cd /home/learner/lab/testing-in-pipelines/waiting && cat refused.txt'
    expect: "7"
  - name: Something there that never speaks
    run: 'cd /home/learner/lab/testing-in-pipelines/waiting && cat silent.txt'
    expect: "8"
  - name: And the loop says what it tried
    run: 'cd /home/learner/lab/testing-in-pipelines/waiting && cat accepted.txt'
    expect: "wait: 127.0.0.1:6385 never answered PING in 4 tries"
setup: |
  HEALTH_DIR=/home/learner/lab/testing-in-pipelines/waiting
  @include shared/health-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/waiting
  cd $D/work
  docker rm -f task-store > /dev/null 2>&1 || true
  docker run -d --name task-store -p 6384:6379 redis:alpine > /dev/null
  bash tools/wait.sh 127.0.0.1 6384 40 > $D/ready.log
  echo $? > $D/answered.txt
  bash tools/store.sh 127.0.0.1 6399 PING > /dev/null 2>&1
  echo $? > $D/refused.txt
  (nc -lk 6385 > /dev/null &)
  sleep 1
  bash tools/store.sh 127.0.0.1 6385 PING > /dev/null 2>&1
  echo $? > $D/silent.txt
  bash tools/wait.sh 127.0.0.1 6385 4 > $D/accepted.txt
  pkill -x nc
  docker rm -f task-store > /dev/null
```
```task
id: health-the-migration-that-stopped
title: The migration that stopped in the middle
goal: |
  `~/lab/testing-in-pipelines/migrating` holds the same lab with the branch `third-migration` checked out. That branch adds a third migration and a test for it, and the migration does not work.

  Start a store by hand on port 6386, wait for it, and run the migrations against it. Then look at what the store is holding afterwards.

  Write four files in the lab directory:

  - `stopped.txt`: the line naming the migration and the command it stopped at;
  - `said.txt`: the line carrying what the store replied;
  - `version.txt`: the schema version the store is at afterwards;
  - `half.txt`: the value of `release:prefix` afterwards.
hints:
  - 'The migration runner takes a host and a port, and says what it is doing as it goes.'
  - 'Both lines you need start with the runner''s own name and a colon.'
  - 'The runner keeps the version in the store, under a key the first migration does not set.'
  - 'The third migration has two commands in it, and only one of them failed.'
checks:
  - name: It says which file and which command
    run: 'cd /home/learner/lab/testing-in-pipelines/migrating && cat stopped.txt'
    expect: "migrate: 003-a-prefix-for-releases.txt stopped at: INCR release:prefix"
  - name: And what the store said about it
    run: 'cd /home/learner/lab/testing-in-pipelines/migrating && cat said.txt'
    expect: "migrate: the store said: ERR value is not an integer or out of range"
  - name: The version did not move
    run: 'cd /home/learner/lab/testing-in-pipelines/migrating && cat version.txt'
    expect: "2"
  - name: But the first half of the migration is in
    run: 'cd /home/learner/lab/testing-in-pipelines/migrating && cat half.txt'
    expect: "r"
setup: |
  HEALTH_DIR=/home/learner/lab/testing-in-pipelines/migrating
  @include shared/health-start.sh
  git checkout -q third-migration
solution: |
  D=/home/learner/lab/testing-in-pipelines/migrating
  cd $D/work
  docker rm -f mig-store > /dev/null 2>&1 || true
  docker run -d --name mig-store -p 6386:6379 redis:alpine > /dev/null
  bash tools/wait.sh 127.0.0.1 6386 40
  bash tools/migrate.sh 127.0.0.1 6386 > $D/migrate.log 2>&1
  grep 'stopped at' $D/migrate.log > $D/stopped.txt
  grep 'the store said' $D/migrate.log > $D/said.txt
  bash tools/store.sh 127.0.0.1 6386 GET schema:version > $D/version.txt
  bash tools/store.sh 127.0.0.1 6386 GET release:prefix > $D/half.txt
  docker rm -f mig-store > /dev/null
```
```task
id: health-the-declared-service
title: The service the workflow declares
goal: |
  `~/lab/testing-in-pipelines/declaring` holds the same lab on `main`, where the migrations are the two that work. `.github/workflows/ci.yml` declares the store as a service with a health check, and its steps wait for it, migrate, run the suite and then say what the job is leaving behind.

  Run that workflow with `act`, bound to the working tree, with the container runner mapped to `ubuntu:24.04` and nothing pulled, and keep the whole log.

  Write four files in the lab directory:

  - `healthy.txt`: how many lines of the log say the service container is healthy;
  - `fresh.txt`: the line the migration step printed about the version it found;
  - `suite.txt`: the line the suite printed;
  - `teardown.txt`: the first line the teardown step printed.
hints:
  - 'The runner mapping and `--bind` are the same ones this module has used throughout, and no job here needs the machine.'
  - '`act` prints a line for each change of the service container''s health.'
  - 'Every line a step logs carries the job name in brackets and a bar; the lines you want are the ones the tools printed.'
  - 'The migration runner says where it is starting from before it applies anything.'
checks:
  - name: The runner waited for it once
    run: 'cd /home/learner/lab/testing-in-pipelines/declaring && cat healthy.txt'
    expect: "1"
  - name: A service each run, with nothing in it
    run: 'cd /home/learner/lab/testing-in-pipelines/declaring && cat fresh.txt'
    expect: "migrate: the store is at version 0"
  - name: The tests that needed it passed
    run: 'cd /home/learner/lab/testing-in-pipelines/declaring && cat suite.txt'
    expect: "suite: 2 tests, 0 failures"
  - name: And the job said what it had made
    run: 'cd /home/learner/lab/testing-in-pipelines/declaring && cat teardown.txt'
    expect: "teardown: 4 keys in the store"
setup: |
  HEALTH_DIR=/home/learner/lab/testing-in-pipelines/declaring
  @include shared/health-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/declaring
  cd $D/work
  act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --rm > $D/ci.log 2>&1
  grep -c 'is healthy' $D/ci.log > $D/healthy.txt
  grep -o 'migrate: the store is at version 0' $D/ci.log | head -n 1 > $D/fresh.txt
  grep -o 'suite: 2 tests, 0 failures' $D/ci.log > $D/suite.txt
  grep -o 'teardown: 4 keys in the store' $D/ci.log > $D/teardown.txt
```
```task
id: health-the-leftover-that-held-the-port
title: The leftover that held the port
goal: |
  `~/lab/testing-in-pipelines/clearing` holds the same lab on `main`, with one more workflow: `.github/workflows/sick.yml`, whose service declares a health check that can never pass.

  Run `sick.yml` first, then `ci.yml`, both with `act` as in the previous task. Find out why the second run could not even set itself up, clear what was in its way, and run it again.

  Write four files in the lab directory:

  - `why.txt`: the health status of the container that was still there after the first run;
  - `bind.txt`: the five words of the second run's error that say what the daemon refused;
  - `blocked.txt`: the exit status of that run;
  - `after.txt`: the exit status of the same run once the leftover is gone.
hints:
  - 'A job that fails during set-up never reaches the end of the job, which is when containers are taken away.'
  - '`docker ps` lists what is running, and `docker inspect` will give one field of it.'
  - 'The daemon''s complaint ends with what it could not do to the address.'
  - 'Removing the containers whose names start with the failed workflow is enough; the other run''s are gone already.'
checks:
  - name: The service that never came up is still there
    run: 'cd /home/learner/lab/testing-in-pipelines/clearing && cat why.txt'
    expect: "unhealthy"
  - name: And the daemon says what it refused
    run: 'cd /home/learner/lab/testing-in-pipelines/clearing && cat bind.txt'
    expect: "Bind for 0.0.0.0:6379 failed: port is already allocated"
  - name: So the second run never started
    run: 'cd /home/learner/lab/testing-in-pipelines/clearing && cat blocked.txt'
    expect: "1"
  - name: With it gone, the same command passes
    run: 'cd /home/learner/lab/testing-in-pipelines/clearing && cat after.txt'
    expect: "0"
setup: |
  HEALTH_DIR=/home/learner/lab/testing-in-pipelines/clearing
  @include shared/health-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/clearing
  cd $D/work
  docker rm -f $(docker ps -aq --filter name=act-) > /dev/null 2>&1 || true
  act push -W .github/workflows/sick.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --rm > $D/sick.log 2>&1
  docker inspect --format '{{.State.Health.Status}}' $(docker ps -q --filter name=act-sick --filter ancestor=redis:alpine) > $D/why.txt
  act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --rm > $D/blocked.log 2>&1
  echo $? > $D/blocked.txt
  grep -o 'Bind for 0.0.0.0:6379 failed: port is already allocated' $D/blocked.log | head -n 1 > $D/bind.txt
  docker rm -f $(docker ps -q --filter name=act-sick) > /dev/null
  act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --rm > $D/after.log 2>&1
  echo $? > $D/after.txt
```
```quiz
id: health-what-the-health-check-is-for
question: "`act` printed that the service container went from starting to healthy before the first step ran, and then the job's own first step reported that the store answered a `PING` on its second try. Why keep both the health check and the wait?"
options:
  - id: a
    text: "The health check is the runner's gate — the job does not start until it passes — but it is sampled on an interval, so it is both later than real readiness and absent whenever a service declares no options; the wait inside the job is the part that is guaranteed to run"
    correct: true
  - id: b
    text: "The wait is left over from before service health checks existed; a service with a health check cannot be reached before it is ready, so the step is dead weight"
  - id: c
    text: "The health check decides whether the container is restarted, and the wait decides whether the job fails, so they report the same condition to two different places"
  - id: d
    text: "The wait is needed because the health check runs inside the service container, where it can only see the service's own socket and not the published port the job uses"
explanation: |
  They answer to different owners. The health check belongs to the service declaration, and the runner honours it: nothing in the job runs until the container reports healthy, which is what stops a suite from starting against a service that will never come up. But a health check is a command on a timer — with a one second interval, the first result arrives a second after the container starts, which is why the job's wait could say the store had answered while Docker still called it `starting`. And the moment somebody declares a service with no options at all, there is nothing to wait for: the run here printed no health lines whatsoever. A readiness loop inside the job survives both of those, costs one step and one second, and says in the log what it waited for. Answer **b** is the reasoning behind most service-container flakes. Answer **c** invents a restart policy that `services:` does not have. Answer **d** sounds plausible but is backwards: the health command inside the container is a perfectly good test of the service, and the published port is reachable as soon as the service is listening.
```
```quiz
id: health-what-the-failed-migration-left
question: "The third migration set `release:prefix` and then failed on its second command. Afterwards the version was still 2 and `release:prefix` held `r`. What does that say about the next run?"
options:
  - id: a
    text: "A list of commands is not a transaction: the version only moves after the last one, so a failure leaves a store that is neither version — and whatever runs next must either start from a fresh service or cope with the half-applied state"
    correct: true
  - id: b
    text: "The runner rolled the migration back and left the key as a record that it had been attempted, so the state is consistent and the next run will simply apply it again"
  - id: c
    text: "The version is the only state that matters, so a store at version 2 is indistinguishable from one that never saw the third migration"
  - id: d
    text: "Because the test for the prefix also failed, the two failures are the same fact reported twice, and fixing the test is what makes the state consistent"
explanation: |
  The store stopped halfway through a change and nothing put it back. That is not a flaw in this toy runner — it is what a migration is, unless the thing underneath offers a transaction and the runner uses it. Two consequences follow. First, the version number is a claim about which migrations finished, not a description of the data, so reading it is not enough to know what is in there. Second, the next attempt runs against that leftover: here it happened to work, because setting a key that is already set changes nothing, but a migration whose first command appends to a list would double the list on the second attempt. The reliable version of this is a service created for the job and thrown away with it, which is exactly what a declared service gives you — every run in this lesson began at version 0. Answer **b** describes a rollback that did not happen. Answer **c** is the mistake the key `release:prefix` exists to disprove. Answer **d** gets the direction wrong: the test failed because the data is wrong, and the data is wrong because the migration is wrong.
```
```quiz
id: health-the-name-and-the-port
question: "In the local run, `getent hosts store` found no address for the service's name, while a connection to `127.0.0.1:6379` answered. On the hosted service, a container job addresses a service by that name. What is the difference, and what should the workflow do about it?"
options:
  - id: a
    text: "The local runner put the job container on the host's network and the service on its own with a published port, so the name has no address there; a workflow that reads the host and port from the environment runs in both places, where one hard-coded answer runs in one"
    correct: true
  - id: b
    text: "The name only resolves once the service is healthy, so the lookup was simply too early and the same workflow would work unchanged if it waited first"
  - id: c
    text: "Service names are resolved by the hosted runner's own DNS as part of expression evaluation, so they are a workflow-level feature that no local runner can provide"
  - id: d
    text: "The local runner does not implement `services:` at all, and the connection succeeded because another container happened to be publishing that port"
explanation: |
  This is a difference in networking, not in features. The log says it plainly: the service container was created on a network named after the job, while the job container was created with the host's network — so the service's name is in a DNS the job cannot see, and what the job can see is the port the service publishes on the machine. The hosted service puts a container job on the job's network instead, where the service's label is its hostname. Neither is wrong; they are different places. The practical answer is to stop hard-coding either one: take the address from an environment variable or a workflow input with a sensible default, and the same steps work locally and on the hosted runner. Answer **b** confuses a name that does not exist with one that is not ready yet. Answer **c** invents an expression-level feature; service names are ordinary container DNS. Answer **d** is contradicted by the log, which shows the runner creating the network and the service and waiting for its health.
```
```quiz
id: health-the-leftover-service
question: "The run whose service never became healthy left both of its containers running, and the next run failed during set-up with `Bind for 0.0.0.0:6379 failed: port is already allocated` — even though both runs were given `--rm`. Why, and what is the cure?"
options:
  - id: a
    text: "`--rm` removes containers when a job finishes, and a job that fails during set-up never finishes; the leftover still publishes the port, so the next service cannot bind it — look with `docker ps` and remove it, and prefer a port that is not pinned on the machine"
    correct: true
  - id: b
    text: "The second run reused the first run's service container, and it failed because that container was already marked unhealthy rather than because of the port"
  - id: c
    text: "Two jobs cannot publish the same container port on one machine even when the first has finished, so each workflow needs a port of its own"
  - id: d
    text: "The error comes from the network the first run left behind, and removing the network — not the containers — is what frees the address"
explanation: |
  Cleanup is attached to the end of a job, and the sick job had no end: it died while the runner was still setting it up, so the removal step never ran and both containers stayed, one of them holding `0.0.0.0:6379`. Everything after that is ordinary Docker: a published host port belongs to one container at a time, and the daemon refuses the second. Two habits make it a non-event. Look before you theorise — `docker ps` named the culprit in one line, and the image and unhealthy status said which run it came from. And prefer not to pin a host port for a service that only the job talks to, because a port the machine chooses cannot collide with yesterday's wreckage. Answer **b** describes a reuse that does not happen; each run creates a new service container. Answer **c** would make service containers almost unusable, and the run after the cleanup disproves it. Answer **d** names a real leftover — the network is removed at the start of the next run of the same job — but a network is not an address on the machine, and removing it would not have freed the port.
```
