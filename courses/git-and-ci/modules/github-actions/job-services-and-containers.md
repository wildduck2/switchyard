---
id: job-services-and-containers
title: "Job containers and service containers"
summary: "A job can run inside an image instead of on the runner, and it can be given companion containers — a database, a cache, a web server — that it reaches by the name it gave them. This lesson runs both locally and takes the engine apart while a run is in flight: two containers, one network named after the job, each container answering to a name. It also finds the one place where the local runner quietly disagrees with the hosted one: a job that declares services without a container gets no services at all, and passes. The lesson ends with four rules over the metadata, because that disagreement is only catchable by reading the file."
minutes: 115
objectives:
  - "Run a job inside an image with `container:`, and say what its workspace holds before a checkout"
  - "Reach a service container by the name you gave it, and explain why its published port is refused from inside the job"
  - "Take a run apart while it is up: both containers, the network act named for the job, and the name each container answers to"
  - "Recognise the silence when a job declares services and no container, and why a green run proves nothing there"
  - "Pass health options to a service and read the line that says it became healthy"
  - "Wait for a port rather than for the clock, and report how many tries it took"
  - "Clean up after a run that was killed, and name exactly what it left behind"
  - "Check every workflow against four rules about services, pinned by a table"
sources:
  - title: "Running jobs in a container"
    url: https://docs.github.com/en/actions/using-jobs/running-jobs-in-a-container
  - title: "About service containers"
    url: https://docs.github.com/en/actions/using-containerized-services/about-service-containers
  - title: "Workflow syntax: jobs.<job_id>.services"
    url: https://docs.github.com/en/actions/using-workflows/workflow-syntax-for-github-actions#jobsjob_idservices
resources:
  - title: "act usage"
    url: https://nektosact.com/usage/index.html
    kind: docs
    note: "Which parts of a workflow the local runner implements, and the flags that change how it binds the working directory."
  - title: "Docker networking overview"
    url: https://docs.docker.com/engine/network/
    kind: docs
    note: "Why a container on a user-defined network resolves another container by name, and what publishing a port actually does."
  - title: "Dockerfile reference: HEALTHCHECK"
    url: https://docs.docker.com/reference/dockerfile/#healthcheck
    kind: docs
    note: "The mechanism behind a service's health options, including why an image without one is never reported unhealthy."
---

## A job that runs inside an image

```console runnable
$ yq ".jobs.look.container, .jobs.look.steps[0].run" extra/inside.yml
image: alpine:3.22
echo "distribution is $(sed -n '1p' /etc/os-release)"
echo "user is $(id -un)"
echo "workspace is $GITHUB_WORKSPACE"
ls .github/workflows 2>&1 | head -2


$ act push -W extra/inside.yml --pull=false 2>/dev/null | grep -E "^\[[^]]+\] +\| "
[inside/look]   | distribution is NAME="Alpine Linux"
[inside/look]   | user is root
[inside/look]   | workspace is /home/learner/lab/github-actions/servicing/work
[inside/look]   | ls: .github/workflows: No such file or directory

$ act push -W extra/inside.yml --pull=false --bind 2>/dev/null | grep -E "^\[[^]]+\] +\| "
[inside/look]   | distribution is NAME="Alpine Linux"
[inside/look]   | user is root
[inside/look]   | workspace is /home/learner/lab/github-actions/servicing/work
[inside/look]   | app.yml
[inside/look]   | health.yml
```

`container:` moves the job off the runner and into an image. The job's steps then run inside that container, not on the machine, and everything the steps can see is what the image provides. `extra/inside.yml` asks four questions of the inside.

The first two answers are the point of the feature: the distribution is Alpine, not the Ubuntu of the runner, and the user is root. A job container is how you pin the toolchain a job needs without installing anything on the machine that runs it — the image is the environment, and two jobs in the same workflow can use different ones.

The third answer is the one that catches people. `GITHUB_WORKSPACE` is still the repository path, and the working directory is still that path, but the directory is empty: listing the workflows fails with no such file or directory. On the hosted runner that is also true until a checkout step has run, which is why nearly every real container job begins with one. Locally there is no checkout action, so the lesson's second run passes `--bind`, which mounts the working directory into the container at the same path instead of handing it an empty one. The workflow files appear, and the same job that failed to list them lists them.

Note what `--bind` is not: it is not a checkout, and it does not pretend to be. It is the local stand-in for one, the same flag the lesson on reusable workflows needed before a path-based action could be found, and it is better to know that a fixture depends on it than to wonder why a container job sees nothing.

## A service, reached by the name you gave it

```console runnable
$ yq ".jobs.app.container, .jobs.app.services" .github/workflows/app.yml
image: alpine:3.22
web:
  image: nginx:alpine

$ act push -W .github/workflows/app.yml --pull=false 2>/dev/null | grep -E "^\[[^]]+\] +\| "
[app/app]   | web answered after 0 tries
[app/app]   | <title>Welcome to nginx!</title>
```

