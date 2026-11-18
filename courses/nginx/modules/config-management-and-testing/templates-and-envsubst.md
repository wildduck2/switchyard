---
id: templates-and-envsubst
title: "Templates with envsubst and Jinja2"
summary: "When the text differs per site or per environment, a template renders it before nginx reads it. Render a site with envsubst, watch a bare envsubst empty nginx's own $host and $request_uri and see which of the two broken lines nginx -t lets through, fix it with an explicit variable list and guard against unset values, see how the official Docker image renders /etc/nginx/templates at start, then generate several sites from data with Jinja2, loops, conditions and StrictUndefined, and know where Ansible, Chef, Puppet and Salt fit."
minutes: 40
objectives:
  - "Render a configuration with envsubst, and list the variables a template references with `-v`"
  - "Show what a bare envsubst does to `$host` and `$request_uri`, and which result `nginx -t` catches"
  - "Render with an explicit variable list, and stop a render when a value is not set"
  - "Explain how the official Docker image renders `/etc/nginx/templates`, and why `$host` survives there"
  - "Generate sites from JSON with Jinja2, a loop, a condition and `StrictUndefined`, and name the tools that do the same"
sources:
  - title: "GNU gettext manual: Invoking the envsubst program"
    url: https://www.gnu.org/software/gettext/manual/html_node/envsubst-Invocation.html
  - title: "docker-nginx: entrypoint/20-envsubst-on-templates.sh"
    url: https://github.com/nginx/docker-nginx/blob/master/entrypoint/20-envsubst-on-templates.sh
  - title: "nginx on Docker Hub (Using environment variables in nginx configuration)"
    url: https://hub.docker.com/_/nginx
  - title: "Jinja: Template Designer Documentation"
    url: https://jinja.palletsprojects.com/en/stable/templates/
  - title: "Jinja: API (Environment, StrictUndefined)"
    url: https://jinja.palletsprojects.com/en/stable/api/
  - title: "Ansible: ansible.builtin.template"
    url: https://docs.ansible.com/ansible/latest/collections/ansible/builtin/template_module.html
---

## Text that differs

The last lesson ended on a rule: nginx has no configuration-time variables, so text that repeats comes from `include` and text that differs comes from a **template**, a file with placeholders that a tool fills in to produce plain configuration. What differs is usually small: a server name, a back end's address, a port, a certificate path, the name of the environment. The tools range from one that only substitutes values, envsubst, to template languages with loops and conditions, Jinja2 here.

Wherever the rendering happens, nginx only ever sees the result, so the result is what gets tested: render, then `nginx -t`, then reload, never the template itself.

## envsubst

`envsubst` comes with GNU gettext, in Ubuntu's `gettext-base` package:

```console runnable
$ command -v envsubst; envsubst --version | head -n 1
/usr/bin/envsubst
envsubst (GNU gettext-runtime) 0.25
```
<!-- capture: the path and the version line of the node's envsubst -->

Its manual describes all of it: "standard input is copied to standard output, with references to environment variables of the form $VARIABLE or ${VARIABLE} being replaced with the corresponding values." It does nothing else: "Other kinds of substitutions done by a shell, such as ${variable-default} or $(command-list) or `command-list`, are not performed by the envsubst program, due to security reasons." A template can therefore never run a command.

```console runnable
$ printf 'server_name ${SITE};\n' | SITE=www.example.test envsubst
server_name www.example.test;
```

- **`printf '...'`** in single quotes keeps the shell from expanding `${SITE}` itself; envsubst must see it.
- **`SITE=www.example.test envsubst`**: an assignment in front of a command puts the variable in that command's environment only. Nothing is exported, and the next command does not see it.

## The classic mistake

A real template holds two kinds of dollar signs: the template's placeholders and nginx's own variables. A site with a back end and a redirect from the bare name:

```sh runnable
nlab backends 3
mkdir -p ~/lab
tee ~/lab/www.conf.template > /dev/null <<'EOF'
# www.conf.template: placeholders are upper case, nginx's variables lower case
upstream www_backend {
    server ${BACKEND};
}

server {
    listen 80;
    server_name ${SITE};

    location / {
        proxy_pass http://www_backend;
        proxy_set_header Host $host;
    }
}

server {
    listen 80;
    server_name ${OLD_SITE};
    return 301 http://${SITE}$request_uri;
}
EOF
```

