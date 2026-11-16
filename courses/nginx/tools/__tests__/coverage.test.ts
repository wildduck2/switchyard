import { afterEach, beforeEach, describe, expect, it } from "bun:test"
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { check, directives, lint, pages } from "../coverage"

// a course of one module in a scratch dir, never the real one
const COVERAGE = `# What of nginx this course covers

Every page and every directive goes to a module.

## Docs pages

The pages, from the docs index.

| Page | Owner |
| --- | --- |
| \`http/ngx_http_proxy_module.html\` | \`basics\` |
| \`http/ngx_http_api_module.html\` | \`basics\` (Plus only: named, not run) |
| \`index.html\` | \`basics/reading\` |
| \`njs/index.html\` | \`basics/reading\` |
| \`windows.html\` | \`other\` (out of scope: Windows only; named, not run) |

## Directives

The directives, from the index.

| Directive | Owner |
| --- | --- |
| \`proxy_pass (ngx_http_proxy_module)\` | \`basics\` |
| \`proxy_pass (ngx_stream_proxy_module)\` | \`basics/writing\` |
| \`proxy_cache\` | \`basics/reading\` |
| \`health_check\` | \`basics\` (Plus only: named, not run) |

## Products

| Product | Modules that name it |
| --- | --- |
| HAProxy | \`basics\` |

The end.
`

let root: string
const mod = () => join(root, "modules", "basics")
const md = () => readFileSync(join(root, "coverage.md"), "utf8")
const list = (name: string, body: string) => {
  const f = join(root, name)
  writeFileSync(f, body)
  return f
}
// the body starts on line 4, after three lines of frontmatter
function lesson(body: string, name = "reading") {
  writeFileSync(join(mod(), `${name}.md`), `---\nid: ${name}\n---\n${body}\n`)
}
const block = (s: string, indent: string) =>
  s
    .split("\n")
    .map((l) => (l ? indent + l : l))
    .join("\n")
type T = { setup?: string; solution?: string; checks?: string[] }
const fields = (t: T, i: string) =>
  [
    `${i}title: T`,
    `${i}goal: g`,
    ...(t.setup ? [`${i}setup: |`, block(t.setup, `${i}  `)] : []),
    `${i}checks:`,
    ...(t.checks ?? ["curl -sS -m 5 http://localhost/"]).flatMap((c, n) => [
      `${i}  - name: c${n}`,
      `${i}    run: |`,
      block(c, `${i}      `),
      `${i}    expect: x`,
    ]),
    ...(t.solution ? [`${i}solution: |`, block(t.solution, `${i}  `)] : []),
  ].join("\n")
const task = (t: T) => `\`\`\`task\nid: t\n${fields(t, "")}\n\`\`\``
function exam(t: T, setup?: string) {
  const practical = ["practical:", ...(setup ? ["  setup: |", block(setup, "    ")] : []), "  tasks:", "    - id: p", fields(t, "      ")]
  writeFileSync(join(mod(), "exam.yaml"), `${["id: basics-exam", "title: Exam", "questions: []", ...practical].join("\n")}\n`)
}

beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), "nginx-coverage-"))
  mkdirSync(join(mod(), "shared"), { recursive: true })
  writeFileSync(join(root, "coverage.md"), COVERAGE)
})
afterEach(() => rmSync(root, { recursive: true, force: true }))

describe("pages", () => {
  it("adds a row for a page with none, refuses it, and keeps the other tables and the text around them", () => {
    expect(pages(root, list("pages.txt", "http/ngx_http_proxy_module.html\nhttp/websocket.html\nindex.html\n"))).toEqual(["http/websocket.html"])
    expect(md()).toContain("| `http/websocket.html` |  |")
    expect(md()).toContain("## Docs pages\n\nThe pages, from the docs index.\n\n| Page | Owner |\n| --- | --- |\n| `http/ngx_http_api_module.html` |")
    expect(md()).toContain("| `proxy_cache` | `basics/reading` |")
    expect(md()).toContain("| HAProxy | `basics` |")
    expect(md()).toContain("The end.")
  })
  it("passes when every page has an owner, with or without a note, and leaves the file as it was", () => {
    const sorted = COVERAGE.replace(
      /\| `http\/ngx_http_proxy_module.html` .*\n(\| `http\/ngx_http_api_module.html` .*\n)/,
      (_, api: string) => `${api}| \`http/ngx_http_proxy_module.html\` | \`basics\` |\n`,
    )
    writeFileSync(join(root, "coverage.md"), sorted)
    const all = "http/ngx_http_proxy_module.html\nhttp/ngx_http_api_module.html\nindex.html\nnjs/index.html\nwindows.html\n"
    expect(pages(root, list("pages.txt", all))).toEqual([])
    expect(md()).toBe(sorted)
  })
  it("refuses an owner that names no module, a reason alone included", () => {
    const reasonOnly = COVERAGE.replace("`other` (out of scope: Windows only; named, not run)", "out of scope: Windows only")
    writeFileSync(join(root, "coverage.md"), reasonOnly.replace("`basics/reading` |\n| `njs", "basics |\n| `njs"))
    expect(pages(root, list("pages.txt", "index.html\nwindows.html\n"))).toEqual(["index.html", "windows.html"])
  })
  it("covers every page under a prefix row with that one row", () => {
    writeFileSync(join(root, "coverage.md"), COVERAGE.replace("| `njs/index.html` |", "| `njs/*` | `basics` |\n| `njs/index.html` |"))
    expect(pages(root, list("pages.txt", "index.html\nnjs/reference.html\n"))).toEqual([])
    expect(md()).not.toContain("njs/reference.html")
  })
})

