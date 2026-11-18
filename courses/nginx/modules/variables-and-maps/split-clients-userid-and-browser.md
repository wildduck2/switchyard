---
id: split-clients-userid-and-browser
title: Splitting, tagging and sorting clients
summary: "Three modules that tell clients apart. split_clients puts each client in a group by a hash of a string you choose, so the same key always lands in the same group: measure the split over a thousand users, change the salt to reshuffle, and read its two errors. userid gives each visitor an ID cookie: read the cookie it sets, decode the four numbers inside it, follow a visitor across subdomains, reset an ID, mark cookies to reissue them, and read the errors for a bad one. The browser module sorts browsers into modern and ancient by User-Agent, which shows both what it does and why a map is usually better."
minutes: 45
objectives:
  - Split clients into percentage groups with `split_clients`, choose its key and salt, and read its errors
  - Measure a split and show that a key always lands in the same group
  - Give visitors an ID cookie with `userid` and its `userid_name`, `userid_domain`, `userid_path`, `userid_expires`, `userid_flags`, `userid_mark`, `userid_p3p` and `userid_service`
  - Read `$uid_got`, `$uid_set` and `$uid_reset`, decode the cookie's contents, and read the errors for bad cookies
  - Sort browsers with `modern_browser`, `ancient_browser` and their values, read `$modern_browser`, `$ancient_browser` and `$msie`, and say where the module falls short
sources:
  - title: "nginx: Module ngx_http_split_clients_module"
    url: https://nginx.org/en/docs/http/ngx_http_split_clients_module.html
  - title: "nginx: Module ngx_http_userid_module"
    url: https://nginx.org/en/docs/http/ngx_http_userid_module.html
  - title: "nginx: Module ngx_http_browser_module"
    url: https://nginx.org/en/docs/http/ngx_http_browser_module.html
  - title: "nginx source: src/http/modules/ngx_http_split_clients_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_split_clients_module.c
  - title: "nginx source: src/http/modules/ngx_http_userid_filter_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_userid_filter_module.c
  - title: "nginx source: src/http/modules/ngx_http_browser_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_browser_module.c
  - title: "nginx CHANGES (1.0.1 MurmurHash2, 1.31.2 split_clients fix)"
    url: https://nginx.org/en/CHANGES
resources:
  - title: "nginx: Module ngx_otel_module (sampling with split_clients)"
    url: https://nginx.org/en/docs/ngx_otel_module.html
    kind: reference
    note: "The OpenTelemetry module's example samples traces with split_clients on $otel_trace_id."
  - title: "Apache mod_usertrack"
    url: https://httpd.apache.org/docs/2.4/mod/mod_usertrack.html
    kind: docs
    note: "Apache's own visitor cookie, with directives much like userid's."
---

## split_clients

