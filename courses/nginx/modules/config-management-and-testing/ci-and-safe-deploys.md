---
id: ci-and-safe-deploys
title: "CI, version control and safe deploys"
summary: "Gather the checks into one script and run it in a CI job on the official image of the version production runs. Keep the configuration in git, then deploy it with a script that refuses uncommitted files, tests, reloads, waits until nginx serves the new version and rolls back when it does not. Watch it catch a reload the master refused because a port was taken, which nginx -t cannot see, and find drift between the repository, the disk and the running server."
minutes: 45
objectives:
  - "Gather nginx -t, gixy-ng and the HTTP tests into one script with one exit status"
  - "Run it in a CI job inside the official nginx image of the production version"
  - "Keep the configuration in git, and know what etckeeper adds on the server"
  - "Deploy with a script that refuses uncommitted changes, tests, reloads, checks the served version and rolls back"
  - "Find drift between the repository, the files in /etc/nginx and what the running nginx serves"
sources:
  - title: "GitHub Actions: Workflow syntax (jobs.<job_id>.container)"
    url: https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax
  - title: "GitHub Actions: Workflow commands (GITHUB_PATH)"
    url: https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-commands
  - title: "actions/checkout"
    url: https://github.com/actions/checkout
  - title: "nginx on Docker Hub (the official image and its tags)"
    url: https://hub.docker.com/_/nginx
  - title: "etckeeper"
    url: https://etckeeper.branchable.com/
  - title: "nginx: Command-line parameters (-t, -T, -q, -s)"
    url: https://nginx.org/en/docs/switches.html
  - title: "Caddy: API (POST /load)"
    url: https://caddyserver.com/docs/api
  - title: "Traefik: File provider (watch)"
    url: https://doc.traefik.io/traefik/reference/install-configuration/providers/others/file/
---

## The project again

This lesson starts from the last lesson's project and adds a file for http-wide settings, a script that runs every check, a back end for CI and a deploy script. The block below writes the project; its first five files are the last lesson's, unchanged, and the later sections add the rest.

```sh runnable
nlab backends 1 > /dev/null
mkdir -p ~/lab/shop/conf.d ~/lab/shop/snippets ~/lab/shop/env ~/lab/shop/ci
tee ~/lab/shop/nginx.conf > /dev/null <<'EOF'
# nginx.conf for tests: a private nginx in this directory, as in module 2
worker_processes 1;
pid logs/nginx.pid;
error_log logs/error.log notice;

events {
    worker_connections 64;
}

http {
    include /etc/nginx/mime.types;
    default_type application/octet-stream;
    access_log logs/access.log;

    client_body_temp_path temp/client_body;
    proxy_temp_path temp/proxy;
    fastcgi_temp_path temp/fastcgi;
    uwsgi_temp_path temp/uwsgi;
    scgi_temp_path temp/scgi;

    include conf.d/*.conf;
}
EOF
printf 'listen 127.0.0.1:8092;\n' > ~/lab/shop/env/shop-listen.conf
printf 'add_header X-Content-Type-Options nosniff always;\nadd_header Referrer-Policy strict-origin-when-cross-origin always;\n' > ~/lab/shop/snippets/security-headers.conf
tee ~/lab/shop/conf.d/shop.example.test.conf > /dev/null <<'EOF'
upstream shop_app {
    server 127.0.0.1:8081;
    keepalive 8;
}

server {
    include env/shop-listen.conf;
    server_name shop.example.test;
    include snippets/security-headers.conf;

    location = /health {
        return 200 "ok\n";
    }

    location /old/ {
        rewrite ^/old/(.*)$ /new/$1 permanent;
    }

    location = /robots.txt {
        expires 1d;
        return 200 "User-agent: *\nDisallow: /api/\n";
    }

    location /api/ {
        proxy_pass http://shop_app;
    }
}
EOF
tee ~/lab/shop/test.sh > /dev/null <<'EOF'
# test.sh: start a private nginx with this project's files, test it over HTTP, stop it
P=$(cd "$(dirname "$0")" && pwd)
B=http://shop.example.test:8092
failures=0

stop() {
    nginx -p "$P" -c nginx.conf -e logs/error.log -s quit 2>/dev/null
    i=0
    while [ -e "$P/logs/nginx.pid" ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done
}

mkdir -p "$P/logs" "$P/temp"
out=$(nginx -t -q -p "$P" -c nginx.conf -e logs/error.log 2>&1)
if [ $? -ne 0 ] || [ -n "$out" ]; then
    printf '%s\n' "$out"
    echo "nginx -t failed"
    exit 2
fi
nginx -p "$P" -c nginx.conf -e logs/error.log || exit 2
trap stop EXIT
trap 'exit 1' INT TERM

i=0
until curl -sS -m 1 -o /dev/null --resolve shop.example.test:8092:127.0.0.1 "$B/health" 2>/dev/null || [ $i -ge 40 ]; do
    i=$((i+1)); sleep 0.25
done

get() {
    curl -sS -m 5 --resolve shop.example.test:8092:127.0.0.1 -o /dev/null -w "$1" "$B$2"
}

check() {
    if [ "$2" = "$3" ]; then
        echo "ok   $1"
    else
        echo "FAIL $1: expected [$3], got [$2]"
        failures=$((failures+1))
    fi
}

check "health answers 200" "$(get '%{http_code}' /health)" "200"
check "nosniff on /health" "$(get '%header{x-content-type-options}' /health)" "nosniff"
check "old links redirect for good" "$(get '%{http_code} %{redirect_url}' /old/page)" "301 $B/new/page"
check "robots.txt cached a day" "$(get '%header{cache-control}' /robots.txt)" "max-age=86400"
check "api reaches the app" "$(get '%header{x-app}' /api/)" "app1"

echo "$failures failed"
[ "$failures" -eq 0 ]
EOF
printf '# 00-http.conf: settings for every server in http\nserver_tokens off;\n' > ~/lab/shop/conf.d/00-http.conf
printf 'logs/\ntemp/\n' > ~/lab/shop/.gitignore
```

