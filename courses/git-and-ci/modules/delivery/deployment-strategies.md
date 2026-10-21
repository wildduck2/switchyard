---
id: deployment-strategies
title: "Deployment strategies"
summary: "A release that nobody is running is not deployed. This lesson takes the digest the previous lesson recorded and moves it into a running service three ways — rolling, blue-green and canary — with a router in front of two slots and a probe that counts what actually answers. It ends by rolling back to the digest that was live before, and by running the whole thing from the delivery workflow, where selecting one job still runs everything that job needs."
minutes: 120
objectives:
  - "Read a two-slot service: a router in front, slots behind, and the digest each slot is running"
  - "Start a slot from a digest rather than a tag, and wait for it to answer before any traffic reaches it"
  - "Perform a rolling deploy, and say what it costs: two versions serving at once and half the capacity while it runs"
  - "Perform a blue-green deploy, checking the new version privately before the switch and after it"
  - "Perform a canary deploy with a weighted upstream, and read the split the weights produce"
  - "Validate a router configuration before applying it, and keep serving the old one when it is refused"
  - "Roll back by promoting the digest that was live before, without rebuilding anything"
  - "Run the delivery workflow with `act --job`, and know that a selected job still runs what it needs"
sources:
  - title: "nginx: upstream module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
  - title: "nginx: controlling nginx (signals and reload)"
    url: https://nginx.org/en/docs/control.html
  - title: "act: command line reference"
    url: https://nektosact.com/usage/index.html
resources:
  - title: "Google SRE Workbook: canarying releases"
    url: https://sre.google/workbook/canarying-releases/
    kind: docs
    note: "What a canary is for, how long to leave it, and what to measure while it runs."
  - title: "GitHub Actions: using jobs in a workflow"
    url: https://docs.github.com/en/actions/writing-workflows/choosing-what-your-workflow-does/using-jobs-in-a-workflow
    kind: docs
    note: "`needs`, and what it means for one job to depend on another."
  - title: "Docker: pulling by digest"
    url: https://docs.docker.com/reference/cli/docker/image/pull/#pull-an-image-by-digest-immutable-identifier
    kind: reference
    note: "The `repository@sha256:...` form every slot in this lesson is started from."
---

The last two lessons built an artifact from a commit and gave it a version and a digest. None of that is a deployment. A deployment is the moment something that was serving the old bytes starts serving the new ones, and the only interesting question about it is what happens to the requests that arrive while it is going on.

This lesson has a real service to move: two slots, a router in front of them, and a front door you can measure. Everything is on this machine and the whole apparatus is nine short shell scripts, which is the point — the strategies are not features of a platform, they are three different answers to one question about traffic, and they fit in a page of shell.

```console runnable
$ sh tools/probe.sh 5
5 app 1.0.0 146f62c971a3

$ cat state/live.txt
blue 1.0.0 sha256:d0ea980b4a5c18acdbe185401400f14829d58cf69524b56a50cf9787fcc8406f

$ docker ps --format "{{.Names}} {{.Image}} {{.Ports}}" --filter network=yard
router nginx:alpine 127.0.0.1:8080->80/tcp
slot-blue 127.0.0.1:5000/app 80/tcp
reg registry:3 127.0.0.1:5000->5000/tcp

$ cat state/router/nginx.conf
# one worker, so a weighted upstream divides a run of requests the same way every time
worker_processes 1;
events { worker_connections 64; }
http {
	access_log off;
	upstream app {
		server slot-blue:80;
	}
	server {
		listen 80;
		location / {
			proxy_pass http://app;
			proxy_connect_timeout 1s;
		}
	}
}
```

One slot is running, the router points at it, and the front door answers `app 1.0.0 146f62c971a3` — a version and the commit it was built from. `probe.sh` makes a run of requests through the front door and counts the answers, so a deploy becomes something you can watch rather than something you hope about.

`state/live.txt` is the record of what is live: a slot name, a version, and the digest that slot is running. The router's configuration is the whole of `nginx.conf` — one worker, one upstream with one server in it, and a `proxy_pass` to that upstream. One worker is deliberate: with several workers a weighted split divides unevenly between them and a run of twenty requests stops being reproducible.

```console runnable
$ cat tools/slot.sh
#!/bin/sh
# slot.sh — run one slot from one digest, and do not return until it answers
set -e
s=${1:?slot.sh needs a slot}
d=${2:?slot.sh needs a digest}
: "${REGISTRY:=127.0.0.1:5000}"
case $d in
sha256:*) ;;
*)
	echo "slot: $d is not a digest; a slot is never deployed from a tag" >&2
	exit 1
	;;
esac
docker rm -f "slot-$s" > /dev/null 2>&1 || true
docker run -d --name "slot-$s" --network yard "$REGISTRY/app@$d" > /dev/null
i=0
while [ "$i" -lt 50 ]; do
	if docker exec "slot-$s" wget -q -O - http://127.0.0.1/health > /dev/null 2>&1; then
		printf 'slot %s is %s\n' "$s" "$(docker exec "slot-$s" wget -q -O - http://127.0.0.1/)"
		exit 0
	fi
	i=$((i + 1))
	sleep 0.2
done
echo "slot: slot-$s never answered its health check" >&2
docker logs --tail 5 "slot-$s" >&2
exit 1
```

`slot.sh` starts one slot, and three things in it are worth more than the rest of the lesson.

It refuses anything that is not a digest. A slot started from `app:1.3.0` is a slot nobody can describe later, because the tag may have moved since — the previous lesson moved one on purpose. `case $d in sha256:*)` is four words of shell and it makes every later question about what is running answerable.

It starts the container and then **waits**, polling `/health` from inside the container until it answers, up to ten seconds. A deploy that routes traffic to a container the instant `docker run` returns is a deploy that serves errors for a second or two every time, and the fix is not a longer sleep — it is a check against the thing itself.

And when it gives up it says what it was waiting for and prints the container's last five log lines, because a deploy that fails silently at three in the morning is worse than one that fails loudly.

