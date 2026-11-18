---
id: basic-auth
title: "Passwords with auth_basic"
summary: "HTTP Basic authentication asks for a user name and password in two headers, and nginx checks them against a file. Build the file with htpasswd and openssl in every format nginx reads, find out which ones nginx checks itself and which it hands to the system's crypt(3), protect a server and read the 401, the log lines and $remote_user, see the password travel as plain base64 and move it under TLS, and slow guessing down with auth_delay."
minutes: 45
objectives:
  - "Protect a server with `auth_basic` and `auth_basic_user_file`, open one location again with `auth_basic off`, and read the 401 and its `WWW-Authenticate` header"
  - "Make and change password files with `htpasswd` and `openssl passwd`, owned and moded so the workers can read them and nobody else"
  - "Tell the formats nginx checks itself (apr1, SHA, SSHA, PLAIN) from those it hands to crypt(3), and why bcrypt depends on the system"
  - "Read the error log lines for an unknown user, a wrong password and an unreadable file, and know what `$remote_user` does and does not prove"
  - "Serve Basic authentication only over TLS, and slow password guessing with `auth_delay`"
sources:
  - title: "nginx: ngx_http_auth_basic_module"
    url: https://nginx.org/en/docs/http/ngx_http_auth_basic_module.html
  - title: "nginx: auth_delay (core module)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#auth_delay
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: src/http/modules/ngx_http_auth_basic_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_auth_basic_module.c
  - title: "nginx source: src/core/ngx_crypt.c (the formats nginx checks itself)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_crypt.c
  - title: "Apache HTTP Server 2.4: htpasswd"
    url: https://httpd.apache.org/docs/2.4/programs/htpasswd.html
  - title: "openssl-passwd(1), OpenSSL 3.5"
    url: https://docs.openssl.org/3.5/man1/openssl-passwd/
  - title: "libxcrypt: crypt(5), the hash formats crypt(3) knows"
    url: https://github.com/besser82/libxcrypt/blob/develop/doc/crypt.5
  - title: "RFC 7617: The 'Basic' HTTP Authentication Scheme"
    url: https://www.rfc-editor.org/rfc/rfc7617.txt
resources:
  - title: "RFC 2307: An Approach for Using LDAP as a Network Information Service"
    url: https://datatracker.ietf.org/doc/html/rfc2307
    kind: spec
    note: "Where the `{scheme}data` password syntax nginx reads comes from."
---

## Two headers

