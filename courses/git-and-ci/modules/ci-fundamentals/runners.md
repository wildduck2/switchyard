---
id: runners
title: "Runners"
summary: "`runs-on` names a label, not a machine, and something has to resolve it. This lesson runs the same six jobs two ways — directly on this node, and in a container made from a 141-megabyte image — and reads the differences off the logs: who the job is, which operating system it sees, which tools exist, what its workspace is and what it starts with, whether one job can see another's files, and what a failed job leaves behind for you to inspect. The exit status of a step survives all of it."
minutes: 110
objectives:
  - "Explain `runs-on` as a label and `-P label=value` as the thing that resolves it, including `-self-hosted`"
  - "Read a container run's setup lines: the image, the idle entrypoint, and one `docker exec` per step"
  - "Account for every difference between a job on the machine and the same job in an image: user, release, tools, visible filesystem"
  - "Show that two jobs never share a workspace, even when the path is the same string, and what `--bind` changes"
  - "Find the container and the workspace a failed job leaves behind, and remove them with `--rm`"
  - "Read a step's own exit status out of a run, and know which statuses come from the shell rather than your program"
sources:
  - title: "Choosing the runner for a job"
    url: https://docs.github.com/en/actions/using-jobs/choosing-the-runner-for-a-job
  - title: "act user guide"
    url: https://nektosact.com/
  - title: "actions/runner-images"
    url: https://github.com/actions/runner-images
resources:
  - title: "About self-hosted runners"
    url: https://docs.github.com/en/actions/hosting-your-own-runners/managing-self-hosted-runners/about-self-hosted-runners
    kind: docs
    note: "What a self-hosted runner is on GitHub, and how labels reach one."
  - title: "What is installed on the Ubuntu runner images"
    url: https://github.com/actions/runner-images/tree/main/images/ubuntu
    kind: tool
    note: "The inventory a label like `ubuntu-latest` is really promising."
  - title: "act: usage and flags"
    url: https://nektosact.com/usage/index.html
    kind: tool
    note: "`-P`, `--pull`, `--bind` and `--rm`, with the defaults act applies."
---

## A label, and what resolves it

```console runnable
$ grep -n "^  [a-z]*:\|runs-on:\|needs:" .github/workflows/runner.yml
4:  where:
5:    runs-on: ubuntu-latest
12:  tools:
13:    runs-on: ubuntu-latest
18:  outside:
19:    runs-on: ubuntu-latest
24:  first:
25:    runs-on: ubuntu-latest
29:  second:
30:    needs: first
31:    runs-on: ubuntu-latest
35:  boom:
36:    runs-on: ubuntu-latest

$ head -4 ~/.actrc
# act's defaults in the sandbox. act runs each job on this node, like a self-hosted runner,
# instead of in a runner image of several gigabytes
-P ubuntu-latest=-self-hosted
-P ubuntu-24.04=-self-hosted

$ act --list
Stage  Job ID   Job name  Workflow name  Workflow file  Events
0      first    first     runner         runner.yml     push
0      boom     boom      runner         runner.yml     push
0      where    where     runner         runner.yml     push
0      tools    tools     runner         runner.yml     push
0      outside  outside   runner         runner.yml     push
1      second   second    runner         runner.yml     push
```

Every job in this workflow says `runs-on: ubuntu-latest`, and that string is a **label**, not a machine. On GitHub it selects from a pool: hosted runners carry labels for the operating system and version, self-hosted runners carry whatever labels you give them, and the service hands your job to a machine that has the one you asked for. The workflow never names a host, an address or an image.

Something still has to resolve the label, and locally that is `-P`. Its argument is `label=value`, where the value is either a container image or the special `-self-hosted`, which means "do not use a container, run the steps on this machine". The lab's `~/.actrc` maps both Ubuntu labels to `-self-hosted`, which is why every run in this course so far has executed directly on the node, and why none of them pulled a multi-gigabyte image to do it.

`act --list` shows six jobs. Five of them need nothing, so they are all stage 0 and could all run at once; only `second` needs `first`. This lesson runs them one at a time with `--job`, which is the honest way to look at a runner: one job, one log, nothing interleaved.

## On the machine

```console runnable
$ act push --job where
[runner/where] ⭐ Run Set up job
[runner/where]   ✅  Success - Set up job
[runner/where] ⭐ Run Main whoami; id -u; hostname
[runner/where]   | learner
[runner/where]   | 1000
[runner/where]   | node1
[runner/where]   ✅  Success - Main whoami; id -u; hostname [2.862542ms]
[runner/where] ⭐ Run Main head -2 /etc/os-release
[runner/where]   | PRETTY_NAME="Ubuntu 26.04.1 LTS"
[runner/where]   | NAME="Ubuntu"
[runner/where]   ✅  Success - Main head -2 /etc/os-release [1.988ms]
[runner/where] ⭐ Run Main pwd; echo "workspace=$GITHUB_WORKSPACE"; ls -A | wc -l
[runner/where]   | /home/learner/.cache/act/f9b8706e33e68108/hostexecutor
[runner/where]   | workspace=/home/learner/.cache/act/f9b8706e33e68108/hostexecutor
[runner/where]   | 0
[runner/where]   ✅  Success - Main pwd; echo "workspace=$GITHUB_WORKSPACE"; ls -A | wc -l [1.66825ms]
[runner/where] ⭐ Run Main ls /home
[runner/where]   | baker  cook  git  learner  visitor
[runner/where]   ✅  Success - Main ls /home [1.70075ms]
[runner/where] ⭐ Run Complete job
[runner/where] Cleaning up container for job where
[runner/where]   ✅  Success - Complete job
[runner/where] 🏁  Job succeeded
```