- **`${BACKEND}`, `${SITE}`, `${OLD_SITE}`**: the placeholders, upper case by convention.
- **`$host`** and **`$request_uri`**: nginx's variables, lower case, to be left alone.

envsubst cannot tell the two apart. `-v` asks it which variables it sees: "the output consists of the environment variables that are referenced in shell-format, one per line". Give it the whole template as the format:

```console runnable
$ envsubst -v "$(cat ~/lab/www.conf.template)" | LC_ALL=C sort -u
BACKEND
OLD_SITE
SITE
host
request_uri
```
<!-- capture: the five names, upper case first in the C locale -->

`LC_ALL=C` makes `sort` order by byte, upper case first, whatever the node's locale.

Five, two of them nginx's. A bare `envsubst`, with no format, substitutes all of them, and a variable that is not in the environment becomes the empty string:

```console runnable
$ SITE=www.example.test OLD_SITE=example.test BACKEND=127.0.0.1:8081 envsubst < ~/lab/www.conf.template > ~/lab/www.conf; grep -n 'Host\|return' ~/lab/www.conf
12:        proxy_set_header Host ;
19:    return 301 http://www.example.test;
```
<!-- capture: the two damaged lines and their numbers -->

Both lines are wrong, and only one of them fails a test:

```console runnable
$ sudo cp ~/lab/www.conf /etc/nginx/conf.d/www.conf; sudo nginx -t 2>&1 | head -n 1; sudo rm /etc/nginx/conf.d/www.conf
nginx: [emerg] invalid number of arguments in "proxy_set_header" directive in /etc/nginx/conf.d/www.conf:12
```
<!-- capture: the invalid number of arguments error at line 12 -->

- **`proxy_set_header Host ;`** has one argument where two are needed, so `nginx -t` refuses it.
- **`return 301 http://www.example.test;`** is perfectly valid. Without the proxy line, this template would have passed the test and shipped a redirect that sends every old link, `http://example.test/docs/install?v=2` included, to the new site's home page. Nothing would have failed except the users' bookmarks.

The fix is the **shell-format** argument: "If a shell-format is given, only those environment variables that are referenced in shell-format are substituted". List the placeholders, in single quotes so the shell passes them through:

```console runnable
$ SITE=www.example.test OLD_SITE=example.test BACKEND=127.0.0.1:8081 envsubst '${SITE} ${OLD_SITE} ${BACKEND}' < ~/lab/www.conf.template > ~/lab/www.conf; grep -n -E '^ +server |server_name|Host|return' ~/lab/www.conf
3:    server 127.0.0.1:8081;
8:    server_name www.example.test;
12:        proxy_set_header Host $host;
18:    server_name example.test;
19:    return 301 http://www.example.test$request_uri;
```
<!-- capture: the five rendered lines -->

The placeholders were filled and `$host` and `$request_uri` survived. Put it in place and check both servers:

```console runnable
$ sudo cp ~/lab/www.conf /etc/nginx/conf.d/www.conf; sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 http://www.example.test/ 2>/dev/null | grep -q app1 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://www.example.test/ | jq -c '{app, host: .headers.Host}'; curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' 'http://example.test/docs/install?v=2'
{"app":"app1","host":"www.example.test"}
301 http://www.example.test/docs/install?v=2
```
<!-- capture: app1 receiving Host www.example.test, and the redirect keeping the path and query -->

The URL is quoted because `?` is a pattern character to the shell. `.headers.Host` is the `Host` header labapp received: the client's name, passed on by `$host`.

### A value that is not set

A placeholder in the list whose variable is not set becomes empty too, with no error:

```console runnable
$ printf 'server ${BACKEND};\n' | envsubst '${BACKEND}'
server ;
```

A render script should refuse instead. The shell's `${NAME:?message}` stops a script when `NAME` is unset or empty:

```sh runnable
tee ~/lab/render-www.sh > /dev/null <<'EOF'
# render-www.sh: render the www site; every placeholder must have a value
: "${SITE:?is not set}" "${OLD_SITE:?is not set}" "${BACKEND:?is not set}"
envsubst '${SITE} ${OLD_SITE} ${BACKEND}' < "$HOME/lab/www.conf.template" > "$HOME/lab/www.conf"
if grep -n '\${[A-Z_]*}' "$HOME/lab/www.conf"; then
    echo "placeholders left unrendered"
    exit 1
fi
echo "rendered $HOME/lab/www.conf"
EOF
```