`services:` is a map, and the keys are names you choose. `app.yml` declares one service called `web` from `nginx:alpine`, and the job's second step fetches a page from `http://web:80/`.

That works because of what the runner builds before any step runs: a network for this job alone, the service container attached to it under the name `web`, and the job container attached to it as well. Inside that network, `web` is a name the resolver answers, so an ordinary HTTP request to it reaches the service. The fourth line of the page it serves is the nginx welcome title, which is all the evidence needed that a request crossed from one container to the other.

The name is the contract. Rename the key to `site` and `http://web:80/` stops resolving while `http://site:80/` starts; nothing else about the service changes. That is worth holding on to, because it is the part that behaves identically on the hosted runner and here.

## The published port that does nothing

```console runnable
$ yq ".jobs.probe.services.web" extra/mapped.yml
image: nginx:alpine
ports:
  - 8080:80

$ act push -W extra/mapped.yml --pull=false 2>/dev/null | grep -E "^\[[^]]+\] +\| " | grep -v holding
[mapped/probe]   | by the service label:
[mapped/probe]   | <title>Welcome to nginx!</title>
[mapped/probe]   | by the mapped port, from inside the job container:
[mapped/probe]   | wget: can't connect to remote host (127.0.0.1): Connection refused
```

`extra/mapped.yml` is the same service with `ports: 8080:80` added, and its job tries both ways of reaching it. The service label works and returns the welcome title. The mapped port, from inside the job container, is refused: nothing is listening on that container's own loopback address.

This is the one piece of service syntax that reads as though it were for the job and is not. Publishing a port binds it on the host running the engine — the runner machine on GitHub, this sandbox here — and makes the service reachable from processes on that machine. A job in a container is not a process on that machine; it is a container with its own loopback and its own address on the job network. For it, the mapping is decoration.

So the rule has two halves, and which half applies depends on where the job runs. A job inside a container talks to a service by its name and ignores the mapping entirely. A job on the runner itself has no name to use, because it is not on the job network, and must use a published port on the loopback address. Two shapes, one per kind of job, and a workflow that mixes them up fails in a way that reads like a broken service.

## Looking at the run while it is still up

```console runnable
$ sh ../tools/inflight.sh extra/mapped.yml "holding the job open"
the job is in flight

$ docker ps --format '{{.Image}} ports=[{{.Ports}}]'
alpine:3.22 ports=[]
nginx:alpine ports=[0.0.0.0:8080->80/tcp, [::]:8080->80/tcp]

$ sh ../tools/members.sh
network act-mapped-probe-<hash>-probe-network
member alpine:3.22 answers to the name [probe]
member nginx:alpine answers to the name [web]

$ curl -s --max-time 3 http://127.0.0.1:8080/ | sed -n '4p'
<title>Welcome to nginx!</title>

$ sh ../tools/finish.sh
[mapped/probe] Cleaning up services for job probe
[mapped/probe] Cleaning up network for job probe, and network name is: act-mapped-probe-<hash>-probe-network
[mapped/probe] Cleaning up container for job probe
[mapped/probe] Cleaning up services for job probe
[mapped/probe] Cleaning up network for job probe, and network name is: act-mapped-probe-<hash>-probe-network

$ docker ps -a --format '{{.Names}}' | wc -l
0

$ docker network ls --format '{{.Name}}' | xargs
bridge host none
```

Everything above is inference from inside the job. Here it is from outside, while a run is in flight.

`tools/inflight.sh` starts a workflow in the background and returns as soon as the job prints the line it was told to wait for — the workflow's last step prints that line and then holds the job open for a few seconds. It is a wait for a line and not a sleep, it gives up after a minute and says so, and that shape matters more than it looks: a fixed sleep is a bet on how fast this machine is today.

With the job held open, the engine answers plainly. Two containers are running: the job's `alpine:3.22` with no published ports, and `nginx:alpine` with 8080 published on every address. One network exists besides the three the engine always has, and its name is built from the workflow, the job, a per-run hash and the job again — the hash is why two concurrent runs of the same job cannot collide. `tools/members.sh` lists what is attached: both containers, with the names they answer to on that network. The service answers to `web`, which is the key from the workflow; the job container answers to `probe`, which is its job id.

Then the published port, from the sandbox itself rather than from inside the job: the welcome title, served on 8080. The mapping was never broken. It simply does not point where a job container looks.

When the run ends, the cleanup lines say what it did in the order it did it: the container, the services, the network. They appear twice because act logs the teardown as the job finishes and again as the run unwinds. Afterwards nothing is left — no containers at all, and the three networks the engine was born with.

## The silence that looks like success

