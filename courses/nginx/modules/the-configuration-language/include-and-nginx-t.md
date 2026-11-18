---
id: include-and-nginx-t
title: include, and reading nginx -T
summary: "include puts another file's text where its line stands, in that line's context: a single file, or every file a mask matches, in alphabetical order. Split a configuration into conf.d files and snippets, see where relative paths lead and what a missing file does, then read the whole thing back with nginx -T, find the file and line of any directive in it, and learn what -T does not show."
minutes: 35
objectives:
  - Use `include` with a file and with a mask, and say in which context the included text lands
  - Say where a relative path in `include` leads, the order in which a mask's files are read, and what a missing file or an empty match does
  - Keep reusable snippets outside `conf.d`, and explain why a snippet inside it is read twice
  - Read `nginx -T`, find the file and line of any directive in it, and say what it does not show
sources:
  - title: "nginx: Core functionality (include)"
    url: https://nginx.org/en/docs/ngx_core_module.html#include
  - title: "nginx: Command-line parameters (-t, -T, -q)"
    url: https://nginx.org/en/docs/switches.html
  - title: "nginx: CHANGES (the -T switch in 1.9.2, sorted masks in 1.3.10)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: ngx_conf_include() and the configuration dump, src/core/ngx_conf_file.c"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_conf_file.c
resources:
  - title: "crossplane"
    url: https://github.com/nginxinc/crossplane
    kind: tool
    note: "Parses a configuration and its includes into JSON; [[config-management-and-testing]] uses it."
---

## include

| Syntax | Default | Context |
| --- | --- | --- |
| `include file \| mask;` | none | any |