- **`: "${SITE:?is not set}" ...`**: `:` is the command that does nothing; its arguments are still expanded, and `${SITE:?is not set}` aborts the script with that message when `SITE` is missing or empty.
- **The `grep`** looks for an upper-case `${NAME}` left in the output, a placeholder someone added to the template but not to the list. It prints the line and the script fails. nginx's own `${name}` form, lower case, is not matched.

```console runnable
$ SITE=www.example.test OLD_SITE=example.test sh ~/lab/render-www.sh; echo "exit $?"
/home/learner/lab/render-www.sh: 2: BACKEND: is not set
exit 2

$ SITE=www.example.test OLD_SITE=example.test BACKEND=127.0.0.1:8081 sh ~/lab/render-www.sh; echo "exit $?"
rendered /home/learner/lab/www.conf
exit 0
```
<!-- capture: dash's message for the unset variable with the script's name and line, and exit 2 -->

`sh` runs the script with dash, which names the script and the line, and exits with status 2.

## Where the rendering happens

There are two places to render, and they fail differently.

- **Before deploying**, on a build machine or in CI: the rendered files are what gets tested, reviewed and copied to the server. A missing value fails the build, and the server never sees a template.
- **On the server as it starts**: the template and the values travel separately and meet at start-up. This is how containers are configured, because the same image runs in every environment with different variables. A missing value fails at start, in production.