```console runnable
$ yq ".jobs.probe | has(\"container\")" extra/hostjob.yml
false

$ act push -W extra/hostjob.yml --pull=false 2>/dev/null | grep -E "^\[[^]]+\] +\| "
[hostjob/probe]   | containers this runner can see: 0
[hostjob/probe]   | networks this runner can see: bridge host none
[hostjob/probe]   | web never answered, and the job carries on

$ act push -W extra/hostjob.yml --pull=false 2>&1 | grep -c "Job succeeded"
1

$ act push -W extra/hostjob.yml --pull=false 2>&1 | grep -ci nginx; echo "lines above mention the service image"
0
lines above mention the service image
```

`extra/hostjob.yml` declares the same nginx service on a job with no `container:`, so the job runs on the runner. Its step asks the engine what exists and then tries to reach the service.

Nothing exists. No containers are running, the networks are the original three, the service name does not resolve, the job gives up after three tries — and the job succeeds. Searching the entire run for the name of the service image finds zero lines: there was no pull, no create, no start, no warning. The local runner does not implement services for a job that runs on itself, and it says nothing about it.

That is the most important sentence in this lesson. On the hosted runner that same workflow gets a real service and reaches it on `127.0.0.1:8080`; here it gets nothing and a green tick. A pipeline whose integration tests skip themselves when they cannot find a database, or whose readiness loop breaks out instead of failing, will be green locally for a reason that has nothing to do with the code. The fix in a fixture is to put the job in a container, which is what the hosted shape and the local shape agree on; the fix in a repository full of workflows you did not write is a check that reads the metadata, which is the last block of this lesson.

## Health options, and what they are worth

```console runnable
$ yq ".jobs.cache.container.env, .jobs.cache.services.kv.options" .github/workflows/health.yml
WHO: inside
--health-cmd "redis-cli ping" --health-interval 1s --health-timeout 2s --health-retries 10

$ act push -W .github/workflows/health.yml --pull=false 2>&1 | grep -E "^\[[^]]+\] +(\| |container health)" | sed -E "s/[0-9a-f]{64}/<hash>/"
[health/cache] container health of <hash> (redis:alpine) is starting
[health/cache] container health of <hash> (redis:alpine) is healthy
[health/cache]   | container env WHO is inside
[health/cache]   | PONG
[health/cache]   | OK
[health/cache]   | blue
```

A service entry may carry `options:`, a string of flags passed through to the container as it is created. `health.yml` gives the redis service a health command that runs the redis client's ping, an interval, a timeout and a retry count — the same four flags the engine takes.

The runner uses them. It reports the service as starting and then as healthy, naming the container and its image, and only then runs the first step. The step, inside a redis image of its own, pings the service by name, sets a key and reads it back: three round trips to a container the workflow brought up for it. The job container also shows the use of `container.env`, which sets variables inside the job rather than in a step.

Two cautions. First, health options are only as good as the command: a check that tests whether the port is open says nothing about whether the service finished loading its data. Second, and more often the problem, an image with no health command of its own and no options in the workflow is never reported unhealthy — the runner starts it and moves on. That is the usual case, which is why the next block exists.

## Wait for the port, not for the clock

```console runnable
$ yq ".jobs.app.steps[0].run" .github/workflows/app.yml
i=0
until nc -z web 80; do
  i=$((i + 1))
  if [ $i -ge 30 ]; then
    echo "web never answered"
    exit 1
  fi
  sleep 1
done
echo "web answered after $i tries"


$ act push -W .github/workflows/app.yml --pull=false 2>/dev/null | grep -E "answered after"
[app/app]   | web answered after 0 tries
```

The first step of `app.yml` is nine lines of shell with no cleverness in it. Try the service's port. If it is not open, count, give up after thirty tries with a message and a non-zero status, otherwise wait a second and try again. When it answers, say how many tries it took.

It took none, which is the whole argument. On this machine, in this run, the service was ready before the job's first step started, so a reader could reasonably conclude the loop was unnecessary — and that is exactly the reasoning that produces pipelines which fail one morning a month. The loop costs nothing when the service is ready and saves the run when it is not, and because it reports its own count, a job that suddenly needs eleven tries tells you something changed before it tells you by failing.

What the loop must not be is `sleep 10`. A fixed sleep is a bet that the service starts in under ten seconds on the busiest machine that will ever run it, and it pays for that bet on every run that did not need it. Wait for the condition, bound the wait, and print the state when you give up — the loop here prints a message and fails rather than carrying on with a service that never came up.

## What a killed run leaves behind

```console runnable
$ sh ../tools/inflight.sh extra/mapped.yml "holding the job open"
the job is in flight

$ sh ../tools/stop.sh
the run is gone

$ docker ps --format '{{.Image}} {{.Status}}' | sed -E 's/Up [0-9]+ seconds?/Up a moment/'
alpine:3.22 Up a moment
nginx:alpine Up a moment

$ docker network ls --format '{{.Name}}' | grep '^act-' | sed -E 's/[0-9a-f]{64}/<hash>/'
act-mapped-probe-<hash>-probe-network

$ sh ../tools/sweep.sh
act containers left: 0
networks left: bridge host none
```