```console runnable
$ cat router/nginx.conf.in
# one worker, so a weighted upstream divides a run of requests the same way every time
worker_processes 1;
events { worker_connections 64; }
http {
	access_log off;
	upstream app {
@UPSTREAM@
	}
	server {
		listen 80;
		location / {
			proxy_pass http://app;
			proxy_connect_timeout 1s;
		}
	}
}

$ cat tools/route.sh
#!/bin/sh
# route.sh — what the router sends where, checked before it is applied
set -e
mode=${1:?route.sh needs a mode}
case $mode in
to) up="		server slot-$2:80;" ;;
both) up="		server slot-$2:80;
		server slot-$3:80;" ;;
split) up="		server slot-$2:80 weight=$3;
		server slot-$4:80 weight=$5;" ;;
*)
	echo "route: there is no such mode: $mode" >&2
	exit 1
	;;
esac
cp state/router/nginx.conf state/router/nginx.conf.last
awk -v up="$up" '{ sub(/@UPSTREAM@/, up); print }' router/nginx.conf.in > state/router/nginx.conf
docker exec router nginx -t > /dev/null 2>&1 || {
	echo "route: the router refused the configuration and is still serving the old one" >&2
	docker exec router nginx -t 2>&1 | sed -n 's/^nginx: //p' >&2
	cp state/router/nginx.conf.last state/router/nginx.conf
	exit 1
}
docker exec router nginx -s reload 2> /dev/null
# a reload is not instant: until the worker that held the old configuration has
# gone, requests can still be answered by it. Wait for exactly one worker again.
i=0
while [ "$i" -lt 50 ]; do
	[ "$(docker exec router sh -c 'ps -o args= | grep -c "^nginx: worker process$"')" = "1" ] && break
	i=$((i + 1))
	sleep 0.1
done
printf '%s\n' "$*" > state/route.txt
printf 'route %s\n' "$*"
```

The router's configuration is a template with one hole in it. `route.sh` fills the hole three ways — one server, two servers, or two servers with weights — and then does the part that matters: `nginx -t` **before** the reload. A configuration naming a slot that does not exist is a configuration nginx will not load, and finding that out from a test is finding it out while the old one is still serving.

The reload itself is `nginx -s reload`, which is not a restart: the master process starts a worker with the new configuration, hands it the listening socket, and asks the old worker to finish what it is doing and exit. For a brief moment both exist — which is why `route.sh` waits for the count of workers to come back to one before it returns. Without that wait the next probe measures a router that is half-way through changing its mind, and the numbers come out different every time. [[github-actions]] made the same point about jobs; it is true of every asynchronous thing you are about to measure.

## One more version to deploy

```console runnable
$ printf "%s\n" "- 1.1.0 the front page says v before the version" >> CHANGELOG.md; sed -i "s/app @VERSION@/app v@VERSION@/" src/index.html.in; git commit -q -am "feat: the front page says v before the version"; git log --oneline
a65b8ff feat: the front page says v before the version
146f62c feat: a service, a router and the tools that promote it

$ sh tools/build.sh 1.1.0 HEAD
built 1.1.0 sha256:2a803831aad14b9f8865c489456c1ba3f9a35a6cf8c27857eb97f379f05241df

$ cat state/releases.txt
1.0.0 sha256:d0ea980b4a5c18acdbe185401400f14829d58cf69524b56a50cf9787fcc8406f 146f62c971a35984115a79fcbb71a984be5771a9
1.1.0 sha256:2a803831aad14b9f8865c489456c1ba3f9a35a6cf8c27857eb97f379f05241df a65b8ffc40968ba3a14699697e09a97f47714e9c

$ crane digest --insecure 127.0.0.1:5000/app:1.1.0
sha256:2a803831aad14b9f8865c489456c1ba3f9a35a6cf8c27857eb97f379f05241df
```

A commit, a build, a push, and a line in `state/releases.txt`: version, digest, commit. `crane digest` confirms that the tag `1.1.0` in the registry resolves to the digest the build wrote down. From here on the version is a label for humans and the digest is what gets deployed.

```console runnable
$ cat tools/deploy.sh
#!/bin/sh
# deploy.sh — the same digest promoted three different ways
set -e
strategy=${1:?deploy.sh needs a strategy}
v=${2:?deploy.sh needs a version}
case $strategy in
rolling | blue-green | canary) ;;
*)
	echo "deploy: there is no such strategy: $strategy" >&2
	exit 1
	;;
esac
[ -f "state/digest-$v.txt" ] || {
	echo "deploy: nothing has been built for $v; there is no digest to promote" >&2
	exit 1
}
d=$(cat "state/digest-$v.txt")
live=$(cut -d" " -f1 state/live.txt | tail -n 1)
case $live in
blue) idle=green ;;
*) idle=blue ;;
esac
printf 'deploy %s %s %s\n' "$strategy" "$v" "$d"
printf 'live slot %s, idle slot %s\n' "$live" "$idle"
case $strategy in
rolling)
	sh tools/slot.sh "$idle" "$d"
	sh tools/route.sh both "$live" "$idle"
	sh tools/probe.sh 10 | sed 's/^/during /'
	sh tools/slot.sh "$live" "$d"
	sh tools/route.sh both "$live" "$idle"
	;;
blue-green)
	sh tools/slot.sh "$idle" "$d"
	printf 'checked %s before any traffic: %s\n' "$idle" \
		"$(docker exec "slot-$idle" wget -q -O - http://127.0.0.1/)"
	sh tools/route.sh to "$idle"
	;;
canary)
	sh tools/slot.sh "$idle" "$d"
	sh tools/route.sh split "$live" 9 "$idle" 1
	sh tools/probe.sh 20 | sed 's/^/at one in ten /'
	sh tools/route.sh split "$live" 1 "$idle" 1
	sh tools/probe.sh 20 | sed 's/^/at one in two /'
	sh tools/route.sh to "$idle"
	;;
esac
case $strategy in
rolling) printf '%s %s %s\n' both "$v" "$d" >> state/live.txt ;;
*) printf '%s %s %s\n' "$idle" "$v" "$d" >> state/live.txt ;;
esac
tail -n 1 state/live.txt | while read -r slot ver dig; do
	printf 'promoted %s to slot %s at %s\n' "$ver" "$slot" "$dig"
done
```

`deploy.sh` is the lesson in one file. The top is the same shape as every tool in this course: refuse an unknown strategy, refuse a version nothing has been built for, and only then start. Then it works out which slot is idle from the last line of the ledger, and the three strategies are the three `case` arms.

Notice what they have in common. Every one of them starts the new version on the **idle** slot first, with `slot.sh` waiting for health, and only then touches the router. The strategies differ in exactly one thing: what the router does next.

## Rolling