The official nginx Docker image does the second. Its entrypoint runs [`20-envsubst-on-templates.sh`](https://github.com/nginx/docker-nginx/blob/master/entrypoint/20-envsubst-on-templates.sh) before nginx starts; the parts that matter:

```sh
local template_dir="${NGINX_ENVSUBST_TEMPLATE_DIR:-/etc/nginx/templates}"
local suffix="${NGINX_ENVSUBST_TEMPLATE_SUFFIX:-.template}"
local output_dir="${NGINX_ENVSUBST_OUTPUT_DIR:-/etc/nginx/conf.d}"
local filter="${NGINX_ENVSUBST_FILTER:-}"
...
defined_envs=$(printf '${%s} ' $(awk -v filter="$filter" 'END { for (name in ENVIRON) { print ( name ~ filter ) ? name : "" } }' < /dev/null))
...
envsubst "$defined_envs" < "$template" > "$output_path"
```

- Every file under **`/etc/nginx/templates`** ending in **`.template`** is rendered into **`/etc/nginx/conf.d`** with the suffix removed: `templates/site.conf.template` becomes `conf.d/site.conf`.
- **`defined_envs`** is the shell-format: `${NAME}` for every variable that is **defined** in the container's environment, as `awk` sees it in `ENVIRON`. So the image does pass an explicit list, built from the environment. `$host` survives because no environment variable is called `host`; a placeholder whose variable was never set stays in the file as the literal `${NAME}`. In most directives nginx then fails the test, reading it as an unknown variable of its own or an invalid value, which stops the start instead of running with an empty value; in a few, such as `server_name`, it is accepted as plain text.
- **`NGINX_ENVSUBST_FILTER`**, a regular expression, narrows the list to matching names, for example `^APP_`.
- Files ending in `.stream-template` go to `/etc/nginx/stream-conf.d`, and the script adds a `stream` block to `nginx.conf` to include them.

[[nginx-in-containers]] runs the image and its templates.

## Jinja2: loops and conditions

envsubst fills in values; it cannot repeat a block or leave one out. Ten sites from one template, a list of back ends of different lengths, a setting only some sites have: that needs a template language. **Jinja2** is the common one in Python tools, Ansible's included, and the node has it in the lab's Python environment:

```console runnable
$ /opt/nlab/venv/bin/python3 -c 'import jinja2; print(jinja2.__version__)'
3.1.6
```

Jinja's syntax has three delimiters, none of which nginx uses: `{{ ... }}` prints an expression, `{% ... %}` is a statement such as `for` or `if`, and `{# ... #}` is a comment. nginx's `$host` and its `{` and `}` pass through untouched. The data, a template and a small renderer:

```sh runnable
tee ~/lab/sites.json > /dev/null <<'EOF'
{
  "sites": [
    {"name": "shop.example.test", "backends": ["127.0.0.1:8081", "127.0.0.1:8082"]},
    {"name": "static.example.test", "backends": ["127.0.0.1:8083"], "timeout": "5s"}
  ]
}
EOF
tee ~/lab/sites.conf.j2 > /dev/null <<'EOF'
{# sites.conf.j2: one upstream group and one server per site in sites.json #}
{% for site in sites %}
upstream {{ site.name | replace(".", "_") }} {
{% for backend in site.backends %}
    server {{ backend }};
{% endfor %}
}

server {
    listen 80;
    server_name {{ site.name }};

    location / {
        proxy_pass http://{{ site.name | replace(".", "_") }};
        proxy_set_header Host $host;
{% if site.timeout is defined %}
        proxy_read_timeout {{ site.timeout }};
{% endif %}
    }
}

{% endfor %}
EOF
tee ~/lab/render.py > /dev/null <<'EOF'
# render.py: render TEMPLATE with the data in DATA.json, to standard output
import json
import os
import sys

import jinja2

template_path, data_path = sys.argv[1], sys.argv[2]
env = jinja2.Environment(
    loader=jinja2.FileSystemLoader(os.path.dirname(os.path.abspath(template_path))),
    undefined=jinja2.StrictUndefined,
    trim_blocks=True,
    lstrip_blocks=True,
    keep_trailing_newline=True,
)
with open(data_path) as f:
    data = json.load(f)
sys.stdout.write(env.get_template(os.path.basename(template_path)).render(**data))
EOF
```

The template:

- **`{% for site in sites %}` ... `{% endfor %}`** repeats everything between them once per entry of the `sites` list.
- **`{{ site.name | replace(".", "_") }}`** prints the name through a **filter**, so `shop.example.test` gives the upstream name `shop_example_test`.
- **The inner loop** writes one `server` line per back end, as many as the data has.
- **`{% if site.timeout is defined %}`** writes `proxy_read_timeout` only for a site that has a `timeout`; `defined` is a Jinja **test**.

The renderer:

- **`FileSystemLoader(...)`** finds templates in the template's directory.
- **`undefined=jinja2.StrictUndefined`**: Jinja's default renders an undefined value as the empty string, which is envsubst's mistake again. `StrictUndefined` is "an undefined that barks on print and iteration": a typo or a missing field stops the render.
- **`trim_blocks=True`** removes "the first newline after a block", and **`lstrip_blocks=True`** strips spaces before one, so `{% %}` lines leave no blank lines behind. **`keep_trailing_newline=True`** keeps the file's last newline.
- **`render(**data)`** makes each top-level key of the JSON, here `sites`, a template variable.

```console runnable
$ /opt/nlab/venv/bin/python3 ~/lab/render.py ~/lab/sites.conf.j2 ~/lab/sites.json > ~/lab/sites.conf; cat ~/lab/sites.conf
upstream shop_example_test {
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}

server {
    listen 80;
    server_name shop.example.test;

    location / {
        proxy_pass http://shop_example_test;
        proxy_set_header Host $host;
    }
}

upstream static_example_test {
    server 127.0.0.1:8083;
}

server {
    listen 80;
    server_name static.example.test;

    location / {
        proxy_pass http://static_example_test;
        proxy_set_header Host $host;
        proxy_read_timeout 5s;
    }
}

```
<!-- capture: the rendered file, with no blank lines left by the tags -->

```console runnable
$ sudo cp ~/lab/sites.conf /etc/nginx/conf.d/sites.conf; sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 http://static.example.test/ 2>/dev/null | grep -q app3 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://shop.example.test/ | jq -r .app; curl -sS -m 10 http://static.example.test/ | jq -r .app
app1
app3
```
<!-- capture: app1 or app2 for the shop, app3 for static -->

The shop's answer comes from app1 or app2, whichever its group picks; static's always from app3, its only back end.

Now a mistake in the data: a site without `backends`.

```console runnable
$ jq '.sites[1] |= del(.backends)' ~/lab/sites.json > ~/lab/broken.json; /opt/nlab/venv/bin/python3 ~/lab/render.py ~/lab/sites.conf.j2 ~/lab/broken.json > /dev/null 2> ~/lab/render.err; echo "exit $?"; tail -n 1 ~/lab/render.err
exit 1
jinja2.exceptions.UndefinedError: 'dict object' has no attribute 'backends'
```
<!-- capture: exit 1 and the last line of the traceback -->

The render failed and said why. With Jinja's default `Undefined`, the inner loop would have run zero times and written `upstream static_example_test {` and `}` with nothing inside, which `nginx -t` rejects with "no servers are inside upstream", one step later and further from the cause.

### The configuration management tools

**Ansible**'s [`template`](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/template_module.html) module renders a Jinja2 template from the control machine onto the server. Its `validate` option is "the validation command to run before copying the updated file into the final destination", given the temporary file as `%s`. For nginx that works for a complete `nginx.conf`, `validate: nginx -t -c %s`; a `conf.d` fragment cannot be tested alone, so playbooks render it, run `nginx -t` on the whole configuration, and reload from a handler only when the test passes. **Chef**, **Puppet** and **Salt** have template resources of their own and the same shape: data per host, a template, a rendered file, a test, a reload. All of them turn hand edits on the server into drift that the next run overwrites, which the fifth lesson takes up.

```mistakes
- **Running `envsubst` without a variable list on an nginx template.** Every `$host`, `$uri` and `$remote_addr` becomes empty; some lines then fail `nginx -t`, others pass and ship.
- **Writing the list in double quotes.** The shell expands `"${SITE}"` before envsubst sees it; use single quotes.
- **Trusting envsubst to notice a missing value.** It writes an empty string; check with `${NAME:?}` in the render script.
- **Testing the template instead of its output.** nginx reads the rendered file; render, then test.
- **Leaving Jinja's default `Undefined`.** A typo renders as nothing; use `StrictUndefined`.
- **Exporting values in an interactive shell to render.** They leak into every later command; put the assignments in front of the command or in the render script.
```

## Practice

```quiz
id: tpl-bare
question: "A template contains `return 301 https://$host$request_uri;` and `server_name ${SITE};`. It is rendered with `SITE=shop.example.test envsubst < t > out`. What does the return line become?"
options:
  - text: "`return 301 https://;`, which `nginx -t` accepts"
    correct: true
  - text: "Unchanged: envsubst only replaces upper-case names"
    why: "It replaces every `$name` it finds, upper or lower case."
  - text: "`return 301 https://$host$request_uri;`, because `host` is not set"
    why: "An unset variable becomes the empty string, not the original text."
  - text: "`return 301 https://;`, which `nginx -t` rejects"
    why: "Two arguments, a code and a text: the line is valid."
explain: "Without a shell-format argument, envsubst substitutes every variable it finds, set or not."
```

```quiz
id: tpl-list
question: "Which command renders only `SITE` and `BACKEND` and leaves nginx's variables alone?"
options:
  - text: "`envsubst '${SITE} ${BACKEND}' < t > out`"
    correct: true
  - text: "`envsubst \"${SITE} ${BACKEND}\" < t > out`"
    why: "In double quotes the shell expands them first, so envsubst gets the values, not the names."
  - text: "`envsubst -v SITE BACKEND < t > out`"
    why: "`-v` only prints the variables a format references."
  - text: "`envsubst --only=SITE,BACKEND < t > out`"
    why: "There is no such option."
explain: "\"If a shell-format is given, only those environment variables that are referenced in shell-format are substituted.\""
```

```quiz
id: tpl-unset
question: "A render script runs `envsubst '${BACKEND}'` and `BACKEND` is not set. What lands in `server ${BACKEND};`?"
options:
  - text: "`server ;`, with no error from envsubst"
    correct: true
  - text: "`server ${BACKEND};`, unchanged"
    why: "Only names outside the list are left; listed ones are substituted, empty or not."
  - text: "envsubst stops with an error"
  - text: "`server localhost;`"
explain: "Guard with `: \"${BACKEND:?is not set}\"` before rendering."
```

```quiz
id: tpl-docker
question: "In the official nginx image, a template in `/etc/nginx/templates/site.conf.template` uses `${APP_HOST}` and `$host`. `APP_HOST` is set and nothing named `host` is. What is written, and where?"
options:
  - text: "`/etc/nginx/conf.d/site.conf`, with `APP_HOST`'s value and `$host` unchanged"
    correct: true
  - text: "`/etc/nginx/conf.d/site.conf.template`, with both replaced"
  - text: "`/etc/nginx/templates/site.conf`, with `$host` emptied"
  - text: "Nothing: templates need `NGINX_ENVSUBST_FILTER`"
    why: "The filter is optional and narrows the list."
explain: "The entrypoint passes `${NAME}` for every defined environment variable as the shell-format and drops the `.template` suffix."
```

```quiz
id: tpl-strict
question: "What does `StrictUndefined` change when a site in the data has no `backends` and the template loops over `site.backends`?"
options:
  - text: "The render stops with `UndefinedError`, instead of writing an empty upstream"
    correct: true
  - text: "The loop is skipped silently"
    why: "That is the default `Undefined`."
  - text: "Jinja inserts a default back end"
  - text: "Nothing: StrictUndefined only affects `{{ }}` output"
    why: "It also raises on iteration and tests other than `defined`."
explain: "Failing at render time points at the data; failing at `nginx -t` points at a generated file."
```

```quiz
id: tpl-where
question: "Which are true of rendering in CI before deploying, compared with rendering at container start? Choose all that apply."
options:
  - text: "The rendered files can be tested and reviewed before any server sees them"
    correct: true
  - text: "A missing value fails the build rather than a start in production"
    correct: true
  - text: "One image can serve every environment without rebuilding"
    why: "That is the advantage of rendering at start."
  - text: "nginx can read templates directly"
    why: "nginx never reads templates; something renders them first."
explain: "Both are common; the difference is when a mistake shows up."
```

```task
id: render-api-task
title: Render the api site and keep nginx's variables
goal: |
  The setup wrote `~/lab/api.conf.template` and started three back ends. Read the template: its placeholders are `${API_NAME}`, `${API_BACKEND}` and `${ENV_NAME}`, and it also uses nginx's own `$host` and `$proxy_add_x_forwarded_for`.

  Render it with envsubst into `/etc/nginx/conf.d/api.conf` with `API_NAME=api.example.test`, `API_BACKEND=127.0.0.1:8082` and `ENV_NAME=staging`, keeping nginx's variables. Test and reload.
hints:
  - "`envsubst -v \"$(cat ~/lab/api.conf.template)\" | sort -u` lists every name envsubst would touch."
  - "Pass the three placeholders as the shell-format, in single quotes: `envsubst '${API_NAME} ${API_BACKEND} ${ENV_NAME}'`."
  - "Put the assignments in front of the command, and write the output with `sudo tee /etc/nginx/conf.d/api.conf > /dev/null`."
setup: |
  nlab backends 3 > /dev/null
  mkdir -p ~/lab
  cat > ~/lab/api.conf.template <<'EOF'
  # api.conf.template: placeholders are upper case, nginx's variables lower case
  upstream api_backend {
      server ${API_BACKEND};
  }

  server {
      listen 80;
      server_name ${API_NAME};

      add_header X-Env ${ENV_NAME};

      location / {
          proxy_pass http://api_backend;
          proxy_set_header Host $host;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
      }

      location = /v1 {
          return 301 http://$host/v1/;
      }
  }
  EOF
  sudo rm -f /etc/nginx/conf.d/api.conf
  sudo nginx -s reload
checks:
  - name: api.example.test reaches app2
    run: curl -sS -m 10 http://api.example.test/ 2>&1 | jq -r '.app' 2>&1
    expect: "app2"
    within: 30
  - name: responses carry X-Env staging
    run: curl -sS -m 10 -o /dev/null -w '%header{x-env}\n' http://api.example.test/ 2>&1
    expect: "staging"
    within: 30
  - name: the back end receives the client's Host
    run: curl -sS -m 10 http://api.example.test/ 2>&1 | jq -r '.headers | with_entries(.key |= ascii_downcase) | .host' 2>&1
    expect: "api.example.test"
    within: 30
  - name: the back end receives X-Forwarded-For
    run: curl -sS -m 10 http://api.example.test/ 2>&1 | jq -r '.headers | with_entries(.key |= ascii_downcase) | .["x-forwarded-for"] // "none"' 2>&1
    expect: "127.0.0.1"
    within: 30
  - name: /v1 redirects to the same host
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' http://api.example.test/v1 2>&1
    expect: "301 http://api.example.test/v1/"
    within: 30
  - name: the rendered file has no placeholders and keeps $host
    run: |
      f=/etc/nginx/conf.d/api.conf
      [ -f "$f" ] || { echo "no $f"; exit 0; }
      printf '%s placeholders, ' "$(grep -c '\${' "$f")"
      if grep -q '\$host' "$f"; then echo "host kept"; else echo "no host"; fi
    expect: "0 placeholders, host kept"
solution: |
  API_NAME=api.example.test API_BACKEND=127.0.0.1:8082 ENV_NAME=staging envsubst '${API_NAME} ${API_BACKEND} ${ENV_NAME}' < ~/lab/api.conf.template | sudo tee /etc/nginx/conf.d/api.conf > /dev/null
  sudo nginx -t && sudo nginx -s reload
```