This is the job act has been running all along, read closely for once.

`whoami` says `learner` and `id -u` says `1000`: the steps run as the account you are logged in as, with whatever that account can do. `hostname` is `node1`, the machine you are sitting on. `/etc/os-release` is the node's own — Ubuntu 26.04.1 — because there is no second operating system involved.

`pwd` is the surprise. The job is not running in the repository. It is running in `/home/learner/.cache/act/56cc47d77c56a3ff/hostexecutor`, a directory act made for this job, and `GITHUB_WORKSPACE` is the same path. That is what a workspace is: not your checkout, but an empty directory the job is given. `ls -A | wc -l` says `0` — the workspace starts with nothing in it, and no step in this job checked anything out. A hosted runner behaves exactly the same way, which is why a workflow that forgets `actions/checkout` finds no files.

`ls /home` shows five home directories. The job can see the whole machine, because it *is* the whole machine: the home directories of the other accounts, your files, the Docker socket, everything the `learner` account can reach. There is no isolation here at all. That makes the host executor fast and makes it a poor model of a hosted runner, which is the trade the next section examines. It is the same bargain a hook makes — somebody else's script running as you, on your machine, with your credentials in reach — and [[hooks-and-policy]] is where that bargain is argued out.

One line to note for later: `Cleaning up container for job where`. There is no container in this run. act prints that line from the shared part of its job lifecycle whatever the job ran on.

## In a container

```console runnable
$ act push --job where -P ubuntu-latest=ubuntu:24.04 --pull=false
[runner/where] ⭐ Run Set up job
[runner/where] 🚀  Start image=ubuntu:24.04
[runner/where]   🐳  docker pull image=ubuntu:24.04 platform= username= forcePull=false
[runner/where]   🐳  docker create image=ubuntu:24.04 platform= entrypoint=["tail" "-f" "/dev/null"] cmd=[] network="host"
[runner/where]   🐳  docker run image=ubuntu:24.04 platform= entrypoint=["tail" "-f" "/dev/null"] cmd=[] network="host"
[runner/where]   🐳  docker exec cmd=[node --no-warnings -e console.log(process.execPath)] user= workdir=
[runner/where]   ✅  Success - Set up job
[runner/where] ⭐ Run Main whoami; id -u; hostname
[runner/where]   🐳  docker exec cmd=[bash -e /var/run/act/workflow/0] user= workdir=
[runner/where]   | root
[runner/where]   | 0
[runner/where]   | node1
[runner/where]   ✅  Success - Main whoami; id -u; hostname [23.5775ms]
[runner/where] ⭐ Run Main head -2 /etc/os-release
[runner/where]   🐳  docker exec cmd=[bash -e /var/run/act/workflow/1] user= workdir=
[runner/where]   | PRETTY_NAME="Ubuntu 24.04.5 LTS"
[runner/where]   | NAME="Ubuntu"
[runner/where]   ✅  Success - Main head -2 /etc/os-release [23.300208ms]
[runner/where] ⭐ Run Main pwd; echo "workspace=$GITHUB_WORKSPACE"; ls -A | wc -l
[runner/where]   🐳  docker exec cmd=[bash -e /var/run/act/workflow/2] user= workdir=
[runner/where]   | /home/learner/lab/ci-fundamentals/runner/work
[runner/where]   | workspace=/home/learner/lab/ci-fundamentals/runner/work
[runner/where]   | 0
[runner/where]   ✅  Success - Main pwd; echo "workspace=$GITHUB_WORKSPACE"; ls -A | wc -l [24.341875ms]
[runner/where] ⭐ Run Main ls /home
[runner/where]   🐳  docker exec cmd=[bash -e /var/run/act/workflow/3] user= workdir=
[runner/where]   | learner
[runner/where]   | ubuntu
[runner/where]   ✅  Success - Main ls /home [23.125042ms]
[runner/where] ⭐ Run Complete job
[runner/where] Cleaning up container for job where
[runner/where]   ✅  Success - Complete job
[runner/where] 🏁  Job succeeded
```

The same job, one option different, and now `Set up job` has work to do:

