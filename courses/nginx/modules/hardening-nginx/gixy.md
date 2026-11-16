---
id: gixy
title: "Finding mistakes with gixy"
summary: "nginx -t says a configuration can load; it says nothing about whether it is safe. gixy reads the configuration the way an attacker would and reports the mistakes of the last three lessons by name. Run gixy-ng, the maintained fork of Yandex's gixy, on the stock configuration and on one full of holes, read each part of its report, pick checks with --tests and --skips and severities with -l, use its exit status and JSON in a script or a CI job, feed it an nginx -T dump, ask it which advisories match a version with --nginx-version, and learn what a static analyser cannot see."
minutes: 35
objectives:
  - "Run gixy-ng on the node's configuration and read every part of a text report"
  - "Find the alias traversal, a header-splitting `$uri`, an open proxy and a spoofable Host with gixy, then fix them until it is silent"
  - "Choose checks with `--tests` and `--skips`, and severities with `-l`, `-ll` and `-lll`"
  - "Use gixy's exit status, JSON output and stdin in a script or a CI job, including an `nginx -T` dump"
  - "Check a version against known CVEs with `--nginx-version`, and say what a static analyser cannot see"
sources:
  - title: "gixy-ng (GitHub: dvershinin/gixy)"
    url: https://github.com/dvershinin/gixy
  - title: "gixy-ng 0.2.61: the checks"
    url: https://github.com/dvershinin/gixy/tree/v0.2.61/gixy/plugins
  - title: "gixy-ng 0.2.61: the command line"
    url: https://github.com/dvershinin/gixy/blob/v0.2.61/gixy/cli/main.py
  - title: "gixy, the original (GitHub: yandex/gixy)"
    url: https://github.com/yandex/gixy
---

## What nginx -t does not check

`nginx -t` answers one question: will this configuration load? Every hole in the last three lessons passed it. A `location /static` with an `alias` ending in `/`, a `$uri` in a redirect, a variable host in `proxy_pass`: each is valid syntax that does something the author did not mean.

