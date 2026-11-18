---
id: stale-and-revalidation
title: "Stale answers, background updates and revalidation"
summary: "An expired copy stays on disk, and nginx can still use it. proxy_cache_use_stale sends it when the back end is down or failing, and while another request fetches the new one; proxy_cache_background_update fetches that new copy behind the client's back; proxy_cache_revalidate asks the back end whether the old copy is still good, with If-Modified-Since and If-None-Match. Stop the back end and keep serving, watch STALE, UPDATING and REVALIDATED appear, and read in the log why a background update holds its request open."
minutes: 40
objectives:
  - "Serve expired copies when the back end fails with `proxy_cache_use_stale`, and say which failures each parameter covers"
  - "Explain `stale-if-error` and `stale-while-revalidate` from the back end, and how they rank against the directive"
  - "Show `UPDATING` with `proxy_cache_use_stale updating`, and `STALE` with `proxy_cache_background_update`"
  - "Revalidate expired copies with `proxy_cache_revalidate`, and read the 304 in the back end's log"
sources:
  - title: "nginx: proxy_cache_use_stale"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_use_stale
  - title: "nginx: proxy_cache_background_update"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_background_update
  - title: "nginx: proxy_cache_revalidate"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_revalidate
  - title: "nginx: proxy_next_upstream (the failure parameters)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream
  - title: "nginx source: src/http/ngx_http_upstream.c (STALE, UPDATING, REVALIDATED, the background subrequest)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
  - title: "nginx source: src/http/ngx_http_file_cache.c (the updating flag, stale-while-revalidate and stale-if-error times)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_file_cache.c
  - title: "nginx trac #1723: a request with a background update is finalized after it"
    url: https://trac.nginx.org/nginx/ticket/1723
  - title: "nginx: CHANGES (background update and Cache-Control extensions in 1.11.10, http_429 in 1.11.13, CVE-2026-60005 in 1.31.3)"
    url: https://nginx.org/en/CHANGES
---

## An expired copy is still a copy

The third lesson saw a copy turn `EXPIRED`: nginx asked the back end again and replaced it. Until then the old copy was still on disk, and it stays there until `inactive` passes without a request or `max_size` needs the room. Three directives put it to use:

| Directive | Uses the expired copy when | Status |
| --- | --- | --- |
| `proxy_cache_use_stale error timeout http_5xx ...` | the back end fails | `STALE` |
| `proxy_cache_use_stale updating` | another request is already fetching the new copy | `UPDATING` |
| `proxy_cache_background_update on` | always, while a subrequest fetches the new copy | `STALE` |
| `proxy_cache_revalidate on` | the back end says, with a 304, that it has not changed | `REVALIDATED` |

## The lab

app1 for the failures and the updates, and a second server in the same nginx, on 127.0.0.1:8098, as an origin with real validators for the revalidation:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081

$ mkdir -p ~/lab/site/docs && echo 'notes, version 1' > ~/lab/site/docs/notes.txt
```

```sh runnable
sudo tee /etc/nginx/conf.d/stale.conf > /dev/null <<'EOF'
proxy_cache_path /var/cache/nginx/stale levels=1:2 keys_zone=stale:10m inactive=1h;

log_format stale '$upstream_cache_status $status "$request" rt=$request_time';
log_format origin escape=none '$status "$request" ims=$http_if_modified_since inm=$http_if_none_match';