HTTP Basic authentication, [RFC 7617](https://www.rfc-editor.org/rfc/rfc7617.txt), is a challenge and an answer:

1. The client asks without credentials. The server answers **401** with `WWW-Authenticate: Basic realm="..."`; the realm is a name for the protected area, which a browser shows in its password prompt.
2. The client asks again with `Authorization: Basic ` followed by the base64 of `user:password`, and keeps sending it with every request to the same area.

The RFC is plain about what that is worth: "This scheme is not considered to be a secure method of user authentication unless used in conjunction with some external secure system such as TLS (Transport Layer Security), as the user-id and password are passed over the network as cleartext." Base64 is an encoding, not a cipher.

The [ngx_http_auth_basic_module](https://nginx.org/en/docs/http/ngx_http_auth_basic_module.html) checks the answer against a file. Two directives:

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `auth_basic string \| off;` | `auth_basic off;` | `http`, `server`, `location`, `limit_except` | variables 1.3.10 |
| `auth_basic_user_file file;` | none | `http`, `server`, `location`, `limit_except` | |

- **`auth_basic "lab admin";`** turns the check on; the string is the realm. "The special value `off` cancels the effect of the `auth_basic` directive inherited from the previous configuration level."
- **`auth_basic_user_file`** names the file. A relative name is read from `/etc/nginx`, and the name may contain variables.

## A password file

The file is one user per line:

```text
# comment
name1:password1
name2:password2:comment
```

The password field is never the password itself (except in one format below): it is a hash. The usual tool is `htpasswd` from Apache's `apache2-utils`, which the lab has. Make a file with one user, alice, password `lab-pass`:

```console runnable
$ printf '%s\n' lab-pass | sudo htpasswd -i -c /etc/nginx/lab.htpasswd alice
Adding password for user alice

$ printf '%s\n' lab-pass | sudo htpasswd -i -B /etc/nginx/lab.htpasswd bob
Adding password for user bob
```

- **`-c`** creates the file, and rewrites it if it exists: use it for the first user only.
- **`-i`** reads the password from standard input "without verification (for script usage)". Without it, `htpasswd` asks twice at the terminal. Its `-b` puts the password on the command line instead, where `ps` and the shell history see it; the manual discourages it.
- **No format option** for alice: the default is "MD5", Apache's own variant, `$apr1$`.
- **`-B`** for bob: bcrypt, which the manual calls "currently considered to be very secure"; `-C` sets its cost, "default: 5, valid: 4 to 17".
- **`sudo`**: the file lives in `/etc/nginx`, root's directory. `sudo htpasswd` reads its standard input from the pipe as usual.

Two more users, made with OpenSSL, appended with `tee -a`:

```console runnable
$ printf 'carol:%s\n' "$(printf '%s\n' lab-pass | openssl passwd -6 -stdin)" | sudo tee -a /etc/nginx/lab.htpasswd > /dev/null

$ printf 'dave:{SSHA}%s\n' "$({ printf '%s' lab-pass labsalt1 | openssl sha1 -binary; printf '%s' labsalt1; } | openssl base64)" | sudo tee -a /etc/nginx/lab.htpasswd > /dev/null
```

- **`openssl passwd -6 -stdin`**: SHA-512 crypt, `$6$`, "defined by Ulrich Drepper", reading the password from standard input; `-5` is the SHA-256 version and `-apr1` Apache's MD5. OpenSSL picks a random salt unless `-salt` gives one.
- **dave's line** is the RFC 2307 `{SSHA}` form, salted SHA-1, built by hand: the SHA-1 of the password followed by the salt, `labsalt1`, then the salt itself, all in base64. LDAP servers keep passwords this way, so it is the form you meet when moving users over.

The file is read by nginx's workers, which run as `nginx`, so it belongs to root and group `nginx`, mode 640:

```console runnable
$ sudo chown root:nginx /etc/nginx/lab.htpasswd; sudo chmod 640 /etc/nginx/lab.htpasswd; ls -l /etc/nginx/lab.htpasswd; sudo cat /etc/nginx/lab.htpasswd
-rw-r----- 1 root nginx 274 Nov 16 10:10 /etc/nginx/lab.htpasswd
alice:$apr1$Nr0bmC9W$0Y1HkzuQ3hX2oQkzc0x6r1
bob:$2y$05$4mvLX1sAOqrpGZ7nPZbkkuEPv8vvhBIl0z7wb9ArSxhqF2YdUeh7G
carol:$6$Yp3TfQ0pWfQwI8Nk$1fCkQe0YbN3g5w2ZJb8F3R4zj9q0X2nqW8cJkq5n0f2u7Yh2rN0YqK4b1yJm3qZ8sGfP3v6tX1oR5uH9eA2iW.
dave:{SSHA}Gp6Tg4oTNullOPqU7yX5vQQ7QfZsYWJzYWx0MQ==
```
<!-- capture: the mode and owner, and the four hash prefixes: $apr1$, $2y$05$, $6$, {SSHA}; the salts and hashes are random except dave's -->

- **`-rw-r-----` root nginx**: root writes, group `nginx` reads, others nothing. Keep the file outside any `root` or `alias`, so it can never be downloaded; the htpasswd manual says the same of Apache's.
- **`$apr1$Nr0bmC9W$...`**: the format, the 8-character random salt, the hash.
- **`$2y$05$...`**: bcrypt at cost 5.
- **`$6$...$...`**: SHA-512 crypt with its salt.
- **`{SSHA}Gp6Tg4o...`**: the same for anyone who builds it from `lab-pass` and `labsalt1`, since the salt was chosen by hand.

## Protecting a server

```console runnable
$ mkdir -p ~/lab/admin/public; echo admin > ~/lab/admin/index.html; echo public > ~/lab/admin/public/index.html
```

```sh runnable
sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name admin.example.test;
    root /home/learner/lab/admin;

    auth_basic           "lab admin";
    auth_basic_user_file lab.htpasswd;

    location /public/ {
        auth_basic off;
    }
}
EOF
```

- **`auth_basic` and `auth_basic_user_file` at the server level**: every location inherits them.
- **`lab.htpasswd`**, relative, is `/etc/nginx/lab.htpasswd`.
- **`/public/`** turns the check off for itself.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://admin.example.test/ 2>/dev/null | grep -qx 401 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i http://admin.example.test/
HTTP/1.1 401 Unauthorized
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 10:12:00 GMT
Content-Type: text/html
Content-Length: 179
Connection: keep-alive
WWW-Authenticate: Basic realm="lab admin"

<html>
<head><title>401 Authorization Required</title></head>
<body>
<center><h1>401 Authorization Required</h1></center>
<hr><center>nginx/1.31.8</center>
</body>
</html>
```
<!-- capture: the 401 and its WWW-Authenticate line -->

- **`401 Unauthorized`**: the status that asks for credentials; the page nginx sends with it says "Authorization Required".
- **`WWW-Authenticate: Basic realm="lab admin"`**: the challenge. A browser shows its prompt here; curl just prints it.
- **No error log line.** A request with no credentials is logged at level `info`, "no user/password was provided for basic authentication", and the lab's error log is at `notice`, so it is quiet. Every browser's first request looks like this.

Now with credentials. curl's **`-u user:password`** builds the `Authorization` header:

```console runnable
$ for u in alice bob carol dave; do printf '%s %s\n' $u "$(curl -sS -m 10 -u $u:lab-pass http://admin.example.test/)"; done; curl -sS -m 10 http://admin.example.test/public/
alice admin
bob admin
carol admin
dave admin
public
```
<!-- capture: all four users get admin; bob's depends on the system's crypt supporting bcrypt -->

All four formats work, and `/public/` asks for nothing. Then the failures:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -u alice:nope http://admin.example.test/; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -u zed:lab-pass http://admin.example.test/; tail -n 2 /var/log/nginx/error.log
401
401
2026/11/16 10:13:00 [error] 2412#2412: *44 user "alice": password mismatch, client: 127.0.0.1, server: admin.example.test, request: "GET / HTTP/1.1", host: "admin.example.test"
2026/11/16 10:13:00 [error] 2412#2412: *45 user "zed" was not found in "/etc/nginx/lab.htpasswd", client: 127.0.0.1, server: admin.example.test, request: "GET / HTTP/1.1", host: "admin.example.test"
```
<!-- capture: two 401s and the two error lines -->

- **Both answers are the same 401** with the same challenge: the client cannot tell a wrong password from an unknown user.
- **The error log can**: `password mismatch` names a user that exists; `was not found in` names one that does not, with the file's full path. A run of `was not found` lines with many names is someone guessing user names.

The access log has a user field, the third one:

```console runnable
$ curl -sS -m 10 -o /dev/null -u alice:lab-pass http://admin.example.test/; tail -n 3 /var/log/nginx/access.log
127.0.0.1 - alice [16/Nov/2026:10:13:00 +0000] "GET / HTTP/1.1" 401 179 "-" "curl/8.18.0" "-"
127.0.0.1 - zed [16/Nov/2026:10:13:00 +0000] "GET / HTTP/1.1" 401 179 "-" "curl/8.18.0" "-"
127.0.0.1 - alice [16/Nov/2026:10:13:01 +0000] "GET / HTTP/1.1" 200 6 "-" "curl/8.18.0" "-"
```
<!-- capture: the three lines, alice and zed on 401s -->

That field is `$remote_user`, and it is the name **in the request**, decoded from the header whether or not the password matched: `zed`, who does not exist, is there on a 401. Only the status code says whether the name was proven. The same holds for `$remote_user` anywhere else, such as a header passed to a back end; use it after a 2xx, or in a location where the check has passed.

## nginx reads the file at every request

The workers open the file for each request that brings credentials, so a change to it applies at once, with no reload:

```console runnable
$ sudo htpasswd -D /etc/nginx/lab.htpasswd bob; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -u bob:lab-pass http://admin.example.test/
Deleting password for user bob
401

$ printf '%s\n' lab-pass | sudo htpasswd -i -v /etc/nginx/lab.htpasswd alice
Password for user alice correct.
```

- **`-D`** deletes a user.
- **`-v`** checks a password against the file without changing it; with `-i` it reads the password from standard input.

The other side of that: a mistake in the file's permissions shows up at the next request, not at the reload, and `nginx -t` cannot see it:

```console runnable
$ sudo chmod 600 /etc/nginx/lab.htpasswd; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -u alice:lab-pass http://admin.example.test/; tail -n 1 /var/log/nginx/error.log; sudo chmod 640 /etc/nginx/lab.htpasswd
500
2026/11/16 10:14:00 [crit] 2412#2412: *48 open() "/etc/nginx/lab.htpasswd" failed (13: Permission denied), client: 127.0.0.1, server: admin.example.test, request: "GET / HTTP/1.1", host: "admin.example.test"
```
<!-- capture: 500 and the crit line -->

- **500 and `[crit]`**: mode 600 left the workers, group `nginx`, unable to open the file. nginx treats it as a server fault.
- **A file that does not exist** is different: the answer is **403**, with an `[error]` line `open() "..." failed (2: No such file or directory)`. Both only happen once a client sends credentials; without them the 401 comes first.

## The formats, and who checks them

nginx's page lists three kinds of password field. The source, `ngx_crypt.c`, shows who checks each one: nginx checks four prefixes itself, and hands everything else to the C library's `crypt_r()`, the system's crypt(3).

| Field starts with | Format | Made with | Checked by |
| --- | --- | --- | --- |
| `$apr1$` | Apache MD5 | `htpasswd` (default, `-m`), `openssl passwd -apr1` | nginx |
| `{SSHA}` | salted SHA-1 (RFC 2307), 1.0.3 | LDAP tools, by hand as above | nginx |
| `{SHA}` | unsalted SHA-1, 1.3.13 | `htpasswd -s` | nginx |
| `{PLAIN}` | the password itself, 1.0.3 | by hand | nginx |
| `$2y$`, `$2b$` | bcrypt | `htpasswd -B` | crypt(3) |
| `$5$`, `$6$` | SHA-256 and SHA-512 crypt | `openssl passwd -5`, `-6` | crypt(3) |
| `$1$` | MD5 crypt | `openssl passwd -1` | crypt(3) |
| 13 characters, no `$` | traditional DES crypt | `htpasswd -d` | crypt(3) |

The page judges the old ones: PLAIN is "an example one, should not be used", and SHA is "plain SHA-1 hashing, should not be used", added "only to aid in migration from other web servers", since "unsalted SHA-1 hashing that it employs is vulnerable to rainbow table attacks". DES crypt reads only the first 8 characters of a password, as the htpasswd manual warns.

The fixed salt makes the apr1 form reproducible, which shows that nginx and OpenSSL agree on it:

```console runnable
$ printf '%s\n' lab-pass | openssl passwd -apr1 -salt labsalt1 -stdin; printf '%s' lab-pass | openssl sha1 -binary | openssl base64
$apr1$labsalt1$838MPzSpGaskM3z3HFfPX.
IAyhTMCrY8UVrjuc7Ay1hQ5Cpes=
```

- **`-salt labsalt1`**: a chosen salt, so the same password gives the same hash every time. Never reuse a chosen salt for real users.
- **The second line** is what follows `{SHA}` for `lab-pass`: one SHA-1, base64. Anyone with a table of common passwords' SHA-1s reads it straight back.

### bcrypt depends on the system

bcrypt is the format `htpasswd -B` makes and Apache recommends, and nginx does not implement it: it goes to crypt(3). Whether it works depends on the C library nginx runs with. See which one that is:

```console runnable
$ ldd /usr/sbin/nginx | grep crypt
	libcrypt.so.1 => /lib/x86_64-linux-gnu/libcrypt.so.1 (0x00007f2a1c600000)
```
<!-- capture: the libcrypt line; the directory names the architecture (aarch64-linux-gnu on ARM) and the address varies -->

`libcrypt.so.1` on Ubuntu is libxcrypt, whose [crypt(5)](https://github.com/besser82/libxcrypt/blob/develop/doc/crypt.5) lists the formats it knows: bcrypt (`$2b$`, with `$2y$` "equivalent to `$2b$`"), yescrypt (`$y$`, "Recommended for new hashes"), SHA-512 and SHA-256 crypt, and older ones. So bob logged in above. Move the same file to a system whose crypt does not know bcrypt, and bob's correct password fails: depending on the library, as `password mismatch` with a 401, or as `crypt_r() failed` at level `crit` with a 500. Before you rely on bcrypt or yescrypt, test one login on the machine that will check it.

Two more costs of the strong formats. Each check runs the full hash, so a slow hash is slow for nginx too, on every request that carries credentials, and Basic sends them on every request: bcrypt at cost 5 is quick, at cost 12 a busy area spends real CPU on it. And the workers do it inline, in the event loop. apr1 is fast for nginx and for an attacker with the file; bcrypt at a moderate cost is the usual compromise.

## Only over TLS

Here is what curl sends:

```console runnable
$ curl -sS -m 10 -v -o /dev/null -u alice:lab-pass http://admin.example.test/ 2>&1 | grep '^> Authorization'; echo YWxpY2U6bGFiLXBhc3M= | base64 -d; echo
> Authorization: Basic YWxpY2U6bGFiLXBhc3M=
alice:lab-pass
```

- **`-v`** prints the request headers on standard error, with `> ` before each; `2>&1` sends them into the pipe.
- **`base64 -d`** decodes the value: the user and the password, for anyone who sees the request. Every request to the area carries it.

So the password must only ever travel inside TLS. Get a certificate from the lab CA ([[tls-in-nginx]]) and move the area to HTTPS, with plain HTTP only redirecting:

```console runnable
$ nlab cert admin.example.test
/home/learner/lab/certs/admin.example.test.crt and admin.example.test.key for admin.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name admin.example.test;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;
    server_name admin.example.test;
    ssl_certificate     /home/learner/lab/certs/admin.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/admin.example.test.key;
    root /home/learner/lab/admin;

    auth_basic           "lab admin";
    auth_basic_user_file lab.htpasswd;
    auth_delay           2s;

    location /public/ {
        auth_basic off;
    }
}
EOF
```

- **The port 80 server** has no password check at all, only the redirect.
- **The 443 server** has the check, and one new line, `auth_delay`, for the next section.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -u alice:lab-pass https://admin.example.test/ 2>/dev/null | grep -q '^admin' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -u alice:lab-pass https://admin.example.test/; curl -sS -m 10 -v -o /dev/null -u alice:lab-pass http://admin.example.test/ 2>&1 | grep -E '^> Authorization|^< HTTP|^< Location'
admin
> Authorization: Basic YWxpY2U6bGFiLXBhc3M=
< HTTP/1.1 301 Moved Permanently
< Location: https://admin.example.test/
```
<!-- capture: admin over HTTPS, then the plain request still carrying Authorization before the 301 -->

The redirect works, and it is not enough: a client that sends credentials to the `http://` URL has already sent them in clear by the time the 301 comes back. The redirect protects people who follow links; a client configured with the wrong URL leaks on its first request. Two more lines of defence are elsewhere in the course: HSTS (`Strict-Transport-Security`, [[headers-and-cors]]) makes browsers never use `http://` for the site again, and not listening on port 80 at all is the strictest. When nginx proxies a protected area, the client's `Authorization` header goes to the back end too, unless `proxy_set_header Authorization "";` removes it.

## auth_delay

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `auth_delay time;` | `auth_delay 0s;` | `http`, `server`, `location` | 1.17.10 |

The [core module page](https://nginx.org/en/docs/http/ngx_http_core_module.html#auth_delay): it "Delays processing of unauthorized requests with 401 response code to prevent timing attacks when access is limited by password, by the result of subrequest, or by JWT."

```console runnable
$ for u in alice:nope alice:lab-pass; do curl -sS -m 10 -o /dev/null -w "$u %{http_code} %{time_total}\n" -u $u https://admin.example.test/; done; curl -sS -m 10 -o /dev/null -w 'none %{http_code} %{time_total}\n' https://admin.example.test/
alice:nope 401 2.013544
alice:lab-pass 200 0.012871
none 401 2.009312
```
<!-- capture: about 2 s for both 401s, a few ms for the 200 -->

- **`%{time_total}`**: the seconds the whole request took, from curl's point of view.
- **The wrong password**: two seconds, then the 401. A guesser on one connection gets one try per two seconds.
- **The right password**: no delay. Only 401s wait.
- **No credentials at all**: also a 401, so also two seconds. Every browser's first visit waits that long for the prompt.

The delay also makes all failures take the same time, whatever the reason, which is the "timing attacks" part: a fast `was not found` and a slow bcrypt `password mismatch` look alike from outside. What it does not do is limit an attacker who opens a hundred connections; a waiting request holds a connection, not a worker. Limiting the rate of tries per address is `limit_req`'s job, in [[rate-and-connection-limits]].

## Realms and files by variable, and proxies

Both directives take variables, so one server can serve several areas with their own files, for example a file per host name:

```nginx
auth_basic           "$host";
auth_basic_user_file /etc/nginx/htpasswd.d/$host;
```

A host with no file then gets 403 once it sends credentials, with the `No such file or directory` line above.

Since 1.31.0 the same three directives also authenticate clients of nginx as a forward proxy: CHANGES lists "support for authenticating to proxies in the "auth_basic", "satisfy", and "auth_delay" directives" beside the new tunnel module, which answers `CONNECT` requests. For a `CONNECT`, nginx reads `Proxy-Authorization` instead of `Authorization`, and asks with **407** and `Proxy-Authenticate` instead of 401 and `WWW-Authenticate`.

```mistakes
- **Basic authentication over plain HTTP.** The password is base64 in every request. Serve the area only on HTTPS.
- **Running `htpasswd -c` for the second user.** `-c` rewrites the file, and the first user is gone.
- **The password file under the site's `root`.** Anyone can download it and attack the hashes offline.
- **A password file the workers cannot read.** Mode 600 root gives a 500 and a `crit` line at the first login, not at the reload.
- **Trusting `$remote_user` on a 401.** It is the name the client sent, checked or not.
- **Moving a bcrypt or yescrypt file to another system unchecked.** Those formats are checked by the system's crypt(3); try one login there first.
- **Expecting `auth_delay` to stop a brute-force run.** It slows each connection; parallel connections need `limit_req`.
```

## Practice

```quiz
id: ba-who-checks
question: "Which password fields does nginx check with its own code, not the system's crypt(3)? Choose all that apply."
options:
  - text: "`$apr1$...`"
    correct: true
  - text: "`{SSHA}...`"
    correct: true
  - "`$2y$...`"
  - "`$6$...`"
explain: "nginx implements `$apr1$`, `{PLAIN}`, `{SHA}` and `{SSHA}`; everything else goes to `crypt_r()`."
```

```quiz
id: ba-remote-user
question: "An access log line reads `127.0.0.1 - zed [...] \"GET / HTTP/1.1\" 401 179`. What does `zed` prove?"
options:
  - "That zed exists in the password file"
  - "That zed typed the right password and then lost the session"
  - text: "Nothing: it is the user name the request claimed, checked or not"
    correct: true
  - "That zed was delayed by auth_delay"
explain: "`$remote_user` is decoded from the Authorization header. The 401 says the check failed."
```

```quiz
id: ba-reload
question: "You add a user with `htpasswd` to a file nginx already uses. What else must you do?"
options:
  - "`sudo nginx -s reload`"
  - "Restart nginx: the file is read by the master at start"
  - text: "Nothing: the workers read the file at every request that brings credentials"
    correct: true
  - "Run `nginx -t` so it re-reads the file"
explain: "That is also why a permissions mistake shows up at the next login, not at a reload."
```

```quiz
id: ba-500
question: "After a change, every login to a Basic-protected area answers 500, and the error log has `[crit] ... open() \"/etc/nginx/lab.htpasswd\" failed (13: Permission denied)`. What is wrong?"
options:
  - text: "The workers, which run as `nginx`, cannot read the file: give it group `nginx` and mode 640"
    correct: true
  - "The file is missing"
  - "A hash in the file is bcrypt"
  - "auth_delay is too long"
explain: "A missing file gives 403; an unreadable one gives 500 at level crit."
```

```quiz
id: ba-delay
question: "With `auth_delay 2s;`, which requests wait two seconds? Choose all that apply."
options:
  - text: "A request with a wrong password"
    correct: true
  - text: "A request with no credentials at all"
    correct: true
  - "A request with the right password"
  - "A request refused by `deny` with 403"
explain: "Every 401 is delayed, the first challenge included. 403s and successes are not."
```

```quiz
id: ba-redirect
question: "Port 80 redirects to HTTPS with `return 301`, and only the 443 server checks passwords. A script calls `http://admin.example.test/` with `-u alice:lab-pass`. Is the password safe?"
options:
  - "Yes: the redirect happens before any authentication"
  - text: "No: the script sent `Authorization` in clear with its first request, before the 301 came back"
    correct: true
  - "Yes: curl never sends credentials to plain HTTP"
  - "No, but only if auth_delay is set"
explain: "The client chooses what to send. HSTS and not listening on 80 at all close the gap for browsers."
```

```task
id: ba-reports-task
title: A password for the reports
goal: |
  The setup made a site in `/home/learner/lab/task-basic/site` with a `reports/` area and a `health` page, and a server for `www.example.test` in `/etc/nginx/conf.d/reports.conf`. Create `/etc/nginx/reports.htpasswd` with one user, `auditor`, password `lab-audit`, hashed with bcrypt, owned by root and group `nginx` with mode 640. Then make the whole server ask for a password with the realm `reports`, except `/health`, which stays open. Reload when done.
hints:
  - "`printf '%s\\n' lab-audit | sudo htpasswd -i -c -B FILE auditor`"
  - "`chown root:nginx` and `chmod 640` on the file."
  - "`auth_basic` and `auth_basic_user_file` in the server, `auth_basic off;` in `location = /health`."
setup: |
  mkdir -p /home/learner/lab/task-basic/site/reports
  printf 'q3 report\n' > /home/learner/lab/task-basic/site/reports/index.html
  printf 'ok\n' > /home/learner/lab/task-basic/site/health
  sudo tee /etc/nginx/conf.d/reports.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/task-basic/site;
      default_type text/plain;
  }
  EOF
  sudo nginx -s reload
checks:
  - name: The file holds auditor with a bcrypt hash
    run: |
      sudo cut -d: -f1,2 /etc/nginx/reports.htpasswd | cut -c1-12
    expect: "auditor:$2y$"
  - name: The file belongs to root, group nginx, mode 640
    run: stat -c '%U:%G %a' /etc/nginx/reports.htpasswd
    expect: "root:nginx 640"
  - name: Without a password the server asks, with realm reports
    run: curl -sS -m 10 -o /dev/null -D - http://www.example.test/reports/ 2>&1 | grep -i '^www-authenticate' | tr -d '\r'
    expect: 'WWW-Authenticate: Basic realm="reports"'
    within: 30
  - name: A wrong password is refused
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' -u auditor:wrong http://www.example.test/reports/ 2>&1
    expect: "401"
  - name: auditor gets the report
    run: curl -sS -m 10 -u auditor:lab-audit http://www.example.test/reports/ 2>&1
    expect: "q3 report"
  - name: /health needs no password
    run: curl -sS -m 10 http://www.example.test/health 2>&1
    expect: "ok"
solution: |
  printf '%s\n' lab-audit | sudo htpasswd -i -c -B /etc/nginx/reports.htpasswd auditor
  sudo chown root:nginx /etc/nginx/reports.htpasswd
  sudo chmod 640 /etc/nginx/reports.htpasswd
  sudo tee /etc/nginx/conf.d/reports.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/task-basic/site;
      default_type text/plain;

      auth_basic           "reports";
      auth_basic_user_file reports.htpasswd;

      location = /health {
          auth_basic off;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ba-tls-task
title: Passwords over HTTPS only, slowly
goal: |
  The setup made a certificate for `shop.example.test` in `/home/learner/lab/certs` and a password file `/etc/nginx/shop.htpasswd` with the user `clerk`, password `lab-shop`. Write `/etc/nginx/conf.d/shop.conf` so that `https://shop.example.test/` answers `shop back office` to `clerk` and asks everyone else for a password, every 401 there takes at least two seconds, and `http://shop.example.test/` only redirects to the same URL on HTTPS with a 301, asking for no password. Reload when done.
hints:
  - "Two servers: one on 80 with `return 301 https://$host$request_uri;`, one on 443 with `ssl`."
  - "Serve the page from `/home/learner/lab/task-shop`, which the setup filled. A `return` in the 443 server would answer before the password is checked."
  - "`auth_delay 2s;`"
setup: |
  [ -s /home/learner/lab/certs/shop.example.test.crt ] || nlab cert shop.example.test > /dev/null
  mkdir -p /home/learner/lab/task-shop
  printf 'shop back office\n' > /home/learner/lab/task-shop/index.html
  [ -s /etc/nginx/shop.htpasswd ] || { printf '%s\n' lab-shop | sudo htpasswd -i -c /etc/nginx/shop.htpasswd clerk > /dev/null 2>&1; }
  sudo chown root:nginx /etc/nginx/shop.htpasswd
  sudo chmod 640 /etc/nginx/shop.htpasswd
checks:
  - name: clerk gets the page over HTTPS
    run: curl -sS -m 10 -u clerk:lab-shop https://shop.example.test/ 2>&1
    expect: "shop back office"
    within: 30
  - name: Without a password HTTPS asks for one
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' https://shop.example.test/ 2>&1
    expect: "401"
  - name: A wrong password waits at least two seconds
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code} %{time_total}' -u clerk:wrong https://shop.example.test/ 2>&1 | awk '{ print $1, ($2 >= 1.9 ? "delayed" : "fast " $2) }'
    expect: "401 delayed"
  - name: Plain HTTP redirects to HTTPS without asking
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}' 'http://shop.example.test/reports?q=1' 2>&1
    expect: "301 https://shop.example.test/reports?q=1"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      return 301 https://$host$request_uri;
  }

  server {
      listen 443 ssl;
      server_name shop.example.test;
      ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;
      root /home/learner/lab/task-shop;

      auth_basic           "shop";
      auth_basic_user_file shop.htpasswd;
      auth_delay           2s;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
