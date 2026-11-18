---
id: path-info-and-the-security-rule
title: "PATH_INFO and the try_files rule"
summary: "A script named in the URL can carry trailing path after it, /wiki.php/Page, and fastcgi_split_path_info cuts the URL in two: the script into $fastcgi_script_name, the rest into $fastcgi_path_info and so into PATH_INFO. But try_files rewrites the URI and empties $fastcgi_path_info, so you save it in a variable first. Then the classic hole: a greedy location that sends everything ending in .php to PHP, plus PHP's cgi.fix_pathinfo walking back to a file that is not a script, runs an uploaded image as code. try_files $uri =404 or a location regex closes it at nginx, and cgi.fix_pathinfo=0 and PHP-FPM's security.limit_extensions close it at PHP."
minutes: 38
objectives:
  - "Split a URL into a script and trailing path with `fastcgi_split_path_info`, and set `PATH_INFO` from `$fastcgi_path_info`"
  - "Explain why `try_files` empties `$fastcgi_path_info`, and keep the value with a saved variable"
  - "Describe the classic `uploads/evil.jpg/x.php` hole: a greedy `.php` location plus `cgi.fix_pathinfo`"
  - "Close it at nginx with `try_files $uri =404` or a stricter location regex"
  - "Name the two PHP-side defences, `cgi.fix_pathinfo=0` and PHP-FPM's `security.limit_extensions`"
sources:
  - title: "nginx: fastcgi_split_path_info"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_split_path_info
  - title: "nginx: Module ngx_http_fastcgi_module (the $fastcgi_script_name and $fastcgi_path_info variables)"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html
  - title: "nginx: try_files"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#try_files
  - title: "nginx bug tracker: try_files & $fastcgi_path_info (wontfix, #321)"
    url: https://trac.nginx.org/nginx/ticket/321
  - title: "nginx wiki: Pitfalls and Common Mistakes (Passing Uncontrolled Requests to PHP)"
    url: https://github.com/nginxinc/nginx-wiki/blob/master/source/start/topics/tutorials/config_pitfalls.rst
  - title: "PHP: cgi.fix_pathinfo"
    url: https://www.php.net/manual/en/ini.core.php
  - title: "PHP-FPM: security.limit_extensions"
    url: https://www.php.net/manual/en/install.fpm.configuration.php
---

## Path after the script

A URL can name a script and then carry more path after it: `/wiki.php/Main_Page`, `/index.php/api/users`. The part after the script is **path info**, and CGI passes it to the application in the `PATH_INFO` variable, so a front controller can route on it. nginx does not know where the script name ends and the path info begins; you tell it with a regular expression.

| Syntax | Default | Context |
| --- | --- | --- |
| `fastcgi_split_path_info regex;` | n/a | `location` |

[`fastcgi_split_path_info`](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_split_path_info) "Defines a regular expression that captures a value for the `$fastcgi_path_info` variable. The regular expression should have two captures: the first becomes a value of the `$fastcgi_script_name` variable, the second becomes a value of the `$fastcgi_path_info` variable." So `$fastcgi_script_name` stops meaning the whole URL and starts meaning just the script, and `$fastcgi_path_info` holds the rest. The docs' own example and request: with `^(.+\.php)(.*)$` and the request `/show.php/article/0001`, `SCRIPT_FILENAME` is `/path/to/php/show.php` and `PATH_INFO` is `/article/0001`.

Set it up with the lab's PHP, which echoes both:

```console runnable
$ nlab php
php-fpm on unix:/run/php/php-fpm.sock, as the learner, scripts in /srv/php
```
<!-- capture: php-fpm's line -->

```sh runnable
sudo tee /etc/nginx/conf.d/pathinfo.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;
    root /srv/php;

    location ~ ^(.+\.php)(/.*)$ {
        fastcgi_split_path_info ^(.+\.php)(/.*)$;
        include fastcgi_params;
        fastcgi_pass unix:/run/php/php-fpm.sock;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        fastcgi_param PATH_INFO $fastcgi_path_info;
    }

    location ~ \.php$ {
        include fastcgi_params;
        fastcgi_pass unix:/run/php/php-fpm.sock;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
    }
}
EOF
```