server {
    listen 127.0.0.1:8098;
    root /home/learner/lab/site;
    expires 3s;
    access_log /var/log/nginx/origin.log origin;
}

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/stale.log stale;

    proxy_cache stale;
    proxy_cache_key $scheme://$host$request_uri;
    add_header X-Cache $upstream_cache_status always;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }

    location /stale/ {
        proxy_cache_use_stale error timeout http_500 http_502 http_503 http_504;
        proxy_pass http://127.0.0.1:8081/;
    }

    location /updating/ {
        proxy_cache_valid 200 2s;
        proxy_cache_use_stale updating;
        proxy_pass http://127.0.0.1:8081/;
    }

    location /background/ {
        proxy_cache_valid 200 2s;
        proxy_cache_use_stale updating;
        proxy_cache_background_update on;
        proxy_pass http://127.0.0.1:8081/;
    }

    location /docs/ {
        proxy_cache_revalidate on;
        proxy_pass http://127.0.0.1:8098;
    }
}
EOF
```

- **`inactive=1h`**: expired copies stay an hour without requests, long enough for the demonstrations below.
- **The origin server** on 127.0.0.1:8098 serves `~/lab/site` as files ([[serving-static-content]]): each answer has a `Last-Modified` and an `ETag`, and **`expires 3s`** gives it `Cache-Control: max-age=3`. Its log shows the conditional headers it receives; **`escape=none`** writes them without escaping their quotes ([[logging]]).
- **`rt=$request_time`** in the front's log: how long each request took, to the end of its logging.
- **`/updating/`** and **`/background/`** keep labapp's `/slow` answers, which carry no caching headers, for 2 seconds.
- **`/docs/`** passes to the origin with the URI unchanged: `/docs/notes.txt` is the file `~/lab/site/docs/notes.txt`.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' http://example.test/health 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo ready
ready
```

## When the back end fails

[`proxy_cache_use_stale`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_use_stale):

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_cache_use_stale error \| timeout \| invalid_header \| updating \| http_500 \| http_502 \| http_503 \| http_504 \| http_403 \| http_404 \| http_429 \| off ...;` | `proxy_cache_use_stale off;` | `http`, `server`, `location` |

"Determines in which cases a stale cached response can be used during communication with the proxied server. The directive's parameters match the parameters of the [`proxy_next_upstream`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream) directive" ([[buffering-timeouts-and-errors]]):

- **`error`**: the connection failed, or the request or the response could not be passed; also "if a proxied server to process a request cannot be selected", when every server of a group is down.
- **`timeout`**: a connect, send or read timeout.
- **`invalid_header`**: the back end sent an empty or broken header.
- **`http_500`**, **`http_502`**, **`http_503`**, **`http_504`**, **`http_403`** (1.5.1), **`http_404`**, **`http_429`** (1.11.13): the back end answered with that status.
- **`updating`**: the next section.

Three copies that expire after a second: one in `/` with nothing, one in `/` whose back end allows stale use itself, one in `/stale/`:

```console runnable
$ for p in '/cache?max_age=1' '/headers?Cache-Control=max-age=1,%20stale-if-error=60' '/stale/cache?max_age=1'; do printf '%s ' "$p"; curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-cache}\n' "http://example.test$p"; done
/cache?max_age=1 200 MISS
/headers?Cache-Control=max-age=1,%20stale-if-error=60 200 MISS
/stale/cache?max_age=1 200 MISS

$ nlab kill app1
app1 stopped
```

- **`printf '%s ' "$p"`** prints the path, then curl prints the status and `X-Cache` on the same line.
- **`nlab kill app1`**: app1 is gone; nothing listens on 127.0.0.1:8081.

Wait until the last copy stored has expired, then ask for all three and for a path never cached:

```console runnable
$ i=0; until s=$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' 'http://example.test/stale/cache?max_age=1'); [ "$s" != HIT ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo "$s"
STALE

$ for p in '/cache?max_age=1' '/headers?Cache-Control=max-age=1,%20stale-if-error=60' '/stale/cache?max_age=1' '/stale/never-cached'; do printf '%s ' "$p"; curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-cache}\n' "http://example.test$p"; done
/cache?max_age=1 502 EXPIRED
/headers?Cache-Control=max-age=1,%20stale-if-error=60 200 STALE
/stale/cache?max_age=1 200 STALE
/stale/never-cached 502 MISS