**gixy** reads a configuration the way a reviewer would and reports such patterns by name. Yandex released it in 2017, and the original, [yandex/gixy](https://github.com/yandex/gixy), still lists Python 2.7 and 3.5 to 3.7 and has eight checks; it has not kept up with nginx or with Python. **gixy-ng** is the maintained fork ([dvershinin/gixy](https://github.com/dvershinin/gixy), run by GetPageSpeed, installed with `pip install gixy-ng`), which keeps the command name `gixy`, supports "Python versions ... 3.6 through 3.13", and has 37 checks in 0.2.61. The lab installed it:

```console runnable
$ command -v gixy; gixy --version
/usr/local/bin/gixy
Gixy v0.2.61
```

Two things to know before running it:

- **It reads files.** With no argument it reads `/etc/nginx/nginx.conf` and follows every `include`, exactly as nginx would. It never talks to the running nginx, so what it judges is what is on disk.
- **Its default format depends on the output.** On a terminal it draws a coloured report (`rich_console`); into a pipe or a file it writes plain `text`. This lesson always passes **`-f text`** or **`-f json`**, so the output is the same either way.

## The stock configuration

```console runnable
$ gixy -f text; echo "exit $?"

==================== Results ===================

>> Problem: [version_disclosure] Do not enable server_tokens on or server_tokens build
Severity: HIGH
Description: Using server_tokens on; or server_tokens build;  allows an attacker to learn the version of NGINX you are running, which can be used to exploit known vulnerabilities.
Additional info: https://gixy.getpagespeed.com/checks/version-disclosure/
Reason: Missing server_tokens directive - defaults to 'on' which promotes information disclosure
Pseudo config:

server {
	server_name localhost;
}

------------------------------------------------

>> Problem: [worker_rlimit_nofile_vs_connections] The worker_rlimit_nofile should be at least twice than worker_connections.
Severity: MEDIUM
Description: The worker_rlimit_nofile should be at least twice than worker_connections.
Additional info: https://gixy.getpagespeed.com/checks/worker-rlimit-nofile-vs-connections/
Reason: Missing worker_rlimit_nofile with at least twice the value of worker_connections
Pseudo config:

events  {
	worker_connections 1024;
}

==================== Summary ===================
Total issues:
    Unspecified: 0
    Low: 0
    Medium: 1
    High: 1

exit 1
```
<!-- capture: two problems on the stock configuration, version_disclosure (HIGH) and worker_rlimit_nofile_vs_connections (MEDIUM), and exit 1; the exact pseudo-config spacing may differ -->

Each problem has the same parts:

- **`>> Problem: [version_disclosure] ...`**: the check's name in brackets, then its one-line summary. The name is what `--tests` and `--skips` take.
- **`Severity`**: gixy's rating, `LOW`, `MEDIUM` or `HIGH` (`UNSPECIFIED` exists for checks without one). The report lists `HIGH` first.
- **`Description`**: what the check looks for, the same for every finding of that check.
- **`Additional info`**: the check's page on gixy's documentation site, with examples and the fix.
- **`Reason`**: what this finding is about, when the check says more than its description.
- **`Pseudo config`**: the directives involved, inside the blocks that hold them, so you can find them. Includes are flattened: the `server` came from `conf.d/default.conf`, and the report does not name the file.
- **`Summary`**: the count per severity, and **`exit 1`** because there were findings.

The two findings:

- **`version_disclosure`**: no `server_tokens` anywhere, so every `server` sends `Server: nginx/1.31.8` and prints the version on error pages. The first lesson of this module showed what `server_tokens off` hides and what it does not; gixy rates it `HIGH`, which is a judgement, not a measurement.
- **`worker_rlimit_nofile_vs_connections`**: each connection is a file descriptor, two when nginx proxies it, so a worker with `worker_connections 1024` may need 2048 open files, more than a common default limit of 1024. [`worker_rlimit_nofile`](https://nginx.org/en/docs/ngx_core_module.html#worker_rlimit_nofile) raises it; [[performance-tuning]] sizes it. A reliability finding, not a security one.

## A configuration full of holes

One server with four mistakes from the last two lessons, for `shop.example.test`:

```sh runnable
sudo tee /etc/nginx/conf.d/holes.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;
    root /home/learner/lab/shop;

    location /static {
        alias /home/learner/lab/shop/static/;
    }

    location /old/ {
        return 301 http://shop.example.test$uri;
    }

    location ~ ^/img/(?<img_host>[^/]+)/(?<img_path>.*)$ {
        proxy_pass http://$img_host/$img_path;
    }

    location /api/ {
        proxy_pass http://127.0.0.1:8081;
        proxy_set_header Host $http_host;
    }
}
EOF
```

```console runnable
$ sudo nginx -t
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ gixy -f json --tests alias_traversal,http_splitting,ssrf,host_spoofing | jq -r 'sort_by(.line, .plugin)[] | "line \(.line): \(.severity) \(.plugin)"'
line 7: HIGH alias_traversal
line 11: HIGH http_splitting
line 15: HIGH http_splitting
line 15: HIGH ssrf
line 20: MEDIUM host_spoofing
```
<!-- capture: nginx -t passes; five findings at lines 7, 11, 15, 15 and 20 of holes.conf -->

nginx accepts the file, and nothing is reloaded: gixy reads the file on disk, so it can judge a change before nginx runs it.

- **`--tests alias_traversal,http_splitting,ssrf,host_spoofing`** runs only those four checks (`--checks` is the same option), a comma-separated list without spaces.
- **`-f json`** writes a JSON array with one object per finding: `plugin`, `severity`, `summary`, `description`, `reason`, `reference` (the documentation link), `config`, and the `file` and `line` it points at.
- **`sort_by(.line, .plugin)[]`** orders them by line, since gixy's own order follows how it loaded its checks.

Line by line:

- **Line 7, `alias_traversal`**: the `alias` in a prefix location without a trailing `/`, the `/static../` traversal of the second lesson. gixy rates it `HIGH` when the alias ends in `/` and `MEDIUM` when neither does.
- **Line 11, `http_splitting`**: `$uri` is decoded, so it can hold a line feed, and a redirect puts it in a header: the third lesson's injected `Set-Cookie`.
- **Line 15, `http_splitting`**: `$img_host` comes from `[^/]+`, which matches a line feed too, and it goes into the request to the back end.
- **Line 15, `ssrf`**: the same variable chooses the host nginx connects to: the open proxy.
- **Line 20, `host_spoofing`**: `$http_host` passes the client's `Host` unchecked.

The text report gives the reasoning. One check at a time:

```console runnable
$ gixy -f text --tests ssrf

==================== Results ===================

>> Problem: [ssrf] Possible SSRF (Server Side Request Forgery) vulnerability.
Severity: HIGH
Description: The configuration may allow attacker to create a arbitrary requests from the vulnerable server.
Additional info: https://gixy.getpagespeed.com/checks/ssrf/
Reason: At least variable "$img_host" can contain untrusted user input
Pseudo config:

server {
	server_name shop.example.test;

	location ~ ^/img/(?<img_host>[^/]+)/(?<img_path>.*)$ {
		proxy_pass http://$img_host/$img_path;
	}
}

==================== Summary ===================
Total issues:
    Unspecified: 0
    Low: 0
    Medium: 0
    High: 1

```
<!-- capture: one ssrf finding naming $img_host, with the location and its proxy_pass in the pseudo config -->

**`Reason`** is the useful line. gixy models what each variable can contain: it parsed the location's regular expression, found that `img_host` can contain a `.`, so a host name or an address, and that the request controls it. It follows `set`, `map` and regex captures the same way, which is why it can tell `$request_uri` (never a raw line feed) from `$uri` (sometimes one).

## Choosing checks and severities

| Option | What it does |
| --- | --- |
| `--tests a,b` (or `--checks`) | Run only these checks |
| `--skips a,b` | Run every check except these |
| `-l`, `-ll`, `-lll` | Run only checks rated `LOW` or higher, `MEDIUM` or higher, `HIGH` |

The level filters by each check's own rating, before it runs. Over the whole configuration, holes included:

```console runnable
$ gixy -f json -lll | jq -r '.[] | "\(.severity) \(.plugin)"' | sort | uniq -c
      1 HIGH alias_traversal
      2 HIGH http_splitting
      1 HIGH ssrf
      1 HIGH version_disclosure
```
<!-- capture: only checks rated HIGH, five findings; host_spoofing and worker_rlimit_nofile_vs_connections are gone -->

- **`-lll`** ran only the checks rated `HIGH`, so `host_spoofing` and `worker_rlimit_nofile_vs_connections`, both rated `MEDIUM`, did not run.
- **One `version_disclosure` line for two servers**: findings with the same check and the same reason are merged into one entry that lists both servers' blocks. The text report's summary still counts two.
- **A check rated `HIGH` can still report a `MEDIUM` finding**, as `alias_traversal` does for an alias without a trailing slash; `-lll` keeps it because the filter is on the check.

`-l` with four or more `l`s stops with "Too high level filtering" and exit 1. To silence one check you have decided about, skip it by name rather than by level, and write down why: `gixy -f text --skips worker_rlimit_nofile_vs_connections`.

## Fixing until it is silent

The fixes are the ones the earlier lessons taught: a trailing `/` on the location, `$request_uri`, a fixed back end, and `$host`:

```console runnable
$ sudo sed -i -e 's|location /static {|location /static/ {|' -e 's|\$uri;|$request_uri;|' -e 's|proxy_pass http://\$img_host/\$img_path;|proxy_pass http://127.0.0.1:8082;|' -e 's|Host \$http_host;|Host $host;|' /etc/nginx/conf.d/holes.conf; gixy -f json --tests alias_traversal,http_splitting,ssrf,host_spoofing > ~/lab/gixy.json; echo "exit $?"; cat ~/lab/gixy.json
exit 0
[]
```
<!-- capture: exit 0 and an empty JSON array -->

- **`sed -i -e ... -e ...`** makes four replacements in the file in one pass; `\$` matches a literal `$` in the pattern.
- **`> ~/lab/gixy.json; echo "exit $?"`** saves the report and prints gixy's own exit status. In a pipe into `jq`, `$?` would be `jq`'s.
- **`exit 0` and `[]`**: no findings. A pipeline can fail on exit 1 and keep the JSON as a build artefact.

gixy-ng can make some of these edits itself: `--fix-dry-run` shows the replacements it would make and `--fix` applies them, leaving a `.bak` copy of each file. Review them like any other change; a fix that is safe in gixy's model can still change what a site serves.

The file was never loaded, and the rest of the lesson wants the stock configuration again:

```console runnable
$ sudo rm /etc/nginx/conf.d/holes.conf
```

## gixy in a script or a pipeline

The exit status is the interface:

| Exit | Meaning |
| --- | --- |
| `0` | No findings at the chosen checks and level |
| `1` | Findings, a configuration it could not parse, or a file that does not exist |
| `2` | `--deep` asked for an analyser that is not installed |

A missing file is a failure too, so a typo in a CI job does not pass silently:

```console runnable
$ gixy -f text /etc/nginx/nginx.conf.orig; echo "exit $?"
File '/etc/nginx/nginx.conf.orig' was not found.
Please specify correct path to configuration.
exit 1
```

A CI runner rarely has the server's `/etc/nginx`, and absolute `include` paths would point nowhere. Two ways round it:

- **Read standard input.** `-` reads the configuration from stdin, for a single file or a snippet.
- **Give it a dump.** `nginx -T` tests the configuration and prints every file it read, each after a `# configuration file NAME:` line. gixy-ng recognises that format and rebuilds the includes from it, so one file carries the whole configuration from a server or a container image to wherever gixy runs.

```console runnable
$ sudo nginx -T 2>/dev/null | gixy -f json - | jq -r '.[].plugin' | sort
[nginx_parser]	INFO	Switched to parse nginx configuration dump.
version_disclosure
worker_rlimit_nofile_vs_connections
```
<!-- capture: the INFO line on stderr; the same two checks as the stock run; the INFO line may print before or after the list -->

- **`sudo nginx -T 2>/dev/null`**: the dump goes to stdout; the "syntax is ok" lines go to stderr, dropped here. `sudo` because `nginx -T` opens every file the configuration names, keys included.
- **`gixy -f json -`** reads the dump from the pipe; its `INFO` line on stderr says it saw a dump.

In a pipeline, the same two steps become a job that fails the build on findings. On a runner that has nginx and the configuration, for example in the image being built:

```sh
nginx -T > nginx-dump.conf
gixy -f text -ll nginx-dump.conf
```

`-ll` fails on `MEDIUM` and `HIGH` checks; start there, add `--skips` for decisions you have made, and tighten later. [[config-management-and-testing]] builds the whole pipeline, with crossplane and HTTP tests next to gixy.

## Known CVEs for a version

The `nginx_cves` check holds a copy of nginx's advisory list. It stays silent until it knows which nginx you mean, through **`--nginx-version X.Y.Z`**, or **`--nginx-version auto`**, which runs `nginx -V` and reads the version from it:

```console runnable
$ gixy -f json --tests nginx_cves --nginx-version 1.30.0 | jq -r '.[].reason'
[nginx_version]	INFO	Resolved NGINX version 1.30.0, flavor upstream
CVE-2026-93479: Buffer overflow when evaluating string expressions with variables. Your installed version falls in the affected range. Fixed in: 1.30.6, 1.31.7. Advisory: https://nvd.nist.gov/vuln/detail/CVE-2026-93479.
CVE-2026-9256: Heap overflow in ngx_http_rewrite_module triggered by overlapping captures. Your installed version falls in the affected range. Fixed in: 1.30.2, 1.31.1. Advisory: https://nvd.nist.gov/vuln/detail/CVE-2026-9256.

$ gixy -f json --tests nginx_cves --nginx-version auto | jq length
[nginx_version]	INFO	Resolved NGINX version 1.31.8, flavor upstream
0
```
<!-- capture: two CVEs for 1.30.0 on the stock configuration, 93479 and 9256; auto resolves 1.31.8 and finds none -->

- **1.30.0** is in the range of two advisories whose bug is in code every configuration runs, so the version alone is enough.
- **Many more advisories cover 1.30.0** (the next lesson lists them), but their bug needs a feature: HTTP/3, the mp4 module, a `resolver`, a `map` with regular expressions. gixy reports those only when the configuration uses the feature, and attaches them to the directives that do.
- **`auto`** found the lab's 1.31.8, which no advisory in its list covers.

Three limits: the list is as current as the installed gixy, so the advisories page stays the source of truth; distribution packages often fix a CVE without changing the upstream version number (Ubuntu's `1.28.3-2ubuntu1.12`), which this check cannot see; and `--nginx-flavor` exists for builds that differ from nginx.org's.

## What a static analyser cannot see

- **The running server.** gixy reads the files on disk. A change that was never reloaded, or a reload that failed, looks the same to it as a live one.
- **The files nginx serves.** The second lesson's `.git`, `.env` and backups in a document root are invisible to it; so are owners, modes and symlinks from the first lesson. Its `filesystem_root_exposure` check catches only `root /` itself.
- **The application.** `$http_host` sent to a back end that ignores `Host` is harmless; a fixed `proxy_pass` to an internal service that is itself an open proxy is not, and gixy sees neither.
- **Request parsing.** The previous lesson's smuggling defences happen in nginx's code, not its configuration.
- **Code inside the configuration.** njs and Lua handlers are opaque to it.
- **Your intent.** Its severities are opinions, and some checks are about speed (`try_files_is_evil_too`) rather than safety.

Use it as one layer: `nginx -t` for syntax, gixy for known patterns, and requests like this module's curl checks for behaviour.

```mistakes
- **Running gixy without `-f`.** The default format changes with the terminal; scripts and documentation want `-f text` or `-f json`.
- **Piping into `jq` and testing `$?`.** That is `jq`'s status; save the report to a file and test gixy's.
- **Treating `-lll` as "every serious finding".** It runs only checks rated `HIGH`; a `MEDIUM` check such as `host_spoofing` never runs.
- **Running `nginx_cves` without `--nginx-version`.** It reports nothing at all, which looks like a clean bill of health.
- **Skipping a check by level to silence one finding.** Use `--skips NAME` and record why, so the other checks at that level keep running.
- **Taking an empty report as proof.** gixy knows patterns, not your files, your back ends or your intent.
```

## Practice

```quiz
id: gx-nginx-t
question: "Which of these does `nginx -t` catch?"
options:
  - "`location /static` with `alias /srv/static/;`"
  - "`return 301 https://$host$uri;`"
  - text: "`proxy_pass http://127.0.0.1:8081` without the closing `;`"
    correct: true
  - "`proxy_pass http://$arg_host;`"
explain: "nginx -t checks that the configuration can load: syntax, arguments, files it must open. The other three load fine and are exactly what gixy reports."
```

```quiz
id: gx-level
question: "What does `-lll` change?"
options:
  - "It shows only findings whose own severity is HIGH"
  - text: "It runs only the checks rated HIGH; a HIGH-rated check may still report a MEDIUM finding"
    correct: true
  - "It makes gixy exit 0 unless a HIGH finding exists, but still prints the rest"
  - "It turns on three extra checks"
explain: "The filter is on each check's rating, applied before the checks run. MEDIUM-rated checks such as host_spoofing do not run at all."
```

```quiz
id: gx-exit
question: "A CI step runs `gixy -f json -ll config.conf | jq . > report.json` and fails the build when the step's status is not 0. A finding is reported. Does the build fail?"
options:
  - "Yes: gixy exits 1"
  - text: "No: the status of a pipeline is the last command's, and jq succeeded"
    correct: true
  - "Yes: jq fails on gixy's output"
  - "No: -ll suppresses the exit status"
explain: "Without `set -o pipefail`, the pipeline's status is jq's. Write the report with gixy itself and test its status."
```

```quiz
id: gx-cves
question: "`gixy --tests nginx_cves -f text` on a 1.30.0 server reports no issues. What does that mean?"
options:
  - "1.30.0 has no known CVEs"
  - "The configuration uses none of the vulnerable features"
  - text: "Nothing: without `--nginx-version` the check is silent"
    correct: true
  - "gixy's CVE list is out of date"
explain: "gixy reads configuration, not the binary. It needs `--nginx-version X.Y.Z` or `--nginx-version auto` before it can match advisories."
```

```quiz
id: gx-ssrf
question: "Why does gixy flag `proxy_pass http://$img_host/$img_path;` in `location ~ ^/img/(?<img_host>[^/]+)/(?<img_path>.*)$` as SSRF?"
options:
  - "Every variable in proxy_pass is flagged"
  - text: "It models the capture: `[^/]+` from the request can contain a `.`, so the client chooses the host nginx connects to"
    correct: true
  - "The location has no `resolver`"
  - "`$img_path` can contain `..`"
explain: "gixy follows the variable to the regular expression that sets it and asks what it can contain."
```

```quiz
id: gx-blind
question: "Which of these can gixy NOT find? Choose all that apply."
options:
  - text: "A `.git` directory inside a document root"
    correct: true
  - "`alias` in a prefix location without a trailing slash"
  - text: "A private key readable by every user"
    correct: true
  - text: "A back end that accepts both `Content-Length` and `Transfer-Encoding`"
    correct: true
explain: "gixy reads configuration text. Files on disk, permissions and the back end's parser are outside what it sees."
```

```task
id: gixy-gallery-task
title: Make gixy silent on a gallery site
goal: |
  The setup wrote `/etc/nginx/conf.d/gallery.conf` for `static.example.test`, serving `~/lab/gallery/public`, and reloaded nginx. It has an alias traversal on `/images`, a redirect from `/old/` built with `$uri`, and an open proxy on `/thumbs/HOST/PATH`.

  Make `gixy -f text -lll --tests alias_traversal,http_splitting,ssrf,version_disclosure /etc/nginx/nginx.conf` exit 0 while the site keeps working: `/` serves `gallery home`, `/images/cat.txt` serves `cat picture`, `/old/page` redirects with 301 to `http://static.example.test/old/page`, and every request under `/thumbs/` goes to app1 on 127.0.0.1:8081, whatever host it names. Test and reload.
hints:
  - "Run the gixy command first and read each `Reason`; the `version_disclosure` finding may be about a server you did not write."
  - "`location /images/` with the alias ending in `/`; `$request_uri` in the redirect; `location /thumbs/ { proxy_pass http://127.0.0.1:8081; }`."
  - "`server_tokens off;` outside any `server` block in a conf.d file is at `http` level, so it covers every server, the stock one included."
setup: |
  nlab backends 2 > /dev/null
  sudo rm -f /etc/nginx/conf.d/holes.conf
  mkdir -p ~/lab/gallery/public ~/lab/gallery/images
  echo "gallery home" > ~/lab/gallery/public/index.html
  echo "cat picture" > ~/lab/gallery/images/cat.txt
  echo "secret=1" > ~/lab/gallery/settings.ini
  sudo tee /etc/nginx/conf.d/gallery.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/gallery/public;

      location /images {
          alias /home/learner/lab/gallery/images/;
      }

      location /old/ {
          return 301 http://static.example.test$uri;
      }

      location ~ ^/thumbs/(?<thumb_host>[^/]+)/(?<thumb_path>.*)$ {
          proxy_pass http://$thumb_host/$thumb_path;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: gixy finds nothing at -lll in the four checks
    run: |
      out=$(gixy -f text -lll --tests alias_traversal,http_splitting,ssrf,version_disclosure /etc/nginx/nginx.conf 2>&1); code=$?; echo "gixy exit $code"; [ "$code" = 0 ] || printf '%s\n' "$out" | grep -E '^(>> Problem|Reason)'
    expect: "gixy exit 0"
    within: 30
  - name: the home page still answers
    run: curl -sS -m 10 http://static.example.test/ 2>&1
    expect: "gallery home"
    within: 30
  - name: /images/ still serves the picture
    run: curl -sS -m 10 http://static.example.test/images/cat.txt 2>&1
    expect: "cat picture"
    within: 30
  - name: the traversal no longer reaches settings.ini
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/images../settings.ini 2>&1
    match: '^(403|404)$'
    within: 30
  - name: /old/ redirects to the same path
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}' http://static.example.test/old/page 2>&1
    expect: "301 http://static.example.test/old/page"
    within: 30
  - name: /thumbs/ goes to app1 whatever host it names
    run: curl -sS -m 10 http://static.example.test/thumbs/127.0.0.1:8082/x.png 2>&1 | jq -r '.app' 2>&1
    expect: "app1"
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/gallery.conf > /dev/null <<'EOF'
  server_tokens off;

  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/gallery/public;

      location /images/ {
          alias /home/learner/lab/gallery/images/;
      }

      location /old/ {
          return 301 http://static.example.test$request_uri;
      }

      location /thumbs/ {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
