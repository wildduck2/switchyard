---
id: balancing-grpc-calls
title: "Balancing gRPC calls"
summary: "A gRPC client opens one connection and keeps it, so a load balancer that works on connections sends all of its calls to one server. nginx ends the client's HTTP/2 connection and chooses a server for every call. See it spread one connection's calls over a group, measure it with h2load, count the connections nginx opens behind, one call at a time on each, pick a group with a variable, choose the source address, set the socket options, know why gRPC is never buffered, and name the NGINX Plus-only directives."
minutes: 35
objectives:
  - "Explain why gRPC needs a balancer that works on calls, not connections"
  - "Balance calls over an `upstream` group with a shared `zone`, and see each call of one client connection go to the next server"
  - "Measure a stream of calls on one connection with h2load and count what each back end served"
  - "Count the connections to the back ends and explain them: one call at a time on each, kept by the default keepalive cache of a group and not of a bare address"
  - "Choose a group per call with a variable in `grpc_pass`"
  - "Set the source address with `grpc_bind`, and the socket options `grpc_socket_keepalive`, `grpc_socket_rcvbuf` and `grpc_socket_sndbuf` (1.31.3)"
  - "Say what `grpc_buffer_size` limits and why gRPC responses and request bodies are never buffered"
  - "Name the NGINX Plus-only `grpc_allow_upstream`, `grpc_bind_dynamic` and `grpc_request_dynamic`, and the open-source ways round them"
sources:
  - title: "nginx: Module ngx_http_grpc_module"
    url: https://nginx.org/en/docs/http/ngx_http_grpc_module.html
  - title: "nginx: grpc_bind"
    url: https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_bind
  - title: "nginx: grpc_buffer_size"
    url: https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_buffer_size
  - title: "nginx: the upstream module (zone, keepalive)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
  - title: "nginx: CHANGES (1.29.7 keepalive by default, 1.31.3 socket buffers and the HTTP/2 header limit)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: ngx_http_grpc_module.c (stream identifiers on a kept connection)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_grpc_module.c
  - title: "h2load: HTTP/2 benchmarking tool"
    url: https://nghttp2.org/documentation/h2load-howto.html
---

## Calls, not connections

A browser opens connections and closes them. A gRPC client opens one HTTP/2 connection to a service and keeps it for as long as the program runs, sending every call down it, many at once. A balancer that chooses a server per **connection**, a TCP balancer such as nginx's `stream` module ([[stream-tcp-and-udp]]) or a cloud network load balancer, makes its choice once, and every call of that client lands on the same server for hours. Ten clients on three servers can leave one server with six of them.

nginx with `grpc_pass` is not that. It ends the client's HTTP/2 connection itself, reads each call as a request, and chooses a server for each call with the group's balancing method, the same `upstream` groups [[upstreams-and-load-balancing]] built for HTTP. This lesson shows that, then looks at the connections nginx opens behind it.

## A group of Greeters

Three Greeters, and a group of them with its state in a shared `zone`, so that every worker follows one rotation:

```console runnable
$ nlab grpc 3
grpc1..grpc3 on grpc://127.0.0.1:50051-50053 (helloworld.Greeter, plaintext)
```

```sh runnable
sudo rm /etc/nginx/conf.d/default.conf
sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
upstream greeters {
    zone greeters 64k;
    server 127.0.0.1:50051;
    server 127.0.0.1:50052;
    server 127.0.0.1:50053;
}

server {
    listen 80 default_server;
    http2 on;
    server_name api.example.test;

    location /helloworld.Greeter/ {
        grpc_pass grpc://greeters;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until lab-grpc-client --timeout 2 api.example.test:80 x 2>/dev/null | grep -q Hello || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for i in 1 2 3 4 5 6; do lab-grpc-client api.example.test:80 Ada; done
Hello, Ada, from grpc2
Hello, Ada, from grpc3
Hello, Ada, from grpc1
Hello, Ada, from grpc2
Hello, Ada, from grpc3
Hello, Ada, from grpc1
```
<!-- capture: the rotation may start at another server; each appears twice -->

- **`upstream greeters`** with three `server` lines: a gRPC group is an ordinary group. `grpc_pass grpc://greeters;` names it, and `grpcs://greeters` would reach the same servers over TLS.
- **`zone greeters 64k;`** keeps the group's state in shared memory. Each `lab-grpc-client` is a new connection, which may reach any worker, and without a zone each worker would keep its own rotation, so six calls could all land on the first server. With it, the six went round twice.
- The waiting loop's own calls moved the rotation, so the six may start at any of the three.