$ tail -n 1 /var/log/nginx/error.log
2026/11/16 10:40:02 [error] 2345#2345: *61 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.1, server: example.test, request: "GET /stale/never-cached HTTP/1.1", upstream: "http://127.0.0.1:8081/never-cached", host: "example.test"
```
<!-- capture: 502 EXPIRED; 200 STALE; 200 STALE; 502 MISS; the connect() failed line (time, PIDs and connection number vary) -->

- **`502 EXPIRED`**: in `/`, the copy had expired, nginx tried app1, the connection was refused, and the client got nginx's 502.
- **`200 STALE`** for the `stale-if-error=60` copy, in the same location: the back end's own header allowed it.
- **`200 STALE`** in `/stale/`: the directive allowed it. Every client still gets the page, a little old.
- **`502 MISS`**: no copy, nothing to fall back on. A stale copy only exists for what was asked for before the outage.
- **The error log** still records every failed attempt at `error`, including the ones answered `STALE`: the clients see nothing wrong, the log does.

The back end can ask for stale use itself, since 1.11.10: "Using a stale cached response can also be enabled directly in the response header for a specified number of seconds after the response became stale", with two `Cache-Control` extensions:

- **`stale-if-error=N`**: for N seconds after it expires, the copy may be used "in case of an error".
- **`stale-while-revalidate=N`**: for N seconds after it expires, the copy may be used "if it is currently being updated", as `updating` does.

"This has lower priority than using the directive parameters": what `proxy_cache_use_stale` allows is allowed whatever the header says. The seconds are stored in the copy's file header (the error and updating times the first lesson's table listed), and `proxy_ignore_headers Cache-Control` turns them off with the rest of the header.

```console runnable
$ nlab revive app1
app1 on http://127.0.0.1:8081
```

`nlab revive` starts a new app1 process, so its count starts again from 0.

## One update at a time

When a popular copy expires, every request that arrives before the new answer is stored finds it expired, and every one goes to the back end. The `updating` parameter "permits using a stale cached response if it is currently being updated": the first request fetches, the others get the old copy at once.

The `/updating/` location keeps `/slow?s=2`, an answer that takes 2 seconds, for 2 seconds. Store it, let it expire, then send two requests half a second apart:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%header{x-cache}\n' 'http://example.test/updating/slow?s=2'
MISS

$ sleep 3; printf '0\n0.5\n' | xargs -P 2 -I{} sh -c 'sleep {}; curl -sS -m 10 -o /dev/null -w "+{}s: %header{x-cache} in %{time_total}s\n" "http://example.test/updating/slow?s=2"'
+0.5s: UPDATING in 0.001102s
+0s: EXPIRED in 2.004431s
```
<!-- capture: MISS; then UPDATING almost at once, printed first, and EXPIRED after about 2 s -->

- **`sleep 3`**: the copy lives 2 seconds, so after 3 it has expired.
- **`printf '0\n0.5\n' | xargs -P 2 -I{} sh -c '...'`**: two shells at once (`-P 2`), each with one line in place of `{}`: one starts its request at once, the other after half a second. **`%{time_total}`** is how long the request took.
- **`+0s: EXPIRED in 2.0s`**: the first request found the copy expired, marked it as being updated, and waited 2 seconds for app1's new answer.
- **`+0.5s: UPDATING in 0.001s`**: the second found it being updated and got the old copy at once. It finished first.

In nginx's source, the mark is a flag in the item's node in the keys zone, so it holds for every worker. Without `updating`, the second request would have been `EXPIRED` too, and a page asked for a thousand times a second would send hundreds of requests to a slow back end each time it expires. The next lesson's `proxy_cache_lock` does the same for an item not yet in the cache.

## Updating in the background

With `updating`, the one request that finds the copy expired still waits for the back end. [`proxy_cache_background_update`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_background_update) (1.11.10) takes that wait away too:

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_cache_background_update on \| off;` | `proxy_cache_background_update off;` | `http`, `server`, `location` |

It "allows starting a background subrequest to update an expired cache item, while a stale cached response is returned to the client. Note that it is necessary to allow the usage of a stale cached response when it is being updated": it works only with `proxy_cache_use_stale updating` (or a back end's `stale-while-revalidate`). The same two requests in `/background/`, then requests until a HIT:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%header{x-cache}\n' 'http://example.test/background/slow?s=2'
MISS

$ sleep 3; printf '0\n0.5\n' | xargs -P 2 -I{} sh -c 'sleep {}; curl -sS -m 10 -o /dev/null -w "+{}s: %header{x-cache} in %{time_total}s\n" "http://example.test/background/slow?s=2"'; i=0; until s=$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' 'http://example.test/background/slow?s=2'); [ "$s" = HIT ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo "then $s"
+0s: STALE in 0.001208s
+0.5s: UPDATING in 0.000951s
then HIT
```
<!-- capture: STALE and UPDATING both almost at once, then HIT; check that curl's time for STALE is small -->