```console runnable
$ sh tools/deploy.sh rolling 1.1.0
deploy rolling 1.1.0 sha256:2a803831aad14b9f8865c489456c1ba3f9a35a6cf8c27857eb97f379f05241df
live slot blue, idle slot green
slot green is app v1.1.0 a65b8ffc4096
route both blue green
during 5 app 1.0.0 146f62c971a3
during 5 app v1.1.0 a65b8ffc4096
slot blue is app v1.1.0 a65b8ffc4096
route both blue green
promoted 1.1.0 to slot both at sha256:2a803831aad14b9f8865c489456c1ba3f9a35a6cf8c27857eb97f379f05241df

$ sh tools/probe.sh 10
10 app v1.1.0 a65b8ffc4096

$ sed -n "/upstream app/,/}/p" state/router/nginx.conf
	upstream app {
		server slot-blue:80;
		server slot-green:80;
	}

$ docker ps --format "{{.Names}} {{.Image}}" --filter name=slot-
slot-blue 127.0.0.1:5000/app
slot-green 127.0.0.1:5000/app
```

Rolling means replacing the slots one at a time, and the two probes tell the whole story. The new version comes up on green; the router is pointed at **both**; and a run of ten requests comes back `5 app 1.0.0` and `5 app v1.1.0`. Two versions are serving at the same time, to the same users, for as long as the roll takes.

That is the cost, and it is not a small one. Anything that cannot tolerate it — a changed response format, a database migration that only one of the two versions understands, a session stored in one slot's memory — breaks here, intermittently, for half the requests. The other cost is capacity: while blue is being replaced, one slot is carrying everything, so a service sized with no headroom will be overloaded exactly when it is also deploying.

What rolling buys is that it needs no spare capacity and no extra machinery: two slots in, two slots out, and the router never points anywhere that is not serving. When the second slot comes up on the new version the mixture ends on its own, and the final probe is `10 app v1.1.0`.

The second `route both blue green` looks like a no-op — the upstream is unchanged — and it is not. The slot was removed and recreated, so it has a new address, and the router resolved the old one when it last loaded its configuration. The reload is how the router learns where the slot went. Forget it and every request to blue fails until nginx gives up on it.

## Blue-green

```console runnable
$ printf "%s\n" "- 1.2.0 the health page says ready" >> CHANGELOG.md; sed -i "s/^ok$/ready/" src/health.html; git commit -q -am "fix: the health page says ready"; sh tools/build.sh 1.2.0 HEAD
built 1.2.0 sha256:998fd336ad37f167ab378caa73e60f14d636ac408ed1e3fd4eff63f4661e9596

$ sh tools/deploy.sh blue-green 1.2.0
deploy blue-green 1.2.0 sha256:998fd336ad37f167ab378caa73e60f14d636ac408ed1e3fd4eff63f4661e9596
live slot both, idle slot blue
slot blue is app v1.2.0 bd2984c8b07d
checked blue before any traffic: app v1.2.0 bd2984c8b07d
route to blue
promoted 1.2.0 to slot blue at sha256:998fd336ad37f167ab378caa73e60f14d636ac408ed1e3fd4eff63f4661e9596

$ sh tools/probe.sh 10
10 app v1.2.0 bd2984c8b07d

$ sed -n "/upstream app/,/}/p" state/router/nginx.conf
	upstream app {
		server slot-blue:80;
	}

$ docker exec slot-blue wget -q -O - http://127.0.0.1/
app v1.2.0 bd2984c8b07d
```

Blue-green keeps both versions running and moves **all** the traffic at once. The new version comes up on the idle slot, and then — before any traffic — the deploy asks the slot itself what it is: `checked blue before any traffic: app v1.2.0 bd2984c8b07d`. That is the whole advantage. The new version is up, warm, and answering, and not one user has seen it yet, so there is a place to run checks that would be embarrassing to run in front of people.

Then `route to blue`, one reload, and the upstream has exactly one server in it. The probe is `10 app v1.2.0` with nothing mixed in: every request before the switch got the old version, every request after it got the new one, and no request got a version that was only half-deployed.

The price is a second slot's worth of resources, permanently, because the old version keeps running. That is also the refund: the rollback is another `route to`, a single reload away, with no build, no pull and no wait — which is where this lesson ends up.

## Canary

```console runnable
$ printf "%s\n" "- 1.3.0 the front page brackets the revision" >> CHANGELOG.md; sed -i "s/@REVISION@/(@REVISION@)/" src/index.html.in; git commit -q -am "feat: the front page brackets the revision"; sh tools/build.sh 1.3.0 HEAD
built 1.3.0 sha256:1ecaf7276f8f886752896f9e9d2de4b2bfe937fe7e6ff7d6ed9edbae05dbcb57

$ sh tools/deploy.sh canary 1.3.0
deploy canary 1.3.0 sha256:1ecaf7276f8f886752896f9e9d2de4b2bfe937fe7e6ff7d6ed9edbae05dbcb57
live slot blue, idle slot green
slot green is app v1.3.0 (debfe67bf33e)
route split blue 9 green 1
at one in ten 18 app v1.2.0 bd2984c8b07d
at one in ten 2 app v1.3.0 (debfe67bf33e)
route split blue 1 green 1
at one in two 10 app v1.2.0 bd2984c8b07d
at one in two 10 app v1.3.0 (debfe67bf33e)
route to green
promoted 1.3.0 to slot green at sha256:1ecaf7276f8f886752896f9e9d2de4b2bfe937fe7e6ff7d6ed9edbae05dbcb57

$ sh tools/probe.sh 10
10 app v1.3.0 (debfe67bf33e)

$ cat state/live.txt
blue 1.0.0 sha256:d0ea980b4a5c18acdbe185401400f14829d58cf69524b56a50cf9787fcc8406f
both 1.1.0 sha256:2a803831aad14b9f8865c489456c1ba3f9a35a6cf8c27857eb97f379f05241df
blue 1.2.0 sha256:998fd336ad37f167ab378caa73e60f14d636ac408ed1e3fd4eff63f4661e9596
green 1.3.0 sha256:1ecaf7276f8f886752896f9e9d2de4b2bfe937fe7e6ff7d6ed9edbae05dbcb57
```

A canary sends a small share of real traffic to the new version and leaves it there long enough to learn something. `weight=9` and `weight=1` in the upstream mean nine requests to the live slot for each one to the new one, and the probe says exactly that: `18 app v1.2.0` and `2 app v1.3.0` out of twenty. Then the weights go to `1` and `1` — `10` and `10` — and only then does everything move.

The numbers are exact because there is one worker and nginx's weighted round-robin is deterministic; with several workers, or real traffic, the split is a ratio rather than a promise. What the weights really control is how many people see the new version before you decide, and the decision is the point. A canary is not a slower deploy; it is a deploy with a question attached — error rate, latency, a counter — and nobody is obliged to answer it in twenty requests.