- **`conf.d/00-http.conf`** holds http-wide settings, as the first lesson of this module recommended; `server_tokens off;` stops nginx from putting its version in the `Server` header and error pages. Deployed, it lands in `/etc/nginx/conf.d/` and applies to every server.
- **`.gitignore`** keeps the test runs' `logs/` and `temp/` out of the repository.

## One script for every check

Each tool has its own command and its own idea of failure. A single script runs them in order and turns them into one exit status, so a person, a git hook and a CI job all run the same thing:

```sh runnable
tee ~/lab/shop/ci.sh > /dev/null <<'EOF'
# ci.sh: every check on this project, in order; exit status 0 only if all pass
P=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$P/logs" "$P/temp"

echo "== nginx version"
nginx -v 2>&1

echo "== nginx -t, warnings fail"
out=$(nginx -t -q -p "$P" -c nginx.conf -e logs/error.log 2>&1)
if [ $? -ne 0 ] || [ -n "$out" ]; then
    printf '%s\n' "$out"
    exit 1
fi

echo "== gixy, MEDIUM and HIGH"
nginx -T -q -p "$P" -c nginx.conf -e logs/error.log > "$P/logs/dump.conf"
# worker_rlimit_nofile belongs to the main nginx.conf, which this repository does not manage
if gixy -f text -ll --skips worker_rlimit_nofile_vs_connections "$P/logs/dump.conf" > "$P/logs/gixy.txt"; then
    echo "no findings"
else
    cat "$P/logs/gixy.txt"
    exit 1
fi

echo "== HTTP tests"
sh "$P/test.sh" || exit 1

echo "== all checks passed"
EOF
```

- **`nginx -v`** first, so every log says which version was tested.
- **The strict `nginx -t`** from the last lesson.
- **`nginx -T -q ... > logs/dump.conf`**: `-T` tests and prints every file the configuration read, each after a `# configuration file NAME:` line; `-q` drops the success lines, not the dump. gixy reads the dump, includes and all.
- **`gixy -f text -ll --skips worker_rlimit_nofile_vs_connections`**: findings rated `MEDIUM` or higher fail the step, as in [[hardening-nginx]]. The test harness sets `worker_connections 64` and the main `nginx.conf` is not in this repository, so that one check is skipped by name, with the reason written next to it.
- **`sh "$P/test.sh"`**: the HTTP tests. Policy audits with crossplane, as in this module's third lesson, would be one more step here.

```console runnable
$ sh ~/lab/shop/ci.sh; echo "exit $?"
== nginx version
nginx version: nginx/1.31.8
== nginx -t, warnings fail
== gixy, MEDIUM and HIGH
no findings
== HTTP tests
ok   health answers 200
ok   nosniff on /health
ok   old links redirect for good
ok   robots.txt cached a day
ok   api reaches the app
0 failed
== all checks passed
exit 0
```
<!-- capture: the version line, no gixy findings, five ok lines and exit 0 -->

