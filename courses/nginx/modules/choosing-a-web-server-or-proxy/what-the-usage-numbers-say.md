---
id: what-the-usage-numbers-say
title: "What the usage numbers say"
summary: "\"nginx runs a third of the web\" depends on what is counted. Read W3Techs and Netcraft for their methods and their November and July 2026 figures: sites against active sites, top sites, domains and computers, and the Cloudflare effect that moved Cloudflare past nginx in W3Techs' count in the autumn of 2026. See why HAProxy and Envoy hardly appear in any survey, what the Stack Overflow and CNCF surveys do and do not measure, and how fast every figure goes stale. On the node, the Server header each product sends, which is what a survey sees."
minutes: 30
objectives:
  - "Say what W3Techs counts and how, read its share and history tables, and date every figure"
  - "Tell Netcraft's sites, active sites, top million sites, domains and web-facing computers apart, and explain why nginx's share differs so much between them"
  - "Explain the Cloudflare effect, and why a server behind a CDN or behind HAProxy is invisible to a survey"
  - "Say what the Stack Overflow developer survey and the CNCF surveys measure, and what they do not"
  - "Show the Server header nginx, nginx in front of an application, HAProxy and Caddy send, and change nginx's with server_tokens"
sources:
  - title: "W3Techs: Usage statistics of web servers (read 18 November 2026)"
    url: https://w3techs.com/technologies/overview/web_server
  - title: "W3Techs: Historical yearly trends in the usage of web servers"
    url: https://w3techs.com/technologies/history_overview/web_server
  - title: "W3Techs: Technologies and methodology"
    url: https://w3techs.com/technologies
  - title: "Netcraft: July 2026 Web Server Survey"
    url: https://www.netcraft.com/blog/july-2026-web-server-survey
  - title: "Netcraft: Active sites"
    url: https://www.netcraft.com/active-sites.html
  - title: "Stack Overflow Developer Survey 2025: Technology"
    url: https://survey.stackoverflow.co/2025/technology
  - title: "CNCF: Annual Cloud Native Survey announcement (2026-01-20)"
    url: https://www.cncf.io/announcements/2026/01/20/kubernetes-established-as-the-de-facto-operating-system-for-ai-as-production-use-hits-82-in-2025-cncf-annual-cloud-native-survey/
  - title: "CNCF blog: Ingress NGINX retirement, experience from end users (2026-04-02)"
    url: https://www.cncf.io/blog/2026/04/02/ingress-nginx-retirement-experience-from-end-users/
  - title: "nginx: proxy_hide_header (the headers nginx does not pass)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_hide_header
  - title: "nginx: server_tokens"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#server_tokens
---

"nginx runs a third of the web" and "Cloudflare is now the most used web server" can both be read in 2026, and both can be true, because they count different things. Usage figures are evidence for one part of a decision, the ecosystem: how many people run a product, write about it and can be hired to run it. This lesson reads the two main surveys for what they measure, dates every figure, and shows on the node what a survey actually sees.

## W3Techs

