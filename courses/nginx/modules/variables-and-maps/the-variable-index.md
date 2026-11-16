---
id: the-variable-index
title: Where variables come from
summary: "Every value nginx knows about a request is a variable: the request line, each header, each cookie and argument, the connection, the time, the response. Find any of them in the variable index and the module that defines it, print a request's variables from a live server, learn the prefix families and their naming rule, see why $arg_ values stay encoded while $uri is decoded and normalized, join a name to text with ${name}, and read the unknown-variable error that names no line."
minutes: 35
objectives:
  - Find a variable in the variable index and name the module that defines it, including the NGINX Plus-only ones
  - Read the request line, header, cookie and argument variables of a live request, and the prefix families `$http_`, `$cookie_`, `$arg_`, `$sent_http_` and `$upstream_http_`
  - Tell `$uri` from `$request_uri`, and `$args` and `$arg_NAME` from decoded values
  - Read the connection, time and request-ID variables, and join a variable to text with `${name}`
  - Read the unknown-variable error, and say where variables can and cannot go, and why they are not macros
sources:
  - title: "nginx: Alphabetical index of variables"
    url: https://nginx.org/en/docs/varindex.html
  - title: "nginx: Module ngx_http_core_module (embedded variables)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#variables
  - title: "nginx FAQ: Is there a proper way to use nginx variables to make sections of the configuration shorter?"
    url: https://nginx.org/en/docs/faq/variables_in_config.html
  - title: "nginx CHANGES-1.24 (1.23.0: header lines with identical names combined)"
    url: https://nginx.org/en/CHANGES-1.24
  - title: "nginx CHANGES (1.29.3, 1.29.6, 1.29.8, 1.31.2)"
    url: https://nginx.org/en/CHANGES
resources:
  - title: "nginx: Alphabetical index of directives"
    url: https://nginx.org/en/docs/dirindex.html
    kind: reference
    note: "The companion index: each directive's page says whether its parameters can contain variables."
  - title: "RFC 3986: Uniform Resource Identifier, section 2.1 (percent-encoding)"
    url: https://www.rfc-editor.org/rfc/rfc3986#section-2.1
    kind: spec
    note: "Why %20 is a space, and why $arg_ values arrive still encoded."
---

## A value nginx works out for you

A **variable** is a name that starts with `$`, written in a directive's parameter, whose value nginx works out for each request: `$remote_addr` is the client's address, `$uri` the path being served, `$http_user_agent` the `User-Agent` header. In the stream module the same idea works per TCP or UDP session. Every value is a string, and a variable that has no value for a request (a header the client did not send, say) is simply empty.

Variables come from two places. Modules define most of them, about every part of the request, the connection and the response. Your configuration makes the rest: a named capture in a regular expression ([[the-configuration-language]]), and the directives this module teaches, `set`, `map`, `geo`, `split_clients` and `json_set`.

## The variable index