- `🚀  Start image=ubuntu:24.04` — the platform act resolved the label to.
- `docker pull … forcePull=false` — act would pull the image on every run (that is the default), and `--pull=false` tells it not to. The image is already on this node, so nothing is fetched and nothing contacts a registry.
- `docker create` and `docker run` with `entrypoint=["tail" "-f" "/dev/null"]` — the container's job is to **exist**. `tail -f /dev/null` never finishes and never does anything, which keeps the container alive so steps can be run inside it one at a time. `network="host"` is why `hostname` still answers `node1`.
- `docker exec cmd=[node --no-warnings -e console.log(process.execPath)]` — act looks for a Node interpreter in the image, because JavaScript actions need one to run. This image has none. act does not fail here; the consequence arrives later, when something actually needs it. (A workflow can also ask for a container per job, and for service containers to run alongside it, from inside the file rather than on the command line: that is [[github-actions]]'s subject, not this one.)

Then every step is its own `docker exec cmd=[bash -e /var/run/act/workflow/N]`. act writes each step's script into a file inside the container and runs it with `bash -e`, numbered from zero — the same shell and the same `-e` that GitHub uses by default, which is why a step stops at its first failing command instead of carrying on.

Now read the four answers again:

- `root`, `0` — the container's user, not yours. A hosted Ubuntu runner is the other way round, an unprivileged user with passwordless `sudo`, so neither of these local modes models it exactly.
- `Ubuntu 24.04.5 LTS` — the **image's** release, not the node's. This is the point of the exercise: the label `ubuntu-latest` now resolves to a different operating system than the machine underneath it.
- `workspace=/home/learner/lab/ci-fundamentals/runner/work` — the same string as the repository's path on the node, and `ls -A | wc -l` is still `0`. The path is reused; the directory is not. Inside the container that path is a fresh empty volume, and the next sections prove it.
- `ls /home` has two entries. `ubuntu` is the image's own. `learner` exists only because the workspace path has to exist for the mount, so the container got the directories above it — and nothing else of yours.

## What the image does not have

```console runnable
$ act push --job tools 2>/dev/null | grep -E "\| |Job "
[runner/tools]   | git version 2.53.0
[runner/tools]   | v22.22.1
[runner/tools] 🏁  Job succeeded

$ act push --job tools -P ubuntu-latest=ubuntu:24.04 --pull=false 2>/dev/null | grep -E "\| |exitcode|Job "
[runner/tools]   | /var/run/act/workflow/0: line 2: git: command not found
[runner/tools] exitcode '127': command not found, please refer to https://github.com/nektos/act/issues/107 for more information
[runner/tools] 🏁  Job failed

$ act push --job outside 2>/dev/null | grep -E "\| |Job "
[runner/outside]   | lab=/home/learner/lab/ci-fundamentals/runner/out
[runner/outside]   | a file on the machine
[runner/outside] 🏁  Job succeeded

$ act push --job outside -P ubuntu-latest=ubuntu:24.04 --pull=false 2>/dev/null | grep -E "\| |exitcode|Job "
[runner/outside]   | lab=/home/learner/lab/ci-fundamentals/runner/out
[runner/outside]   | cat: /home/learner/lab/ci-fundamentals/runner/out/note.txt: No such file or directory
[runner/outside] exitcode '1': failure
[runner/outside] 🏁  Job failed
```

Two jobs, run both ways, and the difference is the whole argument for runner images.

`tools` asks for a version of git and a version of node. On the machine it gets `git version 2.53.0` and `v22.22.1`, because the node has them installed. In `ubuntu:24.04` it gets `git: command not found` from the step's own shell, and act reports `exitcode '127': command not found` with a link to its issue tracker, because 127 is what a shell returns when it cannot find the program at all. A bare distribution image carries a package manager and almost nothing else. GitHub's runner images carry hundreds of preinstalled tools, which is why they are measured in gigabytes, and why a label like `ubuntu-latest` promises a *furnished* machine rather than an operating system.

`outside` asks for the lab directory, the one the jobs in the previous lesson wrote their records into. `$LAB` is set in both runs, because act reads `.env` and passes the variables into the steps either way. On the machine the file is there and the job prints `a file on the machine`. In the container the variable holds the same path and the path does not exist: `No such file or directory`, and `exitcode '1': failure`.

That is what isolation means, stated as two lines of a log. The variable travelled. The filesystem did not.

## Two jobs, two filesystems

```console runnable
$ act push --job second 2>/dev/null | grep -E "workspace=|leftover|Job "
[runner/first] ⭐ Run Main echo "workspace=$GITHUB_WORKSPACE"; echo "the first job was here" > leftover.txt; ls -A
[runner/first]   | workspace=/home/learner/.cache/act/09a5986d851dfbf1/hostexecutor
[runner/first]   | leftover.txt
[runner/first]   ✅  Success - Main echo "workspace=$GITHUB_WORKSPACE"; echo "the first job was here" > leftover.txt; ls -A [1.825416ms]
[runner/first] 🏁  Job succeeded
[runner/second] ⭐ Run Main echo "workspace=$GITHUB_WORKSPACE"; cat leftover.txt
[runner/second]   | workspace=/home/learner/.cache/act/a14ceaa42e6fa7c1/hostexecutor
[runner/second]   | cat: leftover.txt: No such file or directory
[runner/second]   ❌  Failure - Main echo "workspace=$GITHUB_WORKSPACE"; cat leftover.txt [1.474417ms]
[runner/second] 🏁  Job failed

$ act push --job second -P ubuntu-latest=ubuntu:24.04 --pull=false 2>/dev/null | grep -E "workspace=|leftover|Job "
[runner/first] ⭐ Run Main echo "workspace=$GITHUB_WORKSPACE"; echo "the first job was here" > leftover.txt; ls -A
[runner/first]   | workspace=/home/learner/lab/ci-fundamentals/runner/work
[runner/first]   | leftover.txt
[runner/first]   ✅  Success - Main echo "workspace=$GITHUB_WORKSPACE"; echo "the first job was here" > leftover.txt; ls -A [22.763125ms]
[runner/first] 🏁  Job succeeded
[runner/second] ⭐ Run Main echo "workspace=$GITHUB_WORKSPACE"; cat leftover.txt
[runner/second]   | workspace=/home/learner/lab/ci-fundamentals/runner/work
[runner/second]   | cat: leftover.txt: No such file or directory
[runner/second]   ❌  Failure - Main echo "workspace=$GITHUB_WORKSPACE"; cat leftover.txt [21.736792ms]
[runner/second] 🏁  Job failed
```

`first` writes a file into its workspace and lists it, to prove it is there. `second` needs `first`, so asking for `second` runs both, and all it does is read that file.

It cannot. On the machine, the two jobs report two different workspaces — different hash directories under the act cache — so `leftover.txt` was written in one directory and looked for in another. The job that wrote it succeeded; the job that wanted it failed with `No such file or directory`.

In containers the paths look identical: both jobs report `workspace=/home/learner/lab/ci-fundamentals/runner/work`. The file is still missing, because each job got its own container with its own empty volume mounted at that path. **The same path is not the same directory.** A log that prints a workspace path tells you where a job is working, never which filesystem it is working on.

Both modes agree, and they agree with GitHub: jobs do not share a filesystem. Anything one job produces that another needs has to be handed over deliberately, which is what the next lesson is about.

## What `--bind` gives up

```console runnable
$ act push --job first -P ubuntu-latest=ubuntu:24.04 --pull=false --bind 2>/dev/null | grep -E "workspace=|\| |Job "
[runner/first] ⭐ Run Main echo "workspace=$GITHUB_WORKSPACE"; echo "the first job was here" > leftover.txt; ls -A
[runner/first]   | workspace=/home/learner/lab/ci-fundamentals/runner/work
[runner/first]   | .env
[runner/first]   | .git
[runner/first]   | .github
[runner/first]   | .gitignore
[runner/first]   | core.txt
[runner/first]   | leftover.txt
[runner/first]   ✅  Success - Main echo "workspace=$GITHUB_WORKSPACE"; echo "the first job was here" > leftover.txt; ls -A [23.06075ms]
[runner/first] 🏁  Job succeeded

$ ls -A
.env
.git
.github
.gitignore
core.txt
leftover.txt

$ cat leftover.txt
the first job was here

$ rm leftover.txt
```

`-b, --bind` mounts your working directory into the container instead of giving the job a copy. Now the job's own `ls -A` prints your repository — `.env`, `.git`, `.github`, `.gitignore` and `core.txt` — and the file it wrote is in your working tree when the run is over, where `ls` and `cat` can read it.

That is occasionally what you want: it is the quickest way to see what a job produced, and it skips the copying for a large tree. It also means a step can change or delete the files you are working on, with no warning and no undo, and that a run has side effects a hosted run could never have. Keep it for looking, not for trusting — and remember to clean up after it, as the `rm` here does.

## What a failed job leaves behind

```console runnable
$ docker ps -a --filter name=act- --format "{{.Image}} {{.State}}"
ubuntu:24.04 running
ubuntu:24.04 running
ubuntu:24.04 running

$ docker ps -aq --filter name=act- | wc -l
3

$ docker rm -f $(docker ps -aq --filter name=act-) > /dev/null

$ act push --job outside -P ubuntu-latest=ubuntu:24.04 --pull=false --rm > /dev/null 2>&1; echo "act exited $?"
act exited 1

$ docker ps -aq --filter name=act- | wc -l
0
```

Three containers are still running, all from the image this lesson has been using. One for each containerised job that failed: `tools`, `outside`, and `second`.

That is deliberate. When a job succeeds, act removes its container — the `Cleaning up container for job` line from the earlier runs. When a job fails, act leaves the container running so you can go in and look at what the job was looking at: the files it had, the environment it saw, the state at the moment it gave up. The containers are named `act-<workflow>-<job>-<hash>`, which is why a filter on `act-` finds them and nothing else.

Leaving them is only useful if you then remove them, and three stopped experiments can turn into thirty. `docker rm -f` with the filtered id list clears them; `--rm` on the run tells act not to keep them in the first place, which is why the last run here, which failed exactly like the one before it, left nothing.

## Exit codes

```console runnable
$ act push --job boom 2>/dev/null | grep -E "\| |exitcode|Failure|Job "
[runner/boom]   | before
[runner/boom]   ❌  Failure - Main echo before; exit 3 [1.176167ms]
[runner/boom] 🏁  Job failed

$ act push --job boom -P ubuntu-latest=ubuntu:24.04 --pull=false --rm 2>/dev/null | grep -E "\| |exitcode|Failure|Job "
[runner/boom]   | before
[runner/boom]   ❌  Failure - Main echo before; exit 3 [20.754792ms]
[runner/boom] exitcode '3': failure
[runner/boom] 🏁  Job failed

$ act push --job boom > /dev/null 2>&1; echo "act exited $?"
act exited 1
```

The `boom` job has two steps. The first prints a line and exits 3. The second prints `after`, and never runs: a failed step ends the job, there and then.

On the machine the log marks the step `❌  Failure` and the job `🏁  Job failed`. In the container the same run adds the number: `exitcode '3': failure`. The exit status of your program is not rounded off to "failed" — it is carried up and reported, and the three distinct values this lesson has produced are worth keeping apart:

- `3`, which is what the step's own command chose to return;
- `1`, from `cat` failing to open a file that was not there;
- `127`, which no program returned at all — it is the shell saying it could not find the program.

A pipeline that reads exit statuses can tell those apart, and so can you. Whatever the step returned, act's own exit status is 1: the run failed. That is the only number a hook, a script or another pipeline needs from it.

## The workspace cache

```console runnable
$ rm -rf ~/.cache/act

$ act push --job where > /dev/null 2>&1; echo "act exited $?"
act exited 0

$ ls ~/.cache/act | wc -l
0

$ act push --job second > /dev/null 2>&1; echo "act exited $?"
act exited 1

$ ls ~/.cache/act | wc -l
1

$ find ~/.cache/act -mindepth 2 -maxdepth 2 -type d -printf "%f\n" | sort -u
act
hostexecutor
tmp
```

Deleting `~/.cache/act` is safe — it holds nothing but workspaces act can make again — which makes it a good way to see the rule. Run a job that succeeds, and the cache is empty afterwards: act cleaned the workspace up. Run one that fails, and one directory is left, holding `act`, `hostexecutor` and `tmp`: the job's own workspace, kept for exactly the same reason the container is kept.

So a failed local run leaves you two things to inspect — a container that is still up, and a directory with the files the job had — and a successful run leaves you nothing at all. Neither of those is a hosted-runner behaviour. A hosted runner takes the whole machine away when the job ends, which is why anything you want from a hosted run has to be uploaded while the run is still alive.

## What the options say

```console runnable
$ act --help | grep -E "^  -P,|^  -p,|^  -b, --bind|--rm "
  -b, --bind                                              bind working directory to container, rather than copy
  -P, --platform stringArray                              custom image to use per platform (e.g. -P ubuntu-18.04=nektos/act-environments-ubuntu:18.04)
  -p, --pull                                              pull docker image(s) even if already present (default true)
      --rm                                                automatically remove container(s)/volume(s) after a workflow(s) failure

$ docker image ls --format "{{.Repository}}:{{.Tag}} {{.Size}}"
ubuntu:24.04 141MB
```

Four options, and the whole lesson is in their defaults.

`-P, --platform` takes `label=image` and is the only thing that decides where a job runs; the example in act's own help is a label mapped to an image, and `-self-hosted` is the value that opts out of containers entirely.

`-p, --pull` defaults to **true**: act pulls the image on every run even when it is already present, so an offline or rate-limited node needs `--pull=false`.

`-b, --bind` binds your working directory instead of copying it, with the consequences the earlier section showed.

`--rm` removes containers and volumes after a failure, which is the opposite of the default and the thing to add once you have stopped inspecting failures by hand.

And the runner this lesson used, in full: one image, 141 megabytes, holding a package manager, a shell and not much else. That is the floor. Everything a hosted runner offers above that floor — git, a language toolchain, a package index, a hundred command-line tools — is software somebody installed into an image, and every one of those tools is a thing your workflow is quietly assuming. The next lesson looks at the other half of that problem: what a job is allowed to keep between runs, and how it hands anything to the job after it.

```task
id: run-two-ways
title: Run one job two ways and write down the differences
goal: |
  `~/lab/ci-fundamentals/tworuns` holds the lab: `work`, a clone whose workflow has a job called `where` that reports who and where it is.

  Run that job twice — once the way the lab is configured, and once with the label resolved to the image `ubuntu:24.04` without pulling it — and record what each run said. Write four files in the lab directory, not in the clone:

  - `machine.txt`: the three lines the first step printed on the machine, with act's prefix removed, one per line;
  - `image.txt`: the same three lines from the run in the image;
  - `release.txt`: the `PRETTY_NAME` line the run in the image printed;
  - `homes.txt`: the home directories the run in the image found, one per line.
hints:
  - 'The option that resolves a label takes `label=image`, and another option stops act pulling an image it already has.'
  - 'Keep each run in its own log file; everything you need is in them.'
  - '`sed -n "/from/,/to/p"` prints the lines between two matches, which is how you take one step out of a log.'
  - 'act prefixes a line a step printed with the job name and a bar, and `sed "s/.*| //"` removes everything up to it.'
checks:
  - name: Who the job was on the machine
    run: 'cd /home/learner/lab/ci-fundamentals/tworuns && paste -sd, machine.txt'
    expect: "learner,1000,node1"
  - name: And who it was in the image
    run: 'cd /home/learner/lab/ci-fundamentals/tworuns && paste -sd, image.txt'
    expect: "root,0,node1"
  - name: A different operating system than the node
    run: 'cd /home/learner/lab/ci-fundamentals/tworuns && cat release.txt'
    expect: 'PRETTY_NAME="Ubuntu 24.04.5 LTS"'
  - name: And almost nothing of the machine
    run: 'cd /home/learner/lab/ci-fundamentals/tworuns && paste -sd, homes.txt'
    expect: "learner,ubuntu"
setup: |
  RUN_DIR=/home/learner/lab/ci-fundamentals/tworuns
  @include shared/runner-start.sh
solution: |
  R=/home/learner/lab/ci-fundamentals/tworuns
  cd $R/work
  act push --job where 2>/dev/null > $R/machine.log
  act push --job where -P ubuntu-latest=ubuntu:24.04 --pull=false 2>/dev/null > $R/image.log
  sed -n "/Run Main whoami/,/Success - Main whoami/p" $R/machine.log | grep "| " | sed "s/.*| //" > $R/machine.txt
  sed -n "/Run Main whoami/,/Success - Main whoami/p" $R/image.log | grep "| " | sed "s/.*| //" > $R/image.txt
  grep "PRETTY_NAME" $R/image.log | sed "s/.*| //" > $R/release.txt
  sed -n "/Run Main ls .home/,/Success - Main ls .home/p" $R/image.log | grep "| " | sed "s/.*| //" > $R/homes.txt
```

```task
id: run-what-is-missing
title: Find out what the image does not have
goal: |
  `~/lab/ci-fundamentals/missing` holds the same lab. The `tools` job asks for a version of git and a version of node.

  Run it on the machine, then run it in `ubuntu:24.04` without pulling and without leaving a container behind, and record both answers. Write four files in the lab directory:

  - `versions.txt`: the two version lines the run on the machine printed, with act's prefix removed;
  - `missing.txt`: the line the image's own shell printed when the first step could not be run, prefix removed;
  - `code.txt`: the exit code act reported for that step, as digits only;
  - `status.txt`: the exit status act itself returned for the run in the image.
hints:
  - 'The option that removes containers after a failure is the one that keeps this lab tidy.'
  - 'Save the exit status with `echo $?` on the line after the command.'
  - 'act reports the step''s own status in a line containing the word exitcode and the number in quotes.'
  - '`grep -o` prints only the matching part, and `sed "s/[^0-9]//g"` leaves only the digits of it.'
checks:
  - name: The machine has both
    run: 'cd /home/learner/lab/ci-fundamentals/missing && paste -sd, versions.txt'
    expect: "git version 2.53.0,v22.22.1"
  - name: The image has neither
    run: 'cd /home/learner/lab/ci-fundamentals/missing && cat missing.txt'
    expect: "/var/run/act/workflow/0: line 2: git: command not found"
  - name: Which is a status no program returned
    run: 'cd /home/learner/lab/ci-fundamentals/missing && cat code.txt'
    expect: "127"
  - name: And the run failed
    run: 'cd /home/learner/lab/ci-fundamentals/missing && cat status.txt'
    expect: "1"
setup: |
  RUN_DIR=/home/learner/lab/ci-fundamentals/missing
  @include shared/runner-start.sh
solution: |
  M=/home/learner/lab/ci-fundamentals/missing
  cd $M/work
  act push --job tools 2>/dev/null | grep "| " | sed "s/.*| //" > $M/versions.txt
  act push --job tools -P ubuntu-latest=ubuntu:24.04 --pull=false --rm > $M/image.log 2>&1
  echo $? > $M/status.txt
  grep "command not found" $M/image.log | head -1 | sed "s/.*| //" > $M/missing.txt
  grep -o "exitcode '[0-9]*'" $M/image.log | sed "s/[^0-9]//g" > $M/code.txt
```

```task
id: run-no-sharing
title: Prove that two jobs never share a workspace
goal: |
  `~/lab/ci-fundamentals/sharing` holds the same lab. The `first` job writes a file into its workspace, and `second`, which needs it, tries to read that file.

  Run `second` on the machine, then run it in `ubuntu:24.04` without pulling and without leaving a container behind. Write four files in the lab directory:

  - `hashes.txt`: how many distinct workspaces the two jobs reported on the machine;
  - `paths.txt`: the workspaces the two jobs reported in the image, one per line, in the order they were printed;
  - `path.txt`: the distinct workspaces from that same run, sorted, one per line;
  - `missed.txt`: the line the second job printed when the file was not there, with act's prefix removed.
hints:
  - 'Each job prints its own workspace, and only the lines a step printed carry act''s bar prefix — match on that to avoid matching the command itself.'
  - '`sed "s/.*workspace=//"` leaves the path, and `sort -u` leaves one of each.'
  - 'Counting is `wc -l`, and the question is how many different paths there were, not how many lines.'
  - 'Both runs fail, which is the point; do not try to make them pass.'
checks:
  - name: On the machine, two different workspaces
    run: 'cd /home/learner/lab/ci-fundamentals/sharing && cat hashes.txt'
    expect: "2"
  - name: In the image, the path is printed twice
    run: 'cd /home/learner/lab/ci-fundamentals/sharing && wc -l < paths.txt'
    expect: "2"
  - name: And it is the same path both times
    run: 'cd /home/learner/lab/ci-fundamentals/sharing && cat path.txt'
    expect: "/home/learner/lab/ci-fundamentals/sharing/work"
  - name: The file still did not cross
    run: 'cd /home/learner/lab/ci-fundamentals/sharing && cat missed.txt'
    expect: "cat: leftover.txt: No such file or directory"
setup: |
  RUN_DIR=/home/learner/lab/ci-fundamentals/sharing
  @include shared/runner-start.sh
solution: |
  S=/home/learner/lab/ci-fundamentals/sharing
  cd $S/work
  act push --job second 2>/dev/null | grep "| workspace=" | sed "s/.*workspace=//" | sort -u | wc -l > $S/hashes.txt
  act push --job second -P ubuntu-latest=ubuntu:24.04 --pull=false --rm > $S/image.log 2>&1
  grep "| workspace=" $S/image.log | sed "s/.*workspace=//" > $S/paths.txt
  sort -u $S/paths.txt > $S/path.txt
  grep "No such file" $S/image.log | sed "s/.*| //" > $S/missed.txt
```

```task
id: run-the-leftovers
title: Collect what a failed run leaves behind
goal: |
  `~/lab/ci-fundamentals/leftovers` holds the same lab. The `boom` job exits 3 on purpose.

  Start from no act containers at all. Run `boom` in `ubuntu:24.04` without pulling, look at what is left, clear it, and run it again in a way that leaves nothing. Then empty the act cache, run `boom` on the machine, and look at that. Write four files in the lab directory:

  - `after.txt`: how many act containers exist after the first run;
  - `image.txt`: the image those containers were made from;
  - `rm.txt`: how many exist after the second run;
  - `cache.txt`: how many directories the act cache holds after the run on the machine.
hints:
  - 'act names its containers with a common prefix, and `docker ps -a --filter name=…` is how you list only those.'
  - 'One act option removes containers and volumes after a failure; without it they stay.'
  - '`docker rm -f` takes ids, and `docker ps -aq` prints them.'
  - 'The act cache lives under `~/.cache` and is safe to delete; a run makes whatever it needs again.'
checks:
  - name: A failed job keeps its container
    run: 'cd /home/learner/lab/ci-fundamentals/leftovers && cat after.txt'
    expect: "1"
  - name: Made from the image the label resolved to
    run: 'cd /home/learner/lab/ci-fundamentals/leftovers && cat image.txt'
    expect: "ubuntu:24.04"
  - name: Unless you ask for it to be removed
    run: 'cd /home/learner/lab/ci-fundamentals/leftovers && cat rm.txt'
    expect: "0"
  - name: And a failed job on the machine keeps its workspace
    run: 'cd /home/learner/lab/ci-fundamentals/leftovers && cat cache.txt'
    expect: "1"
setup: |
  RUN_DIR=/home/learner/lab/ci-fundamentals/leftovers
  @include shared/runner-start.sh
solution: |
  V=/home/learner/lab/ci-fundamentals/leftovers
  cd $V/work
  docker rm -f $(docker ps -aq --filter name=act-) > /dev/null 2>&1 || true
  act push --job boom -P ubuntu-latest=ubuntu:24.04 --pull=false > /dev/null 2>&1
  docker ps -aq --filter name=act- | wc -l > $V/after.txt
  docker ps -a --filter name=act- --format "{{.Image}}" > $V/image.txt
  docker rm -f $(docker ps -aq --filter name=act-) > /dev/null
  act push --job boom -P ubuntu-latest=ubuntu:24.04 --pull=false --rm > /dev/null 2>&1
  docker ps -aq --filter name=act- | wc -l > $V/rm.txt
  rm -rf ~/.cache/act
  act push --job boom > /dev/null 2>&1
  ls ~/.cache/act | wc -l > $V/cache.txt
```

```quiz
id: run-what-runs-on-names
question: "A workflow says `runs-on: ubuntu-latest` and a local run of it executes as your own account, on your own machine, with your own files visible. Nothing in the workflow was changed. What made that happen?"
options:
  - id: a
    text: "The label was resolved to the host itself, by a `-P ubuntu-latest=-self-hosted` mapping in the runner's configuration"
    correct: true
  - id: b
    text: "The runner could not find an image called `ubuntu-latest`, so it fell back to running the steps locally"
  - id: c
    text: "`runs-on` is advisory, and a local runner ignores it unless the job also sets a container"
  - id: d
    text: "The label matched the local machine because its operating system is Ubuntu, so no container was needed"
explanation: |
  `runs-on` names a **label**, not a machine and not an image. On GitHub the label selects from a pool — hosted runners carry labels for their operating system, self-hosted runners carry labels you give them — and the workflow never says where the job will go. Something has to resolve the label, and locally that is `-P label=value`: the value is either a container image or the literal `-self-hosted`, which means run the steps on this machine with no container at all. That mapping usually lives in a configuration file rather than on the command line, which is exactly why a run can look like it is ignoring `runs-on` when it is in fact obeying a default you did not type. Read the configuration before concluding anything about where a job ran.
```

```quiz
id: run-same-path-different-dir
question: "Two jobs of one workflow run in containers and both report `GITHUB_WORKSPACE=/home/you/project`. The first writes a file there; the second cannot find it. Why?"
options:
  - id: a
    text: "Each job got its own container with its own empty volume mounted at that path: the same path is not the same directory"
    correct: true
  - id: b
    text: "The second job ran before the first, because `needs` orders the log output rather than the jobs"
  - id: c
    text: "The file was written outside the workspace, since a relative path in a step resolves against the repository instead"
  - id: d
    text: "The runner deletes files created by a step once that step's shell exits, so only the step that wrote it could see it"
explanation: |
  A workspace path tells you where a job is working, never which filesystem it is working on. Each job gets a fresh one: in a container, a new container with a new volume mounted at that path; on a local host executor, a different directory per job. Either way nothing a job writes to its workspace survives into another job, which is also exactly how hosted runners behave, since there the second job may well be on a different machine. The practical rule is that a file is the wrong way to pass anything between jobs — handing work over has to be deliberate, with an artifact, an output or a cache, and a pipeline that happens to work because of a leftover file is a pipeline that will stop working for reasons nobody can see.
```

```quiz
id: run-exit-one-two-seven
question: "A step fails and the runner reports `exitcode '127'`. What does that number tell you?"
options:
  - id: a
    text: "No program of yours returned it: the shell could not find the command at all, so the image is missing a tool the workflow assumes"
    correct: true
  - id: b
    text: "The program ran and chose to return 127, which conventionally means a failed assertion"
  - id: c
    text: "The runner timed out waiting for the step and substituted its own status"
  - id: d
    text: "The step was skipped, since the runner uses statuses above 100 for jobs it did not start"
explanation: |
  127 comes from the shell, not from your code: it is what a POSIX shell returns when the command named cannot be found. In a pipeline that almost always means the image is thinner than the workflow assumes — a bare distribution image carries a package manager, a shell and very little else, while a hosted runner image carries hundreds of preinstalled tools and is measured in gigabytes because of it. Keep the three kinds of status apart when reading a failed run: a number your program chose, a number a tool like `cat` returned because it could not do its job, and 127, which means the job never got as far as running anything. Whatever the step returned, the runner's own exit status is simply non-zero, and that is the only part another program needs.
```

```quiz
id: run-what-failure-leaves
question: "A containerised local run fails, and afterwards the container is still running. What is that for, and what would stop it happening?"
options:
  - id: a
    text: "It is kept so you can inspect the state the job failed in; `--rm` makes the runner remove containers and volumes after a failure instead"
    correct: true
  - id: b
    text: "The container leaked because the run was interrupted, and only a daemon restart will reliably clear it"
  - id: c
    text: "It is being reused by the next run, so removing it would force every image to be pulled again"
  - id: d
    text: "Containers are always kept, and the ones from successful runs are removed by a periodic prune rather than by the runner"
explanation: |
  A successful job's container is removed as part of the job's own teardown; a failed job's is deliberately left behind, along with the workspace directory it was using, so the state at the moment of failure is still there to look at. That is a local-runner luxury worth knowing about and worth cleaning up after, since failures accumulate: list them by the name prefix the runner gives them and remove them, or pass `--rm` and give up the inspection. A hosted runner offers nothing comparable — the machine goes away when the job ends — which is why anything you want to keep from a hosted run has to be uploaded while the run is still alive.
```