[`split_clients`](https://nginx.org/en/docs/http/ngx_http_split_clients_module.html#split_clients) "creates variables suitable for A/B testing, also known as split testing":

| | |
| --- | --- |
| Syntax | `split_clients string $variable { ... }` |
| Default | none |
| Context | `http` (and `stream`, in its own module) |

"The value of the original string is hashed using MurmurHash2", which nginx has used since 1.0.1 "because of better distribution". The hash is a number from 0 to 4294967295, and the lines in the block cut that range into slices by percentage, in order. The docs' example gives 0.5% to `.one`, the next 2% to `.two`, and the rest, written `*`, to an empty string: "hash values from 0 to 21474835 (0.5%) correspond to the value ".one" ..., hash values from 21474836 to 107374180 (2%) correspond to the value ".two", and hash values from 107374181 to 4294967295 correspond to the value "" (an empty string)."

Because it is a hash, not a random number, **the same string always lands in the same slice**. That is the point: a user keyed by something stable sees the same variant on every visit. A thousand users, keyed by a query argument so the lab can be a thousand users at once:

```console runnable
$ sudo tee /etc/nginx/conf.d/ab.conf > /dev/null <<'EOF'
> split_clients "${arg_user}spring" $layout {
>     20%   new;
>     *     classic;
> }
> split_clients "${arg_user}summer" $layout_next {
>     20%   new;
>     *     classic;
> }
>
> server {
>     listen 80;
>     server_name shop.example.test;
>     default_type text/plain;
>
>     location /layout {
>         return 200 "$layout\n";
>     }
>     location /both {
>         return 200 "user $arg_user: spring=$layout summer=$layout_next\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 'http://shop.example.test/layout?user=1' 2>/dev/null | grep -q -e new -e classic || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 30 "http://shop.example.test/layout?user=[1-1000]" | sort | uniq -c
    797 classic
    203 new
```
<!-- capture: the two counts, close to 800 and 200; they are fixed by the hash, so they are the same on every run -->

- **`"${arg_user}spring"`** is the string that is hashed: the user's ID followed by a word, a **salt**. Braces, as in the first lesson, keep the name `arg_user` apart from the text.
- **`20%   new;`** gives the first fifth of the hash range to `new`, and **`*`** the rest to `classic`.
- **`curl "...?user=[1-1000]"`** is curl's own URL globbing: a thousand requests, `user=1` to `user=1000`, over one connection, each printing its body. `sort | uniq -c` counts the answers. A hash spreads well, so the counts land near 20% and 80% of the requests, not exactly on them.

The same user, three times, and eight users under two salts:

```console runnable
$ for i in 1 2 3; do curl -sS -m 10 'http://shop.example.test/layout?user=42'; done; curl -sS -m 30 "http://shop.example.test/both?user=[1-8]"
classic
classic
classic
user 1: spring=classic summer=classic
user 2: spring=new summer=classic
user 3: spring=classic summer=classic
user 4: spring=classic summer=new
user 5: spring=classic summer=classic
user 6: spring=classic summer=classic
user 7: spring=new summer=new
user 8: spring=classic summer=classic
```
<!-- capture: user 42 three times the same; which users are new under each salt depends on the hash -->

User 42 gets the same answer every time. Changing the salt from `spring` to `summer` keeps the proportions but reshuffles who is in which group, so the next experiment's `new` group is not the same people as the last one's. Keep the salt while an experiment runs; change it for the next.

### The rules for the percentages

From the module's source, which the page does not spell out:

- A percentage has **at most two decimal places**: `0.25%` works, `0.125%` is refused.
- The slices are taken **in order**, and `*` takes whatever is left; if the percentages add up to less than 100% and there is no `*`, the rest gets an empty value.
- More than 100% in total is refused. And 1.31.2 fixed a bug in which "a variable defined by the "split_clients" directive might be empty if all percentages were specified explicitly and summed up to 100%".

```console runnable
$ printf 'split_clients $request_id $x {\n    60%%  a;\n    50%%  b;\n}\n' | sudo tee /etc/nginx/conf.d/bad.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1
nginx: [emerg] percent total is greater than 100% in /etc/nginx/conf.d/bad.conf:4

$ printf 'split_clients $request_id $x {\n    0.125%%  a;\n    *       b;\n}\n' | sudo tee /etc/nginx/conf.d/bad.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; sudo rm /etc/nginx/conf.d/bad.conf
nginx: [emerg] invalid percent value "0.125%" in /etc/nginx/conf.d/bad.conf:2
```
<!-- capture: both messages, and the line each names; the total is checked when the block closes -->

`printf` needs `%%` for one `%`. The total is checked when the block is complete, so its error names the closing line.

### Choosing the key

| Key | Groups | Good for |
| --- | --- | --- |
| `"${remote_addr}AAA"` (the docs' example) | Per client address | Quick splits; a whole office behind one address lands together, and a phone changing networks may switch groups |
| A visitor cookie, such as userid's below | Per browser | Experiments a visitor should not see change |
| A user ID from your application, in a header or cookie | Per account | The same variant on every device |
| `$request_id` | Per request, at random | Sampling: log or trace a share of requests |

The OpenTelemetry module's page samples traces that way, `split_clients "$otel_trace_id" $ratio_sampler { 10% on; * off; }`, and the same shape samples an access log with `access_log ... if=$sampled;` ([[logging]]). The variable can go anywhere a value can: the docs' `index index${variant}.html` serves a different index file, and [[upstreams-and-load-balancing]] sends a share of traffic to a canary back end.

## userid

[`ngx_http_userid_module`](https://nginx.org/en/docs/http/ngx_http_userid_module.html) "sets cookies suitable for client identification. Received and set cookies can be logged using the embedded variables `$uid_got` and `$uid_set`. This module is compatible with the mod_uid module for Apache." It gives each browser that has no ID cookie a new one, and from then on reads it. Every directive works in `http`, `server` and `location`:

| Directive | Default | What it sets |
| --- | --- | --- |
| `userid on \| v1 \| log \| off;` | `off` | `on` sets version 2 cookies and logs received ones; `v1` sets version 1 cookies; `log` only reads cookies, setting none; `off` does neither |
| `userid_name name;` | `uid` | The cookie's name |
| `userid_domain name \| none;` | `none` | The cookie's `domain`; `none` sets no domain, so the cookie stays with the exact host |
| `userid_path path;` | `/` | The cookie's `path` |
| `userid_expires time \| max \| off;` | `off` | How long the browser keeps it; `max` means "31 Dec 2037 23:55:55 GMT"; `off` makes it a session cookie |
| `userid_flags off \| flag ...;` (1.19.3) | `off` | `secure`, `httponly`, `samesite=strict`, `samesite=lax`, `samesite=none` |
| `userid_mark letter \| digit \| = \| off;` | `off` | A mark character in the cookie, to reissue cookies without changing IDs |
| `userid_p3p string \| none;` | `none` | A `P3P` header to send with the cookie |
| `userid_service number;` | the server's IP address | A number that keeps IDs unique when several servers issue them |

[`userid`](https://nginx.org/en/docs/http/ngx_http_userid_module.html#userid), [`userid_name`](https://nginx.org/en/docs/http/ngx_http_userid_module.html#userid_name), [`userid_domain`](https://nginx.org/en/docs/http/ngx_http_userid_module.html#userid_domain), [`userid_path`](https://nginx.org/en/docs/http/ngx_http_userid_module.html#userid_path), [`userid_expires`](https://nginx.org/en/docs/http/ngx_http_userid_module.html#userid_expires) and [`userid_flags`](https://nginx.org/en/docs/http/ngx_http_userid_module.html#userid_flags) are the ones most configurations need:

```console runnable
$ sudo tee /etc/nginx/conf.d/uid.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name www.example.test api.example.test;
>     default_type text/plain;
>
>     userid          on;
>     userid_name     vid;
>     userid_domain   example.test;
>     userid_path     /;
>     userid_expires  365d;
>     userid_flags    httponly samesite=lax;
>
>     location / {
>         return 200 "got=[$uid_got] set=[$uid_set]\n";
>     }
>     location /logout {
>         set $uid_reset log;
>         return 200 "got=[$uid_got] set=[$uid_set]\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload; mkdir -p ~/lab
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -D - -o /dev/null http://www.example.test/ 2>/dev/null | grep -qi '^set-cookie: vid=' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -c ~/lab/jar http://www.example.test/ | tr -d '\r' | grep -i -e '^set-cookie' -e '^got'
Set-Cookie: vid=fwAAAWr622YaKwlyAwMDAg==; expires=Tue, 16-Nov-27 10:31:02 GMT; domain=example.test; path=/; httponly; samesite=lax
got=[] set=[vid=0100007F66DBFA6A72092B1A02030303]
```
<!-- capture: the Set-Cookie layout and the set= value; the ID, its hex form and the expiry date vary -->

`-D -` prints the response headers, `-c ~/lab/jar` saves the cookies the server sets in a file curl can send back later with `-b`, `tr -d '\r'` drops the headers' carriage returns, and the two `grep -e` patterns keep the cookie and the body. The first request had no cookie, so nginx made an ID and sent it:

- **`vid=fwAA...==`** is the ID: 16 bytes in base64, 24 characters ending `==`.
- **`expires=Tue, 16-Nov-27 ...`**: a year from now, from `userid_expires 365d`, in the old cookie date format with a two-digit year.
- **`domain=example.test`** lets the browser send the cookie to `www.example.test`, `api.example.test` and every other subdomain. Without `userid_domain`, it would go back only to the host that set it.
- **`path=/`**, then the flags: **`httponly`** keeps the cookie from JavaScript, **`samesite=lax`** from most cross-site requests.
- **`$uid_got`** is empty (nothing was received) and **`$uid_set`** holds the cookie's name and the ID it is setting, as 32 hexadecimal digits.

The second request, to the other subdomain, sends the cookie curl saved:

```console runnable
$ curl -sS -m 10 -D - -b ~/lab/jar http://api.example.test/ | tr -d '\r' | grep -i -e '^set-cookie' -e '^got'
got=[vid=0100007F66DBFA6A72092B1A02030303] set=[]
```
<!-- capture: no Set-Cookie line; got= holds the same ID as set= did -->

No `Set-Cookie` this time: the browser has an ID, so `$uid_got` holds it and `$uid_set` is empty. A log line with `$uid_got$uid_set` therefore always has the visitor's ID, new or returning ([[logging]]).

### What is inside the ID

The 16 bytes are four 32-bit numbers. With `userid on` (version 2 cookies) they are written in network byte order:

```console runnable
$ v=$(grep vid ~/lab/jar | cut -f7); echo "$v"; echo "$v" | base64 -d | od -An -tx1; printf 'made at %d, now %d\n' "0x$(echo "$v" | base64 -d | od -An -tx1 -j4 -N4 | tr -d ' ')" "$(date +%s)"
fwAAAWr622YaKwlyAwMDAg==
 7f 00 00 01 6a fa db 66 1a 2b 09 72 03 03 03 02
made at 1794825062, now 1794825076
```
<!-- capture: the first four bytes are 7f 00 00 01; the second four are the time the cookie was made, a few seconds before now -->

`cut -f7` takes the value from curl's tab-separated cookie file, `base64 -d` decodes it, `od -An -tx1` prints the bytes in hex, and `-j4 -N4` picks bytes 4 to 7.

1. **`7f 00 00 01`**, the **service**: with no `userid_service`, "for version 2 cookies, the default value is the number composed from the last four octets of the server's IP address", here 127.0.0.1. Several servers that issue IDs need different service numbers, or the same address, to keep IDs unique; that is what `userid_service` is for. "For version 1 cookies, the default value is zero."
2. **The time** the cookie was made, in seconds since 1970.
3. **A value from the worker's PID and start time.**
4. **A sequence number** the worker counts up.

`$uid_set` and `$uid_got` print the same four numbers in hexadecimal as the machine holds them in memory, which on this little-endian machine turns `7f 00 00 01` into `0100007F`. For a version 1 cookie, `userid v1`, the numbers are written without conversion to network order; use `on` unless you share cookies with something that wrote version 1.

### Resetting, and bad cookies

`$uid_reset` is the one variable you set yourself: "If the variable is set to a non-empty string that is not "0", the client identifiers are reset. The special value "log" additionally leads to the output of messages about the reset identifiers to the error_log." The `/logout` location sets it:

```console runnable
$ curl -sS -m 10 -D - -b ~/lab/jar -c ~/lab/jar http://www.example.test/logout | tr -d '\r' | grep -i -e '^set-cookie' -e '^got'; grep 'was reset' /var/log/nginx/error.log | tail -n 1
Set-Cookie: vid=fwAAAWr623caKwlyAwMEAg==; expires=Tue, 16-Nov-27 10:31:19 GMT; domain=example.test; path=/; httponly; samesite=lax
got=[vid=0100007F66DBFA6A72092B1A02030303] set=[vid=0100007F77DBFA6A72092B1A02040303]
2026/11/16 10:31:19 [notice] 2418#2418: *37 userid cookie "vid=0100007F66DBFA6A72092B1A02030303" was reset, client: 127.0.0.1, server: www.example.test, request: "GET /logout HTTP/1.1", host: "www.example.test"
```
<!-- capture: a new Set-Cookie with a new ID, and the notice naming the old ID -->

The old ID came in (`got`), a new one went out (`set`, and a `Set-Cookie` that `-c` saved over the old), and the error log has a `[notice]` naming the ID that was dropped. A cookie nginx cannot read is replaced too, with an `[error]` line:

```console runnable
$ curl -sS -m 10 -D - -o /dev/null -b 'vid=abc' http://www.example.test/ | tr -d '\r' | grep -ci '^set-cookie: vid='; grep 'userid cookie' /var/log/nginx/error.log | tail -n 1
1
2026/11/16 10:31:40 [error] 2418#2418: *38 client sent too short userid cookie "abc", client: 127.0.0.1, server: www.example.test, request: "GET / HTTP/1.1", host: "www.example.test"
```
<!-- capture: a new cookie is set, and the error names the bad value -->

nginx reads the first 22 characters of the cookie as base64; a shorter value is `too short`, one that does not decode is `client sent invalid userid cookie`.

### Marks, and P3P

[`userid_mark`](https://nginx.org/en/docs/http/ngx_http_userid_module.html#userid_mark) "enables the cookie marking mechanism and sets the character used as a mark. This mechanism is used to add or change userid_p3p and/or a cookie expiration time while preserving the client identifier." The mark replaces the first `=` of the base64 padding. When a cookie arrives without the current mark, nginx sends it again, with the same ID, the mark, and the current expiry and P3P header. So after changing `userid_expires`, a new mark makes every returning browser pick up the new expiry:

```console runnable
$ sudo sed -i 's/userid_flags    httponly samesite=lax;/&\n    userid_mark     v;/' /etc/nginx/conf.d/uid.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ old=$(grep vid ~/lab/jar | cut -f7); i=0; until curl -sS -m 10 -D - -o /dev/null -b ~/lab/jar http://www.example.test/ 2>/dev/null | grep -qi '^set-cookie: vid=[^;]*v=;' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; new=$(curl -sS -m 10 -D - -o /dev/null -b ~/lab/jar http://www.example.test/ | tr -d '\r' | sed -n 's/^Set-Cookie: vid=\([^;]*\);.*/\1/p'); echo "old=$old"; echo "new=$new"
old=fwAAAWr623caKwlyAwMEAg==
new=fwAAAWr623caKwlyAwMEAgv=
```
<!-- capture: the same first 22 characters, then v= in place of == -->

The `sed` adds `userid_mark v;` after the flags line. The first 22 characters, the ID, are unchanged; the cookie now ends `v=`.

[`userid_p3p`](https://nginx.org/en/docs/http/ngx_http_userid_module.html#userid_p3p) sets the `P3P` header, a machine-readable privacy policy from the early 2000s that browsers no longer act on; leave it at `none`. And [`userid_service`](https://nginx.org/en/docs/http/ngx_http_userid_module.html#userid_service), from above, matters only with several servers.

A long-lived ID cookie identifies a browser across visits, which in many places makes it personal data that needs the visitor's consent. That is a decision for whoever runs the site, not for nginx.

```console runnable
$ sudo rm /etc/nginx/conf.d/uid.conf /etc/nginx/conf.d/ab.conf; sudo nginx -s reload
```

## The browser module

[`ngx_http_browser_module`](https://nginx.org/en/docs/http/ngx_http_browser_module.html) "creates variables whose values depend on the value of the "User-Agent" request header field": `$modern_browser` and `$ancient_browser`, set to their values when a browser is found modern or ancient, and `$msie`, which "equals "1" if a browser was identified as MSIE of any version". Its directives, in `http`, `server` and `location`:

- **`modern_browser browser version;`** "Specifies a version starting from which a browser is considered modern. A browser can be any one of the following: `msie`, `gecko` (browsers based on Mozilla), `opera`, `safari`, or `konqueror`." Versions are written X, X.X, X.X.X or X.X.X.X, up to 4000, 4000.99, 4000.99.99 and 4000.99.99.99.
- **`modern_browser unlisted;`** considers a browser modern if no `modern_browser` or `ancient_browser` line lists it. "Otherwise such a browser is considered ancient. If a request does not provide the "User-Agent" field in the header, the browser is treated as not being listed."
- **`ancient_browser string ...;`** "If any of the specified substrings is found in the "User-Agent" request header field, the browser will be considered ancient. The special string "netscape4" corresponds to the regular expression "^Mozilla/[1-4]"."
- **`modern_browser_value string;`** and **`ancient_browser_value string;`** set the two variables' values; both default to `1`.

How the version is found is in the module's source: after `MSIE ` for msie, `rv:` for gecko, `Safari/` for safari, `Opera` for opera and `Konqueror/` for konqueror.

```console runnable
$ sudo tee /etc/nginx/conf.d/browser.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name static.example.test;
>     default_type text/plain;
>
>     modern_browser        gecko   100.0;
>     modern_browser        safari  413;
>     modern_browser        msie    9.0;
>     modern_browser        unlisted;
>     ancient_browser       Lynx netscape4;
>     modern_browser_value  modern;
>     ancient_browser_value ancient;
>
>     location / {
>         return 200 "modern=[$modern_browser] ancient=[$ancient_browser] msie=[$msie]\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://static.example.test/ 2>/dev/null | grep -q '^modern=' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; while read -r name ua; do printf '%-10s ' "$name"; curl -sS -m 10 -A "$ua" http://static.example.test/; done <<'EOF'
> firefox130 Mozilla/5.0 (X11; Linux x86_64; rv:130.0) Gecko/20100101 Firefox/130.0
> firefox60  Mozilla/5.0 (X11; Linux x86_64; rv:60.0) Gecko/20100101 Firefox/60.0
> chrome     Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36
> msie6      Mozilla/4.0 (compatible; MSIE 6.0; Windows NT 5.1)
> lynx       Lynx/2.9.0 libwww-FM/2.14
> netscape4  Mozilla/4.08 [en] (X11; U; Linux)
> curl       curl/8.18.0
> EOF
firefox130 modern=[modern] ancient=[] msie=[]
firefox60  modern=[] ancient=[ancient] msie=[]
chrome     modern=[modern] ancient=[] msie=[]
msie6      modern=[] ancient=[ancient] msie=[1]
lynx       modern=[] ancient=[ancient] msie=[]
netscape4  modern=[] ancient=[ancient] msie=[]
curl       modern=[modern] ancient=[] msie=[]
```
<!-- capture: each User-Agent's classification as the module's rules predict -->

- **Firefox 130 and 60** are both `gecko`, read from `rv:`; 130.0 is at least 100.0 and modern, 60.0 is not, and a listed browser below its version is ancient.
- **Chrome** is not in the list by name, but its User-Agent ends `Safari/537.36`, and 537.36 is at least 413: it counts as a modern Safari. Every Chromium browser says the same.
- **MSIE 6** is `msie` below 9.0: ancient, and `$msie` is `1`.
- **Lynx** matches the `ancient_browser` substring, **Netscape 4** the special `netscape4`.
- **curl** is in no list, and `unlisted` makes it modern.

The module dates from when MSIE 5 and Netscape 4 were real problems, and it still works on configurations that use it, like the docs' `index index.${modern_browser}html index.html;` or a redirect of ancient browsers to a page of their own. Its view of a browser is coarse: Internet Explorer 11, for one, never says `MSIE`, has `rv:11.0`, and counts as Gecko 11. For anything new, a `map` on `$http_user_agent` says exactly what it matches, as the map lesson did with devices, and the best practice of all is to send one page that works everywhere.

```console runnable
$ sudo rm /etc/nginx/conf.d/browser.conf; sudo nginx -s reload
```

```mistakes
- **Keying a split on `$request_id` for an A/B test.** Each request lands anywhere; a visitor sees both variants. Key on something stable.
- **Reusing the salt for a new experiment.** The same people land in the same groups; change it.
- **`0.125%`, or a total over 100%.** Two decimal places at most, and the slices must fit in 100%.
- **Leaving out `userid_domain` on a site of several subdomains.** Each host gives the visitor a different ID.
- **Expecting `$uid_set` on every request.** It is set only when nginx sends a new cookie; use `$uid_got$uid_set` for "the visitor's ID".
- **Trusting the browser module's classes.** It reads a few version strings in the User-Agent; Chromium passes as Safari and IE 11 as Gecko.
```

## Practice

```quiz
id: sc-stable
question: "Why does a user keyed by `\"${cookie_vid}x1\"` always see the same variant?"
options:
  - "nginx stores each user's variant in shared memory"
  - text: "The variant is a slice of a hash of the key, and the same key always hashes the same"
    correct: true
  - "The browser caches the variant"
  - "split_clients sets a cookie"
explain: "MurmurHash2 of the string decides; nothing is stored."
```

```quiz
id: sc-percent
question: "Which `split_clients` line does nginx refuse?"
options:
  - "`0.5%  a;`"
  - "`33.33%  b;`"
  - text: "`12.345%  c;`"
    correct: true
  - "`*  d;`"
explain: "A percentage has at most two decimal places."
```

```quiz
id: sc-uid-got
question: "A browser sends a valid `uid` cookie to a server with `userid on;`. What are `$uid_got` and `$uid_set`?"
options:
  - text: "`$uid_got` holds the cookie's name and ID; `$uid_set` is empty, and no Set-Cookie is sent"
    correct: true
  - "Both hold the ID"
  - "`$uid_set` holds a new ID"
  - "Both are empty"
explain: "A new cookie is sent only when there is none, it is bad, it lacks the current mark, or `$uid_reset` is set."
```

```quiz
id: sc-mark
question: "What is `userid_mark` for?"
options:
  - "Marking cookies as secure"
  - text: "Reissuing existing cookies with a new expiry or P3P header while keeping each visitor's ID"
    correct: true
  - "Choosing the hash for split_clients"
  - "Telling version 1 cookies from version 2"
explain: "A cookie without the current mark is sent again, same ID, new mark."
```

```quiz
id: sc-browser
question: "With `modern_browser safari 413;` and no other `modern_browser` line except `unlisted`, how does the browser module classify a current Chrome?"
options:
  - "Ancient, since Chrome is not listed"
  - text: "Modern, because its User-Agent contains `Safari/537.36`"
    correct: true
  - "Unknown: both variables are empty"
  - "As MSIE"
explain: "The module looks for `Safari/` and the version after it."
```

```task
id: sc-split
title: Thirty percent see the new checkout
goal: |
  Write `/etc/nginx/conf.d/checkout.conf` with a `split_clients` on the string `${arg_user}checkout-1` that gives `new` to 30% and `classic` to the rest, and a server for `admin.example.test` whose `/checkout` answers the variant alone, as text. Reload.
hints:
  - "`split_clients \"${arg_user}checkout-1\" $checkout { 30% new; * classic; }`"
  - "`curl -sS -m 30 \"http://admin.example.test/checkout?user=[1-1000]\" | sort | uniq -c` shows the split."
checks:
  - name: User 42 gets the same answer three times
    run: for i in 1 2 3; do curl -sS -m 10 'http://admin.example.test/checkout?user=42' 2>&1 | head -c 50; done | sort -u | wc -l | tr -d ' '
    expect: "1"
    within: 30
  - name: Users 1 to 200 see both variants
    run: curl -sS -m 30 'http://admin.example.test/checkout?user=[1-200]' 2>&1 | sort -u | head -n 5
    expect: |
      classic
      new
  - name: Between 25% and 35% of 1000 users see new
    run: |
      n=$(curl -sS -m 60 'http://admin.example.test/checkout?user=[1-1000]' 2>&1 | grep -cx new); if [ "$n" -ge 250 ] && [ "$n" -le 350 ]; then echo ok; else echo "new=$n of 1000"; fi
    expect: ok
solution: |
  sudo tee /etc/nginx/conf.d/checkout.conf > /dev/null <<'EOF'
  split_clients "${arg_user}checkout-1" $checkout {
      30%   new;
      *     classic;
  }

  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;

      location /checkout {
          return 200 "$checkout\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: sc-visitor
title: A visitor cookie
goal: |
  Write a server for `example.test` in `/etc/nginx/conf.d/visitor.conf` that gives every browser without one a cookie named `vid` with path `/`, kept as long as nginx allows, and hidden from JavaScript. Its `/` answers `got=[$uid_got] set=[$uid_set]`. Reload.
hints:
  - "`userid on; userid_name vid; userid_expires max; userid_flags httponly;`"
  - "The path is `/` by default."
checks:
  - name: A new browser gets the vid cookie with the right attributes
    run: |
      curl -sS -m 10 -D - -o /dev/null http://example.test/ 2>&1 | tr -d '\r' | grep -i '^set-cookie:' | sed 's#vid=[A-Za-z0-9+/]\{22\}==#vid=ID#' | tr 'A-Z' 'a-z'
    expect: "set-cookie: vid=id; expires=thu, 31-dec-37 23:55:55 gmt; path=/; httponly"
    within: 30
  - name: A browser with a cookie gets no new one
    run: curl -sS -m 10 -D - -o /dev/null -b 'vid=fwAAAWr622YaKwlyAwMDAg==' http://example.test/ 2>&1 | tr -d '\r' | grep -ci '^set-cookie:' || true
    expect: "0"
  - name: The returning ID is in $uid_got
    run: curl -sS -m 10 -b 'vid=fwAAAWr622YaKwlyAwMDAg==' http://example.test/ 2>&1 | head -c 200
    match: 'got=\[vid=[0-9A-F]{32}\] set=\[\]'
solution: |
  sudo tee /etc/nginx/conf.d/visitor.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name example.test;
      default_type text/plain;

      userid          on;
      userid_name     vid;
      userid_expires  max;
      userid_flags    httponly;

      location / {
          return 200 "got=[$uid_got] set=[$uid_set]\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: sc-upgrade
title: A page for old browsers
optional: true
goal: |
  Write a server for `www.example.test` in `/etc/nginx/conf.d/upgrade.conf` that answers `upgrade` to ancient browsers and `welcome` to everyone else. Ancient means Lynx or Netscape 4 (the module's `netscape4`); every unlisted browser is modern. Use the browser module, and a predicate location on `$ancient_browser`. Reload.
hints:
  - "`ancient_browser Lynx netscape4;` and `modern_browser unlisted;`"
  - "`location $ancient_browser { return 200 \"upgrade\\n\"; }` beside `location / { return 200 \"welcome\\n\"; }`"
checks:
  - name: Lynx gets upgrade
    run: curl -sS -m 10 -A 'Lynx/2.9.0 libwww-FM/2.14' http://www.example.test/ 2>&1 | head -c 100
    expect: upgrade
    within: 30
  - name: Netscape 4 gets upgrade
    run: curl -sS -m 10 -A 'Mozilla/4.08 [en] (X11; U; Linux)' http://www.example.test/page 2>&1 | head -c 100
    expect: upgrade
  - name: Firefox and curl get welcome
    run: curl -sS -m 10 -A 'Mozilla/5.0 (X11; Linux x86_64; rv:130.0) Gecko/20100101 Firefox/130.0' http://www.example.test/ 2>&1 | head -c 100; curl -sS -m 10 http://www.example.test/ 2>&1 | head -c 100
    expect: |
      welcome
      welcome
solution: |
  sudo tee /etc/nginx/conf.d/upgrade.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      default_type text/plain;

      ancient_browser  Lynx netscape4;
      modern_browser   unlisted;

      location $ancient_browser {
          return 200 "upgrade\n";
      }
      location / {
          return 200 "welcome\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