## The same checks in CI

A CI job runs `ci.sh` on every push, on a machine that has none of the node's tools. The official nginx image provides the most important one, the nginx binary of the exact production version: its tags follow nginx's releases, so `nginx:1.31.8` is 1.31.8 on Debian, with `curl` included.

```yaml
# .github/workflows/nginx.yml
name: nginx
on: [push, pull_request]

jobs:
  check:
    runs-on: ubuntu-24.04
    container: nginx:1.31.8
    steps:
      - uses: actions/checkout@v7
      - name: Tools
        run: |
          apt-get update
          apt-get install -y --no-install-recommends python3-venv
          python3 -m venv /opt/ci
          /opt/ci/bin/pip install gixy-ng==0.2.61
          echo /opt/ci/bin >> "$GITHUB_PATH"
      - name: A stand-in for app1
        run: nginx -c "$PWD/ci/backend.conf"
      - name: Checks
        run: sh ci.sh
```

- **`runs-on: ubuntu-24.04`**: a GitHub-hosted Linux runner; job containers need a Linux runner.
- **`container: nginx:1.31.8`**: "a container to run any steps in a job that don't already specify a container". Every `run` step executes inside the image, as root, with the repository checked out into the workspace. Pin the full version: `nginx:latest` or `nginx:mainline` would move under you and test a version production does not run.
- **`actions/checkout@v7`** checks the repository out into the workspace.
- **The `Tools` step** installs Python's venv module from Debian, creates a virtual environment and installs gixy-ng at a pinned version. Writing a directory to **`$GITHUB_PATH`** adds it to `PATH` for the following steps, so `ci.sh` finds `gixy`.
- **`A stand-in for app1`**: the tests expect a back end on 127.0.0.1:8081 that answers with `X-App: app1`. A CI job has no `nlab`, so a second nginx plays that part:

```sh runnable
tee ~/lab/shop/ci/backend.conf > /dev/null <<'EOF'
# ci/backend.conf: a stand-in for app1 on 127.0.0.1:8081, for CI only
pid /tmp/backend.pid;
error_log /tmp/backend-error.log;

events {}

http {
    access_log off;
    server {
        listen 127.0.0.1:8081;
        location / {
            add_header X-App app1;
            return 200 "app1\n";
        }
    }
}
EOF
```

`nginx -c FILE` starts it in the background and returns. In the container the job runs as root, so this nginx and the private one in `test.sh` start their workers as the image's `nginx` user, and the default temporary paths under `/var/cache/nginx` exist. On GitLab CI the same job is an `image: nginx:1.31.8` key and a `script:` list with the same commands.

## The configuration in git

The repository is the source of truth: what is in `main` is what should run. Put it under version control:

```console runnable
$ git init -q -b main ~/lab/shop; git -C ~/lab/shop config user.name learner; git -C ~/lab/shop config user.email learner@example.test; git -C ~/lab/shop add -A; git -C ~/lab/shop commit -qm "shop site, tests and CI"; git -C ~/lab/shop log --oneline
3f2a9c1 shop site, tests and CI
```
<!-- capture: one commit; the hash differs on every run -->

- **`git init -q -b main`** creates the repository with `main` as its first branch, quietly.
- **`config user.name` and `user.email`** without `--global` apply to this repository only.
- **`add -A`** stages every file not ignored; `logs/` and `temp/` stay out.

What belongs in the repository: site files, snippets, http-wide settings, the test harness, tests, CI and deploy scripts. What does not: private keys and other secrets, which are installed on the server by other means, and files that differ per environment, such as production's `env/shop-listen.conf`.

On the server, **etckeeper** is the complement. It is "a collection of tools to let /etc be stored in a git, mercurial, bazaar or darcs repository", and it "hooks into package managers like apt to automatically commit changes made to /etc during package upgrades". It records what changed on the machine, hand edits included; it is not the repository you deploy from.

## A deploy that checks itself

`nginx -s reload` returns at once, before the master has even read the files, and a reload the master refuses leaves the old configuration running with only a line in the error log. A deploy script must therefore look at what nginx serves afterwards, and it can only recognise the new configuration if the configuration says which version it is. The deploy writes one extra server for that, on 127.0.0.1:8080, that answers with the commit.

First, production gets its own `listen` line, once:

```sh runnable
sudo mkdir -p /etc/nginx/env /etc/nginx/snippets
printf 'listen 80;\n' | sudo tee /etc/nginx/env/shop-listen.conf > /dev/null
```