- **`+0s: STALE`**, at once: the first request got the old copy, and nginx started a subrequest to app1 for the new one.
- **`+0.5s: UPDATING`**: the subrequest was still running.
- **`then HIT`**: once the subrequest stored the new answer, about 2 seconds later, it is fresh again.

No client waited for app1. The log tells one more thing:

```console runnable
$ grep -F 'GET /background/' /var/log/nginx/stale.log | awk '{ print $1 }' | uniq -c
      1 MISS
      7 UPDATING
      1 STALE
      1 HIT

$ grep '^STALE' /var/log/nginx/stale.log | tail -n 1
STALE 200 "GET /background/slow?s=2 HTTP/1.1" rt=2.004
```
<!-- capture: the order MISS, UPDATING (count varies with the polling), STALE, HIT; the STALE line's rt about 2 s -->

- **`uniq -c`** counts runs of equal lines, in order. The `STALE` request is logged **after** the `UPDATING` ones that came later, and its **`rt=2.004`**: it took as long as app1. In nginx's source the main request is finished, and logged, only when its background subrequest is done ([trac #1723](https://trac.nginx.org/nginx/ticket/1723), closed as wontfix). The client had its whole answer at once, as curl's time showed, but a keep-alive connection waits before its next request is read; the ticket's workaround is `keepalive_timeout 0` in such a location. Read `$request_time` in such a log as the time of the update, not of the answer.
- **The subrequest** itself is not logged; it would show `EXPIRED`.