Cleanup happens when the run ends. If the run does not end — a terminal closed, a laptop lid, a signal that allows no handler — nothing cleans up.

The lesson proves it: start a run, hold it open, kill it outright. Both containers are still running, the job network is still there, and the next run of the same workflow will build its own network with its own hash beside it. Nothing is broken, but a machine that does this for a week has a long list of containers holding ports and addresses.

`tools/sweep.sh` is the recovery, and the thing to notice is its precision: it removes containers whose names begin with the runner's own prefix and networks with the same prefix, and nothing else. A sandbox usually has other containers in it that someone is using, and a cleanup script that removes everything is a cleanup script that will one day remove something that mattered. After the sweep the count of the runner's leftovers is zero and the networks are the three the engine started with.

## A service image that is not there

```console runnable
$ act push -W extra/missing.yml --pull=false 2>&1 | grep -E "Error|Job failed" | head -3
[missing/a] Error response from daemon: failed to resolve reference "docker.io/library/nosuchimage:1": docker.io/library/nosuchimage:1: not found
[missing/a] 🏁  Job failed
Error: Error response from daemon: failed to resolve reference "docker.io/library/nosuchimage:1": docker.io/library/nosuchimage:1: not found
```

`extra/missing.yml` asks for an image that does not exist. The failure is worth seeing once because of where it lands: the engine refuses to resolve the reference, the job fails, and the error is repeated as the run's own error. No step of that job ever ran.

Services come up before the first step, so a wrong image name, a tag that was never published or a registry that is unreachable fails the job without executing any of it. On a real pipeline the same shape appears when a private registry needs credentials the job does not have. It reads as a mysterious failure with no test output, and the thing to look for is the resolve error above the job's own line.

## Running one job of several

```console runnable
$ act push -W .github/workflows/two.yml --list 2>/dev/null
Stage  Job ID  Job name  Workflow name  Workflow file  Events
0      cache   cache     two            two.yml        push  
0      plain   plain     two            two.yml        push  

$ act push -W .github/workflows/two.yml --job plain --pull=false 2>&1 | grep -cE "image=redis:alpine"; echo "lines above start the other job service"
0
lines above start the other job service

$ act push -W .github/workflows/two.yml --job plain --pull=false 2>/dev/null | grep -E "^\[[^]]+\] +\| "
[two/plain]   | the plain job ran

$ act push -W .github/workflows/two.yml --pull=false 2>/dev/null | grep -E "^\[[^]]+\] +\| " | sort
[two/cache]   | the cache job ran
[two/plain]   | the plain job ran
```

`two.yml` has two jobs: `cache`, which runs in a container with a redis service, and `plain`, which runs in a container with no services. Listing shows both at stage 0, meaning nothing depends on anything and the runner is free to run them in either order.

`--job plain` runs only that job, and the redis image is never created: searching the run for it finds zero lines. That is the loop you want while developing — a job with services is the slow one in any workflow, and not paying for it while you iterate on a job that does not use it is most of the speed you can get locally. Running the whole file runs both, and because their output interleaves, the lesson sorts it to read.

The jobs are independent here, so [[testing-in-pipelines]] is where ordering between jobs that do depend on each other gets its own treatment, along with the integration case this lesson's mechanics exist to support: a database service, a migration that fails, and a cleanup that has to happen either way.

## A rule per mistake, pinned by a table

```console runnable
$ cat ../tools/cases.txt
.github/workflows/app.yml 0
.github/workflows/health.yml 0
.github/workflows/two.yml 0
extra/inside.yml 0
extra/mapped.yml 1
extra/hostjob.yml 1
extra/missing.yml 1
extra/bare.yml 2
extra/hostmapped.yml 2

$ python3 ../tools/services.py extra/bare.yml
unpinned: service web of job a asks for nginx with no tag
nowait: service web has no health command and job a never waits for it
problems: 2

$ python3 ../tools/services.py extra/hostmapped.yml
nocontainer: job a declares services and no container, so a local run ignores them
nowait: service web has no health command and job a never waits for it
problems: 2

$ sh ../tools/contract.sh; echo "suite exit status $?"
9 of 9 as the table says
suite exit status 0

$ yq -i 'del(.jobs.app.container)' .github/workflows/app.yml

$ sh ../tools/contract.sh; echo "suite exit status $?"
disagrees: .github/workflows/app.yml wanted 0 got 1
8 of 9 as the table says
suite exit status 1

$ git checkout -- .github/workflows/app.yml

$ sh ../tools/contract.sh
9 of 9 as the table says
```

`tools/services.py` is four rules, one per mistake this lesson has demonstrated. A job that declares services without a container, because locally it gets none. A service image with no tag, because the version it starts is then whatever the machine happens to hold. A service with neither a health command nor a wait for it in the job, because the first step will race it. And a published port on a service whose job runs in a container, because that mapping cannot be what the job meant.