Each of those calls came on its own connection. The point of the section above is the calls of **one** connection. curl sends several requests on one connection when it is given several URLs, so three hand-made calls (the message of the first lesson) on one HTTP/2 connection:

```console runnable
$ printf '\000\000\000\000\005\012\003Ada' > ~/lab/hello.bin; u=http://api.example.test/helloworld.Greeter/SayHello; curl -sS -m 10 --http2-prior-knowledge -H 'content-type: application/grpc' -H 'te: trailers' --data-binary @$HOME/lab/hello.bin -D - -o /dev/null -o /dev/null -o /dev/null $u $u $u | grep -i -e '^x-app' -e '^grpc-status'
x-app: grpc1
grpc-status: 0
x-app: grpc2
grpc-status: 0
x-app: grpc3
grpc-status: 0
```
<!-- capture: three different servers, in an order the rotation decides -->

`-o` applies to one URL each, so three of them send all three bodies to `/dev/null`; `-D -` prints each response's headers and trailers. One connection from curl, three servers behind nginx.

## Many calls at once on one connection

h2load, nghttp2's load generator, speaks HTTP/2 and can POST a file, so it can make gRPC calls in bulk. One connection (`-c 1`), up to 10 calls in flight on it at once (`-m 10`), 300 calls in all (`-n 300`):

