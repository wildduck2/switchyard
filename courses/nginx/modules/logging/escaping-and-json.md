---
id: escaping-and-json
title: "Escaping and JSON logs"
summary: "Whatever a client sends can end up in a log line, so nginx escapes it. See what the default escaping does to quotes, backslashes, control bytes and bytes outside ASCII, why it makes invalid JSON, and write a JSON log with escape=json that every line of parses. Keep the values that can be empty or lists in quotes, know when escape=none is safe, carry a request ID from the log to the back end, and query the log with jq."
minutes: 35
objectives:
  - "Read the `\\xXX` escapes of the default escaping, and say what they protect against"
  - "Write a JSON access log with `log_format ... escape=json` and check every line with jq"
  - "Say which variables are safe as bare JSON numbers and which must be quoted, and why"
  - "Say what `escape=none` does and when it is safe"
  - "Log upstream fields and a `$request_id` that the back end also sees"
  - "Filter, count and sort a JSON log with jq"
sources:
  - title: "nginx: log_format"
    url: https://nginx.org/en/docs/http/ngx_http_log_module.html#log_format
  - title: "nginx: $request_id"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#var_request_id
  - title: "nginx: ngx_http_upstream_module, embedded variables"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#variables
  - title: "RFC 8259: The JavaScript Object Notation (JSON) Data Interchange Format, section 7 (strings)"
    url: https://datatracker.ietf.org/doc/html/rfc8259#section-7
  - title: "jq 1.8 manual"
    url: https://jqlang.org/manual/
resources:
  - title: "CWE-117: Improper Output Neutralization for Logs"
    url: https://cwe.mitre.org/data/definitions/117.html
    kind: reference
    note: "The log injection that escaping prevents, and why a log must never trust what it writes."
---

## Why nginx escapes