The [alphabetical index of variables](https://nginx.org/en/docs/varindex.html) lists every variable nginx documents, each linked to the module that defines it. Some names appear more than once: `$remote_addr` is listed under `ngx_http_core_module` and under `ngx_stream_core_module`, two variables with one name, one for HTTP requests and one for stream sessions. The families, roughly:

| Family | Examples | Defined by |
| --- | --- | --- |
| The request line | `$request`, `$request_method`, `$request_uri`, `$uri`, `$args`, `$server_protocol`, `$scheme` | `ngx_http_core_module` |
| Request headers and cookies | `$http_NAME`, `$cookie_NAME`, `$host`, `$content_type`, `$content_length` | `ngx_http_core_module` |
| Query arguments | `$arg_NAME`, `$args`, `$query_string`, `$is_args` | `ngx_http_core_module` |
| Client and server | `$remote_addr`, `$remote_port`, `$binary_remote_addr`, `$server_addr`, `$server_port`, `$server_name`, `$hostname` | `ngx_http_core_module` |
| The connection | `$connection`, `$connection_requests`, `$connection_time`, `$tcpinfo_rtt` | `ngx_http_core_module` |
| Time and process | `$msec`, `$time_local`, `$time_iso8601`, `$request_time`, `$pid`, `$nginx_version`, `$request_id` | `ngx_http_core_module`, `ngx_http_log_module` |
| The response | `$status`, `$sent_http_NAME`, `$sent_trailer_NAME`, `$body_bytes_sent`, `$bytes_sent` | `ngx_http_core_module`, `ngx_http_log_module` |
| The back end | `$upstream_addr`, `$upstream_status`, `$upstream_http_NAME`, `$upstream_response_time`, `$upstream_cache_status` | `ngx_http_upstream_module` |
| TLS | `$ssl_protocol`, `$ssl_cipher`, `$ssl_server_name`, `$ssl_client_verify` | `ngx_http_ssl_module` |
| Other modules | `$gzip_ratio`, `$limit_req_status`, `$realip_remote_addr`, `$secure_link`, `$uid_got`, `$modern_browser`, `$geoip_country_code` | each module |

New variables say so on the core page. `$request_port` (1.29.3) is the "port number from the URI authority component, or port number from the "Host" request header field", and `$is_request_port` is `:` when there is one, so `$host$is_request_port$request_port` gives back the host and port the client asked for.

The modules that own them teach them: the response and timing variables in [[logging]], the upstream ones in [[reverse-proxy-basics]], the TLS ones in [[tls-in-nginx]]. This module covers the variables you make.

A few listed variables are **NGINX Plus only**, defined by commercial modules: `$jwt_claim_NAME`, `$jwt_header_NAME` and `$jwt_payload` from `ngx_http_auth_jwt_module`, the `$oidc_*` variables of `ngx_http_oidc_module`, the `$session_log_*` pair and the cloud `$proxy_protocol_tlv_*` names of the vendor module. One core variable is too: the core page says `$time_iso8601_ms`, "local time in the ISO 8601 standard format with a millisecond resolution (1.29.8)", "is available as part of our commercial subscription". In open-source nginx, `$msec` has the milliseconds, and njs ([[njs-scripting]]) can check a JWT.

## A server that prints them

The quickest way to see a variable is to put it in a `return` body:

```console runnable
$ sudo tee /etc/nginx/conf.d/vars.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name example.test;
>     default_type text/plain;
>
>     location / {
>         return 200 "uri=$uri\nrequest_uri=$request_uri\nargs=$args is_args=$is_args arg_q=$arg_q arg_page=$arg_page\nmethod=$request_method protocol=$server_protocol scheme=$scheme\nremote_addr=$remote_addr\nuser_agent=$http_user_agent\ntrace=$http_x_trace_id tags=$http_x_tag\ncookie_theme=$cookie_theme\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -q '^uri=' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --path-as-is -A 'lab-client/1.0' -H 'X-Trace-Id: t-42' -H 'X-Tag: red' -H 'X-Tag: blue' -b 'theme=dark; lang=en' 'http://example.test/docs/../guide//intro%20page?q=hello%20world&page=2'
uri=/guide/intro page
request_uri=/docs/../guide//intro%20page?q=hello%20world&page=2
args=q=hello%20world&page=2 is_args=? arg_q=hello%20world arg_page=2
method=GET protocol=HTTP/1.1 scheme=http
remote_addr=127.0.0.1
user_agent=lab-client/1.0
trace=t-42 tags=red, blue
cookie_theme=dark
```
<!-- capture: $uri decoded and normalized, $request_uri as sent, $arg_q still percent-encoded, the two X-Tag lines joined with ", " -->

The curl options build the request: `--path-as-is` sends `/docs/../` without curl resolving it first, `-A` sets `User-Agent`, each `-H` adds a header line (two of them named `X-Tag`), and `-b` sends a `Cookie` header. What nginx made of them:

- **`$request_uri`** is the "full original request URI (with arguments)", byte for byte as the client sent it. It never changes during the request.
- **`$uri`** is the "current URI in request, normalized": percent-decoded (`%20` became a space), `..` resolved, and `//` merged into one slash. The core page adds that it "may change during request processing, e.g. when doing internal redirects, or when using index files". `$document_uri` is the same value.
- **`$args`** is the query string, also as sent. `$query_string` is the same value, and `$is_args` is `?` when there is a query string and empty when there is not, so `$uri$is_args$args` rebuilds a URI without a stray `?` ([[rewrites-and-redirects]] uses that).
- **`$arg_q`** is one argument, **not decoded**: `hello%20world`. nginx leaves arguments as they came. A program that wants `hello world` decodes it itself.
- **`$http_user_agent`**, **`$http_x_trace_id`**: any request header, by its name.
- **`$http_x_tag`** is `red, blue`: since 1.23.0 nginx "combines arbitrary header lines with identical names ... during lookup of the "$http_..." ... variables", joined with a comma.
- **`$cookie_theme`** is one cookie out of the `Cookie` header, whose cookies are separated by `;`. (Before 1.29.6, nginx also wrongly split them at commas.)
- **`$remote_addr`** is the address the connection came from, here the loopback address, as every request in the lab is unless you choose another, as the geo lesson does.

## Prefix variables

`$http_`, `$cookie_` and `$arg_` are **prefix variables**: the index lists `$arg_name`, `$http_name` and the like, and any name after the prefix works. For headers the rule is the core page's: "the last part of a variable name is the field name converted to lower case with dashes replaced by underscores". `X-Trace-Id` is `$http_x_trace_id`, `Content-Type` is `$http_content_type`.

| Prefix | What follows it | From |
| --- | --- | --- |
| `$http_` | A request header field, lowercase, `-` as `_` | The request |
| `$cookie_` | A cookie's name, as in the `Cookie` header | The request |
| `$arg_` | An argument's name, as in the query string | The request |
| `$sent_http_` | A response header field, as sent to the client | The response ([[headers-and-cors]], [[logging]]) |
| `$sent_trailer_` | A field sent after the body (1.13.2) | The response |
| `$upstream_http_`, `$upstream_cookie_`, `$upstream_trailer_` | A header, cookie or trailer of the back end's response | The back end ([[reverse-proxy-basics]]) |
| `$proxy_protocol_tlv_` | A PROXY protocol v2 field (1.23.2) | The connection ([[stream-tcp-and-udp]]) |

Two consequences of "any name works":

- **A typo is not an error.** `$http_usr_agent` is a valid prefix variable for a header nobody sends. It is empty, and `nginx -t` says nothing.
- **A name stops at the first character that cannot be in a variable name.** Names are letters, digits and underscores, so `$arg_page-size` is `$arg_page` followed by the text `-size`. An argument with a dash in its name cannot be read with `$arg_`; a `map` of `$args` with a named capture can, with a line such as `~(?:^|&)page-size=(?<page_size>[^&]*)  $page_size;` (the map lesson teaches `map`).

The `$sent_http_` family needs the response header to exist, which is late in the request: in a log line, or in the filters that run as the response goes out. A value that is asked for earlier is empty, and the next lesson shows why it then stays empty for the rest of the request.

## The connection, the time and the request ID

```console runnable
$ sudo tee -a /etc/nginx/conf.d/vars.conf > /dev/null <<'EOF'
>
> server {
>     listen 80;
>     server_name www.example.test;
>     default_type text/plain;
>
>     location / {
>         return 200 "connection=$connection requests=$connection_requests\nrequest_id=$request_id\npid=$pid nginx_version=$nginx_version\nserver=$server_name $server_addr:$server_port host=$hostname\nmsec=$msec iso8601=$time_iso8601\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://www.example.test/ 2>/dev/null | grep -q '^connection=' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://www.example.test/ http://www.example.test/
connection=14 requests=1
request_id=5f1c2a9e7b3d44c0a8e61f0b2d9c7e31
pid=2417 nginx_version=1.31.8
server=www.example.test 127.0.0.1:80 host=node1
msec=1794824025.742 iso8601=2026-11-16T10:13:45+00:00
connection=14 requests=2
request_id=c04e9b17d2a85f63e1b7a4d09c3f2e88
pid=2417 nginx_version=1.31.8
server=www.example.test 127.0.0.1:80 host=node1
msec=1794824025.744 iso8601=2026-11-16T10:13:45+00:00
```
<!-- capture: the same connection number and pid for both requests, requests 1 then 2, two different 32-hex-digit request IDs; the numbers, the hostname and the times vary -->

Given two URLs, curl sends both over one keep-alive connection, which shows what is per connection and what is per request:

- **`$connection`** is the "connection serial number", the same for both, and **`$connection_requests`** the "current number of requests made through a connection": 1, then 2.
- **`$request_id`** is a "unique request identifier generated from 16 random bytes, in hexadecimal (1.11.0)", 32 hex digits, new for every request. Since 1.31.2, "the $request_id variable uses SipHash-2-4". It is the value to pass to a back end and write in a log line, so a request can be followed across systems ([[logging]]).
- **`$pid`** is the "PID of the worker process" that handled the request: one connection stays with one worker ([[what-nginx-is]]).
- **`$server_name`**, **`$server_addr`**, **`$server_port`**: the server block that took the request, and the local address and port of the connection. **`$hostname`** is the machine's host name.
- **`$msec`**: the "current time in seconds with the milliseconds resolution", and **`$time_iso8601`** the local time in ISO 8601. `$time_local` is the same time in the Common Log Format.

## Writing a variable next to text

A name runs until a character that cannot be part of one. When text that could be part of a name follows a variable, put the name in braces:

```console runnable
$ sudo tee -a /etc/nginx/conf.d/vars.conf > /dev/null <<'EOF'
>
> server {
>     listen 80;
>     server_name static.example.test;
>     default_type text/plain;
>
>     location / {
>         return 200 "braces=${arg_n}th plain=$arg_nth\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 'http://static.example.test/?n=4' 2>/dev/null | grep -q '^braces=' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 'http://static.example.test/?n=4'; curl -sS -m 10 'http://static.example.test/?n=4&nth=x'
braces=4th plain=
braces=4th plain=x
```
<!-- capture: ${arg_n}th is "4th"; $arg_nth reads an argument named nth -->

The first request has no argument `nth`, so `plain=` is empty; the second has one, and `plain=x`. `$arg_nth` is not `$arg_n` followed by `th`: it is the argument `nth`, a different and perfectly valid prefix variable, so nothing warns you. `${arg_n}th` says "`$arg_n`, then the text `th`". The braces work for every variable, as in `"${remote_addr}AAA"`, which the split_clients lesson uses.

## The unknown-variable error

A name that is neither a defined variable nor a known prefix stops the configuration from loading:

```console runnable
$ printf 'server {\n    listen 80;\n    server_name api.example.test;\n    return 200 "$no_such_thing\\n";\n}\n' | sudo tee /etc/nginx/conf.d/unknown.conf > /dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/unknown.conf
nginx: [emerg] unknown "no_such_thing" variable
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: the message names the variable but no file or line -->

The message names the variable but **no file and no line**. nginx cannot decide while it reads the line: a `set`, `map` or `geo` further down, even in a later file, may define the name. It checks every name once the whole configuration has been read, when the line is long gone. `grep -rn 'no_such_thing' /etc/nginx` finds it.

## Where variables can go

A parameter takes variables only where its directive's page says so, in words like "can contain variables" or "the value can contain text, variables, and their combination". `return`'s text, `root`, `add_header`'s value, `proxy_pass` and `access_log`'s path take them; `listen`, `include`, `worker_processes` and `error_log` do not. In a parameter that takes none, `$` is an ordinary character: `error_log /var/log/nginx/$host.log;` writes to a file named, literally, `$host.log`. [[the-configuration-language]] has the table of value kinds.

## Variables are not macros

It is tempting to define a value once, `set $docroot /srv/site;`, and use `root $docroot;` everywhere. The [nginx FAQ](https://nginx.org/en/docs/faq/variables_in_config.html) says no: "Variables should not be used as template macros. Variables are evaluated in the run-time during the processing of each request, so they are rather costly compared to plain static configuration." And: "Instead, a macro expansion and "include" directives should be used to generate configs more easily and it can be done with the external tools, e.g. sed + make or any other common template mechanism."

A `root` with a variable makes nginx build the path again for every request, where a plain `root` is a string fixed at load time. Use a variable when the value really differs between requests; to share text between servers, use `include` ([[the-configuration-language]]) or a template that writes the files ([[config-management-and-testing]]).

```console runnable
$ sudo rm /etc/nginx/conf.d/vars.conf; sudo nginx -s reload
```

```mistakes
- **Expecting `$arg_NAME` decoded.** It is the argument as sent, `%20` and all.
- **Using `$uri` to send the client back where it was.** `$uri` is decoded and may have changed; `$request_uri` is what the client asked for.
- **Writing `$arg_page-size`.** A dash ends the name: that is `$arg_page` and `-size`.
- **Trusting `nginx -t` to catch a misspelt header variable.** `$http_` takes any name; a typo is just empty.
- **Gluing text to a name.** `$arg_nth` is the argument `nth`; write `${arg_n}th`.
- **Using variables as constants.** They are worked out per request; share text with `include` or a template.
```

## Practice

```quiz
id: vi-header-name
question: "Which variable holds the request header `X-Forwarded-Proto`?"
options:
  - "`$http_X-Forwarded-Proto`"
  - text: "`$http_x_forwarded_proto`"
    correct: true
  - "`$x_forwarded_proto`"
  - "`$header_x_forwarded_proto`"
explain: "Lowercase, with dashes replaced by underscores, after `$http_`."
```

```quiz
id: vi-uri
question: "A client asks for `/a/../b//c%20d?x=1`. What are `$uri` and `$request_uri`?"
options:
  - text: "`$uri` is `/b/c d`, `$request_uri` is `/a/../b//c%20d?x=1`"
    correct: true
  - "Both are `/b/c d`"
  - "`$uri` is `/a/../b//c%20d`, `$request_uri` is `/b/c d?x=1`"
  - "Both are `/a/../b//c%20d?x=1`"
explain: "`$uri` is decoded and normalized, without the arguments; `$request_uri` is the original, with them."
```

```quiz
id: vi-arg
question: "The query string is `q=a%2Bb`. What is `$arg_q`?"
options:
  - "`a+b`"
  - "`a b`"
  - text: "`a%2Bb`"
    correct: true
  - "Empty"
explain: "nginx does not decode arguments."
```

```quiz
id: vi-unknown
question: "Why does nginx's `unknown \"x\" variable` error give no file or line?"
options:
  - "It is a bug"
  - text: "Names are checked after the whole configuration is read, since a later `set` or `map` may define them"
    correct: true
  - "Variables are checked by the workers at run time"
  - "The error comes from the shell"
explain: "Grep the configuration for the name."
```

```quiz
id: vi-same-connection
question: "curl sends two requests over one keep-alive connection. Which variable has the same value for both?"
options:
  - "`$request_id`"
  - "`$connection_requests`"
  - text: "`$connection`"
    correct: true
  - "`$msec`"
explain: "`$connection` numbers the connection; `$connection_requests` counts 1, 2 on it; `$request_id` is new each time."
```

```task
id: vi-echo
title: Echo a request
goal: |
  Write a server for `api.example.test` in `/etc/nginx/conf.d/echo.conf` with a `location /echo` that answers status 200, as `text/plain`, exactly:

  `method=METHOD path=PATH page=PAGE client=CLIENT`

  where METHOD is the request method, PATH the normalized path without arguments, PAGE the query argument `page` as sent, and CLIENT the request header `X-Client-Name`. Reload.
hints:
  - "`$request_method`, `$uri`, `$arg_page` and `$http_x_client_name`."
  - "`default_type text/plain;` in the server, and end the `return` text with `\\n`."
checks:
  - name: GET /echo?page=3 with X-Client-Name
    run: "curl -sS -m 10 -H 'X-Client-Name: mobile-app' 'http://api.example.test/echo?page=3' 2>&1 | head -c 300"
    expect: method=GET path=/echo page=3 client=mobile-app
    within: 30
  - name: POST to a path with a doubled slash and an encoded argument
    run: "curl -sS -m 10 -X POST --path-as-is 'http://api.example.test//echo?page=a%20b' 2>&1 | head -c 300"
    expect: method=POST path=/echo page=a%20b client=
  - name: The answer is text/plain
    run: curl -sS -m 10 -o /dev/null -w '%{content_type}\n' http://api.example.test/echo 2>&1
    expect: text/plain
solution: |
  sudo tee /etc/nginx/conf.d/echo.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      default_type text/plain;

      location /echo {
          return 200 "method=$request_method path=$uri page=$arg_page client=$http_x_client_name\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: vi-braces
title: Sizes next to text
goal: |
  Write a server for `shop.example.test` in `/etc/nginx/conf.d/size.conf` whose `location /size` answers `size=WxHpx`, built from the query arguments `w` and `h`: `/size?w=640&h=480` answers `size=640x480px`. Reload.
hints:
  - "`$arg_wx` would be an argument named `wx`. Put a name that text follows in braces."
  - "`return 200 \"size=${arg_w}x${arg_h}px\\n\";`"
checks:
  - name: /size?w=640&h=480
    run: curl -sS -m 10 'http://shop.example.test/size?w=640&h=480' 2>&1 | head -c 200
    expect: size=640x480px
    within: 30
  - name: /size?h=9&w=16, in the other order
    run: curl -sS -m 10 'http://shop.example.test/size?h=9&w=16' 2>&1 | head -c 200
    expect: size=16x9px
solution: |
  sudo tee /etc/nginx/conf.d/size.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;

      location /size {
          return 200 "size=${arg_w}x${arg_h}px\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