[`include`](https://nginx.org/en/docs/ngx_core_module.html#include) "includes another file, or files matching the specified mask, into configuration. Included files should consist of syntactically correct directives and blocks." The stock `nginx.conf` uses both forms:

```console runnable
$ grep -n 'include' /etc/nginx/nginx.conf; ls /etc/nginx /etc/nginx/conf.d
15:    include       /etc/nginx/mime.types;
31:    include /etc/nginx/conf.d/*.conf;
/etc/nginx:
conf.d  fastcgi_params  mime.types  modules  nginx.conf  scgi_params  uwsgi_params

/etc/nginx/conf.d:
default.conf
```
<!-- capture: the two include lines and the files of the nginx.org package -->

- **Line 15** reads one file, `mime.types`, the `types` block of the last lesson.
- **Line 31** reads every file in `conf.d` whose name ends in `.conf`. Today that is `default.conf`.
- **`fastcgi_params`, `scgi_params`, `uwsgi_params`** are there to be included by hand, inside a `location` that passes requests to such a back end ([[fastcgi-uwsgi-and-scgi]]). **`modules`** holds the dynamic modules that `load_module` loads.

What `include` does is close to pasting: the parser opens the file and reads its directives as if they were written at the line of the `include`, in that line's context. That is why a `conf.d` file starts in `http`. It is not quite text pasting, though: an included file must hold whole directives and whole blocks, so a file cannot open a `{` that another file closes.

## Paths and masks

A relative path is relative to the directory of the main configuration file, here `/etc/nginx` (since 0.6.7; before, it was nginx's prefix directory), and never to the directory nginx was started from, so `include mime.types;` would read `/etc/nginx/mime.types`. With `nginx -c ~/lab/x/nginx.conf`, the same line would read `~/lab/x/mime.types`.

A parameter with `*`, `?` or `[` in it is a mask, matched as the shell would. The files it matches are read in alphabetical order (since 1.3.10), and a mask that matches nothing is not an error (since 0.6.30). A plain name is different: the file must exist.

```console runnable
$ for f in 20-shop 10-api; do printf '# %s\n' "$f" | sudo tee "/etc/nginx/conf.d/$f.conf" > /dev/null; done; printf '# off\n' | sudo tee /etc/nginx/conf.d/old.conf.off > /dev/null; ls /etc/nginx/conf.d
10-api.conf  20-shop.conf  default.conf  old.conf.off

$ sudo nginx -T 2>/dev/null | grep '^# configuration file'
# configuration file /etc/nginx/nginx.conf:
# configuration file /etc/nginx/mime.types:
# configuration file /etc/nginx/conf.d/10-api.conf:
# configuration file /etc/nginx/conf.d/20-shop.conf:
# configuration file /etc/nginx/conf.d/default.conf:
```
<!-- capture: -T lists the files in the order nginx read them, 10-api before 20-shop before default; old.conf.off is not read -->

- The files are read `10-api`, `20-shop`, `default`: by name, not by the order they were written. Number prefixes are the usual way to control it, and order matters where a later file depends on an earlier one, or where the first server for a port becomes its default ([[servers-and-locations]]).
- **`old.conf.off`** does not end in `.conf`, so the mask skips it. Renaming a file is the quick way to switch a site off.
- The files hold only comments, so they change nothing.

Now a plain include of a missing file, and a mask that matches nothing:

```console runnable
$ printf 'include /etc/nginx/snippets/missing.conf;\n' | sudo tee /etc/nginx/conf.d/10-api.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1
nginx: [emerg] open() "/etc/nginx/snippets/missing.conf" failed (2: No such file or directory) in /etc/nginx/conf.d/10-api.conf:1

$ printf 'include /etc/nginx/snippets/*.conf;\n' | sudo tee /etc/nginx/conf.d/10-api.conf > /dev/null; sudo nginx -t 2>&1 | tail -n 1
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ sudo rm /etc/nginx/conf.d/10-api.conf /etc/nginx/conf.d/20-shop.conf /etc/nginx/conf.d/old.conf.off
```
<!-- capture: the open() error names the missing file and the line that included it; the empty mask passes -->

The error names the file nginx could not open and, after `in`, the file and line of the `include` that asked for it. `(2: No such file or directory)` is the system's error number and text, `ENOENT`. The mask form passes with no file at all, which is handy for an optional directory and dangerous for a required one: a typo in a mask fails silently.

## Snippets

Directives several servers share go in a file of their own, included where each needs it. The nginx.org package has no place for them; a directory called `snippets` is the convention Debian's package uses, and any name works:

```console runnable
$ sudo mkdir -p /etc/nginx/snippets; sudo tee /etc/nginx/snippets/no-sniff.conf > /dev/null <<'EOF'
> add_header X-Content-Type-Options nosniff;
> add_header X-Frame-Options DENY;
> EOF

$ sudo tee /etc/nginx/conf.d/sites.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name api.example.test;
>     location / {
>         include /etc/nginx/snippets/no-sniff.conf;
>         return 200 "api\n";
>     }
> }
>
> server {
>     listen 80;
>     server_name shop.example.test;
>     location / {
>         include /etc/nginx/snippets/no-sniff.conf;
>         return 200 "shop\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://shop.example.test/ 2>/dev/null | grep -qx shop || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for h in api shop; do curl -sS -m 10 -D - -o /dev/null "http://$h.example.test/" | grep -i -e '^x-'; done
X-Content-Type-Options: nosniff
X-Frame-Options: DENY
X-Content-Type-Options: nosniff
X-Frame-Options: DENY
```
<!-- capture: both servers send both headers -->

- **`add_header name value`** adds a header to the response ([[headers-and-cors]] covers it, and this module's inheritance lesson its one big trap). `nosniff` tells a browser not to guess a content type; `DENY` forbids showing the page in a frame.
- **`include /etc/nginx/snippets/no-sniff.conf;`** inside each `location` puts the two lines there, in the `location` context.
- **`curl -D - -o /dev/null`** prints the response headers to the terminal and throws the body away; `grep -i -e '^x-'` keeps the `X-` lines.

A snippet is only right for the contexts its directives allow. One that holds a `location`, included at `http` level, fails, and the error names the snippet's own file and line:

```console runnable
$ printf 'location /health {\n    return 200 "ok\\n";\n}\n' | sudo tee /etc/nginx/snippets/health.conf > /dev/null; printf 'include /etc/nginx/snippets/health.conf;\n' | sudo tee /etc/nginx/conf.d/health.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1
nginx: [emerg] "location" directive is not allowed here in /etc/nginx/snippets/health.conf:1

$ sudo rm /etc/nginx/conf.d/health.conf
```
<!-- capture: the error points into the snippet, not the conf.d file -->

Keep snippets **outside** `conf.d`. A snippet saved as `conf.d/no-sniff.conf` would be read twice: once where a server includes it, and once by the mask, at `http` level, where its headers would apply to every server that sets none of its own.

## nginx -T

`-T` is "same as `-t`, but additionally dump configuration files to standard output" (1.9.2), from the [command-line parameters](https://nginx.org/en/docs/switches.html). It tests first; if the test fails, it prints the error and dumps nothing. The two verdict lines go to standard error and the dump to standard output, so `2>/dev/null` keeps only the dump, and `-q` ("suppress non-error messages during configuration testing") drops the verdict while keeping errors:

```console runnable
$ sudo nginx -qT | head -n 4; sudo nginx -qT | wc -l
# configuration file /etc/nginx/nginx.conf:

user  nginx;
worker_processes  auto;
203
```
<!-- capture: the first lines of the dump and its length in lines with this lesson's files in place -->

- **`# configuration file PATH:`** heads each file, followed by the file exactly as it is on disk, comments, blank lines and all, and one blank line after it. The empty second line is the empty first line of `nginx.conf` itself.
- **`203`**: the whole dump, five files with their headers, in lines.
- Each file appears **once**, in the order nginx first read it, however many times it is included: `no-sniff.conf` is included twice and dumped once.

```console runnable
$ sudo nginx -qT | grep -n '^# configuration file'
1:# configuration file /etc/nginx/nginx.conf:
35:# configuration file /etc/nginx/mime.types:
136:# configuration file /etc/nginx/conf.d/default.conf:
181:# configuration file /etc/nginx/conf.d/sites.conf:
200:# configuration file /etc/nginx/snippets/no-sniff.conf:
```
<!-- capture: the files in reading order and where each starts in the dump (the numbers depend on the length of the package's mime.types and default.conf) -->

`no-sniff.conf` comes last: nginx opened it while reading `sites.conf`, after `default.conf`, the first file of the mask.

### Finding a directive

The dump's line numbers are not the files' line numbers. `awk` can count them per file, resetting at each header:

```console runnable
$ sudo nginx -qT | awk '/^# configuration file /{f=$4; sub(/:$/, "", f); n=0; next} {n++} /^[[:space:]]*(add_header|keepalive_timeout|default_type)[[:space:]]/{print f ":" n ":" $0}'
/etc/nginx/nginx.conf:16:    default_type  application/octet-stream;
/etc/nginx/nginx.conf:27:    keepalive_timeout  65;
/etc/nginx/snippets/no-sniff.conf:1:add_header X-Content-Type-Options nosniff;
/etc/nginx/snippets/no-sniff.conf:2:add_header X-Frame-Options DENY;
```
<!-- capture: the matches with their real file and line numbers -->

- **`/^# configuration file /{...; next}`**: on a header line, take the fourth field, the path, strip its `:`, reset the counter and skip to the next line.
- **`{n++}`**: every other line is the next line of the current file.
- **The last pattern** matches the directive names at the start of a line, after spaces, so a commented `#add_header` does not match. It prints `file:line:text`, the form editors and `grep -n` use.

This is the way into a configuration someone else wrote: it may spread over dozens of files, and the dump has them all, in reading order.

### What -T does not show

- **The running configuration.** `-T` reads the files as they are now. If someone edited a file and never reloaded, the dump shows the edit and the workers do not run it. A reload is what makes the two agree.
- **Defaults.** A directive nobody wrote is not in the dump: `keepalive_timeout` is there because `nginx.conf` writes it, `client_max_body_size` is not, and its `1m` default applies anyway. The module pages' Default rows are the only list.
- **Inheritance.** The dump is text; it does not say which `add_header` lines a given `location` ends up with. The inheritance lesson works that out.
- **`-g` directives.** Directives given on the command line with `-g` are not in any file, so not in the dump.

```console runnable
$ printf '# not reloaded yet\n' | sudo tee -a /etc/nginx/conf.d/sites.conf > /dev/null; sudo nginx -qT | grep -n 'not reloaded'
199:# not reloaded yet
```
<!-- capture: the new comment's line in the dump -->

No reload was sent, and the line is in the dump anyway: `-T` describes the disk.

```mistakes
- **Giving `include` a plain path that may not exist.** nginx refuses to start or reload; use a mask if the file is optional, and know that a mistyped mask matches nothing silently.
- **Saving a snippet in `conf.d` with a `.conf` name.** The mask reads it at `http` level too.
- **Expecting a relative `include` to follow the current directory.** It is relative to the main file's directory.
- **Reading `nginx -T` as the running configuration.** It is the files on disk now, without defaults and without inheritance.
- **Counting lines in the dump as lines in the files.** Count from each `# configuration file` header.
```

## Practice

```quiz
id: in-context
question: "A file included inside a location block holds `add_header X-A 1;`. In which context does that directive count?"
options:
  - main
  - "`http`"
  - text: "`location`"
    correct: true
  - "Its own context, the file's"
explain: "Included text lands in the context of the include line."
```

```quiz
id: in-mask
question: "conf.d holds b.conf, a.conf and c.conf.disabled. What does `include conf.d/*.conf;` read, and in what order?"
options:
  - "b.conf, a.conf: the order they were created"
  - text: "a.conf, then b.conf"
    correct: true
  - "a.conf, b.conf, c.conf.disabled"
  - "Nothing: the path is relative"
explain: "A mask's files are read in alphabetical order; c.conf.disabled does not match *.conf, and a relative path starts at the main file's directory."
```

```quiz
id: in-missing
question: "Which line stops nginx from starting when the directory /etc/nginx/extra does not exist?"
options:
  - "`include /etc/nginx/extra/*.conf;`"
  - text: "`include /etc/nginx/extra/site.conf;`"
    correct: true
  - Both
  - Neither
explain: "A plain name must open; a mask that matches nothing is fine."
```

```quiz
id: in-dump
question: "A colleague edited a file an hour ago and did not reload. What does `nginx -T` show?"
options:
  - "The configuration the workers run"
  - text: "The file as it is on disk now, with the edit"
    correct: true
  - "Both versions"
  - "An error until nginx is reloaded"
explain: "-T reads and tests the files; it does not ask the running master."
```

```task
id: in-snippet
title: A shared snippet
goal: |
  Create the snippet `/etc/nginx/snippets/lab-headers.conf` with one line, `add_header X-Lab-Snippet on;`, and a server for `static.example.test` in `/etc/nginx/conf.d/static.conf` whose `location /` includes the snippet and answers `static` with status 200. Reload.
setup: sudo mkdir -p /etc/nginx/snippets
hints:
  - "`echo 'add_header X-Lab-Snippet on;' | sudo tee /etc/nginx/snippets/lab-headers.conf`"
  - "`include /etc/nginx/snippets/lab-headers.conf;` goes inside the location, before or after `return 200 \"static\\n\";`."
checks:
  - name: static.example.test answers with the header
    run: curl -sS -m 10 -D - -o /dev/null http://static.example.test/ 2>&1 | tr -d '\r' | grep -i '^x-lab-snippet' || echo "no X-Lab-Snippet header"
    expect: "X-Lab-Snippet: on"
    within: 30
  - name: The body is static
    run: curl -sS -m 10 http://static.example.test/ 2>&1 | head -c 200
    expect: static
  - name: nginx read the snippet from /etc/nginx/snippets
    run: sudo nginx -qT 2>&1 | grep -c '^# configuration file /etc/nginx/snippets/lab-headers.conf:'
    expect: "1"
  - name: The snippet is not in conf.d
    run: ls /etc/nginx/conf.d | grep -c 'lab-headers' || true
    expect: "0"
solution: |
  sudo mkdir -p /etc/nginx/snippets
  echo 'add_header X-Lab-Snippet on;' | sudo tee /etc/nginx/snippets/lab-headers.conf > /dev/null
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      location / {
          include /etc/nginx/snippets/lab-headers.conf;
          return 200 "static\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: in-where
title: Where is it set?
goal: |
  Somewhere in the configuration nginx would load now, one line sets `client_max_body_size` (others only mention it in comments). Write its file and line number, as `FILE:LINE`, for example `/etc/nginx/x.conf:12`, alone in `/home/learner/lab/where.txt`.
setup: |
  mkdir -p /home/learner/lab
  sudo mkdir -p /etc/nginx/shop
  sudo tee /etc/nginx/conf.d/10-shop.conf > /dev/null <<'EOF'
  # the shop: limits live in /etc/nginx/shop/limits.conf
  # (client_max_body_size used to be set here)
  server {
      listen 80;
      server_name shop.example.test;
      include /etc/nginx/shop/*.conf;
      return 200 "shop\n";
  }
  EOF
  sudo tee /etc/nginx/shop/limits.conf > /dev/null <<'EOF'
  # uploads up to 7 MB
  client_body_buffer_size 16k;
  client_max_body_size 7m;
  EOF
  sudo tee /etc/nginx/shop/timeouts.conf > /dev/null <<'EOF'
  send_timeout 30s;
  # client_max_body_size 1m;
  EOF
hints:
  - "`sudo nginx -qT` has every file nginx reads, each after a `# configuration file PATH:` line."
  - "The lesson's `awk` counts lines per file; match `client_max_body_size` at the start of a line, after spaces."
checks:
  - name: where.txt names the file and line
    run: cat /home/learner/lab/where.txt 2>&1
    expect: /etc/nginx/shop/limits.conf:3
solution: |
  sudo nginx -qT | awk '/^# configuration file /{f=$4; sub(/:$/, "", f); n=0; next} {n++} /^[[:space:]]*client_max_body_size[[:space:]]/{print f ":" n}' > ~/lab/where.txt
```