```sh runnable
tee ~/lab/shop/deploy.sh > /dev/null <<'EOF'
# deploy.sh: deploy the committed site to /etc/nginx, test, reload, check the served version
P=$(cd "$(dirname "$0")" && pwd)
cd "$P" || exit 2
if [ -n "$(git status --porcelain)" ]; then
    git status --short
    echo "refusing to deploy uncommitted changes"
    exit 1
fi
want=$(git rev-parse --short HEAD)

backup=$(mktemp -d)
trap 'sudo rm -rf "$backup"' EXIT
sudo mkdir -p /etc/nginx/snippets
sudo cp -a /etc/nginx/conf.d /etc/nginx/snippets "$backup/"

rollback() {
    echo "rolling back to the files from before this deploy"
    sudo rm -rf /etc/nginx/conf.d /etc/nginx/snippets
    sudo cp -a "$backup/conf.d" "$backup/snippets" /etc/nginx/
    sudo nginx -t -q && sudo nginx -s reload
}

served() {
    curl -sS -m 2 http://127.0.0.1:8080/config-version 2>/dev/null
}

sudo cp conf.d/*.conf /etc/nginx/conf.d/
sudo cp snippets/*.conf /etc/nginx/snippets/
printf 'server {\n    listen 127.0.0.1:8080;\n    location = /config-version {\n        return 200 "%s\\n";\n    }\n}\n' "$want" | sudo tee /etc/nginx/conf.d/config-version.conf > /dev/null

out=$(sudo nginx -t -q 2>&1)
if [ $? -ne 0 ] || [ -n "$out" ]; then
    printf '%s\n' "$out"
    rollback
    exit 1
fi
sudo nginx -s reload

i=0
until [ "$(served)" = "$want" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
if [ "$(served)" = "$want" ]; then
    echo "serving $want"
else
    echo "nginx is not serving $want (it serves [$(served)]); the reload was refused"
    tail -n 3 /var/log/nginx/error.log
    rollback
    exit 1
fi
EOF
git -C ~/lab/shop add deploy.sh
git -C ~/lab/shop commit -qm "deploy script"
```

From the top:

- **`git status --porcelain`** prints one line per changed or untracked file; anything at all means the files on disk are not a commit, so the script lists them and stops. What runs in production is always a commit someone can look up.
- **`want=$(git rev-parse --short HEAD)`**: the commit about to be deployed, in its short form.
- **`backup=$(mktemp -d)`** and **`cp -a`** copy `conf.d` and `snippets` as they are now, owners and modes kept. **`trap '...' EXIT`** removes the copy when the script ends.
- **`rollback()`** puts the saved directories back, tests and reloads.
- **`sudo cp conf.d/*.conf ...`** installs the repository's files. `env/` is not copied: production keeps its own.
- **The `printf ... | sudo tee .../config-version.conf`** writes the version server; `%s` becomes the commit, and `\\n` puts `\n` into the file, which nginx turns into a newline in the response.
- **The strict `nginx -t`** stops a deploy that does not load, or that warns, before anything is reloaded.
- **`sudo nginx -s reload`**, then **the `until` loop** asks `/config-version` for up to ten seconds. When it answers the new commit, the master accepted the configuration and new workers serve it. When it still answers the old one, the reload was refused: the script shows the end of the error log and rolls back.

```console runnable
$ sh ~/lab/shop/deploy.sh; echo "exit $?"; curl -sS -m 5 http://shop.example.test/health; curl -sS -m 5 http://127.0.0.1:8080/config-version; git -C ~/lab/shop rev-parse --short HEAD
serving 8c41d07
exit 0
ok
8c41d07
8c41d07
```
<!-- capture: the served version equals HEAD; hashes differ on every run -->

### What it refuses

Uncommitted work first:

```console runnable
$ echo "# a quick fix" >> ~/lab/shop/conf.d/shop.example.test.conf; sh ~/lab/shop/deploy.sh; echo "exit $?"; git -C ~/lab/shop checkout -q -- conf.d/shop.example.test.conf
 M conf.d/shop.example.test.conf
refusing to deploy uncommitted changes
exit 1
```
<!-- capture: the modified file, the refusal and exit 1 -->

`git checkout -- FILE` throws the edit away and restores the committed file.

Then a reload the master refuses. Another process holds 127.0.0.1:8093:

```console runnable
$ setsid -f python3 -m http.server 8093 --bind 127.0.0.1 > /dev/null 2>&1; i=0; until ss -Hltn '( sport = :8093 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ss -Hltn '( sport = :8093 )' | wc -l
1
```