describe("directives", () => {
  it("adds a row for each directive with none, a name several modules share as name (module), and refuses them", () => {
    expect(directives(root, list("directives.txt", "proxy_pass (ngx_http_proxy_module)\nproxy_pass (ngx_mail_proxy_module)\nalias\n"))).toEqual([
      "proxy_pass (ngx_mail_proxy_module)",
      "alias",
    ])
    const rows = [
      "| Directive | Owner |",
      "| --- | --- |",
      "| `alias` |  |",
      "| `health_check` | `basics` (Plus only: named, not run) |",
      "| `proxy_cache` | `basics/reading` |",
      "| `proxy_pass (ngx_http_proxy_module)` | `basics` |",
      "| `proxy_pass (ngx_mail_proxy_module)` |  |",
    ]
    expect(md()).toContain(rows.join("\n"))
    expect(md()).toContain("| `index.html` | `basics/reading` |")
  })
  it("makes the table when coverage.md has none", () => {
    writeFileSync(join(root, "coverage.md"), "# Coverage\n")
    expect(directives(root, list("directives.txt", "alias\n"))).toEqual(["alias"])
    expect(md()).toContain("## Directives\n\n| Directive | Owner |\n| --- | --- |\n| `alias` |  |")
  })
})

describe("check", () => {
  it("names the pages and directives a module's lessons never mention, with each row's owner", () => {
    lesson("Read https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass and set `proxy_pass http://app;`.")
    expect(check(root, "basics")).toEqual([
      "http/ngx_http_api_module.html (basics)",
      "index.html (basics/reading)",
      "njs/index.html (basics/reading)",
      "proxy_pass (ngx_stream_proxy_module) (basics/writing)",
      "proxy_cache (basics/reading)",
      "health_check (basics)",
    ])
    lesson("See https://nginx.org/en/docs/ and https://nginx.org/en/docs/njs/ first. `proxy_cache` names a zone.")
    lesson("Plus has https://nginx.org/en/docs/http/ngx_http_api_module.html and `health_check`; `location / { proxy_pass x; }`.", "writing")
    expect(check(root, "basics")).toEqual(["http/ngx_http_proxy_module.html (basics)"])
  })
  it("does not count a longer path, a URL with no scheme, a longer name, a variable, or a name outside a code span", () => {
    lesson(
      "https://nginx.org/en/docs/http/ngx_http_proxy_module.html.bak, nginx.org/en/docs/http/ngx_http_api_module.html, " +
        "https://nginx.org/en/docs/http/ and https://nginx.org/en/docs/njs/reference.html; " +
        "`proxy_cache_path`, `$proxy_cache`, proxy_cache, `listen 80 proxy_pass`",
    )
    expect(check(root, "basics")).toHaveLength(8)
  })
  it("counts a code span in a quiz, never one in an nginx or console block", () => {
    lesson("```nginx\nproxy_cache one;\n```\n\n```console\n$ echo `proxy_cache`\n```")
    expect(check(root, "basics")).toContain("proxy_cache (basics/reading)")
    lesson("```quiz\nid: q\nquestion: What does `proxy_cache` name?\noptions:\n  - text: a zone\n    correct: true\n  - a file\n```")
    expect(check(root, "basics")).not.toContain("proxy_cache (basics/reading)")
  })
  it("names every row of a module not written yet, out-of-scope rows included, and nothing of other modules", () => {
    expect(check(root, "basics")).toHaveLength(8)
    expect(check(root, "other")).toEqual(["windows.html (other)"])
    expect(check(root, "nobody")).toEqual([])
  })
})