[W3Techs](https://w3techs.com/technologies) surveys websites. Its methodology page says the sample "includes well over 20 million sites", ranked with Chrome's user experience data (CrUX) and a customised Tranco list; "We do not consider subdomains to be separate websites", and "We do not include redirected domains". It does not say how it recognises a web server. The visible signal is what each site sends, the `Server` header among it, and the lab below shows what that says about each product.

Its web server table, [read on 18 November 2026](https://w3techs.com/technologies/overview/web_server), in percent of the websites in its sample:

| Web server | Share |
| --- | --- |
| Cloudflare Server | 34.6% |
| Nginx | 29.7% |
| Apache | 20.5% |
| LiteSpeed | 13.2% |
| Node.js | 7.8% |
| Microsoft-IIS | 2.8% |
| Caddy | 1.3% |
| Google Servers | 1.1% |
| Envoy | 0.5% |
| Railway edge proxy | 0.2% |
| Tengine | 0.1% |

Three more servers, ArvanNginx, IdeaWebServer and Kestrel, have 0.1% each.

The shares add up to more than 100% because "a website may use more than one web server". HAProxy and Traefik are not in the list at all.

The [history page](https://w3techs.com/technologies/history_overview/web_server) gives the trend, on the first of each month:

| Date | Cloudflare | nginx | Apache | LiteSpeed | Node.js | Envoy |
| --- | --- | --- | --- | --- | --- | --- |
| 1 Nov 2025 | 24.7% | 33.3% | 25.3% | 14.8% | 5.2% | 1.5% |
| 1 Sep 2026 | 29.8% | 31.3% | 22.5% | 14.8% | 7.0% | 0.6% |
| 1 Oct 2026 | 31.2% | 30.8% | 21.9% | 14.3% | 7.2% | 0.5% |
| 1 Nov 2026 | 33.1% | 30.0% | 21.1% | 13.8% | 7.4% | 0.5% |

Cloudflare passed nginx between 1 September and 1 October 2026. Caddy appears in the history only from November 2026, at 1.2%, because the chart "shows only web servers with more than 1% usage".

What moved is not mostly nginx losing sites to another web server. A site that puts Cloudflare in front of its own nginx starts answering with Cloudflare's header, and moves from one row to the other while nginx still serves every request at the origin.

## Netcraft

[Netcraft's survey](https://www.netcraft.com/blog/july-2026-web-server-survey) counts the whole web it can find, not a ranked sample, and it reports several measures side by side. Its July 2026 edition, published on 27 July 2026, was the latest on 18 November 2026. It found 1,494,915,628 sites, 305,348,459 domains and 14,772,048 web-facing computers:

| Measure | nginx | Cloudflare | Apache | Others named |
| --- | --- | --- | --- | --- |
| All sites | 20.37% | 16.67% | 11.50% | OpenResty 8.02% |
| Active sites | 14.45% | 23.46% | 12.10% | Google 10.36% |
| Top million sites | 20.02% | 28.29% | 15.56% | LiteSpeed 3.88% |
| Domains | 17.57% | 14.02% | 15.51% | OpenResty 13.98% |
| Web-facing computers | 43.92% | not listed | 18.82% | Microsoft 5.73% |

- **All sites** counts every host name that answers, including millions generated from templates: parked domains, default pages, spam.
- **Active sites** removes those. Netcraft "estimates the number of distinct sites by comparing the HTML structure of homepages", since "most inactive sites are automatically generated from a template" ([Netcraft](https://www.netcraft.com/active-sites.html)).
- **Top million sites** counts the busiest sites only.
- **Domains** counts registered domains, however many sites each has.
- **Web-facing computers** counts machines, not sites. Here nginx has 43.92%: 6,487,845 computers.

So nginx is on more machines facing the internet than anything else by a wide margin, while Cloudflare answers for more of the active and busy sites. The two numbers are the same fact seen from both ends: a CDN answers for many sites from comparatively few machines, and the servers behind it keep running at the origins. Netcraft identifies the server with "an HTTP request ... sent to each site", so it sees what W3Techs sees: the front.

## Invisible to surveys

A survey sees whatever answers at the front, and only what it says about itself. On the node, start a back end and look at what each product sends:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081

$ curl -sS -m 10 -o /dev/null -D - http://localhost/ | grep -i '^server'; curl -sS -m 10 -o /dev/null -D - http://127.0.0.1:8081/ | grep -i '^server'
Server: nginx/1.31.8
Server: labapp
```

nginx names itself and its version; labapp is the application. Put nginx in front of labapp:

```sh runnable
sudo tee /etc/nginx/conf.d/front.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name www.example.test;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -D - http://www.example.test/ | grep -iE '^(server|x-app)'
Server: nginx/1.31.8
X-App: app1
```
<!-- capture: Server nginx/1.31.8 and X-App app1, in the order the response has them -->

labapp answered (`X-App: app1`), but the `Server` header is nginx's. By default nginx "does not pass the header fields "Date", "Server", "X-Pad", and "X-Accel-..." from the response of a proxied server to a client" ([`proxy_hide_header`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_hide_header)); it sends its own. `proxy_pass_header Server;` would pass labapp's instead. A survey counts this site as nginx.

Now HAProxy in front of the same application:

```sh runnable
mkdir -p ~/lab/hap
tee ~/lab/hap/front.cfg > /dev/null <<'EOF'
defaults
    mode http
    timeout connect 5s
    timeout client 30s
    timeout server 30s

frontend web
    bind :8280
    default_backend be_app

backend be_app
    server app1 127.0.0.1:8081
EOF
```

```console runnable
$ nlab start haproxy ~/lab/hap/front.cfg
haproxy runs /home/learner/lab/hap/front.cfg, listening on 8280

$ curl -sS -m 10 -o /dev/null -D - http://www.example.test:8280/ | grep -iE '^(server|x-app)'
server: labapp
x-app: app1
```
<!-- capture: HAProxy passes labapp's Server header and adds none of its own; header names in lower case -->

HAProxy adds no `Server` header and passes the application's (in lower case, as [[haproxy-compared]] showed). A site behind HAProxy is counted as whatever runs behind it, which is why HAProxy, on a great many large sites, appears in no survey's table. Traefik also passes the back end's header, and Caddy's reverse proxy keeps it too and adds `Via: 1.1 Caddy` ([[caddy-compared]]). Envoy does the opposite: by default it will "Overwrite any Server header with the contents of server_name", which is `envoy` unless set ([Envoy's HTTP connection manager](https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/extensions/filters/network/http_connection_manager/v3/http_connection_manager.proto)), which is how Envoy reaches 0.5% in W3Techs' table. A CDN does what Envoy does with its own name, and that is the Cloudflare effect.

A server can also simply decline to say much. `server_tokens off` makes nginx send `Server: nginx` without the version ([[hardening-nginx]]); it is still counted as nginx. Changing the header's text is NGINX Plus only (`server_tokens` with a string); the open-source ways are `proxy_pass_header Server` for proxied answers, or the third-party headers-more module.

## Developer surveys

Surveys of developers ask different questions, and most do not ask this one.

- **Stack Overflow's 2025 developer survey** has no category for web servers or proxies. Its [technology section](https://survey.stackoverflow.co/2025/technology) covers languages, databases, cloud platforms, web frameworks, development environments and AI tools. A claim that "developers prefer" one web server cannot cite it.
- **The CNCF's annual survey** reported in January 2026 that "82% of container users now run Kubernetes in production, up from 66% in 2023" ([CNCF](https://www.cncf.io/announcements/2026/01/20/kubernetes-established-as-the-de-facto-operating-system-for-ai-as-production-use-hits-82-in-2025-cncf-annual-cloud-native-survey/)). Its announcement gives no figures for ingress controllers or proxies.
- **End users' own reports** fill some of the gap. In the CNCF's collection of April 2026, CERN wrote that "As of the end of 2025 ~60% of deployments rely on ingress-nginx" ([CNCF](https://www.cncf.io/blog/2026/04/02/ingress-nginx-retirement-experience-from-end-users/)). That is one organisation's clusters, not the industry's, and it is the kind of number that is easy to quote out of its context.

## Every figure has a date

Every figure in this lesson has a date and a link, and every one is already old. W3Techs updates daily: the course's first module quoted its table on 16 November 2026 with Cloudflare at 34.5% and nginx at 29.8%, and two days later the same table said 34.6% and 29.7% ([[what-nginx-is]]). Netcraft publishes about monthly, but its latest edition in November 2026 was from July. Survey methods change too, and a change of method can move a share more than a year of real change.

So when you read or quote a usage figure:

- **Name the source, the measure and the date.** "29.7% of the websites in W3Techs' sample, 18 November 2026" is a fact; "30% of the web" is not.
- **Ask what is counted.** Sites, active sites, top sites, domains or machines; the front only, or what is behind it.
- **Prefer trends from one source to comparisons between sources.** W3Techs' history is comparable with itself; W3Techs and Netcraft are not comparable with each other.

## What popularity tells you

Usage share says how many others run a product, so how much documentation, how many answers to search for, how many people to hire, how many integrations and how much attention attackers pay to it. That is real value, and it is most of what the ecosystem factor in [the second lesson](what-decides) meant.

It does not say whether the product fits your job. HAProxy's near-absence from every table says nothing about how good it is at load balancing; Cloudflare's lead says nothing about what to run at your origin. Use the numbers to check that a product is alive and widely known, then decide by the job.

```mistakes
- **Quoting a share without its source, measure and date.** It cannot be checked and is usually out of date.
- **Comparing W3Techs' share with Netcraft's.** Different samples, different methods; compare each with its own history.
- **Reading Cloudflare's lead as nginx being replaced.** Many of those sites still run nginx at the origin; the survey sees only the front.
- **Concluding that HAProxy is rarely used.** It passes the back end's header and is invisible to surveys.
- **Citing a developer survey for web servers.** Stack Overflow's 2025 survey does not ask about them.
```

## Practice

```quiz
id: un-front
question: "A site runs nginx at its origin behind Cloudflare. How do W3Techs and Netcraft count it?"
options:
  - "As nginx, because nginx serves the content"
  - text: "As Cloudflare, because they see the server that answers at the front"
    correct: true
  - "As both, at half weight each"
  - "Not at all"
explain: "That is the Cloudflare effect: the origin's server disappears from the count."
```

```quiz
id: un-computers
question: "In Netcraft's July 2026 survey nginx had 43.92% of web-facing computers, while Cloudflare led among active sites. How can both be true?"
options:
  - "One of the figures is a mistake"
  - text: "They count different things: a CDN answers for many sites from comparatively few machines, while nginx runs on millions of machines, many of them behind CDNs"
    correct: true
  - "Netcraft counts only computers in North America"
  - "Cloudflare runs on nginx"
explain: "Sites and machines are different units; the same web can rank differently in each."
```

```quiz
id: un-haproxy
question: "Why does HAProxy appear in no row of W3Techs' web server table?"
options:
  - "It is rarely used"
  - text: "It adds no Server header and passes the back end's, so surveys count what runs behind it"
    correct: true
  - "W3Techs counts only web servers that serve files"
  - "HAProxy blocks survey robots"
explain: "Envoy, which writes `server: envoy` by default, does appear, at 0.5%."
```

```quiz
id: un-stale
question: "Which statement about a usage figure can be checked by someone else?"
options:
  - "nginx runs about a third of the web"
  - "Cloudflare has overtaken everyone"
  - text: "29.7% of the websites in W3Techs' sample used nginx on 18 November 2026"
    correct: true
  - "Most developers prefer nginx"
explain: "Source, measure and date. The first two lack all three, and the last has no survey behind it."
```

```quiz
id: un-tokens
question: "nginx has `server_tokens off;`. What does a survey see?"
options:
  - "No Server header at all"
  - text: "`Server: nginx`, without the version, so the site is still counted as nginx"
    correct: true
  - "The back end's Server header"
  - "`Server: unknown`"
explain: "Changing the text is NGINX Plus's server_tokens with a string; open source has proxy_pass_header Server or the headers-more module."
```

```task
id: un-survey
title: Survey the node
goal: |
  app1 runs on 127.0.0.1:8081 (the setup started it). Set up three front ends and record what a survey would see:

  - **nginx** on port 80 sends `Server: nginx`, with no version (put `server_tokens off;` in `/etc/nginx/conf.d/tokens.conf`);
  - **HAProxy** on port 8280 passes every request to app1 (configuration in `~/lab/hap/front.cfg`);
  - **Caddy** on port 8380 answers `caddy here` itself (configuration in `~/lab/Caddyfile`).

  Then write `/home/learner/lab/survey.txt` with one line per port, the port and the `Server` header that port sends, for 80, 8280 and 8380, for example `80 nginx`.
hints:
  - "A file in `conf.d` is included inside `http`, so one line, `server_tokens off;`, is a whole file. Then `sudo nginx -t && sudo nginx -s reload`."
  - "HAProxy: a `defaults` section with `mode http` and the three timeouts, a frontend that binds `:8280`, and a backend with `server app1 127.0.0.1:8081`."
  - "Caddy: `:8380 { respond \"caddy here\" }`, each part on its own line."
  - "One port's header: `curl -sS -m 10 -o /dev/null -D - http://localhost:8280/ | tr -d '\\r' | sed -n 's/^[Ss]erver: //p'`. A `for p in 80 8280 8380; do ...; done > ~/lab/survey.txt` writes the file."
setup: |
  nlab backends 1 > /dev/null
  mkdir -p /home/learner/lab/hap
checks:
  - name: nginx sends its name without the version
    run: |
      curl -sS -m 10 -o /dev/null -D - http://localhost/ 2>&1 | tr -d '\r' | sed -n 's/^[Ss]erver: //p'
    expect: nginx
    within: 30
  - name: HAProxy on 8280 passes app1's answer and its Server header
    run: |
      h=$(curl -sS -m 10 -o /dev/null -D - http://localhost:8280/ 2>&1 | tr -d '\r')
      echo "$(printf '%s\n' "$h" | sed -n 's/^[Ss]erver: //p') $(printf '%s\n' "$h" | sed -n 's/^[Xx]-[Aa]pp: //p')"
    expect: labapp app1
    within: 30
  - name: Caddy on 8380 answers itself
    run: |
      h=$(curl -sS -m 10 -D - http://localhost:8380/ 2>&1 | tr -d '\r')
      echo "$(printf '%s\n' "$h" | sed -n 's/^[Ss]erver: //p') / $(printf '%s\n' "$h" | tail -n 1)"
    expect: Caddy / caddy here
    within: 30
  - name: survey.txt matches what each port sends
    run: |
      f=/home/learner/lab/survey.txt
      if [ ! -f $f ]; then echo "no $f"; else
        out=""
        for p in 80 8280 8380; do
          live=$(curl -sS -m 10 -o /dev/null -D - http://localhost:$p/ 2>/dev/null | tr -d '\r' | sed -n 's/^[Ss]erver: //p')
          saved=$(awk -v p=$p '$1 == p {sub(/^[^ ]+ +/, ""); print; exit}' $f)
          if [ -n "$live" ] && [ "$live" = "$saved" ]; then out="$out $p:ok"; else out="$out $p:saved=[$saved],live=[$live]"; fi
        done
        echo $out
      fi
    expect: 80:ok 8280:ok 8380:ok
solution: |
  echo 'server_tokens off;' | sudo tee /etc/nginx/conf.d/tokens.conf > /dev/null
  sudo nginx -t && sudo nginx -s reload
  mkdir -p ~/lab/hap
  tee ~/lab/hap/front.cfg > /dev/null <<'EOF'
  defaults
      mode http
      timeout connect 5s
      timeout client 30s
      timeout server 30s

  frontend web
      bind :8280
      default_backend be_app

  backend be_app
      server app1 127.0.0.1:8081
  EOF
  nlab start haproxy ~/lab/hap/front.cfg
  tee ~/lab/Caddyfile > /dev/null <<'EOF'
  :8380 {
      respond "caddy here"
  }
  EOF
  nlab start caddy ~/lab/Caddyfile
  i=0; until [ "$(curl -sS -m 10 -o /dev/null -D - http://localhost/ | tr -d '\r' | sed -n 's/^[Ss]erver: //p')" = nginx ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  for p in 80 8280 8380; do echo "$p $(curl -sS -m 10 -o /dev/null -D - http://localhost:$p/ | tr -d '\r' | sed -n 's/^[Ss]erver: //p')"; done > ~/lab/survey.txt
  cat ~/lab/survey.txt
```