Note what the canary shares with blue-green: both versions are running and the router chooses. The difference is only whether the choice is all-or-nothing or weighted, which is why one script can do both with the same `route.sh`.

## Four ways to refuse

```console runnable
$ sh tools/deploy.sh sideways 1.3.0; echo "strategy exit status $?"
deploy: there is no such strategy: sideways
strategy exit status 1

$ sh tools/deploy.sh blue-green 9.9.9; echo "nothing exit status $?"
deploy: nothing has been built for 9.9.9; there is no digest to promote
nothing exit status 1

$ sh tools/slot.sh blue 1.3.0; echo "tag exit status $?"
slot: 1.3.0 is not a digest; a slot is never deployed from a tag
tag exit status 1

$ sh tools/route.sh to purple; echo "route exit status $?"
route: the router refused the configuration and is still serving the old one
[emerg] host not found in upstream "slot-purple:80" in /etc/nginx/nginx.conf:7
configuration file /etc/nginx/nginx.conf test failed
route exit status 1

$ sh tools/probe.sh 4
4 app v1.3.0 (debfe67bf33e)

$ sed -n "/upstream app/,/}/p" state/router/nginx.conf
	upstream app {
		server slot-green:80;
	}
```

A strategy nobody implemented. A version nothing has been built for. A tag where a digest belongs. A slot that does not exist.

The last of these is the one worth studying: `nginx -t` fails with `host not found in upstream "slot-purple:80"`, `route.sh` says the router is still serving the old configuration, puts the file back as it was, and exits 1. The probe right after it is `4 app v1.3.0` — unchanged — and the upstream on disk still names `slot-green`. Nothing was applied, nothing was half-applied, and the file on disk still describes what is running, which matters because the next person to read it will believe it.

Each refusal costs three lines of shell and a few seconds of thinking. Together they are the difference between a deploy script and a deploy script you would let a pipeline run unattended.

## Going back

```console runnable
$ cat tools/rollback.sh
#!/bin/sh
# rollback.sh — the digest that was live before this one, promoted again
set -e
[ "$(wc -l < state/live.txt)" -gt 1 ] || {
	echo "rollback: there is nothing to roll back to; only one release has been live" >&2
	exit 1
}
prev=$(tail -n 2 state/live.txt | head -n 1)
v=$(echo "$prev" | cut -d" " -f2)
d=$(echo "$prev" | cut -d" " -f3)
live=$(tail -n 1 state/live.txt | cut -d" " -f1)
case $live in
blue) idle=green ;;
*) idle=blue ;;
esac
printf 'rollback to %s %s\n' "$v" "$d"
sh tools/slot.sh "$idle" "$d"
sh tools/route.sh to "$idle"
printf '%s %s %s\n' "$idle" "$v" "$d" >> state/live.txt
printf 'rolled back to %s on slot %s\n' "$v" "$idle"
```

```console runnable
$ tail -n 2 state/live.txt
blue 1.2.0 sha256:998fd336ad37f167ab378caa73e60f14d636ac408ed1e3fd4eff63f4661e9596
green 1.3.0 sha256:1ecaf7276f8f886752896f9e9d2de4b2bfe937fe7e6ff7d6ed9edbae05dbcb57

$ sh tools/rollback.sh
rollback to 1.2.0 sha256:998fd336ad37f167ab378caa73e60f14d636ac408ed1e3fd4eff63f4661e9596
slot blue is app v1.2.0 bd2984c8b07d
route to blue
rolled back to 1.2.0 on slot blue

$ sh tools/probe.sh 6
6 app v1.2.0 bd2984c8b07d

$ crane digest --insecure 127.0.0.1:5000/app:1.2.0
sha256:998fd336ad37f167ab378caa73e60f14d636ac408ed1e3fd4eff63f4661e9596

$ cat state/live.txt
blue 1.0.0 sha256:d0ea980b4a5c18acdbe185401400f14829d58cf69524b56a50cf9787fcc8406f
both 1.1.0 sha256:2a803831aad14b9f8865c489456c1ba3f9a35a6cf8c27857eb97f379f05241df
blue 1.2.0 sha256:998fd336ad37f167ab378caa73e60f14d636ac408ed1e3fd4eff63f4661e9596
green 1.3.0 sha256:1ecaf7276f8f886752896f9e9d2de4b2bfe937fe7e6ff7d6ed9edbae05dbcb57
blue 1.2.0 sha256:998fd336ad37f167ab378caa73e60f14d636ac408ed1e3fd4eff63f4661e9596
```

The ledger's last two lines are the current release and the one before it, so a rollback is: take the previous line, start that digest on the idle slot, and point the router at it. `rollback to 1.2.0 sha256:998fd336ad37…`, the slot answers `app v1.2.0 bd2984c8b07d`, the router switches, and the probe is `6 app v1.2.0`.

Nothing was rebuilt. There was no `git checkout`, no revert, no guessing which commit was the good one — the digest was written down when it was deployed, and `crane digest` shows the registry still serves the same bytes under `1.2.0`. Rolling back to a *version* means hoping the tag still means what it meant; rolling back to a *digest* means the bytes that were running are the bytes that will be running. Lesson [[signing-and-releases]] is what makes the record worth trusting; the record is what makes this one command.

Also notice what the rollback did **not** do: slot-green is still running 1.3.0. It is simply getting no traffic. The bad version is still there to be looked at, with its logs intact, which is the difference between a rollback and a panic.

The ledger grows rather than being rewritten, so `state/live.txt` now ends with `1.3.0` followed by `1.2.0` again, and that is a true account of what happened.

## The pipeline does it

```console runnable
$ cat .github/workflows/deliver.yml
name: deliver
on: push
env:
  # the version the pipeline builds and promotes; a tag would supply it in a real one
  VERSION: "2.0.0"
jobs:
  build:
    runs-on: self-hosted
    steps:
      - name: build and publish the version
        run: |
          cd "$REPO"
          sh tools/build.sh "$VERSION" HEAD
  deploy:
    runs-on: self-hosted
    needs: build
    steps:
      - name: promote the digest that was built
        run: |
          cd "$REPO"
          sh tools/deploy.sh blue-green "$VERSION"
      - name: and see what the front door answers
        run: |
          cd "$REPO"
          sh tools/probe.sh 10

$ act push -l
time="2026-10-21T15:10:08Z" level=info msg="Using docker host 'unix:///var/run/docker.sock', and daemon socket 'unix:///var/run/docker.sock'"
Stage  Job ID  Job name  Workflow name  Workflow file  Events
0      build   build     deliver        deliver.yml    push  
1      deploy  deploy    deliver        deliver.yml    push  

$ act push --job build -P self-hosted=-self-hosted --env REPO="$PWD" > ../buildonly.log 2>&1; echo "act exit status $?"
act exit status 0

$ grep -E "Run Set up job|  \| |Job succeeded" ../buildonly.log
[deliver/build] ⭐ Run Set up job
[deliver/build]   | built 2.0.0 sha256:22d580381a40f0750abddecf2d064cf0357e6d98635750168595fdc92020f980
[deliver/build] 🏁  Job succeeded
```