describe("lint: wait loops", () => {
  it("refuses an until loop with no bound", () => {
    lesson(task({ setup: "until curl -sS -m 2 http://localhost/ | grep -q ok; do sleep 1; done" }))
    expect(lint(root, "basics")).toEqual([
      "reading.md:9: task t setup: a wait loop with no bound: until curl -sS -m 2 http://localhost/ | grep -q ok; do sleep 1; done",
    ])
  })
  it("passes a loop bounded by a counter", () => {
    lesson(task({ setup: "w=0; until curl -sS -m 2 http://localhost/ | grep -q ok || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done" }))
    expect(lint(root, "basics")).toEqual([])
    lesson(task({ setup: 'n=0\nwhile [ -e /run/nginx.pid ]; do\n  n=$((n+1)); [ "$n" -ge 30 ] && break\n  sleep 1\ndone' }))
    expect(lint(root, "basics")).toEqual([])
  })
  it("passes a loop under timeout N, on its line or in a -c string that spans lines", () => {
    lesson(
      task({
        setup: "timeout 60 sh -c 'until grep -q started log; do sleep 1; done'\ntimeout 60 sh -c '\n  until grep -q ready log; do sleep 1; done\n'",
      }),
    )
    expect(lint(root, "basics")).toEqual([])
  })
  it("passes a loop that reads its input", () => {
    lesson(
      '```sh\ntail -n 5 /var/log/nginx/access.log | while read -r line; do echo "$line"; done\n' +
        "cut -f1,2 x | while IFS=\"$(printf '\\t')\" read -r k v; do echo \"$k\"; done\n```",
    )
    expect(lint(root, "basics")).toEqual([])
  })
  it("refuses an unbounded loop inside a bounded one, and one typed at a console prompt", () => {
    lesson(task({ setup: "for f in a b; do until test -e $f; do sleep 1; done; done" }))
    expect(lint(root, "basics")).toEqual(["reading.md:9: task t setup: a wait loop with no bound: for f in a b; do until test -e $f; do sleep 1; done; done"])
    lesson("```console runnable\n$ while pgrep -x nginx >/dev/null; do sleep 1; done; echo stopped\nstopped\n```")
    expect(lint(root, "basics")).toHaveLength(1)
  })
  it("does not read a loop in other languages as a shell loop", () => {
    lesson("```sh\ncat > a.py <<'EOF'\nwhile True:\n    print(\"done\")\nEOF\ncat > a.js <<'EOF'\ndo { i++; } while (i < n);\nEOF\n```")
    expect(lint(root, "basics")).toEqual([])
  })
})

describe("lint: checks that sleep", () => {
  it("refuses a fixed sleep in a check and passes one inside a polling loop", () => {
    lesson(task({ checks: ["sleep 2\ncurl -sS -m 5 http://localhost/"] }))
    expect(lint(root, "basics")).toEqual(["reading.md:11: task t check 1: a check sleeps a fixed time instead of polling: sleep 2"])
    lesson(task({ checks: ["i=0; while [ $i -lt 50 ]; do curl -sS -m 2 http://localhost/ | grep -q ok && break; i=$((i+1)); sleep 0.2; done"] }))
    expect(lint(root, "basics")).toEqual([])
  })
  it("leaves a sleep in a setup alone", () => {
    lesson(task({ setup: "sleep 2" }))
    expect(lint(root, "basics")).toEqual([])
  })
})

describe("lint: curl", () => {
  it("refuses a curl with no -m in a setup, a check and a solution, at their lines", () => {
    lesson(
      task({
        setup: "curl -sS http://localhost/ > /dev/null",
        checks: ["curl -sS -o /dev/null -w '%{http_code}' http://localhost/"],
        solution: "sudo nginx -s reload\ncurl -i http://example.test/",
      }),
    )
    expect(lint(root, "basics")).toEqual([
      "reading.md:9: task t setup: a curl with no -m or --max-time: curl -sS http://localhost/ > /dev/null",
      "reading.md:13: task t check 1: a curl with no -m or --max-time: curl -sS -o /dev/null -w '%{http_code}' http://localhost/",
      "reading.md:17: task t solution: a curl with no -m or --max-time: curl -i http://example.test/",
    ])
  })
  it("passes -m in every spelling, --help, and the name where it is not run", () => {
    lesson(
      task({
        checks: [
          "curl -sS -m 5 http://localhost/",
          "curl -sSm 5 http://localhost/ | grep -c ok",
          'x=$(curl -m10 -s http://localhost/); echo "$x"',
          "curl --max-time 5 -s http://localhost/\ncurl --max-time=5 -s http://localhost/",
          "command -v curl\ncurl --help >/dev/null\necho curl is installed",
        ],
      }),
    )
    expect(lint(root, "basics")).toEqual([])
  })
  it("leaves a curl in a console block to the capture", () => {
    lesson("```console runnable\n$ curl -i http://localhost/\nHTTP/1.1 200 OK\n```")
    expect(lint(root, "basics")).toEqual([])
  })
})