- **`location ~ ^(.+\.php)(/.*)$`** matches a URL with a `.php` and more path after it. The regex's two groups are the same the split uses: the script, then the trailing path starting with a slash.
- **`fastcgi_split_path_info ^(.+\.php)(/.*)$;`** runs that split, setting `$fastcgi_script_name` to group one and `$fastcgi_path_info` to group two.
- **`fastcgi_param PATH_INFO $fastcgi_path_info;`** passes the trailing path to PHP.
- **`location ~ \.php$`** handles a plain `/index.php` with no trailing path, as the last lesson did.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://shop.example.test/index.php/api/users 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://shop.example.test/index.php/api/users | jq '{script_filename, script_name, path_info}'
{
  "script_filename": "/srv/php/index.php",
  "script_name": "/index.php",
  "path_info": "/api/users"
}
```
<!-- capture: the split; SCRIPT_FILENAME is the script alone, PATH_INFO is /api/users -->

The URL `/index.php/api/users` split into the script `/index.php`, which `SCRIPT_FILENAME` points at, and the path info `/api/users`, which PHP reads from `PATH_INFO`. Without the split, `$fastcgi_script_name` would have been the whole `/index.php/api/users`, and `SCRIPT_FILENAME` would name a file that does not exist.

## try_files empties the path info

Combine the split with `try_files`, as a site does to serve real files first, and a surprise waits. `try_files` "changes URI of a request to the one matched on the file system", and the split's `$fastcgi_path_info` is computed from the current URI, so after `try_files` rewrites it, the path info is gone. The nginx bug tracker [records this as wontfix](https://trac.nginx.org/nginx/ticket/321): "rather than a bug, a feature of how try_files work." The fix is to save `$fastcgi_path_info` into a variable of your own before `try_files` runs, and pass the saved one:

```sh runnable
sudo tee /etc/nginx/conf.d/pathinfo.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;
    root /srv/php;

    location ~ ^(.+\.php)(/.*)$ {
        fastcgi_split_path_info ^(.+\.php)(/.*)$;
        set $path_info $fastcgi_path_info;
        try_files $fastcgi_script_name =404;
        include fastcgi_params;
        fastcgi_pass unix:/run/php/php-fpm.sock;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        fastcgi_param PATH_INFO $path_info;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

- **`set $path_info $fastcgi_path_info;`** copies the path info while it is still correct.
- **`try_files $fastcgi_script_name =404;`** sends the request to PHP only if the script file exists, else 404. This is the safety rule the next section is about, doing double duty here.
- **`fastcgi_param PATH_INFO $path_info;`** passes the saved copy, not the now-empty `$fastcgi_path_info`.

```console runnable
$ i=0; until curl -sS -m 10 http://shop.example.test/index.php/api/users 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://shop.example.test/index.php/api/users | jq '{script_filename, path_info}'
{
  "script_filename": "/srv/php/index.php",
  "path_info": "/api/users"
}
```
<!-- capture: PATH_INFO is still /api/users because it was saved before try_files -->

With `fastcgi_param PATH_INFO $fastcgi_path_info;` instead of the saved copy, `path_info` would come back empty here, and a router that keys on it would see nothing. The saved variable is the standard workaround in every production PHP config that mixes `try_files` with path info.

## The hole

The most copied, most dangerous PHP snippet is a greedy location that sends anything ending in `.php` to the interpreter:

```nginx
location ~ \.php$ {
    fastcgi_pass unix:/run/php/php-fpm.sock;
    fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
}
```

Attach it to a site where users can upload files, and the two pieces that make the hole fall into place. The nginx wiki's [Pitfalls](https://github.com/nginxinc/nginx-wiki/blob/master/source/start/topics/tutorials/config_pitfalls.rst) names it "Passing Uncontrolled Requests to PHP". Consider a request for `/uploads/avatar.jpg/x.php`:

1. The URL ends in `.php`, so the greedy `location ~ \.php$` matches it.
2. `SCRIPT_FILENAME` becomes `/srv/php/uploads/avatar.jpg/x.php`, a file that does not exist.
3. PHP's `cgi.fix_pathinfo`, [on by default](https://www.php.net/manual/en/ini.core.php), then "fix[es] its paths": it strips the trailing `/x.php`, finds that `/srv/php/uploads/avatar.jpg` **does** exist, and runs *that* as PHP.

So an attacker uploads a file that is a valid image to the uploader but contains `<?php ... ?>`, requests it with `/x.php` tacked on, and their code runs on your server. Set up the pieces and watch the request reach PHP:

```console runnable
$ mkdir -p /srv/php/uploads; printf '<?php echo "attacker code ran\\n"; ?>\n' > /srv/php/uploads/avatar.jpg; echo made
made
```

```sh runnable
sudo tee /etc/nginx/conf.d/hole.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name admin.example.test;
    root /srv/php;

    location ~ \.php$ {
        include fastcgi_params;
        fastcgi_pass unix:/run/php/php-fpm.sock;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

```console runnable
$ n=$(wc -l < /var/lib/nlab/log/php-fpm-access.log); curl -sS -m 10 -o /dev/null -w 'status %{http_code}\n' 'http://admin.example.test/uploads/avatar.jpg/x.php'; m=$(wc -l < /var/lib/nlab/log/php-fpm-access.log); echo "php-fpm log lines: $n -> $m"
status 403
php-fpm log lines: 7 -> 8
```
<!-- capture: the crafted request reached PHP-FPM (the access log grew by one). The lab's PHP-FPM sets security.limit_extensions=.php, so it denies running avatar.jpg with 403; the line counts vary with earlier requests, only the +1 matters -->

The request reached PHP-FPM: its access log gained a line. It did not run `avatar.jpg` only because the lab's PHP-FPM is configured with `security.limit_extensions = .php`, which [limits "the extensions of the main script FPM will allow to parse"](https://www.php.net/manual/en/install.fpm.configuration.php) and so refuses the `.jpg`, answering 403 "Access denied." A production server **without** that setting, and with `cgi.fix_pathinfo` on, would have run the attacker's code. The danger is that nginx handed the request to the interpreter at all.

## Closing it

The fix at nginx is one line, the same `try_files` that saved the path info above: test that the script file exists before passing to PHP.

```sh runnable
sudo tee /etc/nginx/conf.d/hole.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name admin.example.test;
    root /srv/php;

    location ~ \.php$ {
        try_files $uri =404;
        include fastcgi_params;
        fastcgi_pass unix:/run/php/php-fpm.sock;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

```console runnable
$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://admin.example.test/index.php 2>/dev/null | grep -q 200 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; n=$(wc -l < /var/lib/nlab/log/php-fpm-access.log); curl -sS -m 10 -o /dev/null -w 'crafted: %{http_code}\n' 'http://admin.example.test/uploads/avatar.jpg/x.php'; m=$(wc -l < /var/lib/nlab/log/php-fpm-access.log); echo "php-fpm log lines: $n -> $m"; curl -sS -m 10 -o /dev/null -w 'real: %{http_code}\n' http://admin.example.test/index.php
crafted: 404
php-fpm log lines: 8 -> 8
real: 200
```
<!-- capture: the crafted request is now 404 and the php-fpm access log did NOT grow (PHP never saw it); a real .php still works -->

`try_files $uri =404;` tests `/srv/php/uploads/avatar.jpg/x.php` on disk; it is not there, so nginx answers 404 and never contacts PHP. The access log did not grow. A real script, `/index.php`, still runs. The request for a crafted path dies at nginx.

Two more defences stack behind it, each closing the hole on its own:

- **A stricter location regex.** Instead of `\.php$`, the wiki suggests also blocking path info inside a `.php` request: `location ~ \..*/.*\.php$ { return 404; }` returns 404 for any URL with a dot-segment before the final `.php`, so `/uploads/avatar.jpg/x.php` never reaches the FastCGI location.
- **The PHP side.** `cgi.fix_pathinfo=0` in `php.ini` stops PHP walking back from a missing file, and `security.limit_extensions = .php` (the lab's setting) stops PHP-FPM parsing anything that is not a `.php`. Either one defeats the trick; both plus `try_files` is defence in depth, and the standard advice is to set all three.

```console runnable
$ sudo rm /etc/nginx/conf.d/pathinfo.conf /etc/nginx/conf.d/hole.conf; sudo nginx -s reload; rm -rf /srv/php/uploads
```

```mistakes
- **`fastcgi_param PATH_INFO $fastcgi_path_info;` after `try_files`.** The value is already empty; save it to a variable before `try_files` and pass the saved one.
- **A greedy `location ~ \.php$` on a site with uploads.** Without `try_files $uri =404;` a crafted `/upload.jpg/x.php` reaches PHP.
- **Trusting `cgi.fix_pathinfo=0` alone and skipping `try_files`.** Defences change over PHP versions and packages; close the hole at nginx too.
- **A `fastcgi_split_path_info` regex with one capture.** It needs two: the script and the path info. One leaves `$fastcgi_path_info` empty.
```

## Practice

```quiz
id: pi-split
question: "`fastcgi_split_path_info ^(.+\\.php)(/.*)$;` and a request `/app.php/x/y`. What becomes `$fastcgi_path_info`?"
options:
  - "/app.php"
  - text: "/x/y"
    correct: true
  - "The whole /app.php/x/y"
  - "It is empty"
explain: "The first capture is the script ($fastcgi_script_name), the second is the path info ($fastcgi_path_info)."
```

```quiz
id: pi-tryfiles-empty
question: "Why is `$fastcgi_path_info` empty after `try_files $fastcgi_script_name =404;`?"
options:
  - "try_files is incompatible with FastCGI"
  - text: "try_files changes the URI to the matched file, and the split recomputes from the new URI, leaving no path info"
    correct: true
  - "The regex is wrong"
  - "PHP cleared it"
explain: "Save it with `set $path_info $fastcgi_path_info;` before try_files, and pass $path_info."
```

```quiz
id: pi-hole
question: "What makes `/uploads/avatar.jpg/x.php` dangerous on a greedy `location ~ \\.php$` without try_files?"
options:
  - "nginx serves the jpg as HTML"
  - text: "The URL ends in .php so PHP is invoked, and cgi.fix_pathinfo walks back to the existing avatar.jpg and runs it"
    correct: true
  - "The upload overwrites index.php"
  - "nginx caches the jpg"
explain: "An uploaded image containing PHP runs as code. Close it with try_files $uri =404 and cgi.fix_pathinfo=0."
```

```quiz
id: pi-limit-ext
question: "What does PHP-FPM's `security.limit_extensions = .php` do?"
options:
  - "Limits upload sizes"
  - text: "Refuses to parse a main script whose extension is not in the list, so a .jpg is denied"
    correct: true
  - "Blocks path info"
  - "Disables cgi.fix_pathinfo"
explain: "It is the PHP-FPM side defence; the lab sets it, which is why the crafted request got 403 not code execution."
```

```task
id: pi-safe-php
title: PHP that never runs an upload
goal: |
  Write `/etc/nginx/conf.d/safe.conf` with a server for `admin.example.test` on port 80, `root /srv/php`, that runs `.php` files through PHP-FPM on `/run/php/php-fpm.sock` but answers 404, without contacting PHP, for any request whose script file does not exist on disk. A real request for `/index.php` must still run and answer as `php`; a crafted request for `/uploads/x.jpg/shell.php` must get 404. Reload.
hints:
  - "`try_files $uri =404;` as the first line of the `.php` location tests the file before PHP."
  - "`fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;` and `include fastcgi_params;`."
setup: |
  nlab php >/dev/null 2>&1 || true
checks:
  - name: A real script runs
    run: curl -sS -m 10 http://admin.example.test/index.php 2>&1 | jq -r '.app // "none"' 2>&1
    expect: php
    within: 30
  - name: A crafted upload path is 404
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}\n' 'http://admin.example.test/uploads/x.jpg/shell.php' 2>&1
    expect: "404"
solution: |
  nlab php
  sudo tee /etc/nginx/conf.d/safe.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      root /srv/php;

      location ~ \.php$ {
          try_files $uri =404;
          include fastcgi_params;
          fastcgi_pass unix:/run/php/php-fpm.sock;
          fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