`extra/bare.yml` collects two of them: an untagged image and no wait. `extra/hostmapped.yml` collects the other pair in its own way — a job with no container, and a service nobody waits for — and note which rule does not fire there, because the port mapping on a job that is not in a container is the one case where publishing is the right answer.

Then the table. Nine lines, each a file and the number of problems it should have; four of them are zeroes, which are the files meant to work locally. The suite agrees with all nine and exits 0. Delete the `container:` block from the good workflow — the edit someone makes when a job container looks like unnecessary ceremony — and the suite names the file, says it wanted 0 and got 1, and exits 1. Restoring the file restores the count.

That suite belongs in the hook from [[ci-fundamentals]]: it reads files, runs no containers, and takes a second. It is the only thing in this lesson that catches the silent case, where the run is green because nothing ran. [[delivery]] takes up the jobs where the services are real and the failure is expensive; the next lesson stays local and finishes this module with the parts of a workflow that decide whether a step runs at all — conditions, cancellation and what the verbose log shows when the answer surprises you.
```task
id: services-reach-the-service
title: Reach a service from a job, and from a job that cannot
goal: |
  `~/lab/github-actions/reaching` holds the lab: a clone `work` with workflows under `.github/workflows` and `extra`, and `../tools` holding the checker, the table and the helper scripts.

  Write `extra/mine.yml`, triggered by `push`, with one job `probe` on `ubuntu-latest` that runs inside the image `alpine:3.22` and declares a service named `site` from `nginx:alpine`. The job has two steps: the first waits in a loop until the service's port 80 answers and then says how many tries that took, and the second reads the page the service serves and prints only its fourth line.

  Run it, keeping the whole run in a log so you can count lines in it rather than running it twice.

  Then write `extra/host.yml`: the same workflow with the job container taken away, so the job runs on the runner itself. Run that into its own log too, and check it with the checker.

  Write four files in the lab directory:

  - `title.txt`: the fourth line of the page, exactly as the job printed it, without the prefix the runner puts on a step's output;
  - `ready.txt`: how many lines of output in the first run report how many tries the wait took;
  - `host.txt`: how many lines of the second run mention the image `nginx:alpine` at all;
  - `kind.txt`: the name of the rule the checker reports for `extra/host.yml`, which is the first word of the problem line without its colon.
hints:
  - 'The service name is a key under `services:`, and inside the job that key is a hostname.'
  - 'A busybox image has `nc`, and `nc -z host port` says whether a port is open without sending anything.'
  - 'The fourth line of the page nginx serves is its title; `sed -n` with a line number prints one line.'
  - 'A step without a name has its whole script printed in the log twice over, so count only lines that carry the output prefix.'
checks:
  - name: A container job reads the page from its service
    run: 'cd /home/learner/lab/github-actions/reaching && cat title.txt'
    expect: "<title>Welcome to nginx!</title>"
  - name: And it reported waiting for it first
    run: 'cd /home/learner/lab/github-actions/reaching && cat ready.txt'
    expect: "1"
  - name: The same workflow without a container gets no service at all
    run: 'cd /home/learner/lab/github-actions/reaching && cat host.txt'
    expect: "0"
  - name: Which is the one rule that catches it
    run: 'cd /home/learner/lab/github-actions/reaching && cat kind.txt'
    expect: "nocontainer"
setup: |
  SERVICES_DIR=/home/learner/lab/github-actions/reaching
  @include shared/services-start.sh
solution: |
  D=/home/learner/lab/github-actions/reaching
  cd $D/work
  cat > extra/mine.yml <<'YEOF'
  name: mine
  on: push
  jobs:
    probe:
      runs-on: ubuntu-latest
      container:
        image: alpine:3.22
      services:
        site:
          image: nginx:alpine
      steps:
        - name: wait until the service answers
          run: |
            i=0
            until nc -z site 80; do
              i=$((i + 1))
              if [ $i -ge 30 ]; then
                echo "site never answered"
                exit 1
              fi
              sleep 1
            done
            echo "site answered after $i tries"
        - name: read one page from it
          run: wget -q -O - http://site:80/ | sed -n '4p'
  YEOF
  cat > extra/host.yml <<'YEOF'
  name: host
  on: push
  jobs:
    probe:
      runs-on: ubuntu-latest
      services:
        site:
          image: nginx:alpine
      steps:
        - name: wait until the service answers
          run: |
            i=0
            until curl -s -o /dev/null --max-time 2 http://site:80/; do
              i=$((i + 1))
              if [ $i -ge 3 ]; then
                echo "site never answered"
                exit 1
              fi
              sleep 1
            done
            echo "site answered after $i tries"
  YEOF
  act push -W extra/mine.yml --pull=false > $D/mine.log 2>&1
  grep -E "^\[[^]]+\] +\| " $D/mine.log | sed -n 's/^[^|]*| //p' | grep title > $D/title.txt
  grep -cE "^\[[^]]+\] +\| .*answered after" $D/mine.log > $D/ready.txt
  act push -W extra/host.yml --pull=false > $D/host.log 2>&1
  grep -c "nginx:alpine" $D/host.log > $D/host.txt
  python3 ../tools/services.py extra/host.yml | sed -n '1s/:.*//p' > $D/kind.txt
  sh ../tools/sweep.sh > /dev/null
```
```task
id: services-wait-for-ready
title: Two services, one waited for and one health checked
goal: |
  `~/lab/github-actions/waiting` holds the same lab.

  Write `extra/mine.yml`, triggered by `push`, with one job `probe` on `ubuntu-latest` running inside `alpine:3.22` and two services: `site` from `nginx:alpine` with nothing else declared, and `cache` from `redis:alpine` carrying health options that run the redis client's ping every second, time out after two seconds and retry up to ten times.

  Give the job one step that waits for each service's port in turn — 80 for the web server, 6379 for the cache — saying how many tries each wait took, and then prints one line per service it reached.

  Run it into a log. Then check the file with the checker, which should have nothing to say about it: the images are tagged, the job is in a container, the service without health options is waited for in the script, and neither service publishes a port it cannot use.

  Write four files in the lab directory:

  - `clean.txt`: the checker's problem count for your file;
  - `ready.txt`: how many lines of output report how many tries a wait took;
  - `both.txt`: how many services the job reported reaching;
  - `healthy.txt`: how many lines of the run say a service container is healthy.
hints:
  - 'A folded block scalar keeps a long option string on several lines; health.yml in the lab shows the shape.'
  - 'Two waits mean two counters, or the same loop written twice with different names and ports.'
  - 'Print a line per service you reached with a fixed wording, so counting them is a single grep.'
  - 'Count output lines, not script lines: a step without a name has its script printed in the log as well.'
checks:
  - name: The file satisfies every rule about services
    run: 'cd /home/learner/lab/github-actions/waiting && cat clean.txt'
    expect: "0"
  - name: Both waits reported themselves
    run: 'cd /home/learner/lab/github-actions/waiting && cat ready.txt'
    expect: "2"
  - name: And the job reached both services
    run: 'cd /home/learner/lab/github-actions/waiting && cat both.txt'
    expect: "2"
  - name: One of the two is health checked by the runner
    run: 'cd /home/learner/lab/github-actions/waiting && cat healthy.txt'
    expect: "1"
setup: |
  SERVICES_DIR=/home/learner/lab/github-actions/waiting
  @include shared/services-start.sh
solution: |
  D=/home/learner/lab/github-actions/waiting
  cd $D/work
  cat > extra/mine.yml <<'YEOF'
  name: mine
  on: push
  jobs:
    probe:
      runs-on: ubuntu-latest
      container:
        image: alpine:3.22
      services:
        site:
          image: nginx:alpine
        cache:
          image: redis:alpine
          options: >-
            --health-cmd "redis-cli ping"
            --health-interval 1s
            --health-timeout 2s
            --health-retries 10
      steps:
        - name: wait for both services and say so
          run: |
            i=0
            until nc -z site 80; do
              i=$((i + 1))
              if [ $i -ge 30 ]; then
                echo "site never answered"
                exit 1
              fi
              sleep 1
            done
            echo "site answered after $i tries"
            j=0
            until nc -z cache 6379; do
              j=$((j + 1))
              if [ $j -ge 30 ]; then
                echo "cache never answered"
                exit 1
              fi
              sleep 1
            done
            echo "cache answered after $j tries"
            echo "reached the service site"
            echo "reached the service cache"
  YEOF
  act push -W extra/mine.yml --pull=false > $D/mine.log 2>&1
  python3 ../tools/services.py extra/mine.yml | sed -n 's/^problems: //p' > $D/clean.txt
  grep -cE "^\[[^]]+\] +\| .*answered after" $D/mine.log > $D/ready.txt
  grep -cE "^\[[^]]+\] +\| reached the service" $D/mine.log > $D/both.txt
  grep -c "is healthy" $D/mine.log > $D/healthy.txt
  sh ../tools/sweep.sh > /dev/null
```
```task
id: services-watch-the-network
title: Take a run apart while it is still running
goal: |
  `~/lab/github-actions/watching` holds the same lab, including `extra/mapped.yml`, whose job holds itself open for a few seconds after reaching its service, and the helpers `tools/inflight.sh`, `tools/members.sh`, `tools/finish.sh` and `tools/sweep.sh`.

  Start that workflow in the background with the first helper, waiting for the line that says the job is holding itself open rather than sleeping a guessed number of seconds. While it is in flight, record what the engine shows. Then let the run finish and record what it left.

  Write four files in the lab directory:

  - `members.txt`: how many containers are attached to the network the runner made for that job;
  - `alias.txt`: the name the nginx service answers to on that network, without the brackets the lister prints around it;
  - `published.txt`: the word `yes` if the service's published port answers on the loopback address of this machine while the job is in flight, and `no` if it does not;
  - `left.txt`: how many containers the runner has left behind once the run has finished.
hints:
  - 'The first helper takes the workflow and the line to wait for; quote the line.'
  - 'The member lister prints one line per container, each beginning with the same word.'
  - 'The name a container answers to is the last field of its member line; brackets can be stripped with `tr -d`.'
  - 'The published port is 8080 on this machine, and the runner names everything it creates after itself, which a filter can match.'
checks:
  - name: The job network holds the job and its service
    run: 'cd /home/learner/lab/github-actions/watching && cat members.txt'
    expect: "2"
  - name: The service answers to the name the workflow gave it
    run: 'cd /home/learner/lab/github-actions/watching && cat alias.txt'
    expect: "web"
  - name: The published port answers on this machine, even though the job cannot use it
    run: 'cd /home/learner/lab/github-actions/watching && cat published.txt'
    expect: "yes"
  - name: And the run cleaned up after itself
    run: 'cd /home/learner/lab/github-actions/watching && cat left.txt'
    expect: "0"
setup: |
  SERVICES_DIR=/home/learner/lab/github-actions/watching
  @include shared/services-start.sh
solution: |
  D=/home/learner/lab/github-actions/watching
  cd $D/work
  sh ../tools/inflight.sh extra/mapped.yml "holding the job open" > /dev/null
  sh ../tools/members.sh > $D/seen.txt
  grep -c "^member " $D/seen.txt > $D/members.txt
  grep nginx $D/seen.txt | awk '{print $NF}' | tr -d '[]' > $D/alias.txt
  if curl -s -o /dev/null --max-time 3 http://127.0.0.1:8080/; then
    echo yes > $D/published.txt
  else
    echo no > $D/published.txt
  fi
  sh ../tools/finish.sh > /dev/null
  docker ps -aq --filter 'name=^act-' | wc -l > $D/left.txt
  sh ../tools/sweep.sh > /dev/null
```
```task
id: services-pin-the-contract
title: Add a case to the table, then watch it catch a change
goal: |
  `~/lab/github-actions/pinning` holds the same lab, with the table in `tools/cases.txt` and the suite in `tools/contract.sh`.

  Write one more workflow of your own, `extra/mine.yml`, with a single job that trips three of the four rules at once: it declares a service and no container, the service's image carries no tag, and no step waits for it. Add the file to the table with the number of problems the checker reports for it, and run the suite.

  Then make the drift this lesson warns about: delete the `container:` block from `.github/workflows/app.yml`, run the suite again and keep what it says, then put the file back and run it once more.

  Write four files in the lab directory:

  - `first.txt`: the suite's summary line once your case is in the table;
  - `drift.txt`: the line the suite prints about the file you changed;
  - `status.txt`: the suite's exit status while that file is still changed;
  - `back.txt`: the suite's summary line after you have restored it.
hints:
  - 'An image reference with no colon in its last path element has no tag.'
  - 'A table line is a path relative to `work` and a number, separated by a space.'
  - 'The summary line is the last line the suite prints; the disagreement line is the one that names a file.'
  - 'Restore a tracked file from the last commit rather than editing it back by hand.'
checks:
  - name: The suite counts the case you added
    run: 'cd /home/learner/lab/github-actions/pinning && cat first.txt'
    expect: "10 of 10 as the table says"
  - name: Removing a job container is a disagreement, by name
    run: 'cd /home/learner/lab/github-actions/pinning && cat drift.txt'
    expect: "disagrees: .github/workflows/app.yml wanted 0 got 1"
  - name: And the suite fails while it stands
    run: 'cd /home/learner/lab/github-actions/pinning && cat status.txt'
    expect: "1"
  - name: Restoring the file restores the count
    run: 'cd /home/learner/lab/github-actions/pinning && cat back.txt'
    expect: "10 of 10 as the table says"
setup: |
  SERVICES_DIR=/home/learner/lab/github-actions/pinning
  @include shared/services-start.sh
solution: |
  D=/home/learner/lab/github-actions/pinning
  cd $D/work
  cat > extra/mine.yml <<'YEOF'
  name: mine
  on: push
  jobs:
    a:
      runs-on: ubuntu-latest
      services:
        site:
          image: nginx
      steps:
        - run: echo "this job never gets its service locally"
  YEOF
  echo "extra/mine.yml 3" >> ../tools/cases.txt
  sh ../tools/contract.sh | tail -1 > $D/first.txt
  yq -i 'del(.jobs.app.container)' .github/workflows/app.yml
  sh ../tools/contract.sh > $D/out.txt; echo $? > $D/status.txt
  grep "^disagrees" $D/out.txt > $D/drift.txt
  git checkout -- .github/workflows/app.yml
  sh ../tools/contract.sh | tail -1 > $D/back.txt
```
```quiz
id: services-label-not-the-mapping
question: "A job runs in a container and declares a service with `ports: 8080:80`. The job's first request to `http://127.0.0.1:8080/` is refused, and a request to the service's name on port 80 succeeds. What does the mapping actually do?"
options:
  - id: a
    text: "It publishes the port on the machine running the engine, which the job container is not"
    correct: true
  - id: b
    text: "Nothing at all: a port mapping on a service is ignored wherever the job runs"
  - id: c
    text: "It maps the port into the job container, but only once the service reports itself healthy"
  - id: d
    text: "It renames the service so that the job must use the published port instead of the name"