describe("lint: pkill and pgrep in setups and checks", () => {
  it("refuses a -f pattern its own script contains, in a setup and a check", () => {
    lesson(task({ setup: "pkill -f labapp || true\nnlab backends 2", checks: ["pgrep -f 'nginx: master' >/dev/null && echo up"] }))
    expect(lint(root, "basics")).toEqual([
      "reading.md:9: task t setup: pkill -f matches its own script, which runs as sh -c TEXT: pkill -f labapp || true",
      "reading.md:14: task t check 1: pgrep -f matches its own script, which runs as sh -c TEXT: pgrep -f 'nginx: master' >/dev/null && echo up",
    ])
  })
  it("passes a bracketed pattern, -x, a pattern in a variable, and a pkill typed in a solution", () => {
    lesson(task({ setup: "pkill -f '[l]abapp' || true\npgrep -x nginx >/dev/null || sudo nginx", solution: "pkill -f labapp || true" }))
    expect(lint(root, "basics")).toEqual([])
    lesson(task({ setup: 'pkill -f "$PATTERN" || true' }))
    expect(lint(root, "basics")).toEqual([])
  })
  it("passes a pattern limited to one parent's children, which the script never is", () => {
    lesson(task({ checks: ['m=$(cat /run/nginx.pid); c=$(pgrep -n -P "$m" -f \'[c]ache manager\')\n[ -n "$c" ] && echo up || echo "no cache manager runs"'] }))
    expect(lint(root, "basics")).toEqual([])
    lesson(task({ checks: ['pgrep -f --parent "$(cat /run/nginx.pid)" \'cache manager\' >/dev/null && echo up'] }))
    expect(lint(root, "basics")).toEqual([])
  })
  it("refuses a bracketed pattern when the script names the program elsewhere, and reads options with values", () => {
    lesson(task({ setup: "pkill -f '[l]abapp' || true\npython3 /opt/nlab/labapp.py --port 8081 > /dev/null 2>&1 &" }))
    expect(lint(root, "basics")).toHaveLength(1)
    lesson(task({ setup: "pkill -TERM -u learner -f labapp || true" }))
    expect(lint(root, "basics")).toHaveLength(1)
  })
})