The workflow has two jobs and `deploy` has `needs: build`, which `act push -l` shows as stages: `build` is stage 0, `deploy` is stage 1. Selecting one job with `--job build` runs that job alone — one `Set up job`, one `Job succeeded`, and the version is built and pushed and nothing is deployed.

```console runnable
$ act push --job deploy -P self-hosted=-self-hosted --env REPO="$PWD" > ../pipeline.log 2>&1; echo "act exit status $?"
act exit status 0

$ grep -E "Run Set up job|  \| |Job succeeded" ../pipeline.log
[deliver/build] ⭐ Run Set up job
[deliver/build]   | built 2.0.0 sha256:22d580381a40f0750abddecf2d064cf0357e6d98635750168595fdc92020f980
[deliver/build] 🏁  Job succeeded
[deliver/deploy] ⭐ Run Set up job
[deliver/deploy]   | deploy blue-green 2.0.0 sha256:22d580381a40f0750abddecf2d064cf0357e6d98635750168595fdc92020f980
[deliver/deploy]   | live slot blue, idle slot green
[deliver/deploy]   | slot green is app v2.0.0 (debfe67bf33e)
[deliver/deploy]   | checked green before any traffic: app v2.0.0 (debfe67bf33e)
[deliver/deploy]   | route to green
[deliver/deploy]   | promoted 2.0.0 to slot green at sha256:22d580381a40f0750abddecf2d064cf0357e6d98635750168595fdc92020f980
[deliver/deploy]   | 10 app v2.0.0 (debfe67bf33e)
[deliver/deploy] 🏁  Job succeeded
```

And `--job deploy` runs **two** jobs. `--job` selects a job to run, not a job to run instead of its dependencies, so `needs: build` pulls the build in: build stage first, then deploy, and the digest the deploy promotes is the one the build just published. This is the right behaviour and it surprises people once: there is no flag that means "deploy without building", because a workflow that could skip its own `needs` would be a workflow whose arrows mean nothing. [[ci-fundamentals]] described the dependency graph; this is what selecting a node in it actually does.

Both builds of `2.0.0` printed the same digest, which is not luck: the commit, the build arguments and the context are identical, so the second build is a cache hit and the manifest is byte for byte the one already in the registry. A later lesson in this module leans on that property deliberately.

```console runnable
$ sh tools/probe.sh 6
6 app v2.0.0 (debfe67bf33e)

$ cat state/live.txt
blue 1.0.0 sha256:d0ea980b4a5c18acdbe185401400f14829d58cf69524b56a50cf9787fcc8406f
both 1.1.0 sha256:2a803831aad14b9f8865c489456c1ba3f9a35a6cf8c27857eb97f379f05241df
blue 1.2.0 sha256:998fd336ad37f167ab378caa73e60f14d636ac408ed1e3fd4eff63f4661e9596
green 1.3.0 sha256:1ecaf7276f8f886752896f9e9d2de4b2bfe937fe7e6ff7d6ed9edbae05dbcb57
blue 1.2.0 sha256:998fd336ad37f167ab378caa73e60f14d636ac408ed1e3fd4eff63f4661e9596
green 2.0.0 sha256:22d580381a40f0750abddecf2d064cf0357e6d98635750168595fdc92020f980

$ cat state/releases.txt
1.0.0 sha256:d0ea980b4a5c18acdbe185401400f14829d58cf69524b56a50cf9787fcc8406f 146f62c971a35984115a79fcbb71a984be5771a9
1.1.0 sha256:2a803831aad14b9f8865c489456c1ba3f9a35a6cf8c27857eb97f379f05241df a65b8ffc40968ba3a14699697e09a97f47714e9c
1.2.0 sha256:998fd336ad37f167ab378caa73e60f14d636ac408ed1e3fd4eff63f4661e9596 bd2984c8b07d18dae51945e4a14834ad8b1a190b
1.3.0 sha256:1ecaf7276f8f886752896f9e9d2de4b2bfe937fe7e6ff7d6ed9edbae05dbcb57 debfe67bf33e22ba9878ccf9044189239184980e
2.0.0 sha256:22d580381a40f0750abddecf2d064cf0357e6d98635750168595fdc92020f980 debfe67bf33e22ba9878ccf9044189239184980e
2.0.0 sha256:22d580381a40f0750abddecf2d064cf0357e6d98635750168595fdc92020f980 debfe67bf33e22ba9878ccf9044189239184980e

$ docker ps --format "{{.Names}} {{.Image}}" --filter name=slot-
slot-green 127.0.0.1:5000/app
slot-blue 127.0.0.1:5000/app
```

The front door answers `app v2.0.0 (debfe67bf33e)`, the ledger is a history of six promotions, and `state/releases.txt` lists every digest this repository has ever published, including `2.0.0` twice — once from each run — with the same digest both times.

Two slots, one router and a counted probe are enough to practise every strategy a platform will offer you later under a longer name, and the thing worth taking from the exercise is the shape they share: bring the new version up somewhere nobody is looking, prove it answers, and only then decide what the router does. [[testing-in-pipelines]] is where the proving gets serious.

The next lesson keeps the same artifact and asks a different question: who is allowed to promote it, into which environment, and what has to be written down before the promotion is permitted.
```task
id: dep-the-switch-nobody-saw
title: The switch nobody saw
goal: |
  `~/lab/delivery/promoting` holds the lab: a project in `work` whose tools build an image, start a slot from a digest, point the router at slots and probe the front door; a registry on `127.0.0.1:5000`; a router on `127.0.0.1:8080`; and `1.0.0` live on slot blue, which leaves green idle.

  Promote a new version so that no request ever sees a half-deployed service. Build `1.1.0` from `HEAD`, bring it up on the idle slot, satisfy yourself that it answers *before* any traffic reaches it, and then move the front door to it. Write four files in the lab directory:

  - `before.txt`: the counted answers from five requests to the front door, taken before anything changed;
  - `private.txt`: what the new slot answered when you asked it directly, while the front door was still on the old one;
  - `after.txt`: the counted answers from five requests to the front door once the switch was done;
  - `digest.txt`: the digest the new slot is running, in `sha256:…` form and nothing else on the line.

  The front door must end up pointing at the new slot and nothing else.
hints:
  - '`sh tools/build.sh 1.1.0 HEAD` builds, pushes, and writes the digest into `state/digest-1.1.0.txt`.'
  - '`sh tools/slot.sh green <digest>` starts the idle slot and does not return until it answers.'
  - 'A slot can be asked directly without going through the router: `docker exec slot-green wget -q -O - http://127.0.0.1/`.'
  - '`sh tools/route.sh to green` points the front door at one slot.'
  - '`sh tools/probe.sh 5` counts five answers.'