and a new commit adds a status page on that port:

```sh runnable
tee ~/lab/shop/conf.d/status.conf > /dev/null <<'EOF'
server {
    listen 127.0.0.1:8093;
    location = /status {
        return 200 "up\n";
    }
}
EOF
git -C ~/lab/shop add conf.d/status.conf
git -C ~/lab/shop commit -qm "a status page on 8093"
```

```console runnable
$ sh ~/lab/shop/deploy.sh; echo "exit $?"; curl -sS -m 5 http://127.0.0.1:8080/config-version
nginx is not serving 2b7e5a0 (it serves [8c41d07]); the reload was refused
2026/11/17 10:42:07 [emerg] 2207#2207: bind() to 127.0.0.1:8093 failed (98: Address already in use)
2026/11/17 10:42:08 [emerg] 2207#2207: bind() to 127.0.0.1:8093 failed (98: Address already in use)
2026/11/17 10:42:08 [emerg] 2207#2207: still could not bind()
rolling back to the files from before this deploy
exit 1
8c41d07
```
<!-- capture: the refusal naming the new and the old commit, the last bind errors and "still could not bind()", the rollback, exit 1, and the old version still served -->

`nginx -t` passed, because it does not bind; the master tried for a few seconds, gave up and kept the old configuration, as [[reloads-and-upgrades]] showed. Without the version check, the script would have printed nothing alarming and the disk would hold a configuration that the next restart would fail on. With it, the files went back and the old version kept serving. Free the port and deploy the same commit again:

```console runnable
$ pkill -f 'http.server 8093'; i=0; while ss -Hltn '( sport = :8093 )' | grep -q . && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; sh ~/lab/shop/deploy.sh; curl -sS -m 5 http://127.0.0.1:8093/status
serving 2b7e5a0
up
```
<!-- capture: the new commit served and the status page answering -->

Other servers build part of this in. Caddy's admin API answers a new configuration with "If the new config fails for any reason, the old config is rolled back into place without downtime" ([[caddy-compared]]), and Traefik's File provider applies a changed file by itself, since its `watch` option defaults to true, so a file there is live the moment it is written and the checks have to run before it arrives ([[traefik-compared]]). nginx leaves both jobs to the script.

One gap remains: the version check proves that nginx loaded the files, not that the site works. A configuration can load and still answer 503 on every page. The task adds the smoke test that closes it.

## Drift

**Drift** is any difference between what the repository says and what runs. It comes from hand edits on the server, from a reload someone did not do, from a deploy that half failed. There are three places to compare.

**The repository and the disk.** Someone fixes something by hand:

```console runnable
$ sudo sed -i 's/expires 1d;/expires 7d;/' /etc/nginx/conf.d/shop.example.test.conf; cd ~/lab/shop && for f in conf.d/*.conf snippets/*.conf; do cmp -s "$f" "/etc/nginx/$f" || echo "drift: /etc/nginx/$f"; done; cd
drift: /etc/nginx/conf.d/shop.example.test.conf
```
<!-- capture: one drifting file -->

`cmp -s` compares two files silently and fails when they differ. `config-version.conf` is not in the repository, so the loop does not look at it.

**The disk and the running server.** Nobody reloaded after the edit, so nginx still runs what was deployed:

```console runnable
$ curl -sS -m 5 -o /dev/null -w '%header{cache-control}\n' http://shop.example.test/robots.txt; sudo nginx -T 2>/dev/null | grep -c 'expires 7d'
max-age=86400
1
```
<!-- capture: the running server still sends one day while the disk says 7d -->

`nginx -T` reads the files on disk, not the running configuration, so it shows the edit that is not live. The next reload by anyone, for any reason, would make it live. The version endpoint tells what the running server was deployed from; only a request shows how it behaves.

**The repository and the running server.** Deploying again removes the drift, because the deploy copies every file from the commit:

```console runnable
$ sh ~/lab/shop/deploy.sh > /dev/null; i=0; until curl -sS -m 2 -o /dev/null -w '%header{cache-control}' http://shop.example.test/robots.txt 2>/dev/null | grep -q 86400 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; cd ~/lab/shop && for f in conf.d/*.conf snippets/*.conf; do cmp -s "$f" "/etc/nginx/$f" || echo "drift: /etc/nginx/$f"; done; cd; echo "checked"
checked
```
<!-- capture: no drift lines, only "checked" -->