describe("lint: typed solutions", () => {
  it("refuses an editor, a pager, man, top, an export and systemctl", () => {
    lesson(task({ solution: "vim /etc/nginx/nginx.conf\nexport X=1\nnginx -T | less\nman nginx\ntop\nsudo systemctl reload nginx" }))
    expect(lint(root, "basics")).toEqual([
      "reading.md:14: task t solution: opens an editor: vim /etc/nginx/nginx.conf",
      "reading.md:15: task t solution: exports a variable later modules would inherit: export X=1",
      "reading.md:16: task t solution: opens a pager: nginx -T | less",
      "reading.md:17: task t solution: opens man's pager: man nginx",
      "reading.md:18: task t solution: runs top without -b: top",
      "reading.md:19: task t solution: runs systemctl, and the node has no systemd: sudo systemctl reload nginx",
    ])
  })
  it("refuses commands that never return, and passes them under timeout or in the background", () => {
    const forever = ["tail -f /var/log/nginx/access.log", "sudo nginx -g 'daemon off;'", "nc -l 9000", 'sudo nginx-debug -g "daemon off; master_process on;"']
    lesson(task({ solution: forever.join("\n") }))
    expect(lint(root, "basics")).toEqual([
      "reading.md:14: task t solution: follows a file and never returns: tail -f /var/log/nginx/access.log",
      "reading.md:15: task t solution: runs nginx in the foreground: sudo nginx -g 'daemon off;'",
      "reading.md:16: task t solution: listens with nc and never returns: nc -l 9000",
      'reading.md:17: task t solution: runs nginx in the foreground: sudo nginx-debug -g "daemon off; master_process on;"',
    ])
    lesson(
      task({
        solution:
          "timeout 3 tail -f /var/log/nginx/access.log\nsudo nginx -g 'daemon off;' &\nnc -l 9000 > got.txt &\n" +
          "tail -n 20 /var/log/nginx/error.log\nsudo nginx -t -g 'daemon off;'",
      }),
    )
    expect(lint(root, "basics")).toEqual([])
  })
  it("refuses a command that waits at a prompt, and passes one fed, batched or given what it asks for", () => {
    const prompts = [
      "htpasswd -c /etc/nginx/.htpasswd alice",
      "openssl s_client -connect example.test:443",
      "openssl req -new -newkey rsa:2048 -keyout k.pem -out r.csr",
      "njs",
    ]
    lesson(task({ solution: prompts.join("\n") }))
    expect(lint(root, "basics")).toEqual([
      "reading.md:14: task t solution: waits at a prompt: htpasswd -c /etc/nginx/.htpasswd alice",
      "reading.md:15: task t solution: waits at a prompt: openssl s_client -connect example.test:443",
      "reading.md:16: task t solution: waits at a prompt: openssl req -new -newkey rsa:2048 -keyout k.pem -out r.csr",
      "reading.md:17: task t solution: waits at a prompt: njs",
    ])
    lesson(
      task({
        solution:
          "htpasswd -cb /etc/nginx/.htpasswd alice secret\nopenssl s_client -connect example.test:443 < /dev/null\n" +
          "echo | openssl s_client -connect example.test:443 -servername example.test\n" +
          "openssl req -x509 -newkey rsa:2048 -noenc -keyout k.pem -out c.pem -days 1 -subj /CN=example.test\n" +
          "openssl req -in r.csr -noout -text\necho 'console.log(1)' | njs\nnjs script.js\nopenssl passwd -apr1 secret",
      }),
    )
    expect(lint(root, "basics")).toEqual([])
  })
  it("refuses a ! in a heredoc and a trailing exit, and passes a ! outside one", () => {
    lesson(task({ solution: "sudo tee /etc/nginx/conf.d/a.conf > /dev/null <<'EOF'\nlocation /x { return 200 \"hi!\"; }\nEOF\nsudo nginx -s reload\nexit" }))
    expect(lint(root, "basics")).toEqual([
      'reading.md:15: task t solution: a ! in a typed heredoc, which history expansion rewrites: location /x { return 200 "hi!"; }',
      "reading.md:18: task t solution: ends with exit, which closes the terminal: exit",
    ])
    lesson(task({ solution: "sudo nginx -t || exit 1" }))
    expect(lint(root, "basics")).toHaveLength(1)
    lesson(task({ solution: "if ! sudo nginx -t; then echo bad; fi\nsh -c 'sudo nginx -t; exit 0'" }))
    expect(lint(root, "basics")).toEqual([])
  })
  it("refuses a root shell, and reads a heredoc body as file content, and leaves setup alone", () => {
    lesson(task({ solution: "sudo -i\nnginx -t" }))
    expect(lint(root, "basics")).toEqual(["reading.md:14: task t solution: opens a root shell that waits for typed commands: sudo -i"])
    lesson(task({ solution: "cat > app.js <<'EOF'\nexport default { x: 1 }\nless is more\nEOF\nnode app.js", setup: "export X=1" }))
    expect(lint(root, "basics")).toEqual([])
  })
})

describe("lint: includes and exams", () => {
  it("expands @include first, and names the included file and its line", () => {
    writeFileSync(join(mod(), "shared", "wait.sh"), "# helpers\nwait_up() {\n  until curl -sS -m 2 http://localhost/ >/dev/null; do sleep 1; done\n}\n")
    lesson(task({ setup: "@include shared/wait.sh\nwait_up" }))
    expect(lint(root, "basics")).toEqual([
      "reading.md:9 (shared/wait.sh:3): task t setup: a wait loop with no bound: until curl -sS -m 2 http://localhost/ >/dev/null; do sleep 1; done",
    ])
  })
  it("refuses an @include of a file that is not there", () => {
    lesson(task({ setup: "@include shared/missing.sh" }))
    expect(lint(root, "basics")).toEqual(["reading.md:9: @include shared/missing.sh file not found"])
  })
  it("lints an exam's practical setup and its tasks", () => {
    exam({ solution: "curl http://localhost/" }, "pkill -f labapp; nlab backends 2")
    expect(lint(root, "basics")).toEqual([
      "exam.yaml:6: exam setup: pkill -f matches its own script, which runs as sh -c TEXT: pkill -f labapp; nlab backends 2",
      "exam.yaml:17: exam p solution: a curl with no -m or --max-time: curl http://localhost/",
    ])
  })
  it("finds nothing in a module with no folder", () => {
    expect(lint(root, "nobody")).toEqual([])
  })
})