checks:
  - name: The front door was on the old version to start with
    run: 'cd /home/learner/lab/delivery/promoting && [ "$(wc -l < before.txt)" = "1" ] && grep -c "app 1.0.0" before.txt'
    expect: "1"
  - name: The new slot answered before any traffic
    run: 'cd /home/learner/lab/delivery/promoting && grep -c "app 1.1.0" private.txt'
    expect: "1"
  - name: And it was the idle slot that was used
    run: 'cd /home/learner/lab/delivery/promoting && docker inspect --format "{{.Config.Image}}" slot-green | grep -c "@$(cat digest.txt)$"'
    expect: "1"
  - name: The digest is the one the registry serves for the tag
    run: 'cd /home/learner/lab/delivery/promoting && grep -qE "^sha256:[0-9a-f]{64}$" digest.txt && [ "$(cat digest.txt)" = "$(crane digest --insecure 127.0.0.1:5000/app:1.1.0)" ] && echo the-same || echo different'
    expect: "the-same"
  - name: Every answer after the switch is the new version
    run: 'cd /home/learner/lab/delivery/promoting && [ "$(wc -l < after.txt)" = "1" ] && grep -c "app 1.1.0" after.txt'
    expect: "1"
  - name: And the old slot is no longer in the upstream
    run: 'cd /home/learner/lab/delivery/promoting && grep -c "server slot-blue" work/state/router/nginx.conf; true'
    expect: "0"
  - name: And that slot is the new one
    run: 'cd /home/learner/lab/delivery/promoting && grep -c "server slot-green:80;" work/state/router/nginx.conf'
    expect: "1"
setup: |
  DEPLOY_DIR=/home/learner/lab/delivery/promoting
  @include shared/deploy-start.sh
solution: |
  D=/home/learner/lab/delivery/promoting
  cd $D/work
  sh tools/probe.sh 5 > $D/before.txt
  sh tools/build.sh 1.1.0 HEAD
  sh tools/slot.sh green "$(cat state/digest-1.1.0.txt)"
  docker exec slot-green wget -q -O - http://127.0.0.1/ > $D/private.txt
  sh tools/route.sh to green
  sh tools/probe.sh 5 > $D/after.txt
  cp state/digest-1.1.0.txt $D/digest.txt
```
```task
id: dep-the-canary-and-its-weights
title: The canary and its weights
goal: |
  `~/lab/delivery/weighing` holds the same lab, with `1.0.0` live on slot blue.

  Let a small share of the traffic see a new version before all of it does. Build `1.1.0` from `HEAD`, bring it up on the idle slot, and run it at one request in ten, then at one in two, counting twenty answers at each setting, before finally giving it everything. Write four files in the lab directory:

  - `ten.txt`: the counted answers from twenty requests while the new version was getting one in ten;
  - `two.txt`: the counted answers from twenty requests while it was getting one in two;
  - `conf.txt`: the upstream block the router was serving at one in two;
  - `final.txt`: the counted answers from six requests once the new version had all of the traffic.

  A weighted upstream is two servers with weights, and the router's configuration is in `state/router/nginx.conf`.
hints:
  - '`sh tools/route.sh split blue 9 green 1` is nine requests to blue for each one to green.'
  - '`sh tools/probe.sh 20` counts twenty answers.'
  - 'The upstream block can be cut out with `sed -n "/upstream app/,/}/p"`.'
  - 'One in two is two equal weights, which is what `both` would also give you.'
  - 'Giving the new version everything is the same `route.sh to` as any other switch.'
checks:
  - name: Both versions answered at one in ten
    run: 'cd /home/learner/lab/delivery/weighing && wc -l < ten.txt'
    expect: "2"
  - name: And the old one answered far more of them
    run: 'cd /home/learner/lab/delivery/weighing && a=$(awk "/app 1.0.0/ { print \$1 }" ten.txt); b=$(awk "/app 1.1.0/ { print \$1 }" ten.txt); [ "$a" -gt "$b" ] && [ "$b" -gt 0 ] && echo mostly-the-old-one || echo no'
    expect: "mostly-the-old-one"
  - name: At one in two they answered the same number
    run: 'cd /home/learner/lab/delivery/weighing && a=$(awk "/app 1.0.0/ { print \$1 }" two.txt); b=$(awk "/app 1.1.0/ { print \$1 }" two.txt); [ "$a" = "$b" ] && [ "$a" -gt 0 ] && echo evenly || echo no'
    expect: "evenly"
  - name: The configuration at one in two had two equal weights
    run: 'cd /home/learner/lab/delivery/weighing && grep -c "weight=1" conf.txt'
    expect: "2"
  - name: The new version ended with all of it
    run: 'cd /home/learner/lab/delivery/weighing && [ "$(wc -l < final.txt)" = "1" ] && grep -c "app 1.1.0" final.txt'
    expect: "1"
  - name: And the old slot is out of the upstream
    run: 'cd /home/learner/lab/delivery/weighing && grep -c "server slot-blue" work/state/router/nginx.conf; true'
    expect: "0"
setup: |
  DEPLOY_DIR=/home/learner/lab/delivery/weighing
  @include shared/deploy-start.sh
solution: |
  D=/home/learner/lab/delivery/weighing
  cd $D/work
  sh tools/build.sh 1.1.0 HEAD
  sh tools/slot.sh green "$(cat state/digest-1.1.0.txt)"
  sh tools/route.sh split blue 9 green 1
  sh tools/probe.sh 20 > $D/ten.txt
  sh tools/route.sh split blue 1 green 1
  sh tools/probe.sh 20 > $D/two.txt
  sed -n "/upstream app/,/}/p" state/router/nginx.conf > $D/conf.txt
  sh tools/route.sh to green
  sh tools/probe.sh 6 > $D/final.txt