A scheduled job that runs the `cmp` loop on each server and alerts on any line catches hand edits before they surprise anyone. The configuration management tools from this module's second lesson do the same on every run, and overwrite what they find.

```mistakes
- **Testing in CI on `nginx:latest` or another version than production.** Pin the image to the exact production version.
- **Treating `nginx -s reload` returning 0 as a successful deploy.** It only sent a signal; check what nginx serves afterwards.
- **Deploying from a working tree with uncommitted changes.** Then nobody can say what runs; refuse them.
- **Rolling back by "undoing" the change by hand.** Save the files before copying, and put back exactly those.
- **Editing files on the server to fix an incident and stopping there.** Commit the fix and deploy it, or the next deploy undoes it.
- **Reading `nginx -T` as the running configuration.** It reads the disk; the running server can differ until the next reload.
- **Committing private keys.** Keep secrets out of the repository and install them separately.
```

## Practice

```quiz
id: ci-image
question: "Why does the CI job run inside `nginx:1.31.8` instead of installing nginx on the runner?"
options:
  - text: "The image holds exactly the version production runs, so the tests test that version's behaviour"
    correct: true
  - text: "GitHub runners cannot install packages"
  - text: "gixy only runs inside the nginx image"
  - text: "The image is faster than a runner"
explain: "A distribution package would be whatever version that distribution ships; the image tag pins it."
```

```quiz
id: ci-path
question: "What does `echo /opt/ci/bin >> \"$GITHUB_PATH\"` do in a step?"
options:
  - text: "Adds `/opt/ci/bin` to `PATH` for the following steps of the job"
    correct: true
  - text: "Adds it to `PATH` for the rest of the same step"
    why: "The current step does not see the change."
  - text: "Copies `/opt/ci/bin` into the repository"
  - text: "Changes `PATH` on the GitHub runner for every job"
explain: "Each `run` step is a new shell; `$GITHUB_PATH` is how a step changes the next ones' `PATH`."
```

```quiz
id: ci-version
question: "The deploy reloads, then polls `/config-version` until it answers the new commit. What does a correct answer prove?"
options:
  - text: "The master accepted the new configuration and new workers serve it"
    correct: true
  - text: "Every site in the configuration works"
    why: "That needs a smoke test that requests the sites."
  - text: "The files on disk match the repository"
  - text: "Only that `nginx -t` passed"
    why: "`nginx -t` ran earlier; the endpoint answers from the running configuration."
explain: "A refused reload leaves the old configuration running, and the endpoint keeps answering the old commit."
```

```quiz
id: ci-bind
question: "`nginx -t` passes, `nginx -s reload` exits 0, and the new configuration listens on a port another process holds. What runs afterwards, without a version check?"
options:
  - text: "The old configuration; the error log says `still could not bind()`, and the disk holds the new files"
    correct: true
  - text: "The new configuration, without that one listener"
  - text: "Nothing: nginx stops"
  - text: "The new configuration, after nginx takes the port over"
explain: "A refused reload is silent to the caller. The disk and the running server now differ."
```

```quiz
id: ci-drift
question: "A file in `/etc/nginx/conf.d` was edited by hand and nobody reloaded. Which are true? Choose all that apply."
options:
  - text: "`nginx -T` shows the edit"
    correct: true
  - text: "Requests are still answered by the configuration loaded before the edit"
    correct: true
  - text: "The next reload, for any reason, makes the edit live"
    correct: true
  - text: "`nginx -T` shows the running configuration, so the edit is not in it"
    why: "`nginx -T` reads the files on disk."
explain: "Compare the repository with the disk, and the version endpoint with the repository."
```

```quiz
id: ci-dirty
question: "Why does the deploy script refuse a working tree with uncommitted changes?"
options:
  - text: "So that what runs is always a commit, and the served version names exactly those files"
    correct: true
  - text: "Because git cannot read uncommitted files"
  - text: "Because `nginx -t` fails on files that are not committed"
  - text: "To make the deploy faster"
explain: "The version endpoint says `HEAD`; uncommitted edits would make that a lie."
```

```task
id: deploy-rollback
title: Add a smoke test with rollback to the deploy
goal: |
  The setup wrote the shop project into `~/lab/shop` as a git repository with one commit, production's `/etc/nginx/env/shop-listen.conf` (`listen 80;`), and `deploy.sh` from the lesson: it tests, reloads and checks `/config-version`, but never requests the site.

  Change `deploy.sh` so that, after nginx serves the new version, it requests `http://shop.example.test/health`, trying again for a few seconds, and unless the answer is `ok` it rolls back and exits 1. Commit the change, then deploy.

  The checks deploy a copy of your repository in which `/health` answers 503 `down`: your script must exit non-zero and leave the previous files serving `ok`.