A log line is text that a person or a program reads back later, and part of it is written by the client: the request line, the user agent, the referrer, any header. A client that could put a `"` into a quoted field would end it early, and one that could put a newline in would start a line of its own that looks like nginx wrote it. So nginx escapes what it writes. The [`log_format`](https://nginx.org/en/docs/http/ngx_http_log_module.html#log_format) docs give the rule for the **default** escaping: "characters `"`, `\`, and other characters with values less than 32 (0.7.0) or above 126 (1.1.6) are escaped as `\xXX`. If the variable value is not found, a hyphen (`-`) will be logged."

A user agent with a quote, a backslash and an `é` in it:

```console runnable
$ curl -sS -m 10 -o /dev/null -A 'say "hi" \ é' http://127.0.0.1/; tail -n 1 /var/log/nginx/access.log
127.0.0.1 - - [16/Nov/2026:10:10:00 +0000] "GET / HTTP/1.1" 200 615 "-" "say \x22hi\x22 \x5C \xC3\xA9" "-"
```
<!-- capture: the escaped user agent -->

- **`\x22`** is the quote, byte 34, and **`\x5C`** the backslash, byte 92. A program that splits the line at quotes now finds the user agent whole.
- **`\xC3\xA9`** is the `é`: two bytes in UTF-8, each above 126, so each is escaped. Any text that is not ASCII is logged this way, which is safe but not readable.
- A newline or a tab in a value, both below 32, would be `\x0A` or `\x09`, so one request is always one line.

The escapes apply to the values of variables, not to the format's own text, and only to what nginx found: a header that was not sent is a hyphen, not an empty string.

## Default escaping is not JSON

A format that writes JSON by hand looks right until a value needs escaping, because `\x22` is not an escape JSON knows: JSON escapes a quote as `\"`. A format `naive`, which writes JSON with the default escaping, and the same request:

```sh runnable
sudo tee /etc/nginx/conf.d/naive.conf > /dev/null <<'EOF'
log_format  naive  '{"status":$status,"agent":"$http_user_agent"}';

server {
    listen        80;
    server_name   api.example.test;
    access_log    /var/log/nginx/naive.json  naive;
    default_type  text/plain;
    return        200 "api\n";
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 http://api.example.test/ 2>/dev/null | grep -qx api || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -A 'say "hi"' http://api.example.test/; tail -n 2 /var/log/nginx/naive.json; tail -n 2 /var/log/nginx/naive.json | jq -c .
{"status":200,"agent":"curl/8.18.0"}
{"status":200,"agent":"say \x22hi\x22"}
{"status":200,"agent":"curl/8.18.0"}
jq: parse error: Invalid escape at line 2, column 39
```
<!-- capture: the first line parses and the second fails; jq's exact message -->

The line from the wait loop's `curl` parses; the one with a quote in the user agent does not. A log that is valid JSON for months and fails on the first odd client is worse than no JSON at all, because the program that reads it stops there.

## escape=json

`escape=json` (1.11.8) switches to the escaping JSON needs, for every variable in the format: "all characters not allowed in JSON strings will be escaped: characters `"` and `\` are escaped as `\"` and `\\`, characters with values less than 32 are escaped as `\n`, `\r`, `\t`, `\b`, `\f`, or `\u00XX`." Two more differences from the default: bytes above 126 are written as they are, so UTF-8 text stays readable, and a variable that has no value is an **empty string**, not a hyphen.

A JSON format with the fields a front door usually needs, for a server that also proxies `/app/` to a back end. [[reverse-proxy-basics]] teaches `proxy_pass`; here it sends `/app/slow` to the back end as `/slow`, because of the slash at the end of the address:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo rm /etc/nginx/conf.d/naive.conf; sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
log_format  json  escape=json
    '{"time":"$time_iso8601","client":"$remote_addr",'
    '"method":"$request_method","uri":"$uri","args":"$args",'
    '"status":$status,"bytes":$body_bytes_sent,"request_time":$request_time,'
    '"referer":"$http_referer","agent":"$http_user_agent","user":"$remote_user",'
    '"request_id":"$request_id","upstream":"$upstream_addr",'
    '"upstream_status":"$upstream_status","upstream_time":"$upstream_response_time",'
    '"app":"$sent_http_x_app"}';

server {
    listen        80;
    server_name   api.example.test;
    access_log    /var/log/nginx/api.json  json;
    default_type  text/plain;

    location / {
        return  200 "api\n";
    }
    location /app/ {
        proxy_set_header  X-Request-ID  $request_id;
        proxy_pass        http://127.0.0.1:8081/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until { curl -sS -m 2 -o /dev/null http://api.example.test/; [ -s /var/log/nginx/api.json ]; } || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
```

The loop waits until the new log has a line, ten seconds at most. Four requests: one with a query string, one with a quote and an `é` in the user agent, one whose path holds an encoded newline, `%0A`, and one through the proxy that takes a second:

```console runnable
$ curl -sS -m 10 -o /dev/null 'http://api.example.test/hello?x=1'; curl -sS -m 10 -o /dev/null -A 'say "hi" \ é' http://api.example.test/; curl -sS -m 10 -o /dev/null 'http://api.example.test/a%0Ab'; curl -sS -m 10 -o /dev/null 'http://api.example.test/app/slow?s=1'; tail -n 4 /var/log/nginx/api.json
{"time":"2026-11-16T10:12:00+00:00","client":"127.0.0.1","method":"GET","uri":"/hello","args":"x=1","status":200,"bytes":4,"request_time":0.000,"referer":"","agent":"curl/8.18.0","user":"","request_id":"5c1f0e0d8a3b4f6e9d2c7b1a0e4f3d2c","upstream":"","upstream_status":"","upstream_time":"","app":""}
{"time":"2026-11-16T10:12:00+00:00","client":"127.0.0.1","method":"GET","uri":"/","args":"","status":200,"bytes":4,"request_time":0.000,"referer":"","agent":"say \"hi\" \\ é","user":"","request_id":"0b9e2d4c6a8f1e3d5c7b9a1f2e4d6c8b","upstream":"","upstream_status":"","upstream_time":"","app":""}
{"time":"2026-11-16T10:12:00+00:00","client":"127.0.0.1","method":"GET","uri":"/a\nb","args":"","status":200,"bytes":4,"request_time":0.000,"referer":"","agent":"curl/8.18.0","user":"","request_id":"7d3c1b9a8e6f4d2c0b1a3e5f7d9c2b4a","upstream":"","upstream_status":"","upstream_time":"","app":""}
{"time":"2026-11-16T10:12:01+00:00","client":"127.0.0.1","method":"GET","uri":"/app/slow","args":"s=1","status":200,"bytes":231,"request_time":1.004,"referer":"","agent":"curl/8.18.0","user":"","request_id":"e2a4c6b8d0f1e3a5c7b9d1f3e5a7c9b1","upstream":"127.0.0.1:8081","upstream_status":"200","upstream_time":"1.003","app":"app1"}
```
<!-- capture: the four lines; the request IDs, times and the proxied body size vary -->

- **`say \"hi\" \\ é`**: the quote and the backslash escaped the JSON way, the `é` written as UTF-8.
- **`"uri":"/a\nb"`**: `$uri` is the decoded path, so the `%0A` became a real newline, and `escape=json` wrote it as `\n`. The line is still one line. `$request_uri` would log the path as the client sent it, `%0A` and all.
- **`"referer":""`, `"user":""`, `"upstream":""`**: no value, so an empty string. A program reading the log tests for `""`, not for `"-"`.
- **The proxied request** fills in `upstream`, the address nginx connected to; `upstream_status`, the status the back end sent; `upstream_time`, how long the back end took; and `app`, the back end's own `X-App` response header. `$sent_http_x_app` is the response header as nginx sent it to the client (`$sent_http_` and the name, as `$http_` is for request headers). [[observability]] covers the other `$upstream_` timings.
- **`request_time` 1.004 against `upstream_time` 1.003**: the back end's second, plus nginx's own millisecond. When the two are far apart, the time went elsewhere: to a slow client, or to waiting for a connection.

Every line parses, and jq shows the values decoded:

```console runnable
$ jq -c '{uri, agent, status}' /var/log/nginx/api.json | tail -n 3
{"uri":"/","agent":"say \"hi\" \\ é","status":200}
{"uri":"/a\nb","agent":"curl/8.18.0","status":200}
{"uri":"/app/slow","agent":"curl/8.18.0","status":200}

$ jq -r 'select(.uri == "/") | .agent' /var/log/nginx/api.json | tail -n 1
say "hi" \ é
```

`jq -c` prints each result on one line, `{uri, agent, status}` builds an object of those three keys, and `-r` prints a string without its quotes, which shows the user agent as the client sent it.

## Numbers, strings and the empty value

The format leaves `$status`, `$body_bytes_sent` and `$request_time` without quotes, so they are JSON numbers and a query can compare them (`.status >= 400`). That is only safe for variables that always have a value and always look like a number: `$status`, `$body_bytes_sent`, `$bytes_sent`, `$request_length`, `$request_time`, `$connection`, `$connection_requests` and `$msec`. The upstream ones are not:

- They are empty for a request that never went to an upstream, and an empty value with no quotes leaves `"upstream_time":,`, which no parser takes.
- A request that tried two servers has one value per try: "Times of several responses are separated by commas and colons like addresses in the `$upstream_addr` variable", so `$upstream_response_time` can be `0.002, 1.003`, and `$upstream_status` `502, 200`. That is no number either.

The same format with the upstream time left bare, on a request that did not use the upstream:

```sh runnable
sudo tee /etc/nginx/conf.d/bare.conf > /dev/null <<'EOF'
log_format  bare  escape=json  '{"status":$status,"upstream_time":$upstream_response_time}';
EOF
```

```console runnable
$ sudo sed -i 's|^    access_log    /var/log/nginx/api.json  json;|&\n    access_log    /var/log/nginx/bare.json  bare;|' /etc/nginx/conf.d/api.conf; sudo nginx -t -q && sudo nginx -s reload; i=0; until { curl -sS -m 2 -o /dev/null http://api.example.test/; [ -s /var/log/nginx/bare.json ]; } || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; tail -n 1 /var/log/nginx/bare.json; tail -n 1 /var/log/nginx/bare.json | jq -c .
{"status":200,"upstream_time":}
jq: parse error: Objects must consist of key:value pairs at line 1, column 31
```
<!-- capture: the broken line and jq's exact message -->

`bare.conf` sorts before `api.conf`, so its format exists when `api.conf` names it; the `sed` adds a second `access_log` under the first, so each request goes to both logs. Keep everything that may be empty, or a list, in quotes, and convert it where you read the log (`.upstream_time | tonumber? // null` in jq), or log the last value with a `map` that cuts the list ([[variables-and-maps]]).

```console runnable
$ sudo rm /etc/nginx/conf.d/bare.conf; sudo sed -i '/bare.json/d' /etc/nginx/conf.d/api.conf; sudo nginx -t -q && sudo nginx -s reload
```

## escape=none

`escape=none` (1.13.10) "disables escaping": every byte of every value is written as it is. It is meant for variables whose values nginx or you produce, never the client: a value that is already JSON and must not be escaped twice, such as one that an njs function builds ([[njs-scripting]]). With a user agent in it, one client with a quote breaks the JSON, and one with a newline writes a line of its own into your log. A format has one escaping for all its variables, so a format with `escape=none` must hold nothing a client can set.

## A request ID from log to back end

`$request_id` is a "unique request identifier generated from 16 random bytes, in hexadecimal" (1.11.0), 32 characters, made the first time something reads it and the same for the rest of the request. The `/app/` location sends it to the back end in `X-Request-ID`, so the back end can log it too, and the two logs can be joined on it. labapp echoes the headers it received:

```console runnable
$ curl -sS -m 10 http://api.example.test/app/ | jq -r '.headers["X-Request-ID"]'; tail -n 1 /var/log/nginx/api.json | jq -r .request_id
9f1e3d5c7b2a4e6f8d0c1b3a5e7f9d2c
9f1e3d5c7b2a4e6f8d0c1b3a5e7f9d2c
```
<!-- capture: the same ID twice -->

The same 32 hex characters in the back end's view of the request and in nginx's log. In production, a request ID that arrives from a load balancer in front is kept rather than replaced (`map $http_x_request_id $rid { "" $request_id; default $http_x_request_id; }`), which is [[variables-and-maps]] again.

## Reading the log with jq

A few hundred requests, some of them errors, for the queries to have something to count. `ab`, ApacheBench, sends `-n` requests on `-c` connections at once:

```console runnable
$ ab -q -n 200 -c 4 http://api.example.test/ > /dev/null; ab -q -n 20 -c 2 http://api.example.test/app/status/503 > /dev/null; ab -q -n 10 -c 2 http://api.example.test/app/status/404 > /dev/null; wc -l < /var/log/nginx/api.json
243
```
<!-- capture: the line count (230 from ab plus the lesson's requests; it varies with how many requests the wait loops made) -->

labapp's `/status/N` answers with status N, and nginx passes it on. Errors only, and the path of each kind:

```console runnable
$ jq -r 'select(.status >= 400) | "\(.status) \(.uri)"' /var/log/nginx/api.json | sort | uniq -c
     10 404 /app/status/404
     20 503 /app/status/503

$ jq -s -c 'group_by(.status) | map({status: .[0].status, count: length})' /var/log/nginx/api.json
[{"status":200,"count":213},{"status":404,"count":10},{"status":503,"count":20}]

$ jq -s -c 'sort_by(.request_time) | reverse | .[0] | {uri, args, request_time, upstream_time}' /var/log/nginx/api.json
{"uri":"/app/slow","args":"s=1","request_time":1.004,"upstream_time":"1.003"}
```
<!-- capture: the error counts (exact: ab's 10 and 20), the 200 count (varies), the slowest request -->

- **`select(.status >= 400)`** keeps the lines whose status is 400 or more, which works because `status` is a number. `"\(.status) \(.uri)"` builds a string from two fields; `sort | uniq -c` counts each kind.
- **`-s`** reads the whole file into one array first. `group_by(.status)` splits it by status, and `map(...)` makes one small object per group. On a large log, `-s` holds every line in memory; for gigabytes, a log tool is the right one ([[observability]]).
- **`sort_by(.request_time) | reverse | .[0]`** is the slowest request. `upstream_time` stays a string, as the format wrote it.

```mistakes
- **Writing JSON by hand without `escape=json`.** The first quote a client sends makes `\x22`, which is not JSON.
- **Leaving an upstream variable without quotes.** It is empty on requests that never reached an upstream, and a list after a retry.
- **Testing for `"-"` in a JSON log.** With `escape=json`, a missing value is `""`.
- **Using `escape=none` on a format with client data.** A quote breaks the line, a newline forges one.
- **Logging `$uri` and expecting the bytes the client sent.** It is decoded and normalized; `$request_uri` is the raw one.
- **Generating a new request ID at every hop.** Keep the one that arrived, so all the logs share it.
```

## Practice

```quiz
id: ej-default
question: "With the default escaping, how is a double quote inside the user agent written?"
options:
  - text: "`\\x22`"
    correct: true
  - text: "`\\\"`"
    why: "That is `escape=json`."
  - text: "As it is"
    why: "That is `escape=none`."
  - text: "As a hyphen"
    why: "A hyphen is a variable with no value."
explain: "Quotes, backslashes and bytes below 32 or above 126 become `\\xXX`."
```

```quiz
id: ej-empty
question: "In a format with `escape=json`, a request had no `Referer` header. What does `\"referer\":\"$http_referer\"` log?"
options:
  - text: "`\"referer\":\"\"`"
    correct: true
  - text: "`\"referer\":\"-\"`"
    why: "That is the default escaping's hyphen."
  - text: "`\"referer\":null`"
  - text: "The key is left out"
explain: "With JSON escaping, a variable with no value is an empty string."
```

```quiz
id: ej-bare
question: "Which of these can be left without quotes in a JSON format, as a number, on every request?"
options:
  - text: "`$request_time`"
    correct: true
  - text: "`$status`"
    correct: true
  - text: "`$upstream_response_time`"
    why: "Empty without an upstream, and a list like `0.002, 1.003` after a retry."
  - text: "`$upstream_status`"
    why: "The same: empty or a list."
explain: "Keep anything that can be empty or a list in quotes."
```

```quiz
id: ej-none
question: "When is `escape=none` safe?"
options:
  - text: "When no variable in the format holds anything a client can set"
    correct: true
  - text: "Always, since nginx validates headers"
    why: "Headers may contain quotes, and decoded paths newlines."
  - text: "Only with `buffer=`"
  - text: "When the log is gzipped"
explain: "It writes every byte as it is, for values that are already escaped or made by you."
```

```task
id: ej-json-log
title: A JSON log for the shop
goal: |
  Write `/etc/nginx/conf.d/shop.conf`: a server on port 80 for `shop.example.test` that answers `shop` and a newline, and logs every request to `/var/log/nginx/shop.json` in a format named `shopjson`, one JSON object per line, with these keys:

  - `status`, a number (`$status`);
  - `uri`, a string (`$uri`);
  - `agent`, a string (`$http_user_agent`);
  - `request_time`, a number (`$request_time`);
  - `upstream`, a string (`$upstream_addr`).

  Every line must parse, whatever the client sends. Test and reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/naive.conf /etc/nginx/conf.d/bare.conf /etc/nginx/conf.d/shop.conf
  sudo nginx -s reload
hints:
  - "`log_format shopjson escape=json '{\"status\":$status,\"uri\":\"$uri\",...}';`"
  - "`$upstream_addr` is empty on a request that is not proxied: keep it in quotes."
checks:
  - name: A plain request is logged as JSON
    run: |
      curl -sS -m 5 -o /dev/null http://shop.example.test/plain-check 2>&1
      tail -n 1 /var/log/nginx/shop.json 2>&1 | jq -c '{status, uri, upstream}' 2>&1
    expect: '{"status":200,"uri":"/plain-check","upstream":""}'
    within: 30
  - name: A user agent with quotes, a backslash and UTF-8 parses and comes back the same
    run: |
      curl -sS -m 5 -o /dev/null -A 'a "b" \ é' http://shop.example.test/agent-check 2>&1
      tail -n 1 /var/log/nginx/shop.json | jq -r '.agent' 2>&1
    expect: 'a "b" \ é'
  - name: Status and request_time are numbers
    run: tail -n 1 /var/log/nginx/shop.json | jq -r '[(.status | type), (.request_time | type)] | join(" ")' 2>&1
    expect: number number
  - name: A quote in the path parses too
    run: |
      curl -sS -m 5 -o /dev/null 'http://shop.example.test/q%22uote' 2>&1
      tail -n 1 /var/log/nginx/shop.json | jq -r '.uri' 2>&1
    expect: '/q"uote'
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  log_format  shopjson  escape=json
      '{"status":$status,"uri":"$uri","agent":"$http_user_agent",'
      '"request_time":$request_time,"upstream":"$upstream_addr"}';

  server {
      listen        80;
      server_name   shop.example.test;
      access_log    /var/log/nginx/shop.json  shopjson;
      default_type  text/plain;
      return        200 "shop\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ej-fix-json
title: Fix a log that breaks
goal: |
  The setup writes `/etc/nginx/conf.d/www.conf`, a server for `www.example.test` that proxies `/app/` to a back end and logs to `/var/log/nginx/www.json` in a format named `wwwjson`. Some of its lines are not valid JSON. Fix the format so that every new line parses, for requests through the proxy and for requests that are not, whatever the client sends, keeping the same keys, and reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/naive.conf /etc/nginx/conf.d/bare.conf
  nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  log_format  wwwjson  '{"status":$status,"uri":"$uri","agent":"$http_user_agent",'
                       '"upstream_status":$upstream_status,"upstream_time":$upstream_response_time}';

  server {
      listen        80;
      server_name   www.example.test;
      access_log    /var/log/nginx/www.json  wwwjson;
      default_type  text/plain;

      location / {
          return  200 "www\n";
      }
      location /app/ {
          proxy_pass  http://127.0.0.1:8081/;
      }
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
hints:
  - "Two things break it: the default escaping, and two variables without quotes that are empty when the request is not proxied."
  - "Add `escape=json` after the format's name, and quote `$upstream_status` and `$upstream_response_time`."
checks:
  - name: A request that is not proxied parses, with an empty upstream_status
    run: |
      curl -sS -m 5 -o /dev/null -A 'x "y"' http://www.example.test/local-check 2>&1
      tail -n 1 /var/log/nginx/www.json 2>&1 | jq -c '{uri, agent, upstream_status}' 2>&1
    expect: '{"uri":"/local-check","agent":"x \"y\"","upstream_status":""}'
    within: 30
  - name: A proxied request parses, with the back end's status as a string
    run: |
      curl -sS -m 5 -o /dev/null http://www.example.test/app/proxied-check 2>&1
      tail -n 1 /var/log/nginx/www.json 2>&1 | jq -c '{uri, upstream_status}' 2>&1
    expect: '{"uri":"/app/proxied-check","upstream_status":"200"}'
solution: |
  sudo sed -i -e 's|^log_format  wwwjson  |&escape=json |' -e 's|\$upstream_status|"&"|' -e 's|\$upstream_response_time|"&"|' /etc/nginx/conf.d/www.conf
  sudo nginx -t && sudo nginx -s reload
```