```
```task
id: dep-the-rollback-by-digest
title: The rollback that rebuilds nothing
goal: |
  `~/lab/delivery/reverting` holds the same lab, with `1.0.0` live on slot blue.

  Promote a version, decide it was a mistake, and go back to the bytes that were running before. Build `1.1.0` from `HEAD`, promote it with the blue-green strategy, then roll back. Write four files in the lab directory:

  - `back.txt`: the counted answers from six requests to the front door after the rollback;
  - `live.txt`: a copy of the ledger of what has been live;
  - `releases.txt`: a copy of the ledger of what has been published;
  - `digest.txt`: the digest the front door is serving after the rollback, in `sha256:…` form and nothing else on the line.

  Nothing may be rebuilt to get back: the digest is already written down, and the registry still has it.
hints:
  - '`sh tools/deploy.sh blue-green 1.1.0` does the whole promotion and appends a line to `state/live.txt`.'
  - '`sh tools/rollback.sh` takes the line before the last one and promotes that digest again.'
  - 'The two ledgers are `state/live.txt` and `state/releases.txt`.'
  - 'The digest now being served is the last field of the last line of the live ledger.'
checks:
  - name: The front door is back on the old version
    run: 'cd /home/learner/lab/delivery/reverting && [ "$(wc -l < back.txt)" = "1" ] && grep -c "app 1.0.0" back.txt'
    expect: "1"
  - name: Three releases have been live
    run: 'cd /home/learner/lab/delivery/reverting && wc -l < live.txt'
    expect: "3"
  - name: And the service came back to the bytes it started on
    run: 'cd /home/learner/lab/delivery/reverting && [ "$(wc -l < live.txt)" = "3" ] && [ "$(head -n 1 live.txt | cut -d" " -f3)" = "$(tail -n 1 live.txt | cut -d" " -f3)" ] && echo the-same-digest || echo something-else'
    expect: "the-same-digest"
  - name: Only two versions were ever published
    run: 'cd /home/learner/lab/delivery/reverting && wc -l < releases.txt'
    expect: "2"
  - name: The registry still serves the digest that came back
    run: 'cd /home/learner/lab/delivery/reverting && grep -qE "^sha256:[0-9a-f]{64}$" digest.txt && crane digest --insecure "127.0.0.1:5000/app@$(cat digest.txt)"'
    match: "^sha256:[0-9a-f]{64}$"
  - name: And the slot the router points at is running it
    run: 'cd /home/learner/lab/delivery/reverting && s=$(sed -n "s/.*server slot-\([a-z]*\):80.*/\1/p" work/state/router/nginx.conf); docker inspect --format "{{.Config.Image}}" "slot-$s" | grep -c "@$(cat digest.txt)$"'
    expect: "1"
  - name: The version that was rolled back is still running somewhere
    run: 'cd /home/learner/lab/delivery/reverting && docker ps --format "{{.Names}}" --filter name=slot- | wc -l'
    expect: "2"
setup: |
  DEPLOY_DIR=/home/learner/lab/delivery/reverting
  @include shared/deploy-start.sh
solution: |
  D=/home/learner/lab/delivery/reverting
  cd $D/work
  sh tools/build.sh 1.1.0 HEAD
  sh tools/deploy.sh blue-green 1.1.0
  sh tools/rollback.sh
  sh tools/probe.sh 6 > $D/back.txt
  cp state/live.txt $D/live.txt
  cp state/releases.txt $D/releases.txt
  tail -n 1 state/live.txt | cut -d" " -f3 > $D/digest.txt
```
```task
id: dep-the-pipeline-promotes
title: The pipeline promotes it
goal: |
  `~/lab/delivery/delivering` holds the same lab, and `.github/workflows/deliver.yml` has two jobs: `build`, which builds and publishes the version in its environment, and `deploy`, which promotes it and needs `build`.

  Run the delivery from the workflow rather than by hand, and find out what asking for one job gets you. List what the workflow would run for a push, then run the `deploy` job, then write four files in the lab directory:

  - `jobs.txt`: the table of jobs and stages the listing printed;
  - `run.txt`: everything the run printed, both streams;
  - `front.txt`: the counted answers from five requests to the front door once the run was over;
  - `digest.txt`: the digest the pipeline promoted, in `sha256:…` form and nothing else on the line.

  The jobs run on the machine, so the run needs `-P self-hosted=-self-hosted` and the repository path in `REPO`.
hints:
  - '`act push -l` lists the jobs and the stage each one is in, without running anything.'
  - '`act push --job deploy` selects a job by its id.'
  - 'The version the workflow builds is in its `env:` block, and the build writes the digest into `state/`.'
  - 'The ledger''s last line is what was promoted last.'
checks:
  - name: The listing shows the build in the first stage
    run: 'cd /home/learner/lab/delivery/delivering && grep -cE "^0 +build" jobs.txt'
    expect: "1"
  - name: And the deploy in the second
    run: 'cd /home/learner/lab/delivery/delivering && grep -cE "^1 +deploy" jobs.txt'
    expect: "1"
  - name: Asking for the deploy ran two jobs
    run: 'cd /home/learner/lab/delivery/delivering && grep -c "Job succeeded" run.txt'
    expect: "2"
  - name: The build was one of them
    run: 'cd /home/learner/lab/delivery/delivering && grep -c "built 2.0.0" run.txt'
    expect: "1"
  - name: The front door is serving what the pipeline built
    run: 'cd /home/learner/lab/delivery/delivering && [ "$(wc -l < front.txt)" = "1" ] && grep -c "app 2.0.0" front.txt'
    expect: "1"
  - name: The digest is the one the registry serves for that version
    run: 'cd /home/learner/lab/delivery/delivering && grep -qE "^sha256:[0-9a-f]{64}$" digest.txt && [ "$(cat digest.txt)" = "$(crane digest --insecure 127.0.0.1:5000/app:2.0.0)" ] && echo the-same || echo different'
    expect: "the-same"
  - name: And the ledger says it was promoted
    run: 'cd /home/learner/lab/delivery/delivering && tail -n 1 work/state/live.txt | grep -c " 2.0.0 $(cat digest.txt)$"'
    expect: "1"
setup: |
  DEPLOY_DIR=/home/learner/lab/delivery/delivering
  @include shared/deploy-start.sh
solution: |
  D=/home/learner/lab/delivery/delivering
  cd $D/work
  act push -l > $D/jobs.txt 2>&1
  act push --job deploy -P self-hosted=-self-hosted --env REPO="$PWD" > $D/run.txt 2>&1
  sh tools/probe.sh 5 > $D/front.txt
  cp state/digest-2.0.0.txt $D/digest.txt