explanation: |
  Publishing binds the port on the host of the engine — the runner machine on GitHub, the sandbox here — so processes on that machine can reach the service. The lesson proves it both ways in one run: from inside the job container the mapped port is refused, and from the machine itself the same port serves the welcome page. The job container has its own loopback address and its own address on the network the runner made for this job, and on that network the service answers to the key it was given, which is why the name works. So which half of the rule applies depends on where the job runs: a job in a container uses the service name and ignores the mapping, and a job on the runner itself has no name to use and must use the published port. Answer **b** is the tempting overcorrection — the mapping is not useless, it is simply not for a containerised job, and a runner-hosted job depends on it. Answer **c** invents a relationship between health and networking that does not exist: health gates when the first step starts, not what the job can reach.
```
```quiz
id: services-silent-on-the-local-runner
question: "A workflow declares a job on `ubuntu-latest` with no `container:` and one service. Run locally, the job passes. What happened to the service?"
options:
  - id: a
    text: "It was never created, and nothing in the run said so"
    correct: true
  - id: b
    text: "It was created on the engine and the job reached it on the loopback address, as it would on GitHub"
  - id: c
    text: "It was skipped with a warning that the local runner does not support services"
  - id: d
    text: "It was created but left unreachable, so the job passed only because its requests were retried"