```console runnable
$ h2load -n 300 -c 1 -m 10 -d ~/lab/hello.bin -H 'content-type: application/grpc' -H 'te: trailers' http://api.example.test/helloworld.Greeter/SayHello | grep -E '^(requests|status codes):'
requests: 300 total, 300 started, 300 done, 300 succeeded, 0 failed, 0 errored, 0 timeout
status codes: 300 2xx, 0 3xx, 0 4xx, 0 5xx

$ for k in 1 2 3; do printf 'grpc%s %s\n' $k "$(grep -c SayHello /var/lib/nlab/log/grpc$k.log)"; done
grpc1 103
grpc2 103
grpc3 103
```
<!-- capture: about a hundred more each than before the run (the counts include the earlier calls and the waiting loop's); an even split with the shared zone -->

- **`-d FILE`** makes every request a POST with the file as its body; `-H` adds the gRPC headers. "By default, if http:// URI is given, HTTP/2 protocol is used" ([h2load how-to](https://nghttp2.org/documentation/h2load-howto.html)): it starts in HTTP/2, as a gRPC client does.
- **`requests: ... 300 succeeded`** and **`status codes: 300 2xx`**: every call answered 200. As the first lesson showed, that says nothing about `grpc-status`; the Greeter answered them all.
- **The Greeters' logs** (each writes a `SayHello` line per call in `/var/lib/nlab/log/grpcK.log`): the 300 calls of one connection were split evenly.

## The connections behind nginx

How many connections did nginx open to the Greeters for those 300 calls?

```console runnable
$ ss -Htn state established '( dport >= :50051 and dport <= :50053 )' | wc -l
10
```
<!-- capture: about 10, as many as calls were in flight at once; idle connections kept by other workers from earlier calls add a few -->

`ss -Htn state established` lists established TCP connections by number with no header, and the filter keeps those to ports 50051 to 50053. About ten: as many as calls were in flight at once. **nginx sends one call at a time on each back end connection.** It does not multiplex several calls on one connection the way the client did; in the module's source, a connection taken from the cache gets the next stream identifier, `ctx->connection->last_stream_id += 2;` ([ngx_http_grpc_module.c](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_grpc_module.c)), and a new call that finds no idle connection opens one. So the number of back end connections follows the number of calls in flight, and a long streaming call holds its connection for as long as it lasts.

They stay open after the run because of the group's connection cache. Since 1.29.7 every `upstream` block has `keepalive 32 local;` by default, up to 32 idle connections per worker, and the same cache serves `grpc_pass` as it serves `proxy_pass`; a bare address such as `grpc_pass grpc://127.0.0.1:50051;` is an implicit upstream and gets none, so every call opens and closes a connection ([[reverse-proxy-basics]], [[upstreams-and-load-balancing]]). A gRPC back end is the last place to want that: put even one server in an `upstream` block. A worker whose calls go above 32 at once opens more, and closes the extra ones when they fall idle.

On the balancing side, the methods are the group's. Round robin counts calls, not their length: a stream that lasts an hour counts as one call. For long streams, `least_conn` (or `least_time`, 1.31.0) sends new calls to the server with the fewest in flight, and since each call holds a connection, "fewest connections" is "fewest calls" here.

## Choosing the group by a variable

`grpc_pass` takes variables (1.17.8), and a name that a variable gives is looked up among the `upstream` groups first: "if an address is specified as a domain name, the name is searched among the described server groups, and, if not found, is determined using a resolver." So a `map` can choose a group per call, from any metadata the client sends, with no DNS at all. A canary group of one:

```sh runnable
sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
upstream greeters {
    zone greeters 64k;
    server 127.0.0.1:50051;
    server 127.0.0.1:50052;
}
upstream canary {
    server 127.0.0.1:50053;
}
map $http_x_pool $greeter_pool {
    default greeters;
    canary  canary;
}

server {
    listen 80 default_server;
    http2 on;
    server_name api.example.test;

    location /helloworld.Greeter/ {
        grpc_pass grpc://$greeter_pool;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ u=http://api.example.test/helloworld.Greeter/SayHello; i=0; until curl -sS -m 10 --http2-prior-knowledge -H 'content-type: application/grpc' -H 'te: trailers' -H 'x-pool: canary' --data-binary @$HOME/lab/hello.bin -D - -o /dev/null $u 2>/dev/null | grep -q 'x-app: grpc3' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for pool in canary canary none none; do printf '%-7s ' $pool; curl -sS -m 10 --http2-prior-knowledge -H 'content-type: application/grpc' -H 'te: trailers' -H "x-pool: $pool" --data-binary @$HOME/lab/hello.bin -D - -o /dev/null $u | grep -i '^x-app'; done
canary  x-app: grpc3
canary  x-app: grpc3
none    x-app: grpc1
none    x-app: grpc2
```
<!-- capture: canary always grpc3; the default group alternates grpc1 and grpc2 in either order -->

gRPC metadata is HTTP/2 headers, lowercase, so the client's `x-pool: canary` is `$http_x_pool` to nginx, like any request header. A real client sets it in code, as call metadata. A variable that names neither group would be treated as a host name and need a `resolver`, which [[reverse-proxy-basics]] showed fails with 502 when it is missing: keep a `default` in the `map`.

## The source address and the socket

The rest of the connection's settings are the `proxy_` ones under another name, with the same syntax, defaults and contexts; module [[buffering-timeouts-and-errors]] has the full table of twins, and [[reverse-proxy-basics]] showed `proxy_bind`.

- **[`grpc_bind`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_bind)** `address [transparent] | off;` "Makes outgoing connections to a gRPC server originate from the specified local IP address with an optional port." It takes variables; `off` cancels an inherited one; `transparent` connects from an address that is not the machine's, "for example, from a real IP address of a client" (`grpc_bind $remote_addr transparent;`), which needs the kernel's routing to bring the answers back through nginx.
- **[`grpc_socket_keepalive`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_socket_keepalive)** `on | off;` (1.15.6), off by default: "the SO_KEEPALIVE socket option is turned on for the socket". gRPC streams can sit idle for minutes, and a firewall or NAT between nginx and the back end may forget a quiet connection; TCP keepalive probes keep it known, with the kernel's timings.
- **[`grpc_socket_rcvbuf`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_socket_rcvbuf)** and **[`grpc_socket_sndbuf`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_socket_sndbuf)** `size;` (1.31.3) set `SO_RCVBUF` and `SO_SNDBUF` on the connections to the back end; `0` gives the system's own back.

The Greeter logs the address each call came from, so `grpc_bind` shows:

```sh runnable
sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
upstream greeters {
    zone greeters 64k;
    server 127.0.0.1:50051;
    server 127.0.0.1:50052;
    server 127.0.0.1:50053;
}

server {
    listen 80 default_server;
    http2 on;
    server_name api.example.test;

    location /helloworld.Greeter/ {
        grpc_bind 127.0.0.2;
        grpc_socket_keepalive on;
        grpc_pass grpc://greeters;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until grep -q 'peer=ipv4:127.0.0.2' /var/lib/nlab/log/grpc*.log || [ $i -ge 40 ]; do i=$((i+1)); lab-grpc-client --timeout 2 api.example.test:80 Bo > /dev/null 2>&1; sleep 0.25; done; grep -h 'peer=ipv4:127.0.0.2' /var/lib/nlab/log/grpc*.log | head -n 1
grpc1 SayHello name='Bo' peer=ipv4:127.0.0.2:41306
```
<!-- capture: the Greeter that served it and the port vary; the address is 127.0.0.2 -->

New connections came from 127.0.0.2; the old workers' cached connections from 127.0.0.1 closed with the old workers. The Greeter's `peer=` is gRPC's own way to write an address, `ipv4:ADDRESS:PORT`.

## No buffering, and what grpc_buffer_size limits

The `proxy_` twins table in [[buffering-timeouts-and-errors]] has "none" in the gRPC column for every buffering and temporary file directive. gRPC is passed both ways as it comes:

- **The response.** [`grpc_buffer_size`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_buffer_size) `size;`, one memory page (4k or 8k) by default, "Sets the size of the buffer used for reading the response received from the gRPC server. The first part of the response usually contains a small header; if it exceeds the buffer size, the response is considered invalid. The response is passed to the client synchronously, as soon as it is received." Since 1.31.3 the same size limits the response's headers and trailers in HTTP/2: "the size of headers and trailers in HTTP/2 responses in the ngx_http_proxy_v2_module and ngx_http_grpc_module is now limited with "proxy_buffer_size" and "grpc_buffer_size" directives." A service whose metadata or `grpc-message` runs past 4k needs a larger one, or gets 502s.
- **The request body.** The gRPC module reads it unbuffered and sends each part on as it arrives, which is what client streaming needs, and why `client_body_early_read` (1.31.5) is "incompatible with modules that use unbuffered request body processing, such as the ngx_http_grpc_module module" ([[variables-and-maps]]). The body still counts against `client_max_body_size`, 1m by default, over the whole call: a client stream that sends more is cut off with a 413, so a location for streaming uploads sets it higher, or `0` for no limit.

Nothing of a gRPC call ever lands in `proxy_temp`: a slow client slows the stream, all the way back to the server, through HTTP/2's flow control.

## What NGINX Plus adds here

The same three directives as for `proxy_` (1.29.3), "available as part of our commercial subscription", with the same open-source ways round them as in [[reverse-proxy-basics]]:

| Directive (NGINX Plus) | Does | The open-source way |
| --- | --- | --- |
| `grpc_allow_upstream address;` | "Defines conditions under which access to a gRPC server is allowed or denied", "evaluated each time before a connection to a gRPC server is established", as in the docs' example `grpc_allow_upstream $allow;` with a `geo` on the Plus variable `$upstream_last_addr` | Fixed groups and addresses, no names taken from the request, a `map` with a `default`, and an egress firewall |
| `grpc_bind_dynamic on \| off;` | "makes the bind operation at each connection attempt" | `grpc_bind` with variables, worked out once per request |
| `grpc_request_dynamic on \| off;` | "creation of a separate request instance for each gRPC server", such as `grpc_set_header Host $upstream_last_server_name;` with that NGINX Plus variable | One location or group per back end name, each with its own `grpc_set_header Host` |

And `grpc_next_upstream`'s `denied` parameter, "the server denied the connection (1.29.3)", goes with `grpc_allow_upstream` and is Plus only too.

```console runnable
$ sudo rm /etc/nginx/conf.d/grpc.conf; sudo nginx -s reload
```

```mistakes
- **Balancing gRPC with a TCP balancer.** Each client's calls all go to one server; balance calls, with `grpc_pass` or another HTTP/2 proxy.
- **A group without a `zone` and a test from one connection per call.** Each worker keeps its own rotation, and the spread looks wrong.
- **`grpc_pass grpc://127.0.0.1:50051;` for production traffic.** A bare address has no connection cache; even one server belongs in an `upstream` block.
- **Expecting nginx to multiplex calls to the back end.** It sends one call per back end connection at a time; size the back end's connection limits for the calls in flight.
- **Round robin for long streams.** It counts calls, not their length; `least_conn` follows what is in flight.
- **Leaving `client_max_body_size` at 1m for client streaming.** The whole stream is one request body.
- **Metadata larger than `grpc_buffer_size`.** Since 1.31.3 it limits headers and trailers too; raise it for services with big metadata.
```

## Practice

```quiz
id: bl-l4
question: "Ten gRPC clients each keep one connection to a TCP load balancer in front of three servers. How are their calls spread?"
options:
  - "Evenly, call by call"
  - text: "By connection: every call of a client goes to the server its connection landed on"
    correct: true
  - "All to the first server"
  - "By the method's name"
explain: "A connection balancer chooses once per connection; nginx's grpc_pass chooses per call."
```

```quiz
id: bl-zone
question: "Why does the group in this lesson have `zone greeters 64k;`?"
options:
  - "gRPC groups require a zone"
  - text: "So every worker follows one rotation; each new client connection may reach a different worker"
    correct: true
  - "To keep idle connections"
  - "To enable HTTP/2 to the back end"
explain: "Without it each worker balances on its own, which is fine under load and confusing in a test of a few calls."
```

```quiz
id: bl-conns
question: "One client sends 10 calls at once on one connection through nginx to a group. How many connections does nginx use to the group for them?"
options:
  - "One, multiplexed"
  - text: "About ten: one call at a time on each back end connection"
    correct: true
  - "One per server in the group"
  - "32, the keepalive default"
explain: "nginx takes an idle connection or opens one for each call; 32 is how many idle ones a worker keeps."
```

```quiz
id: bl-bare
question: "`location /helloworld.Greeter/ { grpc_pass grpc://127.0.0.1:50051; }` and no upstream block. What happens to the connection after each call?"
options:
  - "It is kept, up to 32 per worker"
  - text: "It is closed: a bare address is an implicit upstream with no connection cache"
    correct: true
  - "It is kept until grpc_read_timeout"
  - "It is shared with proxy_pass locations"
explain: "The default keepalive 32 local belongs to upstream blocks; a group of one keeps connections."
```

```quiz
id: bl-var
question: "`grpc_pass grpc://$pool;` and `$pool` is `billing`, which is the name of an `upstream` block. What does nginx do?"
options:
  - "Resolves billing in DNS"
  - text: "Uses the group billing, with no DNS"
    correct: true
  - "Fails: variables are not allowed in grpc_pass"
  - "Connects to a host named billing on port 80"
explain: "A name from a variable is searched among the groups first, and only then given to the resolver (1.17.8)."
```

```quiz
id: bl-buffer
question: "Which are true of gRPC through nginx? Choose all that apply."
options:
  - text: "The response is passed to the client as it arrives"
    correct: true
  - text: "The request body is sent on as it arrives"
    correct: true
  - text: "grpc_buffer_size limits the response's headers and trailers since 1.31.3"
    correct: true
  - "Large responses are written to grpc_temp_path"
explain: "There is no grpc_buffering and no temporary file for gRPC."
```

```quiz
id: bl-plus
question: "Which of these are NGINX Plus only? Choose all that apply."
options:
  - text: "`grpc_allow_upstream`"
    correct: true
  - text: "`grpc_request_dynamic`"
    correct: true
  - text: "`grpc_bind_dynamic`"
    correct: true
  - "`grpc_bind`"
explain: "The three arrived in 1.29.3 for the commercial subscription; grpc_bind is open source."
```

```task
id: bl-group
title: Three Greeters behind one name
goal: |
  `grpc1`, `grpc2` and `grpc3` run on 127.0.0.1:50051 to 50053, and the setup has removed the stock server. Write `/etc/nginx/conf.d/grpc.conf`:

  - an upstream group `greeters` with the three servers, its state shared between workers;
  - a server for `api.example.test` on port 80 that accepts gRPC in cleartext and passes the calls of `helloworld.Greeter` to the group, with the connections to the Greeters coming from the address 127.0.0.3.

  Reload. Six calls in a row must reach all three Greeters.
setup: |
  nlab grpc 3 > /dev/null
  sudo rm -f /etc/nginx/conf.d/default.conf /etc/nginx/conf.d/grpc.conf
  sudo nginx -s reload
hints:
  - "`upstream greeters { zone greeters 64k; server 127.0.0.1:50051; ... }`"
  - "`grpc_bind 127.0.0.3;` and `grpc_pass grpc://greeters;` in `location /helloworld.Greeter/`."
checks:
  - name: the Greeter answers through nginx
    run: lab-grpc-client --timeout 5 api.example.test:80 Ada 2>&1 | sed 's/grpc[123]$/grpcK/'
    expect: "Hello, Ada, from grpcK"
    within: 30
  - name: six calls reach all three Greeters
    run: |
      for i in 1 2 3 4 5 6; do lab-grpc-client --timeout 5 api.example.test:80 Ada 2>&1; done | sort -u
    expect: |
      Hello, Ada, from grpc1
      Hello, Ada, from grpc2
      Hello, Ada, from grpc3
  - name: the Greeters see the calls come from 127.0.0.3
    run: |
      lab-grpc-client --timeout 5 api.example.test:80 from-three > /dev/null 2>&1
      if grep -h "name='from-three'" /var/lib/nlab/log/grpc*.log | tail -n 1 | grep -q 'peer=ipv4:127\.0\.0\.3:'; then echo 127.0.0.3; else grep -h "name='from-three'" /var/lib/nlab/log/grpc*.log | tail -n 1; fi
    expect: 127.0.0.3
solution: |
  sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
  upstream greeters {
      zone greeters 64k;
      server 127.0.0.1:50051;
      server 127.0.0.1:50052;
      server 127.0.0.1:50053;
  }

  server {
      listen 80 default_server;
      http2 on;
      server_name api.example.test;

      location /helloworld.Greeter/ {
          grpc_bind 127.0.0.3;
          grpc_pass grpc://greeters;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