```
```quiz
id: dep-what-rolling-costs
question: "During the rolling deploy, a run of ten requests came back as `5 app 1.0.0` and `5 app v1.1.0`. The service never returned an error and the deploy was a success. What has this strategy actually committed you to?"
options:
  - id: a
    text: "Both versions serving real traffic at the same time for as long as the roll takes, so every change must be compatible with the one before it, and the service must work with one slot's worth of capacity while the other is replaced"
    correct: true
  - id: b
    text: "A brief outage between the two slot replacements, which the probe happened to miss because ten requests is too small a sample"
  - id: c
    text: "Nothing in particular — the mixture is an artifact of the lab's single worker, and a real router sends every request to the newest slot it knows about"
  - id: d
    text: "Twice the resources of blue-green, because both slots run the new version while the old one is kept on standby for the rollback"
explanation: |
  The mixture is not a flaw in the lab; it is what rolling *is*. Requests are being answered by two different builds of the software, chosen by whichever upstream the router picks next, and that is fine only if the two builds agree about everything a client can observe: the shape of the response, the meaning of the data, the schema underneath. The lesson's two versions differ by one character on the front page, so nothing breaks — a changed response format, a migration only one version understands, or state kept in a slot's memory would break for half the requests, intermittently, which is the worst kind of broken. The second commitment is capacity: for the length of the roll one slot carries everything. Answer **b** describes what rolling exists to avoid; the probe shows no failures because there were none. Answer **c** is wrong twice: the worker count affects how evenly the split lands, not whether there is one, and a router has no idea which slot is "newest" — it has an upstream list. Answer **d** has the resource story backwards: rolling needs no spare slot, and blue-green is the one paying for a second copy.
```
```quiz
id: dep-why-a-digest-not-a-tag
question: "`slot.sh` refuses anything that is not a digest: `slot: 1.3.0 is not a digest; a slot is never deployed from a tag`. The registry has `app:1.3.0` and it resolves correctly. Why refuse the tag?"
options:
  - id: a
    text: "A tag is a mutable pointer, so a slot started from one is a slot nobody can describe afterwards: what it is running depends on when it started, and the record of the deployment would name something that may since have changed"
    correct: true
  - id: b
    text: "Because pulling by tag always goes to the network while pulling by digest can be served from the local store, so a tag would make the deploy slower and less reliable"
  - id: c
    text: "Because a tag can name a multi-platform index rather than an image, and a container can only be started from a single manifest"
  - id: d
    text: "Because tags are not available over plain HTTP registries, so `127.0.0.1:5000` can only be addressed by digest"
explanation: |
  The previous lesson moved a tag on purpose and watched the old image stay reachable by digest, and this is the consequence drawn out. `1.3.0` answers today; the question a deployment has to survive is "what is slot green running?", asked next week by someone holding only the ledger. If the ledger says a tag, the honest answer is "whatever `1.3.0` meant at the time", which is not an answer. If it says a digest, the answer is a specific set of bytes that the registry can still produce — which is what makes the rollback in this lesson one command and no rebuild. Answer **b** gets the mechanics wrong: both forms consult the registry, and a digest pull is not faster. Answer **c** describes a real thing that Docker handles by selecting a matching manifest from the index automatically; it is not why the tool refuses. Answer **d** is simply false — tags work fine here, which is how `crane digest` resolves one in the very next command.
```
```quiz
id: dep-what-a-reload-is
question: "`route.sh` runs `nginx -t` before `nginx -s reload`, and then waits for the number of worker processes to come back to one. What are those two steps protecting against?"
options:
  - id: a
    text: "The test catches a configuration the router cannot load — a slot that does not exist, say — while the old one is still serving; the wait exists because a reload is not instant, and until the old worker exits it can still answer requests with the configuration being replaced"
    correct: true
  - id: b
    text: "The test checks the configuration's syntax and the wait is for nginx to reopen its log files, which is what the reload signal actually does"
  - id: c
    text: "Both guard against the same thing: a reload replaces the master process, so the test makes sure the new master can start and the wait makes sure the old one has released the port"
  - id: d
    text: "Neither is necessary with a single worker; they are there so the script behaves the same way when the worker count is raised"
explanation: |
  `nginx -t` loads the configuration and reports what it finds without disturbing the running service, which is why the refused `route.sh to purple` leaves the probe answering normally — nginx never accepted the bad file, and the script put the old one back on disk so the file still describes what is running. The reload is the subtler half: the master keeps running and keeps the listening socket, starts a worker with the new configuration, and asks the old worker to finish its in-flight work and exit. Both are briefly alive, so a probe fired immediately after the reload measures a router in two minds — which is exactly how a weighted split comes out 7 to 3 instead of 5 to 5 and makes a lesson irreproducible. Answer **b** describes a different signal; `reload` is `SIGHUP` and reopening logs is `SIGUSR1`. Answer **c** invents a master replacement that does not happen, which is precisely why a reload has no downtime. Answer **d** is wrong in both directions: the race exists with one worker too, and the test has nothing to do with worker count.
```
```quiz
id: dep-what-job-selects
question: "The workflow has `build` and `deploy`, with `needs: build` on the deploy. `act push --job deploy` printed `Job succeeded` twice and the build's output appeared first. What does `--job` select?"
options:
  - id: a
    text: "A job to run, together with everything that job needs: `needs` is part of the graph, so selecting a node selects the path to it, and there is no option that would run a job while skipping its dependencies"
    correct: true
  - id: b
    text: "A job to run instead of the whole workflow, with dependencies ignored; the build ran because `act` always runs stage 0 before anything else"
  - id: c
    text: "A filter on the output rather than on execution: every job always runs, and `--job` only decides which one's logs are printed"
  - id: d
    text: "The job to run last; earlier jobs run because they are earlier in the file, and reordering the two jobs would have run only the deploy"
explanation: |
  `needs` is not documentation. It is the statement that this job's inputs are produced by another job, and a runner that honoured a request to skip it would be running a workflow whose arrows mean nothing — so `--job deploy` runs the build and then the deploy, and the digest the deploy promotes is the one the build just published. `act push -l` shows why in one line each: build is stage 0, deploy is stage 1. Answer **b** gets the right behaviour for the wrong reason, and the reason matters: a job in stage 0 that nothing in the selection depends on is not run. Answer **c** describes something no runner does — jobs cost real time and money, and nothing runs them speculatively to decide what to print. Answer **d** confuses file order with dependency order; jobs in a workflow file are a set, not a sequence, which is the whole reason `needs` exists.
```