Before 1.31.3, "uninitialized memory access might occur when using unnamed regex captures with the slice directive or background cache update, which could result in worker process memory disclosure or worker process termination" (CVE-2026-60005, in [CHANGES](https://nginx.org/en/CHANGES)): a background update in a location matched by a regular expression with unnamed captures such as `$1` was enough. The lab's 1.31.8 has the fix; an older server using `proxy_cache_background_update` needs the upgrade.

## Asking whether a copy is still good

An expired copy may be exactly what the back end would send again. [`proxy_cache_revalidate`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_revalidate) (1.5.7) "enables revalidation of expired cache items using conditional requests with the If-Modified-Since and If-None-Match header fields":

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_cache_revalidate on \| off;` | `proxy_cache_revalidate off;` | `http`, `server`, `location` |

The copy's `Last-Modified` and `ETag` are stored in its file header, for 200 and 206 answers. When it expires, nginx sends them back; a back end that answers **304 Not Modified** sends no body, and nginx renews the old copy's lifetime from the 304's headers. The `/docs/` location does this with the origin:

```console runnable
$ curl -sS -m 10 -D - http://example.test/docs/notes.txt | tr -d '\r' | grep -i -e '^last-modified' -e '^etag' -e '^cache-control' -e '^x-cache' -e '^notes'
Last-Modified: Mon, 16 Nov 2026 10:45:00 GMT
ETag: "6738b8fc-11"
Cache-Control: max-age=3
X-Cache: MISS
notes, version 1

$ i=0; until s=$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' http://example.test/docs/notes.txt); [ "$s" != HIT ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo "$s"
REVALIDATED

$ cat /var/log/nginx/origin.log
200 "GET /docs/notes.txt HTTP/1.1" ims=- inm=-
304 "GET /docs/notes.txt HTTP/1.1" ims=Mon, 16 Nov 2026 10:45:00 GMT inm="6738b8fc-11"
```
<!-- capture: the file's Last-Modified and ETag (vary), max-age=3, MISS; REVALIDATED; the two origin lines, the first with - for the absent headers, the second a 304 with the same date and ETag -->

- **`ETag: "6738b8fc-11"`**: nginx's static ETag is the file's modification time and its size in hex; 0x11 is the 17 bytes of `notes, version 1` and its newline.
- **`REVALIDATED`**: after three seconds the copy expired, and the origin confirmed it.
- **The origin's first line**: the MISS, a plain request, answered 200 with the file. **`-`** is how the log writes a header the request did not have.
- **The second line**: the revalidation. nginx sent the stored `Last-Modified` as `If-Modified-Since` and the `ETag` as `If-None-Match`, and the origin answered **304**, without the body. `HTTP/1.1` is the protocol nginx speaks to back ends since 1.29.7 ([[reverse-proxy-basics]]).

Now change the file and wait for the copy to expire again:

```console runnable
$ echo 'notes, version 2, longer' > ~/lab/site/docs/notes.txt

$ i=0; until s=$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' http://example.test/docs/notes.txt); [ "$s" != HIT ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo "$s"; curl -sS -m 10 http://example.test/docs/notes.txt; tail -n 1 /var/log/nginx/origin.log
EXPIRED
notes, version 2, longer
200 "GET /docs/notes.txt HTTP/1.1" ims=Mon, 16 Nov 2026 10:45:00 GMT inm="6738b8fc-11"
```
<!-- capture: EXPIRED, the new text, and a 200 to a conditional request carrying the old validators -->

The conditional request carried the old validators, the file no longer matched them, and the origin sent the new file with a 200: `EXPIRED`, and a new copy.

Revalidation saves the transfer, not the request: the back end is still asked each time a copy expires, but a large unchanged file is not sent again. It needs validators. labapp sends neither `Last-Modified` nor `ETag`, so through it nginx has nothing to send, the back end answers 200, and every expired copy is `EXPIRED`, with or without the directive. An application gets the benefit only if it sends validators and answers conditional requests.

```console runnable
$ sudo rm /etc/nginx/conf.d/stale.conf; sudo nginx -s reload; rm -rf ~/lab/site
```

```mistakes
- **`proxy_cache_use_stale` without the failures you expect.** `error timeout` covers a dead or slow back end; a back end that answers 500 or 503 needs `http_500` and `http_503` too.
- **Expecting stale copies of pages never asked for.** Only what is in the cache can be served stale; `inactive` must be long enough to keep expired copies around.
- **`proxy_cache_background_update on` without `updating`.** Nothing changes: the background update needs permission to serve the stale copy.
- **Reading `$request_time` of a `STALE` line as the client's wait.** With a background update, it is the update's time.
- **`proxy_cache_revalidate` in front of a back end with no validators.** Every expired copy is fetched again in full.
- **`proxy_ignore_headers Cache-Control` and then expecting `stale-if-error` to work.** The extensions are part of the ignored header.
```

## Practice

```quiz
id: st-error
question: "A location has `proxy_cache_use_stale error timeout;`. The back end is up but answers 503 for an expired page. What does the client get?"
options:
  - "The expired copy, as STALE"
  - text: "The 503, with status EXPIRED: http_503 is not in the list"
    correct: true
  - "A 502 from nginx"
  - "The expired copy, as UPDATING"
explain: "error and timeout cover failed connections and timeouts; each status needs its own http_ parameter."
```

```quiz
id: st-updating
question: "A copy has just expired, with `proxy_cache_use_stale updating;` and no background update. Two requests arrive a moment apart. What do they get?"
options:
  - "Both go to the back end"
  - text: "The first waits for the back end (EXPIRED); the second gets the old copy at once (UPDATING)"
    correct: true
  - "Both get the old copy at once"
  - "The second waits for the first and gets a HIT"
explain: "updating lets everyone except the request doing the update use the stale copy."
```

```quiz
id: st-background
question: "What does `proxy_cache_background_update on;` need to have any effect?"
options:
  - "`proxy_cache_lock on;`"
  - text: "Permission to use a stale copy while it is updated: `proxy_cache_use_stale updating` or a back end's stale-while-revalidate"
    correct: true
  - "`proxy_cache_revalidate on;`"
  - "An NGINX Plus subscription"
explain: "The client is answered with the stale copy, which only updating allows."
```

```quiz
id: st-revalidated
question: "With `proxy_cache_revalidate on;`, an expired copy's back end answers 304 Not Modified. What happens?"
options:
  - "nginx passes the 304 to the client"
  - text: "nginx sends the client its stored copy, marked REVALIDATED, and renews the copy's lifetime"
    correct: true
  - "nginx deletes the copy"
  - "nginx asks again without the conditional headers"
explain: "The 304 confirms the copy; only the headers travel, not the body."
```

```quiz
id: st-swr
question: "A back end answers with `Cache-Control: max-age=60, stale-if-error=600`, and the location has no `proxy_cache_use_stale`. Two minutes later the back end is down. What do clients get?"
options:
  - "A 502"
  - text: "The expired copy, as STALE, until ten minutes after it expired"
    correct: true
  - "The expired copy forever"
  - "Nothing: the extension needs proxy_cache_use_stale"
explain: "Since 1.11.10 nginx honours stale-if-error and stale-while-revalidate, at a lower priority than the directive."
```

```task
id: st-outage
title: "Stay up while the back end is down"
goal: |
  Write `/etc/nginx/conf.d/www.conf`: a cache in `/var/cache/nginx/www` (levels `1:2`, keys zone `www` of 10 MB, `inactive` 1 hour) and a server for `www.example.test` on port 80 that passes every request to app1 (`127.0.0.1:8081`) through it, with a header `X-Cache` carrying the cache status on every answer, errors included. When app1 cannot be reached, times out, or answers 500, 502, 503 or 504, clients get the expired copy if there is one. Reload nginx. The check stops app1 for a moment and starts it again.
hints:
  - "`proxy_cache_use_stale error timeout http_500 http_502 http_503 http_504;`"
  - "`add_header X-Cache $upstream_cache_status always;`"
setup: |
  nlab backends 1
checks:
  - name: "With app1 stopped, an expired copy is served as STALE"
    run: |
      u="http://www.example.test/cache?max_age=1&t=$(date +%s%N)"
      curl -sS -m 10 -o /dev/null "$u"
      nlab kill app1 > /dev/null
      i=0; until r=$(curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-cache}' "$u"); [ "${r#* }" != HIT ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
      nlab revive app1 > /dev/null
      echo "$r"
    expect: "200 STALE"
    within: 30
  - name: "proxy_cache_use_stale names errors, timeouts and the four 5xx statuses"
    run: |
      grep -o 'proxy_cache_use_stale[^;]*' /etc/nginx/conf.d/www.conf | tr -s ' \t' '\n\n' | grep -x -e error -e timeout -e http_500 -e http_502 -e http_503 -e http_504 | sort -u | paste -sd ' '
    expect: "error http_500 http_502 http_503 http_504 timeout"
solution: |
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/www levels=1:2 keys_zone=www:10m inactive=1h;

  server {
      listen 80;
      server_name www.example.test;

      location / {
          proxy_cache www;
          proxy_cache_use_stale error timeout http_500 http_502 http_503 http_504;
          add_header X-Cache $upstream_cache_status always;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: st-revalidate
title: "Revalidate instead of downloading again"
goal: |
  The setup starts an origin server inside the system nginx, on `127.0.0.1:8097`, serving `/home/learner/lab/origin` (it holds `notes.txt`) with a lifetime of 2 seconds. Write `/etc/nginx/conf.d/static.conf`: a cache in `/var/cache/nginx/static` (levels `1:2`, keys zone `static` of 10 MB) and a server for `static.example.test` on port 80 that passes every request to the origin through it and adds a header `X-Cache` with the cache status. When a copy expires, nginx asks the origin with a conditional request, so that an unchanged file is not sent again. Reload nginx.
hints:
  - "The origin sends `Last-Modified` and `ETag`, which nginx stores with the copy."
  - "`proxy_cache_revalidate on;`"
setup: |
  mkdir -p /home/learner/lab/origin
  printf 'release notes\n' > /home/learner/lab/origin/notes.txt
  sudo tee /etc/nginx/conf.d/origin.conf > /dev/null <<'EOF'
  server {
      listen 127.0.0.1:8097;
      root /home/learner/lab/origin;
      expires 2s;
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
checks:
  - name: "A new copy is a MISS, and once it expires the origin confirms it: REVALIDATED"
    run: |
      u="http://static.example.test/notes.txt?t=$(date +%s%N)"
      s1=$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' "$u")
      i=0; until s=$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' "$u"); [ "$s" != HIT ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
      echo "$s1 then $s"
    expect: "MISS then REVALIDATED"
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/static levels=1:2 keys_zone=static:10m;

  server {
      listen 80;
      server_name static.example.test;

      location / {
          proxy_cache static;
          proxy_cache_revalidate on;
          add_header X-Cache $upstream_cache_status;
          proxy_pass http://127.0.0.1:8097;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