explanation: |
  The local runner implements services for a job that runs in a container and does nothing for a job that runs on itself: no pull, no create, no network, and no message. Searching an entire run of such a workflow for the name of the service image finds zero lines, the engine has no containers, and the job finishes green. That matters more than any other fact in this lesson, because it is the one place where a green local run and a green hosted run do not mean the same thing. On GitHub that job gets a real service and reaches it through the published port; locally it gets nothing, and any test that quietly skips itself when it cannot find a database — or any readiness loop that breaks out instead of failing — will report success for a reason unrelated to the code. There are two defences. Put a job that needs a service in a container, which is the shape both runners agree on, and keep a check over the metadata that refuses the other shape, because the mistake is invisible in the log and obvious in the file.
```
```quiz
id: services-health-and-the-wait
question: "A service entry carries health options whose command pings the service. A second service, in the same job, carries none. What is true of the first step of that job?"
options:
  - id: a
    text: "It starts once the first service is reported healthy, and may race the second"
    correct: true
  - id: b
    text: "It starts once both services are reported healthy, since the runner waits for every service it created"
  - id: c
    text: "It starts immediately, because health options describe the container and not the job"
  - id: d
    text: "It starts once the second service exits its starting state, which an image without a health command does at once"
explanation: |
  Health options are passed through to the container, so the runner can poll them: the lesson's log shows a service reported as starting and then as healthy, and only then does the first step run. A service with no health command is never reported unhealthy, because there is nothing to report — the runner starts the container and moves on. The practical consequence is that the first step races every service that has no check, which is why the fixture waits for the service's port in a loop that counts, bounds itself and fails loudly rather than carrying on. Answer **d** is the subtle one: the starting state exists only for containers that have a health command, so an image without one has no state to leave and provides no gate at all. Two further cautions are worth keeping. A health command is only as good as what it asks: a port probe says nothing about whether a database finished loading its data. And a fixed sleep is not a substitute for either mechanism — it is a bet about the slowest machine that will ever run the job, paid for on every run that did not need it.
```
```quiz
id: services-cleanup-and-what-survives
question: "A local run with a job container and a service container is killed outright, rather than being allowed to finish. What is on the engine afterwards?"
options:
  - id: a
    text: "Both containers, still running, and the network the runner named after that job"
    correct: true
  - id: b
    text: "Nothing: the containers are children of the runner process and die with it"
  - id: c
    text: "The service container only, because the job container stops when its step is interrupted"
  - id: d
    text: "Both containers, stopped but not removed, and no network"
explanation: |
  Cleanup is something the runner does as a run unwinds — it logs removing the job container, then the services, then the network, and after a run that was allowed to finish the engine has no containers and only the three networks it was born with. A run that is killed never reaches that code, and containers are not children of the process that created them: they are the engine's, so they keep running. The lesson shows exactly that, and then sweeps up with a script worth copying for its precision rather than its cleverness — it removes containers and networks whose names carry the runner's own prefix and nothing else, because a machine usually has other containers on it that someone is using, and a cleanup that removes everything is a cleanup that will one day remove something that mattered. The per-run hash in the network name is why leftovers are harmless to the next run and still worth clearing: each run builds its own network beside the orphans, so nothing collides, and the only cost is a growing list of containers holding ports and addresses.
```