hints:
  - "After the line `echo \"serving $want\"`, add a bounded loop like the version loop: `until [ \"$(curl -sS -m 2 http://shop.example.test/health 2>/dev/null)\" = ok ] || [ $i -ge 20 ]; do ...; done`."
  - "Then the same test once more, in an `if`: on failure call `rollback` and `exit 1`."
  - "`deploy.sh` refuses uncommitted changes, so commit before running it: `git -C ~/lab/shop commit -qam \"smoke test\"`."
setup: |
  nlab backends 1 > /dev/null
  sudo mkdir -p /etc/nginx/env /etc/nginx/snippets
  printf 'listen 80;\n' | sudo tee /etc/nginx/env/shop-listen.conf > /dev/null
  sudo rm -f /etc/nginx/conf.d/shop.example.test.conf /etc/nginx/conf.d/00-http.conf /etc/nginx/conf.d/config-version.conf /etc/nginx/conf.d/status.conf /etc/nginx/snippets/security-headers.conf
  sudo nginx -s reload
  mkdir -p ~/lab/shop/conf.d ~/lab/shop/snippets ~/lab/shop/env
  rm -f ~/lab/shop/conf.d/status.conf
  printf 'listen 127.0.0.1:8092;\n' > ~/lab/shop/env/shop-listen.conf
  printf 'add_header X-Content-Type-Options nosniff always;\nadd_header Referrer-Policy strict-origin-when-cross-origin always;\n' > ~/lab/shop/snippets/security-headers.conf
  printf '# 00-http.conf: settings for every server in http\nserver_tokens off;\n' > ~/lab/shop/conf.d/00-http.conf
  printf 'logs/\ntemp/\n' > ~/lab/shop/.gitignore
  cat > ~/lab/shop/conf.d/shop.example.test.conf <<'EOF'
  upstream shop_app {
      server 127.0.0.1:8081;
      keepalive 8;
  }

  server {
      include env/shop-listen.conf;
      server_name shop.example.test;
      include snippets/security-headers.conf;

      location = /health {
          return 200 "ok\n";
      }

      location /api/ {
          proxy_pass http://shop_app;
      }
  }
  EOF
  cat > ~/lab/shop/deploy.sh <<'EOF'
  # deploy.sh: deploy the committed site to /etc/nginx, test, reload, check the served version
  P=$(cd "$(dirname "$0")" && pwd)
  cd "$P" || exit 2
  if [ -n "$(git status --porcelain)" ]; then
      git status --short
      echo "refusing to deploy uncommitted changes"
      exit 1
  fi
  want=$(git rev-parse --short HEAD)

  backup=$(mktemp -d)
  trap 'sudo rm -rf "$backup"' EXIT
  sudo mkdir -p /etc/nginx/snippets
  sudo cp -a /etc/nginx/conf.d /etc/nginx/snippets "$backup/"

  rollback() {
      echo "rolling back to the files from before this deploy"
      sudo rm -rf /etc/nginx/conf.d /etc/nginx/snippets
      sudo cp -a "$backup/conf.d" "$backup/snippets" /etc/nginx/
      sudo nginx -t -q && sudo nginx -s reload
  }

  served() {
      curl -sS -m 2 http://127.0.0.1:8080/config-version 2>/dev/null
  }

  sudo cp conf.d/*.conf /etc/nginx/conf.d/
  sudo cp snippets/*.conf /etc/nginx/snippets/
  printf 'server {\n    listen 127.0.0.1:8080;\n    location = /config-version {\n        return 200 "%s\\n";\n    }\n}\n' "$want" | sudo tee /etc/nginx/conf.d/config-version.conf > /dev/null

  out=$(sudo nginx -t -q 2>&1)
  if [ $? -ne 0 ] || [ -n "$out" ]; then
      printf '%s\n' "$out"
      rollback
      exit 1
  fi
  sudo nginx -s reload

  i=0
  until [ "$(served)" = "$want" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  if [ "$(served)" = "$want" ]; then
      echo "serving $want"
  else
      echo "nginx is not serving $want (it serves [$(served)]); the reload was refused"
      tail -n 3 /var/log/nginx/error.log
      rollback
      exit 1
  fi
  EOF
  [ -d ~/lab/shop/.git ] || git init -q -b main ~/lab/shop
  git -C ~/lab/shop config user.name learner
  git -C ~/lab/shop config user.email learner@example.test
  git -C ~/lab/shop add -A
  git -C ~/lab/shop commit -qm "shop site and deploy script" > /dev/null 2>&1 || true
checks:
  - name: nginx serves the commit at HEAD
    run: |
      want=$(git -C ~/lab/shop rev-parse --short HEAD 2>&1)
      got=$(curl -sS -m 5 http://127.0.0.1:8080/config-version 2>&1)
      if [ "$got" = "$want" ]; then echo "serving HEAD"; else echo "serving [$got], HEAD is [$want]"; fi
    expect: "serving HEAD"
    within: 30
  - name: everything is committed
    run: echo "$(git -C ~/lab/shop status --porcelain 2>&1 | wc -l) uncommitted"
    expect: "0 uncommitted"
  - name: shop.example.test/health answers ok on port 80
    run: curl -sS -m 5 http://shop.example.test/health 2>&1
    expect: "ok"
    within: 30
  - name: a deploy whose /health fails exits non-zero and leaves ok serving
    run: |
      d=$(mktemp -d)
      git clone -q ~/lab/shop "$d/shop" 2>&1
      sed -i 's/return 200 "ok/return 503 "down/' "$d/shop/conf.d/shop.example.test.conf"
      git -C "$d/shop" -c user.name=check -c user.email=check@example.test commit -qam "break health" 2>&1
      sh "$d/shop/deploy.sh" > "$d/out.txt" 2>&1; code=$?
      i=0; until [ "$(curl -sS -m 2 http://shop.example.test/health 2>/dev/null)" = ok ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
      echo "exit $code $(curl -sS -m 5 http://shop.example.test/health 2>&1)"
      rm -rf "$d"
      [ "$(curl -sS -m 5 http://shop.example.test/health 2>/dev/null)" = ok ] || sh ~/lab/shop/deploy.sh > /dev/null 2>&1
    match: '^exit [1-9][0-9]* ok$'
solution: |
  cat > ~/lab/shop/deploy.sh <<'EOF'
  # deploy.sh: deploy the committed site to /etc/nginx, test, reload, check the served version
  P=$(cd "$(dirname "$0")" && pwd)
  cd "$P" || exit 2
  if [ -n "$(git status --porcelain)" ]; then
      git status --short
      echo "refusing to deploy uncommitted changes"
      exit 1
  fi
  want=$(git rev-parse --short HEAD)

  backup=$(mktemp -d)
  trap 'sudo rm -rf "$backup"' EXIT
  sudo mkdir -p /etc/nginx/snippets
  sudo cp -a /etc/nginx/conf.d /etc/nginx/snippets "$backup/"

  rollback() {
      echo "rolling back to the files from before this deploy"
      sudo rm -rf /etc/nginx/conf.d /etc/nginx/snippets
      sudo cp -a "$backup/conf.d" "$backup/snippets" /etc/nginx/
      sudo nginx -t -q && sudo nginx -s reload
  }

  served() {
      curl -sS -m 2 http://127.0.0.1:8080/config-version 2>/dev/null
  }

  health() {
      curl -sS -m 2 http://shop.example.test/health 2>/dev/null
  }

  sudo cp conf.d/*.conf /etc/nginx/conf.d/
  sudo cp snippets/*.conf /etc/nginx/snippets/
  printf 'server {\n    listen 127.0.0.1:8080;\n    location = /config-version {\n        return 200 "%s\\n";\n    }\n}\n' "$want" | sudo tee /etc/nginx/conf.d/config-version.conf > /dev/null

  out=$(sudo nginx -t -q 2>&1)
  if [ $? -ne 0 ] || [ -n "$out" ]; then
      printf '%s\n' "$out"
      rollback
      exit 1
  fi
  sudo nginx -s reload

  i=0
  until [ "$(served)" = "$want" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  if [ "$(served)" = "$want" ]; then
      echo "serving $want"
  else
      echo "nginx is not serving $want (it serves [$(served)]); the reload was refused"
      tail -n 3 /var/log/nginx/error.log
      rollback
      exit 1
  fi

  i=0
  until [ "$(health)" = ok ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done
  if [ "$(health)" = ok ]; then
      echo "smoke test passed"
  else
      echo "smoke test failed: /health answers [$(health)]"
      rollback
      exit 1
  fi
  EOF
  git -C ~/lab/shop commit -qam "deploy: smoke-test /health and roll back"
  sh ~/lab/shop/deploy.sh
```
