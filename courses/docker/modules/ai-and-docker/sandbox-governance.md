---
id: sandbox-governance
title: Sandbox governance
summary: "Control what sandboxes may reach, mount and call. Read the policy model: local and organization policies, rules, scope, deny wins and default deny, and which rules survive under organization governance. Open the local policy in its SQLite database and read the three presets as rules. Write network rules down to HTTP methods and paths, and watch the CLI refuse bad ones. Manage organization policies in Docker Home and through the AI Governance API. Write MCP policies in Cedar and test them against Docker's MCP schema with a real Cedar engine. Then monitor with sbx policy ls and log, read audit records, and enforce sign-in on managed machines."
minutes: 55
objectives:
  - Explain local and organization policies, effective policies, deny wins and default deny, and which local and kit rules stay active under organization governance
  - Read the local policy in governor.db, compare the three presets rule by rule, and write network rules for hosts, ports, protocols, HTTP methods and paths
  - Manage organization network and filesystem policies in Docker Home and with the AI Governance API, and predict when each kind of change takes effect
  - Write MCP access policies in Cedar for allowlists, blocklists, approval and withdrawal, and test them against Docker's MCP schema
  - Monitor rules and traffic with sbx policy ls and log, read local audit records, and deploy sign-in enforcement on macOS, Windows and Linux
sources:
  - title: Governance
    url: https://docs.docker.com/ai/sandboxes/governance/
  - title: Policy concepts
    url: https://docs.docker.com/ai/sandboxes/governance/concepts/
  - title: Access controls
    url: https://docs.docker.com/ai/sandboxes/governance/access-controls/
  - title: Local policy
    url: https://docs.docker.com/ai/sandboxes/governance/access-controls/local/
  - title: Organization policies
    url: https://docs.docker.com/ai/sandboxes/governance/access-controls/organization/
  - title: Network access policies
    url: https://docs.docker.com/ai/sandboxes/governance/access-controls/network/
  - title: Filesystem access policies
    url: https://docs.docker.com/ai/sandboxes/governance/access-controls/filesystem/
  - title: MCP access policies
    url: https://docs.docker.com/ai/sandboxes/governance/access-controls/mcp/
  - title: Monitor and enforce
    url: https://docs.docker.com/ai/sandboxes/governance/monitor-and-enforce/
  - title: Monitoring policies
    url: https://docs.docker.com/ai/sandboxes/governance/monitor-and-enforce/monitoring/
  - title: Sign-in enforcement
    url: https://docs.docker.com/ai/sandboxes/governance/monitor-and-enforce/sign-in-enforcement/
  - title: AI Governance Audit Logs
    url: https://docs.docker.com/ai/sandboxes/governance/audit/
  - title: Local audit logs
    url: https://docs.docker.com/ai/sandboxes/governance/audit/local/
  - title: Configure audit delivery
    url: https://docs.docker.com/ai/sandboxes/governance/audit/configure/
  - title: View and export audit events
    url: https://docs.docker.com/ai/sandboxes/governance/audit/view-export/
  - title: SIEM forwarding
    url: https://docs.docker.com/ai/sandboxes/governance/audit/siem/
  - title: Audit record reference
    url: https://docs.docker.com/ai/sandboxes/governance/audit/record-reference/
  - title: Governance reference
    url: https://docs.docker.com/ai/sandboxes/governance/reference/
  - title: MCP policy reference
    url: https://docs.docker.com/ai/sandboxes/governance/reference/mcp-policy/
  - title: Docker AI Governance API
    url: https://docs.docker.com/reference/api/ai-governance/
  - title: AI Governance plan
    url: https://docs.docker.com/subscription-billing/plans/ai-governance/
resources:
  - title: "sbx policy reference"
    url: https://docs.docker.com/reference/cli/sbx/policy/
    kind: reference
    note: "Every policy subcommand and flag, generated from the CLI this lesson captures."
  - title: "Cedar documentation"
    url: https://docs.cedarpolicy.com/
    kind: docs
    note: "The policy language MCP policies are written in: permit, forbid, when, in, has, like, and how a decision is reached."
  - title: "cedarpy"
    url: https://pypi.org/project/cedarpy/
    kind: tool
    note: "Python bindings to the Rust Cedar engine. The lesson's lab validates and evaluates policies with version 4.12.1."
  - title: "Docker Hub API: create access token"
    url: https://docs.docker.com/reference/api/hub/latest/#tag/authentication-api/operation/AuthCreateAccessToken
    kind: reference
    note: "The token exchange the Governance API requires before any call: identifier, secret, and a JWT that expires in 10 minutes."
---

The earlier sandbox lessons chose a network preset and added a rule or two. This lesson covers everything that decides what a sandbox can reach, mount and call, and who sets it: you on your machine, or your organization for everyone. It also shows how to watch those decisions and prove they were made.

Most of it is the **local** machinery, which you can open on the node, and **Cedar**, which you'll run for real in the lab. Organization governance is a paid product. This lesson reads its docs and API closely, but can't run them without an organization that has it.

## Two layers of policy

Governance "covers the policy system that controls what sandboxes can access over the network, on the filesystem, and through MCP" (from the docs). It applies to local sandboxes: "Cloud sandboxes use separate network policy configuration" (from the docs), which the next lesson covers. It works in two layers:

- **Local policy** is set on each machine with `sbx policy`. It lets a developer choose which domains their sandboxes may reach.
- **Organization policy** is set centrally in Docker Home, the web console at app.docker.com. Network and filesystem policies can also be managed through the **Governance API**, and MCP policies are part of it too. "Controls defined at the org level apply uniformly across every local sandbox in the organization" (from the docs).

"Organization governance is available on a separate paid subscription" (from the docs), the **AI Governance plan**. It is sold by license, one per member it governs: "Organization policies override a license-holding member's local policies" (from the docs). A license isn't a seat. You can assign one "to any organization member, even if they don't occupy a Docker Team or Docker Business seat" (from the docs). The docs also warn that "members without an AI Governance license can still use Docker AI products". An unlicensed member isn't blocked; they just aren't governed.

### Policies and rules

There are two resource types. A **policy** is "a named collection of rules that controls sandbox access" (from the docs). A **rule** is the unit of access control inside it, and has four parts:

| Part | What it is | Example |
|---|---|---|
| Name | A label for people | `allow research mirrors` |
| Actions | The kind of access | `connect:tcp`, `connect:udp`, `read`, `write` |
| Resources | What the rule matches | `research.mitre.org`, `10.0.0.0/8`, `/data/**` |
| Decision | `allow` or `deny` | `allow` |

A policy's rules share one **domain**: "Network and filesystem rules in a policy must share the same domain, either `network` or `filesystem`" (from the docs). The actions decide it: `connect:tcp` and `connect:udp` are network, `read` and `write` are filesystem. MCP policies don't use rules. They are statements in the **Cedar** policy language, covered below.

Organization policies have limits (from the docs):

| Limit | Value |
|---|---|
| Policies per organization | 100 |
| Rules per policy | 250 |
| Policy size | 400 KB total, shared across all of a policy's rules |

### Scope and effective policies

Each organization policy is either **org-wide**, with no teams assigned, or **team-scoped**, applying only to members of the teams you pick. These are the ordinary Docker teams of your organization. A user is usually under several policies at once. Their **effective policies** are "every org-wide policy, plus every team-scoped policy for a team they belong to" (from the docs).

### Deny wins, default deny

When organization governance is active, the rules of all of a user's effective policies are combined and checked against each request, on two principles (from the docs):

- **Deny wins.** "if any rule matches with `decision: deny`, the request is denied, regardless of any matching allow rules."
- **Default deny.** "anything an allow rule doesn't match is blocked." A destination needs an allow rule, a host path can't be mounted without one, and MCP activity needs a Cedar `permit`.

So "allows are additive (a request is allowed if any effective policy allows it) and denies are absolute (a request is blocked if any effective policy denies it)" (from the docs). An org-wide deny applies to everyone and no team policy can undo it, which makes org-wide denies good guardrails. Team policies are for access only some teams need.

### What stays active under organization governance

Without organization governance, local rules and the rules kits add decide what sandboxes can reach. With it, "Only organization allow rules grant access, so local and kit-defined allow rules are inactive and can't expand what the organization permits. Deny rules apply from every source" (from the docs). "Precedence is decided by a rule's decision rather than its source" (from the docs):

| Rule | Evaluated under organization governance |
|---|---|
| Organization allow | Yes |
| Organization deny | Yes |
| Local allow | No |
| Local deny | Yes |
| Kit-defined allow | No |
| Kit-defined deny | Yes |

A developer can still narrow access with a local deny, but can never widen it. Local and kit rules exist only for the network, so a deny layered on the organization's policy "is always a network deny" (from the docs).

```quiz
id: gov-precedence
question: "Your organization governs sandboxes with one org-wide policy that allows `**.github.com` and one team policy, for your team, that denies `gist.github.com`. You add a local allow for `registry.npmjs.org` and a local deny for `api.github.com`. Which of these can a sandbox reach?"
options:
  - text: "`uploads.github.com` only"
    correct: true
  - text: "`uploads.github.com` and `registry.npmjs.org`"
    why: "A local allow is inactive under organization governance. Only organization allow rules grant access."
  - text: "`uploads.github.com`, `api.github.com` and `registry.npmjs.org`"
    why: "Your local deny for `api.github.com` still applies: denies from every source are evaluated."
  - text: "Nothing: the team deny cancels the org-wide allow"
    why: "The team deny matches only `gist.github.com`. The org-wide allow still covers the other subdomains."
explain: "Allows are additive but only organization allows count, while every deny counts, whatever its source. `gist.github.com` meets the team deny, `api.github.com` meets your local deny, and `registry.npmjs.org` has no organization allow."
```

## The local policy, from the inside

The docker-sandboxes lesson ran `sbx policy init balanced` and moved on. Here is what that command writes. The policy lives in the daemon's policy database, `governor.db` in `~/.cache/sandboxes/sandboxes/policykit` on Linux. On the node, in the lab container from the kits lessons, after `sbx policy reset --force` cleared it:

```console runnable
$ cd ~/.cache/sandboxes/sandboxes/policykit
$ ls
governor.db
governor.db-shm
governor.db-wal
$ sqlite3 governor.db .tables
local_policies   metadata         remote_policies  version        
$ sqlite3 governor.db "select * from metadata; select * from version; select count(*) from local_policies, remote_policies"
library_version|v1.21.3
1|0
0
```

It is a **SQLite** database, in write-ahead-log mode (the `-wal` and `-shm` files). Four tables:

- **`local_policies`** holds your policy, one row per policy ID.
- **`remote_policies`** holds organization policies, with an `organization` column, once the daemon syncs them. It's empty here.
- **`version`** holds a counter, `0` so far.
- **`metadata`** holds key-value pairs. `library_version` is the version of the policy library that wrote it.

With no policy, the CLI doesn't ask the daemon:

```console runnable
$ sbx policy ls
error: global network policy has not been initialized
  try: sbx policy init <allow-all|balanced|deny-all>
$ sbx policy init balanced
Global network policy initialized to "balanced".
$ sqlite3 governor.db "select * from metadata; select * from version; select policy_id, length(data) from local_policies"
library_version|v1.21.3
defaults_set|true
1|1
local-policy|12571
```

`init` wrote one row, `local-policy`, 12,571 bytes, bumped the counter to `1` and recorded `defaults_set`. It is a one-time choice:

```console runnable
$ sbx policy init deny-all
error: global network policy is already initialized; reset it first to change it
  try: sbx policy reset
```

The row is JSON. Its top level, without the rules:

```console runnable
$ sqlite3 governor.db "select data from local_policies" | jq "del(.definition)"
{
  "id": "local-policy",
  "provenance": {
    "author": ""
  },
  "type": "AllowList:V0",
  "enforcement": {
    "mode": "enforce"
  },
  "scope": {},
  "liveness": {}
}
```

`AllowList:V0` is the same policy type the Governance API calls `allowlist_v0`, and `enforcement.mode` is `enforce`. The rules, one line each with ID, decision, actions and the number of resources:

```console runnable
$ sqlite3 governor.db "select data from local_policies" | jq -r ".definition.rules[] | [.id, .decision, (.actions | join(\",\")), (.resources | length)] | @tsv"
default-ai-services	allow	net:connect:tcp	23
default-package-managers	allow	net:connect:tcp	56
default-code-and-containers	allow	net:connect:tcp	33
default-cloud-infrastructure	allow	net:connect:tcp	36
default-os-packages	allow	net:connect:tcp	16
default-cert-validation	allow	net:connect:tcp	30
default-fs-read-allow-all	allow	fs:mount:read	1
default-fs-write-allow-all	allow	fs:mount:read,fs:mount:write	1
```

Balanced is eight rules: six network rules with 194 destinations between them, all TCP, and two filesystem rules. The actions carry a prefix here, `net:connect:tcp` and `fs:mount:read`, where the docs and API write `connect:tcp` and `read`. One full rule:

```console runnable
$ sqlite3 governor.db "select data from local_policies" | jq ".definition.rules[6]"
{
  "id": "default-fs-read-allow-all",
  "name": "default-fs-read-allow-all",
  "actions": [
    "fs:mount:read"
  ],
  "resources": [
    {
      "type": "fs:path",
      "value": "**"
    }
  ],
  "decision": "allow",
  "provenance": {
    "mechanism": "default",
    "source": {
      "client": {
        "identifier": "docker-sandboxes",
        "version": "v0.46.0"
      }
    },
    "governorLibVersion": "v1.21.3"
  }
}
```

Each resource has a type, `fs:path` here and `net:domain` for hosts. `provenance.mechanism` says how the rule was created. `default` means a preset wrote it. It is the value `sbx policy ls --created-via` filters on, along with `added`, `provisioned` and `approval`. The AI rule's destinations:

```console runnable
$ sqlite3 governor.db "select data from local_policies" | jq -r ".definition.rules[0].resources[].value"
api.anthropic.com:443
statsig.anthropic.com:443
platform.claude.com:443
mcp-proxy.anthropic.com:443
downloads.claude.ai:443
claude.com:443
bridge.claudeusercontent.com:443
**.openai.com:443
chatgpt.com:443
**.chatgpt.com:443
**.oaistatic.com:443
**.oaiusercontent.com:443
cdn.openaimerge.com:443
cursor.com:443
**.cursor.sh:443
gemini.google.com:443
generativelanguage.googleapis.com:443
play.googleapis.com:443
api.perplexity.ai:443
models.dev:443
factory.ai:443
**.factory.ai:443
api.workos.com:443
```

Every entry names port 443, and several pair a root with `**.` (`chatgpt.com` and `**.chatgpt.com`), because the two patterns don't cover each other, as the next section explains. The certificate rule is different:

```console runnable
$ sqlite3 governor.db "select data from local_policies" | jq -r ".definition.rules[] | select(.id == \"default-cert-validation\") | .resources[].value" | head -n 8
**.lencr.org:80
**.lencr.org:443
ocsp.digicert.com:80
crl*.digicert.com:80
cacerts.digicert.com:80
*.one.digicert.com:80
*.one.au.digicert.com:80
*.one.ch.digicert.com:80
```

Port 80. Certificate authorities serve revocation checks (OCSP responders and CRLs) over plain HTTP, so a TLS client that checks revocation needs them. `crl*.digicert.com` puts a `*` inside a label, which the CLI accepts too. The other rules follow their names. Package managers include `registry.npmjs.org`, `pypi.org`, `files.pythonhosted.org`, `crates.io`, `proxy.golang.org` and `repo.maven.apache.org`. Code and containers include `github.com`, `**.docker.io`, `ghcr.io`, `quay.io`, `registry.k8s.io`, and `dhi.io` on both 443 and 80. OS packages include `archive.ubuntu.com` on both ports, `**.debian.org` and `dl-cdn.alpinelinux.org`. Cloud includes `**.amazonaws.com`, `**.googleapis.com` and `**.blob.core.windows.net`.

The other two presets, each after `sbx policy reset --force`:

```console runnable
$ sbx policy reset --force > /dev/null 2>&1; sbx policy init deny-all
Global network policy initialized to "deny-all".
$ sqlite3 governor.db "select data from local_policies" | jq -r ".definition.rules[] | [.id, .decision, (.actions | join(\",\")), (.resources | map(.value) | join(\" \"))] | @tsv"
default-fs-read-allow-all	allow	fs:mount:read	**
default-fs-write-allow-all	allow	fs:mount:read,fs:mount:write	**
$ sbx policy reset --force > /dev/null 2>&1; sbx policy init allow-all
Global network policy initialized to "allow-all".
$ sqlite3 governor.db "select data from local_policies" | jq -r ".definition.rules[] | [.id, .decision, (.actions | join(\",\")), (.resources | map(.value) | join(\" \"))] | @tsv"
default-allow-all	allow	net:connect:tcp	**
default-fs-read-allow-all	allow	fs:mount:read	**
default-fs-write-allow-all	allow	fs:mount:read,fs:mount:write	**
```

Three facts to keep:

- **No preset is a deny rule.** Locked Down (`deny-all`) has no network rules at all, so default deny blocks everything. That's why a kit can still open a host under it: "The preset isn't an explicit deny rule that overrides those allowances" (from the docs). To block what a kit allows, add a real deny.
- **Open is TCP only.** `default-allow-all` is `net:connect:tcp` on `**`, which the docs call "Equivalent to adding a wildcard allow rule with `sbx policy allow network "**"`". UDP needs its own rules.
- **Every preset lets you mount any path.** The two filesystem rules match `**`. The write rule carries both `fs:mount:read` and `fs:mount:write`, because "A workspace mounted with write access must be allowed by both a `read` and a `write` rule" (from the docs).

Resetting, in full:

```console runnable
$ sbx policy reset --force
warning: could not check for running sandboxes: list runtimes: request failed: 401 Unauthorized: user is not authenticated to Docker: no default account profile set: secret not found
no valid user session found, please sign in to Docker to proceed
Stopping daemon at /home/learner/.local/state/sandboxes/sandboxes/sandboxd/sandboxd.sock...
✓ Daemon stopped successfully
✓ Policies reset.


Run 'sbx policy init <allow-all|balanced|deny-all>' to initialize the global network policy.
```

`reset` "deletes the local policy store and stops the daemon" (from the help). It tried to list running sandboxes first, to warn you that they would stop. Without a sign-in it couldn't, and said so. `--force` skips the question. Once a policy exists, reading it is the daemon's job, and the daemon wants a sign-in:

```console runnable
$ sbx policy ls
error: list policies: request failed: 401 Unauthorized: user is not authenticated to Docker: no default account profile set: secret not found no valid user session found, please sign in to Docker to proceed
  try: sbx login
```

So the listings and logs later in this lesson are the docs' examples. What the CLI checks on its own, before it asks the daemon, is captured below.

## Network rules

Outbound TCP from a sandbox goes through a proxy on your host, "which enforces access rules on every connection" (from the docs). ICMP is blocked. UDP is experimental, covered below. A network rule names destinations.

### Patterns

The four hostname forms (from the docs):

| Pattern | Example | Matches |
|---|---|---|
| Exact hostname | `example.com` | `example.com` on any port, not subdomains |
| Single-level wildcard | `*.example.com` | One subdomain level, any port: `api.example.com` |
| Multi-level wildcard | `**.example.com` | Any depth, any port: `api.example.com`, `v2.api.example.com` |
| Hostname with port | `example.com:443` | `example.com` on port 443 only |

"`example.com` and `*.example.com` don't cover each other. Specify both if you need to match the root domain and its subdomains" (from the docs). That's why the presets list `chatgpt.com` and `**.chatgpt.com`. CIDR ranges work in both notations, `10.0.0.0/8` and `2001:db8::/32`. The help adds more:

```console runnable
$ sbx policy allow network --help
Allow sandbox network access to the specified hosts.

RESOURCES is a comma-separated list of hostnames, domains, IP addresses, or
CIDR prefixes. Rules apply to TCP by default; use --protocol to select UDP or
both transports. Supports exact domains (example.com), wildcard subdomains
(*.example.com), multi-label wildcards (**.example.com), single-character
globs (api?.example.com), character classes (api[12].example.com,
api[!1].example.com), and optional port suffixes (example.com:443). An IPv6
address takes a port in brackets ([2001:db8::1]:443) or a CIDR prefix
(2001:db8::1/128); a bare one is refused. Use "**" to allow all hosts. A bare
"*", an escaped glob character such as "\*", and any other pattern outside
these forms are rejected rather than stored as a rule that matches nothing.

The rule applies globally to all sandboxes by default. Use --sandbox to add
the rule to policy "local" scoped to a single sandbox instead.

Use --method to add an HTTP rule. --method accepts comma-separated HTTP
methods or ANY; --path defaults to /**.

Usage:
  sbx policy allow network [--sandbox SANDBOX] RESOURCES [flags]
…
Flags:
  -h, --help               help for network
      --method strings     Restrict the rule to these HTTP methods (comma-separated); use ANY to match all methods
      --path string        Restrict the rule to this HTTP path glob (e.g. /repos/**); defaults to /**
      --protocol tcp|udp   Network protocol: tcp or udp; repeat or comma-separate for both
      --sandbox string     Scope the rule to a specific sandbox (default: all sandboxes)
…
```

`?` matches one character. `[12]` matches one character from the set, and `[!1]` any character but `1`. "Rejected rather than stored as a rule that matches nothing" is the important part: the CLI checks every pattern before it sends it to the daemon. On the node, with no sign-in, a valid pattern got as far as the daemon's 401. `crl*.digicert.com:80`, `api?.example.com`, `api[12].example.com`, `api[!1].example.com`, `[2001:db8::1]:443`, `2001:db8::/32`, `10.0.0.0/8`, `example.com:22`, `a.*.example.com` and `**` all did. These did not:

```console runnable
$ sbx policy allow network "*"
error: invalid network pattern "*": use "**" to match all hosts, or "*.example.com" for wildcard subdomains
  try: sbx policy allow network --help
$ sbx policy allow network "\*.example.com"
error: invalid network pattern "\\*.example.com": escaped "*" matches no host name; write "*" unescaped
  try: sbx policy allow network --help
$ sbx policy allow network https://api.example.com
error: invalid network pattern "https://api.example.com": patterns are host names, not URLs (use "api.example.com")
  try: sbx policy allow network --help
$ sbx policy allow network 2001:db8::1
error: invalid network pattern "2001:db8::1": bracket an IPv6 literal, as in "[2001:db8::1]:443"
  try: sbx policy allow network --help
$ sbx policy allow network 'example.com:99999'
error: invalid network pattern "example.com:99999": port must be 1-65535 or "*"
  try: sbx policy allow network --help
$ sbx policy allow network 'exa mple.com'
error: invalid network pattern "exa mple.com": ' ' is not valid in a host name (letters, digits, "-", "_" and the globs "*", "**", "?", "[...]" only)
  try: sbx policy allow network --help
```

Each fails with exit code 1 and says what to write instead. A bare `*` would be ambiguous, so the CLI asks for `**` or `*.example.com`. A URL is refused: write the host. A bare IPv6 address is ambiguous because its colons look like a port separator, so it needs brackets. The port can also be `*`.

Deny rules take the same forms. One sentence in their help matters for CIDR rules: "Deny rules take precedence over allow rules for the same hostname or CIDR. An allowed hostname isn't checked against CIDR rules for its resolved IP address" (from the help). If `internal.example.com` is allowed by name and resolves to `10.1.2.3`, a deny for `10.0.0.0/8` doesn't block it. Denying a range blocks connections made to those addresses, not names that happen to resolve into it. Deny the name as well.

### Scope

A rule is global by default. `--sandbox <name>` adds it to policy `local`, scoped to one sandbox (from the docs):

```console
$ sbx policy allow network --sandbox my-sandbox api.example.com
$ sbx policy deny network --sandbox my-sandbox ads.example.com
```

A per-sandbox deny can also be set when the sandbox is made:

```console runnable
$ sbx create --help | grep -E "deny-network|profile|policy"
"sbx --cloud policy init <allow-all|balanced|deny-all>".
      --deny-network strings        Add a per-sandbox network deny rule at creation time. Can be specified multiple times. The rule applies only to the new sandbox and can be listed or removed later with 'sbx policy ls <NAME>' or 'sbx policy rm network --sandbox <NAME> --resource <HOST>'. Safe under centralized governance because a local deny can only narrow, never widen, egress.
      --profile string              Governance profile to assign to the sandbox
      --pull string                 Image pull policy (always|missing|never) (default "always")
```

The first line is the end of a sentence about cloud sandboxes, and `--pull` matched on "policy". `sbx run` has the same two flags. The docs' form:

```console
$ sbx create --deny-network ads.example.com claude .
$ sbx run --deny-network ads.example.com claude
```

`--deny-network` is repeatable (it arrived in v0.38.0), and "Safe under centralized governance because a local deny can only narrow, never widen, egress" (from the help). `--profile` picks a **governance profile**, a set of organization policies the admin attaches to a named profile. `sbx policy profile ls` lists them:

```console runnable
$ sbx policy profile ls --help
List all policy profiles available from remote governance policies.

Each row shows the policies attached to that profile and a summary of their
decisions by resource type. Policies that apply regardless of profile are
excluded: they are not attached to any one profile. Use
"sbx policy ls --profile PROFILE" for the full set of policies a profile
resolves to, including the profile-independent ones.
…
```

Profiles come only from organization governance. Without it there's nothing to list, and on the node the command stopped at the daemon's 401.

### Protocols

Allow rules cover TCP unless you say otherwise. Deny rules cover both:

| Rule | Default `--protocol` | Other values |
|---|---|---|
| `allow` | `tcp` | `udp`, or `tcp,udp` for both |
| `deny` | `tcp,udp` | `tcp` or `udp` to deny one |

UDP is "experimental and disabled by default" (from the docs). It needs two settings, then rules of its own:

```console runnable
$ sbx settings get feature.udp-egress
{"enabled":false,"variant":"","variantPayload":""}
$ sbx settings get platform.allowExperimentalFeatures
true
```

`feature.udp-egress` is a feature flag, off, and doesn't appear in `sbx settings ls`. `platform.allowExperimentalFeatures` was already `true` here, its default on this build. The docs' sequence:

```console
$ sbx settings set platform.allowExperimentalFeatures true
$ sbx settings set feature.udp-egress true
$ sbx policy allow network --protocol udp api.example.com:443
```

"The CLI warns if you save a UDP rule while UDP egress is disabled" (from the docs). UDP follows the same precedence as TCP, and "It is refused when the destination requires an HTTP, SOCKS5, system, or PAC-selected proxy, because those proxies can't carry UDP" (from the docs). ICMP can't be allowed at all:

```console runnable
$ sbx policy allow network api.example.com --protocol icmp
error: invalid argument "icmp" for "--protocol" flag: invalid protocol "icmp": must be tcp or udp
  try: sbx policy allow network --help
```

Non-HTTP TCP, SSH included, "can be allowed with a hostname rule (for example, `sbx policy allow network "myhost:22"`) or an address-based rule" (from the docs).

### Remove, check, reset

A rule is removed by resource or by ID:

```console runnable
$ sbx policy rm network
error: at least one selector is required: use --id or --resource
  try: sbx policy rm network --help
$ sbx policy rm network --id default-ai-services
error: stdin is not a terminal; use --force to skip confirmation
```

The first names both selectors. The second never reached the daemon: removing asks for confirmation, and with no terminal to ask on, it wants `-f`/`--force`. It would have failed anyway. `--id` takes "the RULE_ID value shown by \"sbx policy ls --wide\" and \"sbx policy inspect\" — the rule's identifier, not its name" (from the help), and "Passing a rule name fails with an error that names the actual rule ID and, for removable rules, the exact corrected command" (from the help). `--id` works on "local rules only" (from the help). For any rule, `sbx policy inspect` shows "each rule's RULE_ID, whether it is editable, and either the exact removal command or the reason it is read-only" (from the help). A comma-separated `--resource` removes several at once, and `--sandbox` targets a sandbox's rules. In the docs' form:

```console
$ sbx policy rm network --resource ads.example.com
$ sbx policy rm network --id 2d3c1f0e-4a73-4e05-bc9d-f2f9a4b50d67
$ sbx policy rm network --sandbox my-sandbox --resource api.example.com
```

`sbx policy check network` asks "the same daemon-side policy authorizer used by sandbox network enforcement" (from the help), without running a sandbox:

```console runnable
$ sbx policy check network --help
Check whether current policy allows network access to TARGET.

TARGET may be a hostname, host:port, IP literal, or URL. Bare hosts and IP
literals are evaluated with port 443. HTTP(S) URLs use their default ports;
other URL schemes must include an explicit port. URLs supply only their host
and port: this command evaluates network authorization, not HTTP method or path.

Usage:
  sbx policy check network [--sandbox SANDBOX] TARGET [flags]
…
Flags:
  -h, --help               help for network
      --json               Output in JSON format
      --protocol tcp|udp   Network protocol to evaluate: tcp or udp
      --sandbox string     Evaluate in a specific sandbox policy context
      --verbose            Show the exact policy request fields
…
```

`api.example.com` is checked as `api.example.com:443`, `http://api.example.com/x` as port 80, and `ftp://files.example.com` needs a port. `--sandbox` evaluates "in a specific sandbox policy context" (from the help), so rules scoped to that sandbox count too. `--verbose` shows "the exact policy request fields" (from the help). The docs' output:

```console runnable
$ sbx policy check network api.anthropic.com
Allowed: api.anthropic.com

$ sbx policy check network blocked.example.com
Denied: blocked.example.com
```

On the node it stopped at the 401. The last way to remove rules is `sbx policy reset`, shown in full above. It removes all of them at once, preset and added alike, and running sandboxes stop with the daemon. The daemon "restarts automatically on the next command, then prompts you to initialize the global network policy again" (from the help).

```quiz
id: gov-network-patterns
question: "Balanced is active and you want sandboxes to reach `example.com`, `api.example.com` and `v2.api.example.com`, on HTTPS only, and nothing else of that domain. Which command does it?"
options:
  - text: "`sbx policy allow network \"example.com:443,**.example.com:443\"`"
    correct: true
  - text: "`sbx policy allow network \"**.example.com:443\"`"
    why: "`**.example.com` matches subdomains at any depth, but not `example.com` itself. The root needs its own entry."
  - text: "`sbx policy allow network \"*.example.com:443\"`"
    why: "`*.` is one level: it misses `v2.api.example.com` and the root."
  - text: "`sbx policy allow network https://example.com`"
    why: "The CLI refuses URLs: \"patterns are host names, not URLs\"."
explain: "The root and its subdomains don't cover each other, and `**.` crosses any number of labels. The `:443` suffix limits both to HTTPS."
```

## HTTP method and path rules

A network rule allows or blocks everything sent to a host. An **HTTP rule** also names methods and a path, "so a policy can allow reads from an API without allowing writes to it" (from the docs). It's still a network rule, created by adding `--method` to `allow` or `deny`:

| Part | Accepts |
|---|---|
| Method | One or more of `GET`, `HEAD`, `POST`, `PUT`, `PATCH`, `DELETE`, `OPTIONS`, `CONNECT`, `TRACE`, case-insensitive, or `ANY` |
| Destination | A host pattern with an optional port, never a CIDR range |
| Path | One absolute path glob: `*` within a segment, `**` across segments. Default `/**` |

```console runnable
$ sbx policy allow network api.github.com --method GET --path '/repos/org/project/**'
$ sbx policy allow network api.github.com --method GET,HEAD
$ sbx policy allow network api.github.com --method ANY
```

These are the docs' examples. Quote the path, or your shell expands `**`. A path without a wildcard matches exactly: "`/repos` matches `/repos` and nothing below it" (from the docs). The CLI enforces the rest:

```console runnable
$ sbx policy allow network api.example.com --path "/v1/**"
error: --path applies only to HTTP rules; use --method ANY to match all methods
  try: sbx policy allow network --help
$ sbx policy allow network api.example.com --method ANY,GET
error: ANY cannot be combined with specific HTTP methods
  try: sbx policy allow network --help
$ sbx policy allow network api.example.com --method FETCH
error: unknown HTTP method "FETCH": must be one of GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS, CONNECT, TRACE, ANY
  try: sbx policy allow network --help
$ sbx policy allow network api.example.com --method get --path "/v1/../admin"
error: http path must not contain ".." segments
  try: sbx policy allow network --help
$ sbx policy allow network api.example.com --method GET --path "/v1/?q=1"
error: http path must not contain a query or fragment
  try: sbx policy allow network --help
$ sbx policy allow network api.example.com --method GET --path "v1/**"
error: http path must start with "/"
  try: sbx policy allow network --help
$ sbx policy allow network api.example.com --method GET --path "/v1//x"
error: http path must be canonical (without repeated, trailing, or dot segments)
  try: sbx policy allow network --help
$ sbx policy allow network api.example.com --method GET --path "/v1/"
error: http path must be canonical (without repeated, trailing, or dot segments)
  try: sbx policy allow network --help
$ sbx policy allow network 10.0.0.0/8 --method GET
error: HTTP rule resource "10.0.0.0/8" must be a host pattern, not a CIDR
  try: sbx policy allow network --help
```

- **A path needs a method.** `--path` alone is refused, so a rule is never an HTTP rule by accident. Write `--method ANY` to mean every method.
- **`ANY` stands alone.** It can't be mixed with named methods.
- **Method names are checked.** `get` passed (it was the `..` that failed), because they're case-insensitive.
- **Paths must be canonical.** No `..` or `.`, no query or fragment, a leading `/`, no `//`, no trailing `/`. The docs add no percent-encoding, no control characters and no surrounding whitespace. A request path that uses those tricks can't be matched against a pattern that uses them too.
- **No CIDR.** An HTTP rule needs a host name. For an address, use a plain network rule. The host is written without a scheme.

### How the two layers combine

A network rule sets the baseline for a host, and HTTP rules adjust methods and paths within it (from the docs):

| Rules that cover the host | Result for an HTTP request |
|---|---|
| Network allow only | Allowed at any method and path |
| HTTP allow only | Allowed only where a rule matches the method and path. Anything else is denied |
| Network allow and HTTP deny | The denied methods and paths are blocked. The rest stay allowed |
| Network deny | Blocked. An HTTP allow can't reopen a denied host |

"A network deny is therefore a floor that HTTP rules can't raise, while a network allow is a ceiling that HTTP rules can carve into" (from the docs). Carving is the usual pattern:

```console
$ sbx policy allow network api.example.com
$ sbx policy deny network api.example.com --method POST --path '/admin/**'
```

Enforcement changes too. "When a rule requires a method and path decision, the sandbox HTTP proxy evaluates each request separately instead of deciding once per connection" (from the docs). The proxy can only do that if it sees the request: "A connection it can't inspect, such as one it handles transparently, is blocked rather than evaluated" (from the docs). And "Traffic that isn't HTTP, such as SSH, carries no method or path, so HTTP rules never match it" (from the docs).

Two tools can't see HTTP rules: "`sbx policy check network` and `sbx policy log` don't evaluate or display HTTP methods and paths" (from the docs). A check can say *Allowed* for a host where your `POST` is denied. List them with `sbx policy ls --type http`, or `--wide` for the `METHOD` and `PATH` columns (from the docs):

```console runnable
$ sbx policy ls --wide
TYPE      METHOD   PATH
network   -        -
http      GET      /repos/org/project/**
http      POST     /admin/**
```

The docs show only those three columns. Remove one by naming the same qualifiers, or by ID (from the docs):

```console
$ sbx policy rm network --resource api.github.com --method GET --path '/repos/org/project/**'
```

```quiz
id: gov-http-layers
question: "A policy has a network allow for `api.example.com` and an HTTP allow for `GET /v1/**` on the same host. An agent sends `DELETE /v1/items/7`. What happens, and what does `sbx policy check network api.example.com` say?"
options:
  - text: "The DELETE is allowed, and the check says Allowed"
    correct: true
  - text: "The DELETE is denied, because only GET is allowed; the check says Denied"
    why: "That's the result for an HTTP allow on its own. Here a network allow covers the host, and an HTTP allow can't narrow a network allow. Only an HTTP deny carves into it."
  - text: "The DELETE is denied, but the check says Allowed"
    why: "It would be denied with an HTTP deny for DELETE. An extra HTTP allow changes nothing while a network allow covers the host."
  - text: "The rule is refused: a host can't have both kinds of rule"
    why: "Layering them is how HTTP rules work. The docs' table covers each combination."
explain: "A network allow is the ceiling, and only HTTP denies carve into it. To allow reads alone, remove the network allow and keep the HTTP allow. `check` reports host-level decisions only."
```

## Filesystem rules

Filesystem rules decide which host paths a sandbox can mount as its workspace. Their actions are `read` and `write`, and "A writable workspace mount must be allowed by both a `read` rule and a `write` rule. A read-only workspace needs only `read`" (from the docs). "When default deny blocks a mount, the denial reason names whether read or write access was missing" (from the docs).

Paths use the same wildcards as HTTP paths:

| Pattern | Example | Matches |
|---|---|---|
| Exact path | `/data` | `/data` only |
| Segment wildcard | `/data/*` | `/data/project`, one path segment only, not subdirectories |
| Recursive wildcard | `/data/**` | `/data/project`, `/data/project/src`, any depth |

`~` is expanded on every platform, "including Windows, where it resolves to `%USERPROFILE%`" (from the docs), so one `~/**` rule covers every user's home tree on each system. Nothing else is expanded: "a pattern such as `%USERPROFILE%\**` or `$HOME/**` matches nothing" (from the docs). Paths outside the home directory are written in each system's format, and "A rule matches only the format it's written in" (from the docs):

| Operating system | Example path |
|---|---|
| macOS, Linux | `/data/project/**` |
| Windows | `C:\data\project\**` |
| WSL | `\\wsl.localhost\<distro>\data\project\**` |

On Windows, `*:` is any drive letter: `*:\data\**`.

Filesystem policy is an organization control. Locally there are only the two preset rules you read in the database, which allow every path. There are no local filesystem commands. `sbx policy allow filesystem --help` prints the plain `allow` help, whose only subcommand is `network`. Under organization governance those preset rules become inactive, and "`sbx policy deny` applies to network access only, so there are no local filesystem deny rules to layer on top" (from the docs).

The check happens once: "Filesystem policy is checked when a workspace is mounted, which happens when a sandbox is created" (from the docs). A running sandbox keeps its mount after the policy changes, until you remove it and create a new one. The docs' one troubleshooting entry: a `mount policy denied` error usually means a rule was written with `*` where it needed `**`.

## Organization policies

Organization policies live in **Docker Home**, under **AI Platform** in the left-hand navigation. "By default, only organization owners can view and manage AI Governance policies" (from the docs). To let someone else manage them, create a custom role "with the **Governance** permissions and assign it to a user or team" (from the docs).

### Create a policy

The docs' steps:

1. Sign in to Docker Home at app.docker.com and select your organization.
2. Expand **AI Platform** and select **Network access**, **Filesystem access** or **MCP access**. Each kind of policy has its own page.
3. Select **Create policy** and enter a **Policy name**.
4. Set the **Scope** to **Organization** or **Teams**. For **Teams**, choose the teams.
5. Define the rules. For network and filesystem policies, select **Add rule** for each rule. For MCP policies, "enter Cedar statements in the policy editor" (from the docs).

The list shows each policy's name, scope, rule count and last update, and the action menu (⋮) edits or deletes one. The rule fields are the four parts from the start of this lesson. Network resources take the same patterns as local rules, and filesystem resources the path patterns above.

### Teams

A policy can only be scoped to a team that exists. Teams are made either "Manually, in Docker Home" or "Automatically, by using group mapping to synchronize your identity provider's groups with the teams in your organization" (from the docs). Group mapping is part of SCIM provisioning, where the identity provider manages accounts. "Group mapping creates teams that don't already exist and keeps their membership in step with your IdP groups" (from the docs). Since policies apply by team, moving someone between IdP groups changes their effective policies with nothing else to do.

The docs' advice: "Use org-wide policies for guardrails that must apply everywhere, and team-scoped policies for access that only some teams need."

### A support message

When organization governance blocks something, the developer sees the denial details. An admin can add a line after them, pointing to a help channel:

1. In Docker Home, expand **AI Platform** and select **Manage**.
2. In **Support message**, enter up to 500 characters.
3. Select **Save changes**.

"Docker shows the message only for denials caused by organization governance policy" (from the docs). A local deny doesn't show it.

### When a change takes effect

"After updating organization policies, changes take up to 5 minutes to propagate to developer machines" (from the docs). The daemon pulls them. A developer who can't wait can run `sbx policy reset`, "which stops the daemon and forces it to pull the latest organization policies on the next `sbx` command" (from the docs). The docs' warning: it "deletes all locally configured policy rules", local denies included.

Once a change reaches the machine, when it bites depends on its kind (from the docs):

| Policy | Evaluated | A change reaches |
|---|---|---|
| Network | "on every outbound request" | The next request after the sync |
| Filesystem | "only checked when a workspace is mounted — that is, when a sandbox is created" | The next sandbox you create. A running one keeps its mount |
| MCP registration | "when a server is registered with `sbx mcp add`" | Future registrations. Existing ones stay |
| MCP use time | by the MCP gateway on each governed request | The next tool call, resource read or prompt after the sync |

The two slow ones have their fixes. "To apply a filesystem policy change immediately, remove the running sandbox and create a new one. To prevent use of an MCP server that is already registered or loaded, add use-time rules for the registered server name" (from the docs).

```quiz
id: gov-timing
question: "At 09:00 a developer creates a sandbox with `~/work/app` as its workspace. At 10:00 an admin replaces the org's `~/**` filesystem allow with `~/approved/**` and blocks `pastebin.com` in the network policy. At 10:10 the sync has happened. What does the running sandbox see?"
options:
  - text: "It keeps its `~/work/app` mount, and can no longer reach `pastebin.com`"
    correct: true
  - text: "It loses the mount and can no longer reach `pastebin.com`"
    why: "Filesystem policy is checked only when the workspace is mounted, at creation. A running sandbox keeps the path until it's removed."
  - text: "It keeps both until the developer runs `sbx policy reset`"
    why: "Network policy is evaluated on every outbound request, so the deny applies as soon as it's synced. `reset` only forces the sync to happen now."
  - text: "It keeps both until the sandbox is recreated"
    why: "Only the filesystem check waits for creation. Network rules apply per request."
explain: "Network policy applies to the next request after the sync. Filesystem policy waits for the next workspace mount, so the admin should have the developer recreate the sandbox."
```

## The AI Governance API

Network and filesystem policies can also be managed over HTTP: "For programmatic management of network and filesystem policies, use the Governance API" (from the docs). The API is described by an OpenAPI 3.2 document, "Docker AI Governance Policy API", version 1, served from `https://hub.docker.com/v2`. It has eight operations (from the spec):

| Method | Path | Operation |
|---|---|---|
| `GET` | `/orgs/{org_name}/governance/policies` | List policies |
| `POST` | `/orgs/{org_name}/governance/policies` | Create policy |
| `GET` | `/orgs/{org_name}/governance/policies/{policy_id}` | Get policy |
| `PATCH` | `/orgs/{org_name}/governance/policies/{policy_id}` | Update policy |
| `DELETE` | `/orgs/{org_name}/governance/policies/{policy_id}` | Delete policy |
| `POST` | `/orgs/{org_name}/governance/policies/{policy_id}/rules` | Create rule |
| `PATCH` | `/orgs/{org_name}/governance/policies/{policy_id}/rules/{rule_id}` | Update rule |
| `DELETE` | `/orgs/{org_name}/governance/policies/{policy_id}/rules/{rule_id}` | Delete rule |

There's no endpoint that lists or gets rules. A rule comes back inside its policy from **Get policy**.

### A token first

Every call needs `Authorization: Bearer <token>`, where the token is "Short-lived JWT obtained by exchanging Docker Hub credentials at `POST https://hub.docker.com/v2/auth/token`" (from the spec). The token endpoint is the Docker Hub API's **Create access token**, and its body has two fields (from the Hub API spec):

| Field | Holds |
|---|---|
| `identifier` | "If using a password or personal access token, this must be a username. If using an organization access token, this must be an organization name." |
| `secret` | "a password, personal access token, or organization access token" |

The governance spec calls the second field `password`, but the token endpoint's own schema names it `secret`. The reply is `{"access_token": "…"}`, and "This expires in 10 minutes" (from the Hub API spec). "PAT and OAT strings can't be used directly as a bearer token. They must be exchanged at the token endpoint first" (from the spec). A personal access token starts `dckr_pat_` and an organization access token `dckr_oat_`. For a script, use an OAT: "These tokens are meant for automation and are not meant to be used by users" (from the Hub API spec). With a token, a script reads the policies like this (built from the specs, not run here, since it needs an organization with the plan):

```console runnable
$ TOKEN=$(curl -s -X POST https://hub.docker.com/v2/auth/token \
    -H "Content-Type: application/json" \
    -d "{\"identifier\": \"my-org\", \"secret\": \"$DOCKER_OAT\"}" | jq -r .access_token)
$ curl -s -H "Authorization: Bearer $TOKEN" \
    https://hub.docker.com/v2/orgs/my-org/governance/policies
```

Without a token, the node got this:

```console runnable
$ curl -s -w '\n%{http_code}\n' https://hub.docker.com/v2/orgs/my-org/governance/policies
{"message":"unauthorized","errinfo":{}}
401
```

`-w '\n%{http_code}\n'` prints the status after the body. The body isn't the governance spec's error envelope, shown below. It's the Docker Hub API's own `unauthorized` answer, which that spec gives as `message: unauthorized` and `errinfo: null`. So a missing or expired token can come back in either shape, and code that reads errors should handle both.

### Policies

**List policies** returns summaries without rules, a page at a time (from the spec):

```json
{
  "data": [
    {
      "id": "pol_06evsmp24r1pg71cm8500546pkbn",
      "name": "Security Research — hardened",
      "org": "my-org",
      "scope": { "teams": ["d290f1ee-6c54-4b01-90e6-d701748f0851"] },
      "created_at": "2026-04-22T00:00:00Z",
      "updated_at": "2026-04-22T00:00:00Z",
      "type": "allowlist_v0"
    }
  ],
  "next_page_token": "AQpteyJQSyI6Im15LW9yZyIsIlNLIjoicG9saWN5I3BvbF8ifQ"
}
```

- `page_size` "Defaults to 100 if omitted or zero. The server caps values above 100 at 100" (from the spec).
- `next_page_token` is non-null while more remain. Pass it back as `page_token` and "Iterate until `next_page_token` is `null`. Treat the token as opaque; do not parse or construct it" (from the spec).
- `scope.teams` holds team IDs, not names. An empty or absent list means org-wide.
- `type` is `allowlist_v0` for a network or filesystem policy, or `cedar_v1` for a Cedar one.

**Create policy** takes a name and an optional scope, and makes "a new policy with an empty rule set" (from the spec):

```json
{
  "name": "Security Research — hardened",
  "scope": { "teams": ["d290f1ee-6c54-4b01-90e6-d701748f0851"] }
}
```

It answers `201` with the policy. Names are "unique within the organization" (from the spec), so a second policy with the same name is a `409`. **Get policy** returns the whole thing, rules included:

```json
{
  "id": "pol_06evsmp24r1pg71cm8500546pkbn",
  "name": "Security Research — hardened",
  "org": "my-org",
  "scope": { "teams": ["d290f1ee-6c54-4b01-90e6-d701748f0851"] },
  "created_at": "2026-04-22T00:00:00Z",
  "updated_at": "2026-04-22T00:00:00Z",
  "allowlist_v0": {
    "domain": "network",
    "rules": [
      {
        "id": "rule_06evsm9qjm1pdsk0a8nkfaxy7jna",
        "name": "allow research mirrors",
        "actions": ["connect:tcp", "connect:udp"],
        "resources": ["research.mitre.org", "cve.mitre.org"],
        "decision": "allow"
      }
    ]
  }
}
```

`domain` is "Derived from rule actions" (from the spec) and only present when there are rules. Compare the rule with the local ones in `governor.db`: the API's actions are `connect:tcp` and `read`, where the local store writes `net:connect:tcp` and `fs:mount:read`. Same meaning, different spelling. Don't paste one into the other.

**Update policy** is a `PATCH`: "Only fields present in the request body are updated" (from the spec). `{"name": "Security Research"}` renames it. For the scope, "sending `teams` replaces that list, while an omitted sub-field is left untouched and an empty list clears it (org-wide)" (from the spec). At least one field must be present, and the rules can't be changed here. The reply holds the policy twice, as `old` and `new`, so a script can log the change. **Delete policy** "Permanently deletes the policy and its rule set" and returns it under `deleted` (from the spec).

### Rules

**Create rule** adds one rule to a policy:

```json
{
  "name": "allow research mirrors",
  "actions": ["connect:tcp", "connect:udp"],
  "resources": ["research.mitre.org", "cve.mitre.org"],
  "decision": "allow"
}
```

All four fields are required, and `actions` and `resources` need at least one item. A filesystem rule looks the same with `"actions": ["read", "write"]` and paths such as `"/data"`. The domain rules are strict: "All rules in a policy must share the same domain (network or filesystem); mixing domains is rejected" (from the spec), a rule can't mix network and filesystem actions, and **Update rule** rejects "Changing `actions` across domains" (from the spec). **Update rule** is a `PATCH` too, such as `{"resources": ["research.mitre.org"]}`, and returns `old` and `new`. **Delete rule** returns the rule under `deleted`. "Deleting all rules does not delete the policy itself" (from the spec).

Every write repeats the same caveat: "Changes may take up to five minutes to reach developer machines" (from the spec).

### Cedar policies

A Cedar policy is created by the same **Create policy** call with a `cedar_v1` object:

| Field | Holds |
|---|---|
| `text` | "One or more Cedar `permit` or `forbid` statements. Must be syntactically valid Cedar and must not carry an `@id` annotation (IDs are server-assigned)" |
| `schema_url` | The schema the text was written against. "Use `https://schemas.docker.com/policy/cedar/v1/mcp/v0` for MCP policies" |

(Both from the spec.) The rules endpoints don't apply: "Cedar policies encode their rules directly in `text` rather than in the rules sub-resource" (from the spec). To change one, **Update policy** with a new `cedar_v1`. The schema URL isn't a download: "The evaluator looks up the schema by this URL from its built-in registry" (from the spec). Requesting it gives a 404:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' https://schemas.docker.com/policy/cedar/v1/mcp/v0
404
```

The `sbx` binary, in the lab container, holds that exact string:

```console runnable
$ grep -a -o "https://schemas.docker.com/policy/cedar/v1/mcp/v0" "$(command -v sbx)"
https://schemas.docker.com/policy/cedar/v1/mcp/v0
```

`grep -a` treats the binary as text and `-o` prints only the match. The schema itself is in there too, which the next section uses.

### Errors

Every non-2xx answer from the governance service has one shape (from the spec):

```json
{ "error": { "code": "not_found", "message": "policy not found" } }
```

| Status | `code` | Means (from the spec) |
|---|---|---|
| 400 | `invalid_argument` | "the request body is malformed or fails validation", such as `name is required` |
| 401 | `unauthenticated` | "missing or invalid credentials". Get a fresh token |
| 403 | `permission_denied` | The caller lacks the permission, or "the org is not entitled to use governance" |
| 403 | `limit_exceeded` | The org has 100 policies, or the policy has its maximum rules, such as "organization has reached the maximum of 100 policies" |
| 404 | `not_found` | The resource or the org doesn't exist, "or the caller is not a member of the organization" |
| 409 | `conflict` | "a resource with the same name already exists" |
| 500 | `internal` | "unexpected server error" |

The enum also has `unimplemented`, "the endpoint or feature is not yet available". The `404` for an organization you aren't in is deliberate: "the organization's existence is not revealed to callers who cannot access it" (from the spec).

```quiz
id: gov-api
question: "A script creates a policy named `ci-network`, adds a rule with `\"actions\": [\"connect:tcp\", \"read\"]`, and later runs the same script again. What happens?"
options:
  - text: "The rule is rejected for mixing network and filesystem actions, and on the rerun the create call gets 409 conflict"
    correct: true
  - text: "The rule is stored as two rules, and the rerun makes a second policy"
    why: "A rule's actions must belong to one domain, and policy names are unique within the organization."
  - text: "The rule is stored, and the rerun gets 400 invalid_argument"
    why: "Mixing domains in a rule is rejected. A duplicate name is a conflict (409), not a malformed body."
  - text: "Both calls succeed, but the rule only takes effect after five minutes"
    why: "Propagation takes up to five minutes, but only for writes the API accepts."
explain: "`connect:tcp` is network and `read` is filesystem, and a rule, like its policy, holds one domain. A name that already exists answers `conflict`, so an idempotent script lists policies first and updates the one it finds."
```

## MCP policies in Cedar

The sandbox-workflows lesson registered MCP servers with `sbx mcp add` and let agents use them through the MCP gateway. MCP access policies govern that path: "which Model Context Protocol (MCP) servers developers can register and what agents can do through Docker's MCP gateway" (from the docs). They are organization policies only. "MCP doesn't have a local preset equivalent to network policy" (from the docs), and "If MCP policy enforcement isn't active for a user, the gateway doesn't evaluate Cedar policy and permits MCP activity" (from the docs).

They cover the gateway and nothing else. An MCP server an agent connects to directly, from inside the sandbox, is just outbound traffic, so network policy decides whether the sandbox can reach it. "To prevent access through both paths, block the server in MCP access policy and block its network destination in network access policy" (from the docs).

### Two points in a server's life

"MCP policy applies at two points in a server's lifecycle. A rule for one point doesn't automatically govern the other" (from the docs):

| Admin decision | Evaluated | Match with |
|---|---|---|
| Whether a server can be registered | When a developer runs `sbx mcp add` | The registered name and resolved server attributes, such as `identityURL` |
| What agents can do through the gateway | When the gateway handles a governed request | The registered server name, tool annotations, resource URI or prompt name |

Registration rules only affect future registrations: "They don't remove a saved registration or prevent an existing registration from being loaded with `sbx mcp load`" (from the docs). And the developer picks the name at registration, so "rules for an existing server must match every name under which it was registered" (from the docs). The built-in gateway tools, such as `mcp-add`, `code-mode` and the OAuth authorization helpers, are governed at use time too, as their own kind of resource.

### Default deny, and forbid wins

Cedar is a policy language from AWS. A policy is a list of `permit` and `forbid` statements. Each has a **scope**, the principal (who), the action (what) and the resource (on what), and an optional `when { … }` condition. For Docker's MCP policies, "Governed MCP activity is default deny. A request is blocked unless a matching `permit` allows it. A matching `forbid` overrides any `permit`" (from the docs). That's how Cedar itself decides, so the organization's network rules and its Cedar policies follow the same two principles.

The principal isn't yours to match: "policy scope supplies the principal" (from the docs). Who a policy applies to is set by its organization or team scope in Docker Home, so "Clauses that reference principal attributes, such as `principal in ...`, `principal.role`, or `principal.tenant`, don't match" (from the docs). Write rules against the action, the resource and the context.

That leaves two postures. An **allowlist** is a set of `permit`s, and anything they don't cover is denied. A **blocklist** starts from a statement that permits everything:

```plaintext
permit (principal, action, resource);
```

"This statement permits every MCP action that reaches Cedar evaluation. Add `forbid` statements for the restrictions the policy must enforce" (from the docs).

### Docker's MCP schema

A Cedar **schema** declares the entity types, their attributes and the actions, so policies can be checked before they run. Docker's is the `mcp/v0` schema that `schema_url` names. It isn't published as a file, but it's compiled into `sbx`. In the lab container:

```console runnable
$ ls -lh "$(command -v sbx)"
-rwxr-xr-x 1 root root 135M Sep 28 15:59 /opt/sbx/sbx
$ grep -a -b -o "// MCP v0 schema" "$(command -v sbx)"
136755456:// MCP v0 schema
$ tail -c +136755457 "$(command -v sbx)" | head -n 62
// MCP v0 schema.
namespace MCP {
  entity User;
  entity Session in [User];
  entity Agent in [Session];                  // for agent-identity rules

  entity Tenant {                              // multi-tenant isolation
    allowedServers: Set<Server>,
  };

  // ── Resources ───────────────────────────────────────────────────
  entity Server {
    identityURL:     String,                   // canonical handle pinned at registration
    type:            String,                   // see Server.type values below
    requiresOAuth:   Bool,
    requiresNetwork: Bool,
    command:         String,                   // local-stdio runner (e.g. "npx"); empty for remote
    args:            Set<String>,              // local-stdio args (e.g. ["@playwright/mcp"]); empty for remote
  };

  entity Tool in [Server] {
    name:        String,                       // server-declared
    readOnly:    Bool,                         // from MCP spec readOnlyHint
    destructive: Bool,                         // from MCP spec destructiveHint
    idempotent:  Bool,                         // from MCP spec idempotentHint
    openWorld:   Bool,                         // from MCP spec openWorldHint
    category:    String,                       // operator / community annotation
  };

  entity Resource in [Server] {                // MCP Resource primitive (resources/read target)
    uri: String,                               // server-published URI
  };

  entity Prompt in [Server] {
    name: String,
  };

  entity Primordial {                          // gateway-provided meta-tools
    name: String,                              // mcp-find, mcp-add, mcp-remove,
                                               // mcp-exec, code-mode, mcp-config-set
  };

  // ── Actions ─────────────────────────────────────────────────────
  action register          appliesTo { principal: [User],    resource: [Server]      };
  action invokeTool        appliesTo { principal: [Session], resource: [Tool]        };
  action readResource      appliesTo { principal: [Session], resource: [Resource]    };
  action getPrompt         appliesTo { principal: [Session], resource: [Prompt]      };
  action invokePrimordial  appliesTo { principal: [Session], resource: [Primordial]  };
  action listTools         appliesTo { principal: [Session], resource: [Server]      };
  action listResources     appliesTo { principal: [Session], resource: [Server]      };
  action subscribeResource appliesTo { principal: [Session], resource: [Resource]    };
}

// Context is expected to be the following shape:
//
// context: {
//   args:            Map<String, Value>,   // tool-call arguments (F2)
//   oauth_scopes:    Set<String>,
//   client_ip:       String?,
//   agent_loop:      Bool?,                // autonomous loop vs direct human prompt
//   request_time:    DateTime?,
// }
```

`grep -a -b -o` printed the match's byte offset, and `tail -c +N` starts at byte N counting from 1, so one more than the offset. `head -n 62` stops at the last line of the text. Reading it:

- **`namespace MCP`** is why every name is written `MCP::…`: `MCP::Server::"example"` is the Server entity with ID `example`, and `MCP::Action::"register"` is an action.
- **`in [...]`** declares parents. A Tool, Resource or Prompt is `in` its Server, so `resource in MCP::Server::"example"` matches anything that server exposes. A Primordial has no parent, since the gateway provides it.
- **`appliesTo`** pins each action to its principal and resource types. Registration is done by a User to a Server. Everything else is done by a Session. So `invokeTool` only ever has a Tool as its resource.
- **The context** is a comment, not a declaration. The shape is described but not typed, which matters in the lab.

Some of it isn't in the docs. `Agent`, `Tenant` and `Tool.category` are in the schema, but the docs say principal rules don't take effect and never mention `category`. Write policies against what the docs describe, and read the rest as internals that may change.

The docs' tables fill in how each part is used. The actions (from the docs):

| Action | Governs | Cedar-gated |
|---|---|---|
| `register` | Server registration | Yes. "Server registration needs an explicit `permit`" |
| `invokeTool` | Tool calls | Yes. "Most tool access policies target this action" |
| `invokePrimordial` | Gateway meta-tool calls, such as `mcp-exec`, `mcp-add`, `code-mode` and OAuth helpers | Yes |
| `readResource` | Resource reads | Yes |
| `getPrompt` | Prompt retrieval | Yes |
| `listTools` | Tool listing | No. "Tool listings can include tools denied at invocation" |
| `listResources` | Resource listing | No |
| `subscribeResource` | Resource subscription | No |

The resources, and what to match them with:

| Entity | Its ID is | Match with |
|---|---|---|
| `MCP::Server` | The registered server name | `resource in MCP::Server::"notion"`. "The canonical server identity is the `resource.identityURL` attribute, not the entity ID" |
| `MCP::Tool` | Bare tool name | `resource.name == "move_file"`. "A bare-name match applies to every server exposing a tool with that name" |
| `MCP::Resource` | Resource URI | `resource.uri like "*/docs/*"` |
| `MCP::Prompt` | Prompt name | `resource.name` |
| `MCP::Primordial` | Gateway meta-tool name | `resource in MCP::Primordial::"code-mode"` |

A tool's four hints come from the server's MCP tool annotations and "are advisory" (from the docs). An undeclared hint gets the cautious value (from the docs):

| Attribute | Default when the tool doesn't declare it |
|---|---|
| `readOnly` | `false` |
| `destructive` | `true` |
| `idempotent` | `false` |
| `openWorld` | `true` |

A server has four `type` values (from the docs):

| `resource.type` | Is |
|---|---|
| `local-stdio` | "a host-run stdio server". Explicit commands, and OCI-packaged stdio servers registered with `--local` |
| `container-stdio` | An OCI-packaged server resolved without `--local`. It "can appear in `register` decisions, but the local gateway can't attach or run this server type" |
| `remote-dcr` | A remote endpoint with no OAuth, or with OAuth Dynamic Client Registration |
| `remote-no-dcr` | A remote OAuth endpoint without Dynamic Client Registration |

And `identityURL` depends on how it was registered: the endpoint URL for a remote server, "the resolved executable path on the host" for an explicit local command, and `local://stdio/<name>` for a `--local` registration from metadata (from the docs). `command` and `args` are filled only when the registration has command details. `args` is a set, so it takes `.contains()`, while strings take `like`.

The context has two documented fields (from the docs):

| Field | Present |
|---|---|
| `context.request_time` | "Bound for tool calls, built-in gateway tool calls, resource reads, and prompt retrieval. Registration requests don't include it" |
| `context.args` | For `invokeTool` and `invokePrimordial`, "when arguments are available as a JSON object" |

### A Cedar engine on the node

Docker's evaluator runs in its daemon and gateway, but Cedar is open source. `cedarpy` wraps the Rust Cedar engine for Python, so a policy can be tested against this schema without an organization. Make `~/lab/cedar` and write four files into it. Each policy in the rest of this section is one more file in the same folder.

`Dockerfile`:

```dockerfile
FROM python:3.13-slim
RUN pip install --no-cache-dir --root-user-action=ignore cedarpy==4.12.1
WORKDIR /w
ENTRYPOINT ["python", "check.py"]
```

cedarpy ships wheels for glibc, which is why the base is `python:3.13-slim` and not Alpine. `--root-user-action=ignore` silences pip's warning about running as root. The folder is mounted at `/w` at run time, and the image runs `check.py` from it.

`mcp.cedarschema` is the schema above, trimmed to what the docs describe: no `Agent`, no `Tenant`, no `category`, and no comments. The trimming matters for one reason: a validator would accept policies that match the undocumented parts.

```plaintext
namespace MCP {
  entity User;
  entity Session in [User];

  entity Server {
    identityURL:     String,
    type:            String,
    requiresOAuth:   Bool,
    requiresNetwork: Bool,
    command:         String,
    args:            Set<String>,
  };

  entity Tool in [Server] {
    name:        String,
    readOnly:    Bool,
    destructive: Bool,
    idempotent:  Bool,
    openWorld:   Bool,
  };

  entity Resource in [Server] {
    uri: String,
  };

  entity Prompt in [Server] {
    name: String,
  };

  entity Primordial {
    name: String,
  };

  action register          appliesTo { principal: [User],    resource: [Server]      };
  action invokeTool        appliesTo { principal: [Session], resource: [Tool]        };
  action readResource      appliesTo { principal: [Session], resource: [Resource]    };
  action getPrompt         appliesTo { principal: [Session], resource: [Prompt]      };
  action invokePrimordial  appliesTo { principal: [Session], resource: [Primordial]  };
  action listTools         appliesTo { principal: [Session], resource: [Server]      };
  action listResources     appliesTo { principal: [Session], resource: [Server]      };
  action subscribeResource appliesTo { principal: [Session], resource: [Resource]    };
}
```

`entities.json` is the world the policies see, in Cedar's JSON entity format. Each entity has a `uid` (type and ID), `attrs`, and `parents`:

```json
[
  {"uid": {"type": "MCP::User", "id": "dev"}, "attrs": {}, "parents": []},
  {"uid": {"type": "MCP::Session", "id": "s1"}, "attrs": {},
   "parents": [{"type": "MCP::User", "id": "dev"}]},

  {"uid": {"type": "MCP::Server", "id": "example"}, "parents": [],
   "attrs": {"identityURL": "https://mcp.example.com/mcp", "type": "remote-dcr",
             "requiresOAuth": false, "requiresNetwork": true, "command": "", "args": []}},
  {"uid": {"type": "MCP::Server", "id": "copy"}, "parents": [],
   "attrs": {"identityURL": "https://mcp.example.com/mcp", "type": "remote-dcr",
             "requiresOAuth": false, "requiresNetwork": true, "command": "", "args": []}},
  {"uid": {"type": "MCP::Server", "id": "playwright"}, "parents": [],
   "attrs": {"identityURL": "/usr/local/bin/npx", "type": "local-stdio",
             "requiresOAuth": false, "requiresNetwork": false,
             "command": "npx", "args": ["@playwright/mcp"]}},

  {"uid": {"type": "MCP::Tool", "id": "example/search"},
   "parents": [{"type": "MCP::Server", "id": "example"}],
   "attrs": {"name": "search", "readOnly": true, "destructive": false,
             "idempotent": true, "openWorld": true}},
  {"uid": {"type": "MCP::Tool", "id": "example/delete_page"},
   "parents": [{"type": "MCP::Server", "id": "example"}],
   "attrs": {"name": "delete_page", "readOnly": false, "destructive": true,
             "idempotent": false, "openWorld": true}},
  {"uid": {"type": "MCP::Tool", "id": "example/approve_expense"},
   "parents": [{"type": "MCP::Server", "id": "example"}],
   "attrs": {"name": "approve_expense", "readOnly": false, "destructive": false,
             "idempotent": false, "openWorld": false}},
  {"uid": {"type": "MCP::Tool", "id": "copy/delete_page"},
   "parents": [{"type": "MCP::Server", "id": "copy"}],
   "attrs": {"name": "delete_page", "readOnly": false, "destructive": true,
             "idempotent": false, "openWorld": true}},
  {"uid": {"type": "MCP::Resource", "id": "example/guide"},
   "parents": [{"type": "MCP::Server", "id": "example"}],
   "attrs": {"uri": "https://mcp.example.com/docs/guide.md"}},
  {"uid": {"type": "MCP::Prompt", "id": "example/summarize"},
   "parents": [{"type": "MCP::Server", "id": "example"}],
   "attrs": {"name": "summarize"}},

  {"uid": {"type": "MCP::Primordial", "id": "code-mode"}, "parents": [],
   "attrs": {"name": "code-mode"}},
  {"uid": {"type": "MCP::Primordial", "id": "example-authorize"}, "parents": [],
   "attrs": {"name": "example-authorize"}}
]
```

Three servers. `example` is the remote server from the docs' examples. `copy` is the same endpoint, registered a second time under another name. `playwright` is a host-run `npx` server. `example` has a read-only `search`, a destructive `delete_page` and an `approve_expense`, plus one resource and one prompt. `copy` exposes its own `delete_page`. Tool IDs such as `example/search` are this lab's choice, to keep them unique. Policies match tools through their parent and their `name`. `code-mode` and `example-authorize` are gateway tools, the second being the OAuth helper for `example`.

`check.py` asks one question per run:

```python
import json, sys, cedarpy

# python check.py POLICIES ACTION RESOURCE [CONTEXT]
policies = open(sys.argv[1]).read()
action, resource = sys.argv[2], sys.argv[3]
context = json.loads(sys.argv[4]) if len(sys.argv) > 4 else {}
entities = json.load(open("entities.json"))
schema = open("mcp.cedarschema").read()

check = cedarpy.validate_policies(policies, schema)
if not check.validation_passed:
    sys.exit("invalid: " + "; ".join(e.error for e in check.errors))

principal = 'MCP::User::"dev"' if action == "register" else 'MCP::Session::"s1"'
request = {"principal": principal, "action": f'MCP::Action::"{action}"',
           "resource": resource, "context": context}
result = cedarpy.is_authorized(request, policies, entities)

reasons = result.diagnostics.reasons
notes = json.loads(cedarpy.policies_to_json_str(policies))["staticPolicies"]
approvals = [notes[r].get("annotations", {}).get("requireApproval") for r in reasons]
approvals = [a for a in approvals if a is not None]
if result.decision == cedarpy.Decision.Allow and approvals:
    print(f"APPROVAL ({approvals[0]}) by", ", ".join(reasons))
elif result.decision == cedarpy.Decision.Allow:
    print("ALLOW by", ", ".join(reasons))
elif reasons:
    print("DENY by", ", ".join(reasons))
else:
    print("DENY (no permit matched)")
for error in result.diagnostics.errors:
    print("error:", error)
```

- **Validate first.** `validate_policies` type-checks the policy file against the schema: every action, attribute and comparison must exist and fit. A failure prints `invalid:` and every error, and `sys.exit` with a string exits 1. The API only promises that `text` "Must be syntactically valid Cedar" (from the spec). Whether Docker also checks it against the schema, the docs don't say, so the lab is stricter on purpose.
- **Pick the principal.** `register` is done by a User and everything else by a Session, as `appliesTo` says. It stands in for the principal Docker fills from policy scope.
- **Evaluate.** `is_authorized` takes the request, the policies and the entities, and returns a decision and diagnostics. It runs without the schema: the schema's context is only a comment, so a schema-checked request would refuse any context at all, `args` included.
- **Explain.** `diagnostics.reasons` are the IDs of the statements that decided. For an Allow, those are the permits that matched. For a Deny, they're the forbids that matched, and none at all means nothing permitted it: default deny. With no `@id` annotations, Cedar names statements by position: `policy0` is the first in the file.
- **Approval.** `policies_to_json_str` turns the text into JSON, where each statement's `annotations` hold `@requireApproval("…")`. If an Allow came from an annotated permit, the script prints `APPROVAL` and the reason. That mimics Docker's rule: "An approval-required outcome takes precedence over a normal `permit`" (from the docs).

Build it once, and wrap the run in a shell function:

```console runnable
$ cd /home/learner/lab/cedar
$ docker build -q -t lab/cedar .
sha256:00401a3c2b65b713e58479a0350eb9b80ffa8eaf045fb00e7854689daba7b38d
$ docker images lab/cedar --format "{{.Repository}} {{.Size}}"
lab/cedar 235MB
$ check() { docker run --rm -v "$PWD":/w lab/cedar "$@"; }
```

`-q` prints only the image ID. `check approve.cedar invokeTool 'MCP::Tool::"example/search"'` now runs `python check.py approve.cedar invokeTool …` in `/w`, the current folder. The single quotes keep the double quotes in the entity reference.

### Approve a server

`approve.cedar` is the docs' allowlist, four permits, plus the docs' approval permit as a fifth statement:

```plaintext
// Permit registration with the expected name and identity URL.
permit (principal, action == MCP::Action::"register", resource)
when {
  resource in MCP::Server::"example" &&
  resource.identityURL == "https://mcp.example.com/mcp"
};

// Permit read-only tool calls.
permit (principal, action == MCP::Action::"invokeTool", resource)
when {
  resource in MCP::Server::"example" &&
  resource.readOnly == true
};

// Permit resource reads.
permit (principal, action == MCP::Action::"readResource", resource)
when { resource in MCP::Server::"example" };

// Permit prompt retrieval.
permit (principal, action == MCP::Action::"getPrompt", resource)
when { resource in MCP::Server::"example" };

@requireApproval("non-read-only tool call")
permit (principal, action == MCP::Action::"invokeTool", resource)
when {
  resource in MCP::Server::"example" &&
  resource.readOnly == false
};
```

`action == MCP::Action::"register"` in the scope limits a statement to one action. `resource in MCP::Server::"example"` is true for the server itself and for everything whose parent it is. `&&` joins conditions. Nine questions:

```console runnable
$ check approve.cedar register 'MCP::Server::"example"'
ALLOW by policy0
$ check approve.cedar register 'MCP::Server::"copy"'
DENY (no permit matched)
$ check approve.cedar invokeTool 'MCP::Tool::"example/search"'
ALLOW by policy1
$ check approve.cedar invokeTool 'MCP::Tool::"example/delete_page"'
APPROVAL (non-read-only tool call) by policy4
$ check approve.cedar invokeTool 'MCP::Tool::"copy/delete_page"'
DENY (no permit matched)
$ check approve.cedar readResource 'MCP::Resource::"example/guide"'
ALLOW by policy2
$ check approve.cedar getPrompt 'MCP::Prompt::"example/summarize"'
ALLOW by policy3
$ check approve.cedar invokePrimordial 'MCP::Primordial::"code-mode"'
DENY (no permit matched)
$ check approve.cedar register 'MCP::Server::"playwright"'
DENY (no permit matched)
```

- **`example` registers, `copy` doesn't.** Same URL, other name. "Matching both the name and identity URL establishes a canonical registration. It prevents a developer from registering another endpoint under the approved name or registering the approved endpoint under another name" (from the docs).
- **`search` is allowed, `delete_page` needs approval.** `search` declares `readOnly: true`. `delete_page` is `false`, so the fifth statement matches, and its annotation turns the Allow into an approval. A tool that didn't declare the hint would get `readOnly` `false` and need approval too.
- **Nothing from `copy`.** Its tools are in another server. Even if `copy` had been registered before this policy, the allowlist gives its tools nothing.
- **`code-mode` is denied.** An allowlist that wants the gateway's own tools has to permit `invokePrimordial` for them.
- **`playwright` is denied.** No permit names it. That's what default deny buys an allowlist.

### Require confirmation

When a request matches a `@requireApproval` permit and nothing forbids it, "the gateway sends an `elicitation/create` request to the same MCP client session that made the governed request" (from the docs). The person running the agent sees a prompt with the annotation's text as its reason. The flow (from the docs):

1. The agent sends a governed request, and the gateway evaluates it.
2. A normal permit forwards it. No permit, or a matching forbid, denies it.
3. An annotated permit sends the elicitation. If the client doesn't return an explicit confirmation, whether because it declined, it doesn't support elicitation, or something failed, the request is denied.
4. On confirmation, "the gateway re-evaluates the request with a digest that binds the response to the evaluated authorization request" (from the docs). If that allows it, it's forwarded. If the request is now denied, or it changed, it's denied.

The prompt "doesn't include raw tool arguments", and "Each matching request requires a new confirmation" (from the docs). Read the trust model carefully:

- "It doesn't create administrator approval or separation of duties. An autonomous MCP client can respond to an in-protocol elicitation programmatically. Use `forbid` for operations that must never run" (from the docs). It's a speed bump for a human at the keyboard, not a control against a determined agent.
- `sbx mcp add` "can't present an elicitation, so a registration permit with `@requireApproval` results in a denial" (from the docs).
- "Tool calls made from an execution context that can't relay an elicitation, including calls from inside `code-mode`, are also denied" (from the docs).
- "Only the exact annotation name `@requireApproval` applies approval behavior. Other annotation names, such as `@requireConsent` or `@requireConfirmation`, don't require approval" (from the docs). A misspelled annotation is legal Cedar and turns the statement into a plain permit.

### Withdraw a server

To take back a server that broader rules permit, "block it at registration and at use time" (from the docs). `withdraw.cedar` is the docs' five forbids:

```plaintext
forbid (principal, action == MCP::Action::"register", resource)
when { resource.identityURL == "https://mcp.example.com/mcp" };

forbid (principal, action == MCP::Action::"invokeTool", resource)
when { resource in MCP::Server::"example" };

forbid (principal, action == MCP::Action::"readResource", resource)
when { resource in MCP::Server::"example" };

forbid (principal, action == MCP::Action::"getPrompt", resource)
when { resource in MCP::Server::"example" };

forbid (principal, action == MCP::Action::"invokePrimordial", resource)
when { resource in MCP::Primordial::"example-authorize" };
```

The registration forbid matches the URL, so no name can register the endpoint again. The next three cover use under the name `example`. The last covers the OAuth helper, which is "a built-in gateway tool, not a child of the registered server" (from the docs). Added to the allowlist:

```console runnable
$ cat approve.cedar withdraw.cedar > both.cedar
$ check both.cedar register 'MCP::Server::"example"'
DENY by policy5
$ check both.cedar invokeTool 'MCP::Tool::"example/search"'
DENY by policy6
$ check both.cedar invokeTool 'MCP::Tool::"example/delete_page"'
DENY by policy6
$ check both.cedar invokeTool 'MCP::Tool::"copy/delete_page"'
DENY (no permit matched)
$ check both.cedar readResource 'MCP::Resource::"example/guide"'
DENY by policy7
$ check both.cedar invokePrimordial 'MCP::Primordial::"example-authorize"'
DENY by policy9
```

The five permits are `policy0` to `policy4`, so the forbids are `policy5` to `policy9`. The forbids beat every permit, the approval permit too: `delete_page` is now a plain Deny, with no prompt. `copy` was denied already, by default. The registration itself "remains saved and can still be listed or loaded" (from the docs). The use-time forbids are what stop it.

In a blocklist the second name matters. `open.cedar` is the actionless permit plus the docs' rule against host-run servers:

```plaintext
permit (principal, action, resource);

forbid (principal, action == MCP::Action::"register", resource)
when { resource.type == "local-stdio" };
```

```console runnable
$ check open.cedar register 'MCP::Server::"playwright"'
DENY by policy1
$ check open.cedar register 'MCP::Server::"example"'
ALLOW by policy0
$ check open.cedar invokePrimordial 'MCP::Primordial::"code-mode"'
ALLOW by policy0
$ cat open.cedar withdraw.cedar > open-withdraw.cedar
$ check open-withdraw.cedar invokeTool 'MCP::Tool::"example/delete_page"'
DENY by policy3
$ check open-withdraw.cedar invokeTool 'MCP::Tool::"copy/delete_page"'
ALLOW by policy0
```

`playwright` is `local-stdio`, which runs on the host outside the sandbox VM, so the forbid stops it. `example` and `code-mode` fall under the permit-all. Withdrawing `example` stops `example`'s `delete_page`, but the same tool on the same endpoint under the name `copy` is still allowed. The docs' warning, demonstrated: "If the server was registered under other names, add use-time rules for those names as well."

Approval layers onto a blocklist the same way. Take the approval statement alone, from its line to the end of `approve.cedar`:

```console runnable
$ sed -n '/@requireApproval/,$p' approve.cedar > approval.cedar
$ cat open.cedar approval.cedar > open-approval.cedar
$ check open-approval.cedar invokeTool 'MCP::Tool::"example/delete_page"'
APPROVAL (non-read-only tool call) by policy0, policy2
$ check open-approval.cedar invokeTool 'MCP::Tool::"example/search"'
ALLOW by policy0
```

`sed -n '/…/,$p'` prints from the first line that matches to the last line. Both permits matched `delete_page`, and the annotated one wins.

### Arguments and time

`context.args` holds a tool call's arguments. The docs' guarded rule, as `expense.cedar`:

```plaintext
permit (principal, action == MCP::Action::"invokeTool", resource)
when {
  resource.name == "approve_expense" &&
  context has args &&
  context.args has amount &&
  context.args.amount <= 500
};
```

`has` tests that an attribute exists. Cedar's `&&` stops at the first false, so `context.args.amount` is only read once both exist. The fourth argument to `check` is the context:

```console runnable
$ check expense.cedar invokeTool 'MCP::Tool::"example/approve_expense"' '{"args": {"amount": 120}}'
ALLOW by policy0
$ check expense.cedar invokeTool 'MCP::Tool::"example/approve_expense"' '{"args": {"amount": 900}}'
DENY (no permit matched)
$ check expense.cedar invokeTool 'MCP::Tool::"example/approve_expense"' '{"args": {"note": "lunch"}}'
DENY (no permit matched)
$ check expense.cedar invokeTool 'MCP::Tool::"example/approve_expense"'
DENY (no permit matched)
```

120 passes and 900 doesn't. The last two have no `amount` at all, and the permit doesn't match. That's the safe direction: "A `permit` gated on missing arguments doesn't match, so the request falls to default deny. A `forbid` gated on missing arguments doesn't match, so it doesn't block the request" (from the docs). A forbid on `amount > 500` would let a call with no `amount` through. "Only object-shaped tool arguments are represented in `context.args`. Unsupported or malformed arguments are omitted" (from the docs), so an agent that sends odd arguments gets a missing `args`, never a crash.

`context.request_time` has the same trap at registration, where it doesn't exist. `time.cedar` uses it bare, and `timeguard.cedar` guards it:

```plaintext
permit (principal, action == MCP::Action::"register", resource)
when { context.request_time > datetime("2026-01-01T00:00:00Z") };
```

```plaintext
permit (principal, action == MCP::Action::"register", resource)
when { context has request_time && context.request_time > datetime("2026-01-01T00:00:00Z") };
```

`datetime("…")` makes a Cedar datetime from an ISO 8601 string, so `>` compares times.

```console runnable
$ check time.cedar register 'MCP::Server::"example"'
invalid: for policy `policy0`, attribute `request_time` in context for MCP::Action::"register" not found
$ check timeguard.cedar register 'MCP::Server::"example"'
DENY (no permit matched)
```

The lab's schema declares no context, so its validator refuses any unguarded `context.…`, for every action. That's stricter than Docker. `timeguard.cedar` passes validation and is denied: a register request carries no `request_time`. Docker's rule: "A registration `permit` conditioned on `context.request_time` doesn't match, so the registration falls to default deny" (from the docs).

### Matching strings

`like` is Cedar's pattern match. `docs-guide.cedar`:

```plaintext
permit (principal, action == MCP::Action::"readResource", resource)
when { resource.uri like "*/docs/*" };
```

```console runnable
$ check docs-guide.cedar readResource 'MCP::Resource::"example/guide"'
ALLOW by policy0
```

`https://mcp.example.com/docs/guide.md` matches. In Cedar, `like` "uses `*` as its wildcard, matches the full string, treats `?` as a literal character, and treats `\*` as a literal asterisk" (from the docs). Without the leading `*`, the pattern would have to match from the first character. And unlike network patterns, `?` isn't a wildcard here. "Use `.contains()` only on set attributes, such as `resource.args`. On string attributes, use `like`" (from the docs): `resource.args.contains("@playwright/mcp")`.

### When a policy is wrong

The validator catches mistakes a person makes. Three files, one statement each. `api-example.cedar`:

```plaintext
permit(principal, action == MCP::Action::"call_tool", resource is MCP::Tool);
```

`typo.cedar`:

```plaintext
permit (principal, action == MCP::Action::"invokeTool", resource)
when { resource.readonly == true };
```

`role.cedar`:

```plaintext
permit (principal, action == MCP::Action::"invokeTool", resource)
when { principal.role == "admin" };
```

```console runnable
$ check api-example.cedar invokeTool 'MCP::Tool::"example/search"'
invalid: for policy `policy0`, unrecognized action `MCP::Action::"call_tool"`; for policy `policy0`, unable to find an applicable action given the policy scope constraints
$ check typo.cedar invokeTool 'MCP::Tool::"example/search"'
invalid: for policy `policy0`, attribute `readonly` on entity type `MCP::Tool` not found
$ check role.cedar invokeTool 'MCP::Tool::"example/search"'
invalid: for policy `policy0`, attribute `role` on entity type `MCP::Session` not found
```

- **`api-example.cedar`** is the API spec's own example text. There's no `call_tool` action in the schema. The name is `invokeTool`. `resource is MCP::Tool` is a type test, which is fine. Copy actions from the schema, not from examples.
- **`typo.cedar`** says `resource.readonly`. Attributes are case-sensitive: it's `readOnly`.
- **`role.cedar`** tests `principal.role == "admin"`. Sessions have no attributes. Scope policies to teams instead.

What if a mistake gets past a check? Cedar's rule is that a statement which errors while it's evaluated is skipped. One more file, `raw.py`, evaluates without validating first:

```python
import json, sys, cedarpy

# python raw.py POLICIES ACTION RESOURCE: evaluate without validating first
policies = open(sys.argv[1]).read()
request = {"principal": 'MCP::Session::"s1"', "action": f'MCP::Action::"{sys.argv[2]}"',
           "resource": sys.argv[3], "context": {}}
result = cedarpy.is_authorized(request, policies, json.load(open("entities.json")))
print(result.decision, result.diagnostics.reasons)
for error in result.diagnostics.errors:
    print("error:", error)
```

`forbid-typo.cedar` is a blocklist with one misspelled forbid:

```plaintext
permit (principal, action, resource);

forbid (principal, action == MCP::Action::"invokeTool", resource)
when { resource.destructve == true };
```

```console runnable
$ raw() { docker run --rm -v "$PWD":/w --entrypoint python lab/cedar raw.py "$@"; }
$ raw typo.cedar invokeTool 'MCP::Tool::"example/search"'
Decision.Deny []
error: error while evaluating policy `policy0`: `MCP::Tool::"example/search"` does not have the attribute `readonly`
$ raw forbid-typo.cedar invokeTool 'MCP::Tool::"example/delete_page"'
Decision.Allow ['policy0']
error: error while evaluating policy `policy1`: `MCP::Tool::"example/delete_page"` does not have the attribute `destructve`
$ check forbid-typo.cedar invokeTool 'MCP::Tool::"example/delete_page"'
invalid: for policy `policy1`, attribute `destructve` on entity type `MCP::Tool` not found
```

`--entrypoint python` replaces the image's entrypoint, so the container runs `python raw.py …`. A broken permit fails closed: nothing is allowed that it would have allowed. A broken forbid fails open: the destructive `delete_page` went through, with the error only in the diagnostics. That's why policies go through a validator before they go live, and why a guardrail forbid deserves a test that it actually denies.

### What MCP policy can't do

The docs' limitations, in short:

- Listings aren't gated. `listTools` and `listResources` can show things a call will be denied.
- Approval needs a client that can show an elicitation. `code-mode` calls and `sbx mcp add` can't.
- Registration policy doesn't remove registrations or stop loaded servers. Use-time rules do that.
- `resource.command` and `resource.args` are empty when a registration has no command details, as with remote servers and metadata-resolved local ones. "Use `resource.type == "local-stdio"` to match host-run servers independently of command details" (from the docs).
- Principal-based rules don't take effect. Use organization and team scope.
- "Server groups aren't supported in MCP policy. Reference servers individually" (from the docs).

```quiz
id: gov-cedar
question: "A blocklist is `permit (principal, action, resource);` plus `forbid (principal, action == MCP::Action::\"invokeTool\", resource) when { resource in MCP::Server::\"notion\" && resource.destructive == true };`. The Notion server was also registered as `notion-work`, and one of its tools declares no annotations. Which call is blocked?"
options:
  - text: "The unannotated tool, called through `notion`"
    correct: true
  - text: "The unannotated tool, called through `notion-work`"
    why: "At use time, tools are associated with the registered name. The forbid names only `notion`, so under `notion-work` the permit-all applies."
  - text: "Neither: an undeclared hint makes `resource.destructive` an error, so the forbid is skipped"
    why: "An undeclared hint isn't missing. `destructive` defaults to `true` when a tool doesn't declare it."
  - text: "Both: the forbid follows the server's identity URL"
    why: "`resource in MCP::Server::\"notion\"` matches the registered name. Only a registration rule can follow the endpoint, through the server's `identityURL`, and registration rules don't govern use."
explain: "`destructive` defaults to `true`, so the forbid matches through `notion`. It doesn't match through `notion-work`, the same server under another name. Withdraw use by adding the same forbid for every registered name."
```

## Monitoring

Two commands show what's in force on a machine, whatever its source. `sbx policy ls` lists the rules and `sbx policy log` lists the traffic. Both ask the daemon, so on the node they stop at the 401, and the outputs below are the docs'.

### sbx policy ls

The docs' listing, with no organization governance:

```console runnable
$ sbx policy ls
POLICY                                 SOURCE   APPLIES TO          SUMMARY
local-policy                           local    all                 network: 42 allow, 1 deny; filesystem read: 1 allow; filesystem write: 1 allow
1b2633ea-e604-48bb-a5e6-3ac86ba383fe   kit      sandbox:my-sandbox  network: 3 allow
```

| Column | Shows (from the docs) |
|---|---|
| `POLICY` | The policy's name. `local-policy` is the one in `governor.db` |
| `SOURCE` | `local` for a preset or rules you added, `kit` for a kit, `org` for your organization |
| `APPLIES TO` | `all` for global, `sandbox:<name>` for one sandbox, or a profile name for sandboxes using that profile |
| `SUMMARY` | Rule entries by type and decision. "A rule that names several destinations contributes one entry per destination" |

That last point explains the numbers. Balanced's six network rules hold 194 destinations, and each counts. The kit row is the per-sandbox policy a kit adds, named by an ID.

Filters narrow it: `--source local|org|kit`, `--decision allow|deny`, `--type all|network|http|filesystem`, `--protocol tcp|udp`, `--profile` for one governance profile, and a sandbox name as the argument, which shows "global policies and those scoped to that sandbox" (from the docs). `--created-via` picks rules by how they were made: `default`, `added`, `provisioned` or `approval`. The preset rules carry `"mechanism": "default"` in `governor.db`, and the help's example for `approval` is "List persistent rules created from approval prompts". The CLI checks each value:

```console runnable
$ sbx policy ls --type bogus
error: invalid argument "bogus" for "--type" flag: invalid type "bogus": must be one of: all, network, http, filesystem
  try: sbx policy ls --help
$ sbx policy ls --source bogus
error: invalid argument "bogus" for "--source" flag: invalid source "bogus": must be one of: local, org, kit
  try: sbx policy ls --help
$ sbx policy ls --created-via bogus
error: invalid argument "bogus" for "--created-via" flag: invalid creation method "bogus": must be one of: default, added, provisioned, approval
  try: sbx policy ls --help
```

`--wide` switches to rule rows: "the detailed rule-level table with separate POLICY, POLICY_ID, RULE, and RULE_ID columns plus resources, status, and rule metadata" (from the help), with `METHOD` and `PATH` for HTTP rules. `--json` prints "the filtered daemon response" (from the help). When a listing includes HTTP rules, the summary labels each count by layer: `L4` for entries that match a whole destination and `L7` for those that also match a method and path. The docs' example:

```console runnable
$ sbx policy ls
POLICY         SOURCE   APPLIES TO   SUMMARY
local-policy   local    all          network: 2 allow (L4), 1 deny (L7)
```

Without an HTTP rule in the listing, the labels go: "a filtered listing with no HTTP rules shows an unlabeled count, such as `network: 42 allow`" (from the docs).

### Under organization governance

When an organization governs the machine, the listing starts with a status line (from the docs):

```console runnable
$ sbx policy ls
Governance: Managed by my-org | Sync: OK, last synced 08:21:01 | Hidden: 9 inactive rules. Show with: sbx policy ls --include-inactive

POLICY               SOURCE   APPLIES TO   SUMMARY
default filesystem   org      all          filesystem read: 2 allow; filesystem write: 7 allow, 2 deny
default network      org      all          network: 38 allow, 4 deny
```

- **`Governance`** names the organization. This line is how a developer tells that their local allows are off.
- **`Sync`** "confirms the daemon has pulled the latest rules. If the sync state shows an error or a stale timestamp, the daemon may not have the most recent org policy. Run `sbx policy reset` to force a fresh pull" (from the docs).
- **`Hidden`** counts inactive rules: the local and kit allows that aren't evaluated.

`--include-inactive` shows them, with a `STATUS` column (from the docs):

```console runnable
$ sbx policy ls --include-inactive
Governance: Managed by my-org | Sync: OK, last synced 08:41:06

POLICY                       SOURCE   APPLIES TO   SUMMARY                                                    STATUS
default filesystem           org      all          filesystem read: 2 allow; filesystem write: 7 allow, 2 deny   active
default network              org      all          network: 38 allow, 4 deny                                   active
default-fs-read-allow-all    local    all          filesystem read: 1 allow                                    inactive
default-fs-write-allow-all   local    all          filesystem write: 1 allow                                   inactive
```

The two filesystem rules you read in `governor.db` are there, inactive. Local and kit denies "stay active and aren't hidden" (from the docs).

One more state: "If Docker can't determine which organization governs your account, policy output shows `Governance: Unresolved`" (from the docs), for example when the account belongs to several organizations that have governance. "Policy enforcement fails closed until the conflict is resolved, so local allow rules can't grant access" (from the docs). Only the organizations' admins can fix it.

`sbx policy inspect` takes one policy or rule, by ID or name, and lists "every resource with its decision, rule, and status, plus a rule table showing each rule's RULE_ID, whether it is editable, and either the exact removal command or the reason it is read-only" (from the help). `--json` gives the same for scripts.

### sbx policy log

`sbx policy log` shows "which hosts your sandboxes have contacted and which rules matched" (from the docs):

```console runnable
$ sbx policy log
Blocked requests:
SANDBOX      TYPE     HOST                   PROXY        RULE            REASON         LAST SEEN        COUNT
my-sandbox   network  blocked.example.com    transparent  domain-blocked  default-deny   10:15:25 29-Jan  1

Allowed requests:
SANDBOX      TYPE     HOST                   PROXY          RULE             REASON   LAST SEEN        COUNT
my-sandbox   network  api.anthropic.com      forward        domain-allowed            10:15:23 29-Jan  42
my-sandbox   network  registry.npmjs.org     forward-bypass domain-allowed            10:15:20 29-Jan  18
my-sandbox   network  app.example.com        browser-open                             10:15:10 29-Jan  1
```

Requests are grouped by host, with the last time seen and a count. `RULE` is the rule that matched and `REASON` adds context "when the daemon records one" (from the docs): `default-deny` means nothing allowed it. `PROXY` says how the request left the sandbox (from the docs):

| `PROXY` | Means |
|---|---|
| `forward` | "Routed through the forward proxy. Supports credential injection" |
| `forward-bypass` | "Routed through the forward proxy without credential injection" |
| `transparent` | "Intercepted by the transparent proxy. Policy is enforced but credential injection is not available" |
| `network` | "Non-HTTP traffic. TCP and experimental UDP egress follow network policy. ICMP is blocked" |
| `browser-open` | "A sandbox process requested opening a URL in the host browser. Policy is enforced before opening the URL" |

So a tool that ignores the proxy variables still gets policy, through the transparent proxy, but gets no injected credentials. Filter by passing a sandbox name, and use `--limit N`, `--json`, or `-q` for the entries alone. `--type` accepts `filesystem`, then refuses it:

```console runnable
$ sbx policy log --type filesystem
error: filesystem policy log entries are not supported yet
  try: sbx policy log --help
```

The log records network traffic only, and shows neither HTTP methods nor paths. Mount decisions and method-level denials reach the audit log instead.

## Audit logs

**AI Governance Audit Logs** "record Docker AI Governance activity for your organization. Each record captures the principal, action, target, decision, and time for a governance event" (from the docs). "Records contain metadata only. They don't contain prompt content, agent output, or parameter values" (from the docs).

They come with the plan. An organization needs the AI Governance plan, "An enforced organization governance policy", an organization account, and an owner or a custom role with AI Governance audit permissions to configure them (from the docs). And "Docker Sandboxes send audit records only for signed-in users who have an AI Governance license and are governed by an enforced centralized organization policy" (from the docs). Personal accounts aren't supported.

### Two ways to deliver

| Mode | Where records go | Powers |
|---|---|---|
| **Local disk** | JSON Lines files on each host, written by the sandbox daemon | Host-local retention, air-gapped collection, your own log shipper |
| **Docker Cloud** | Docker's cloud | The hosted audit log view, CSV export and SIEM forwarding |

They're independent, and you can use both. "Cloud delivery is on by default when AI Governance is enabled" (from the docs), except for organizations that used local audit logging before hosted logs existed, which "start with cloud delivery off until an owner opts in" (from the docs). To change it: Docker Home, your organization, **AI Platform** > **Audit logs** > **Audit Delivery**, pick one or both, and save. "To keep records local to your hosts, turn off **Docker Cloud** and keep **Local disk** on" (from the docs).

With Docker Cloud selected, two retention fields appear (from the docs):

| Field | What it sets | Default |
|---|---|---|
| Searchable retention (days) | How long events stay searchable in the hosted view | 90 days |
| Archive retention (days) | How long events are kept in long-term archive | 90 days |

"Archive retention must be greater than or equal to searchable retention" (from the docs), and shortening either doesn't delete records already kept. **History** lists every change to delivery and retention: who, when, and the before and after values.

### Local records, on the node

The docs' local paths:

| OS | Default path |
|---|---|
| macOS | `~/Library/Logs/com.docker.sandboxes/sandboxes/auditkit/` |
| Linux | `${XDG_STATE_HOME:-~/.local/state}/sandboxes/sandboxes/auditkit/` |
| Windows | `%LOCALAPPDATA%\DockerSandboxes\sandboxes\logs\auditkit\` |

"The daemon writes audit records, not the CLI" (from the docs). The lab container isn't signed in and has no organization, so by the docs it should have written nothing. It had written this, in `~/.local/state/sandboxes/sandboxes/auditkit`:

```console runnable
$ ls -l
total 28
-rw------- 1 root root 388 Sep 29 05:38 audit-2026-09-29T05-38-06Z-0dcc21f4-8447-4fac-985f-fe6782d23f81-000001.jsonl
-rw------- 1 root root 776 Sep 29 06:04 audit-2026-09-29T06-04-42Z-0b7cb53e-6cdd-487e-bc13-11d1c29011c5-000001.jsonl
-rw------- 1 root root 388 Sep 29 06:04 audit-2026-09-29T06-04-42Z-0dcc21f4-8447-4fac-985f-fe6782d23f81-000002.jsonl
-rw------- 1 root root 776 Sep 29 06:05 audit-2026-09-29T06-05-13Z-972305db-9e50-4e63-b6f0-1459683cc6b0-000001.jsonl
-rw------- 1 root root 388 Sep 29 06:05 audit-2026-09-29T06-05-45Z-cbea5bf0-7b24-4ea4-97da-acb35518e42f-000001.jsonl
-rw------- 1 root root 388 Sep 29 06:13 audit-2026-09-29T06-13-44Z-cbea5bf0-7b24-4ea4-97da-acb35518e42f-000002.jsonl
-rw------- 1 root root 388 Sep 29 06:14 audit-2026-09-29T06-14-14Z-743899df-6c19-4a6f-80e0-24d71e5d5fbc-000001.tmp
-rw------- 1 root root   0 Sep 29 06:14 audit-743899df-6c19-4a6f-80e0-24d71e5d5fbc.lock
```

- **The names** follow "`audit-<utc-timestamp>-<process-uuid>-<seq>.jsonl`" (from the docs). The UUID is the daemon process. `0dcc21f4…` wrote `-000001` at 05:38 and `-000002` at 06:04, when it stopped. Each `policy reset` stopped a daemon, and the next command started a new one with a new UUID.
- **`.tmp`** is the running daemon's open file. "The daemon writes in-progress records to a temporary `.tmp` file and finalizes it into a `.jsonl` file by atomic rename" (from the docs), at "5 minutes, 1000 events, or 50 MiB, whichever comes first", and at a clean shutdown. "Only `.jsonl` files are complete" (from the docs).
- **`.lock`** is empty. Its name has the running daemon's UUID, `743899df…`, the same as the `.tmp`.
- **Mode `-rw-------`**, readable by the owner only.

Every record:

```console runnable
$ cat *.jsonl | jq -c "{timestamp, category, action_type, session, audit_session_id}"
{"timestamp":"2026-09-29T05:38:06.393370504Z","category":"AUDIT_CATEGORY_MANAGEMENT","action_type":"session","session":{"lifecycle":"SESSION_LIFECYCLE_CREATE"},"audit_session_id":"d447070d-9da2-43b8-b5b5-af2d9753f0f2"}
{"timestamp":"2026-09-29T06:04:42.754706007Z","category":"AUDIT_CATEGORY_MANAGEMENT","action_type":"session","session":{"lifecycle":"SESSION_LIFECYCLE_CREATE"},"audit_session_id":"23c4b216-d663-44fe-becb-f743482eb523"}
{"timestamp":"2026-09-29T06:04:43.452891215Z","category":"AUDIT_CATEGORY_MANAGEMENT","action_type":"session","session":{"lifecycle":"SESSION_LIFECYCLE_DELETE"},"audit_session_id":"23c4b216-d663-44fe-becb-f743482eb523"}
{"timestamp":"2026-09-29T06:04:42.467051673Z","category":"AUDIT_CATEGORY_MANAGEMENT","action_type":"session","session":{"lifecycle":"SESSION_LIFECYCLE_DELETE"},"audit_session_id":"d447070d-9da2-43b8-b5b5-af2d9753f0f2"}
{"timestamp":"2026-09-29T06:05:13.639141965Z","category":"AUDIT_CATEGORY_MANAGEMENT","action_type":"session","session":{"lifecycle":"SESSION_LIFECYCLE_CREATE"},"audit_session_id":"8075bab9-c7ce-4ef1-aaaf-c160d5478025"}
{"timestamp":"2026-09-29T06:05:14.830241716Z","category":"AUDIT_CATEGORY_MANAGEMENT","action_type":"session","session":{"lifecycle":"SESSION_LIFECYCLE_DELETE"},"audit_session_id":"8075bab9-c7ce-4ef1-aaaf-c160d5478025"}
{"timestamp":"2026-09-29T06:05:45.044437841Z","category":"AUDIT_CATEGORY_MANAGEMENT","action_type":"session","session":{"lifecycle":"SESSION_LIFECYCLE_CREATE"},"audit_session_id":"799afc63-6407-4e86-87a7-ef8349d9cdae"}
{"timestamp":"2026-09-29T06:13:44.353206424Z","category":"AUDIT_CATEGORY_MANAGEMENT","action_type":"session","session":{"lifecycle":"SESSION_LIFECYCLE_DELETE"},"audit_session_id":"799afc63-6407-4e86-87a7-ef8349d9cdae"}
```

`jq -c` prints each object on one line, and `{timestamp, category, …}` keeps only those keys. These are session lifecycle records, which "mark the start and end of each daemon run" (from the docs): a `CREATE` when a daemon starts and a `DELETE` when it stops, with one `audit_session_id` per run. `cat *.jsonl` reads the files in name order, which is why a `DELETE` at 06:04:42.46 comes after a `CREATE` at 06:04:42.75. Sort by `timestamp`, not by file. There are no evaluation records: nothing was evaluated for a signed-in, governed user. One whole record:

```console runnable
$ jq . "$(ls *.jsonl | head -n 1)"
{
  "audit_event_id": "ecceca54-e815-4ac0-bb53-6e3a49f57dce",
  "timestamp": "2026-09-29T05:38:06.393370504Z",
  "schema_version": "1.216.0",
  "category": "AUDIT_CATEGORY_MANAGEMENT",
  "audit_session_id": "d447070d-9da2-43b8-b5b5-af2d9753f0f2",
  "os": "linux",
  "app_version": "v0.46.0",
  "client_name": "sbx",
  "hostname": "node1",
  "action_type": "session",
  "session": {
    "lifecycle": "SESSION_LIFECYCLE_CREATE"
  }
}
```

No `username`, `user_email` or `org_id`: there's no user. `schema_version` is `1.216.0`, while the docs' sample says `1.82.0`. The schema moves fast, which is why the reference says of `schema_version`: "Pin SIEM field mappings to this value" (from the docs).

The docs' sample of the record that matters, a denied connection:

```json
{
  "audit_event_id": "95e7257f-93c9-4f29-bde7-88830e2dae80",
  "timestamp": "2026-05-28T19:15:00.728933Z",
  "schema_version": "1.82.0",
  "category": "AUDIT_CATEGORY_EVALUATION",
  "decision": "AUDIT_DECISION_DENY",
  "username": "jordandoe",
  "user_email": "jordandoe@example.com",
  "org_id": "9f8e7d6c-5b4a-3210-fedc-ba9876543210",
  "org_name": "Acme Inc",
  "audit_session_id": "8a3bc076-79d0-4502-baf3-cc6ad35fb578",
  "resource_id": "example.com:443",
  "os": "macos",
  "app_version": "v0.31.0",
  "client_name": "sbx",
  "hostname": "host-machine",
  "deny_reason": [
    "no applicable policies for op(action=net:connect:tcp, resource=net:domain:example.com:443)"
  ],
  "action_type": "network_egress",
  "network_egress": { "protocol": "tcp" },
  "agent": "claude"
}
```

The `deny_reason` uses the same action names as `governor.db`, `net:connect:tcp`, and "no applicable policies" is default deny. `action_type` says which object carries the details, here `network_egress`.

"Sandboxes never delete `.jsonl` files" (from the docs), so retention is yours. Point a shipper, such as the Splunk Universal Forwarder, Filebeat or CrowdStrike Falcon LogScale, at the directory and have it "collect `.jsonl` files only" (from the docs). The rename means a collector never sees a half-written record.

### The record reference

The fields a record can carry (from the docs):

| Field | Holds |
|---|---|
| `audit_event_id` | A unique ID for the event |
| `timestamp` | UTC time Docker recorded it |
| `schema_version` | The record schema's version. Pin mappings to it |
| `category` | `AUDIT_CATEGORY_MANAGEMENT`, `AUDIT_CATEGORY_EVALUATION` or `AUDIT_CATEGORY_EXECUTION` |
| `decision` | The governance decision, on evaluation records |
| `username`, `user_email` | The signed-in Docker user |
| `org_id`, `org_name` | The organization whose policy is in effect |
| `audit_session_id` | The daemon session that produced it |
| `resource_id` | The target: a host and port, a file path or a tool |
| `os`, `app_version`, `client_name`, `hostname` | Where it came from. `client_name` is `sbx` for Docker Sandboxes |
| `deny_reason` | Why a denied request was blocked |
| `action_type` | Which action-specific object is in the record |
| `agent` | The AI agent, when Docker knows it |

Categories: **management** is "Session lifecycle, policy sync, and configuration events", **evaluation** is "Governance policy decisions, such as allow, deny, or consent", and **execution** is "Outcomes after an evaluated action runs" (from the docs). Decisions: `AUDIT_DECISION_ALLOW`, `AUDIT_DECISION_DENY`, `AUDIT_DECISION_APPROVAL_REQUIRED` (consent was asked for), and `AUDIT_DECISION_APPROVED` or `AUDIT_DECISION_REJECTED` (the answer). The `@requireApproval` flow is where the last three come from.

`action_type` has fifteen values (from the docs):

| Group | Values |
|---|---|
| Sessions and policy | `session`, `policy_sync`, `policy_action` |
| Evaluations | `network_egress`, `filesystem_mount`, `tool_invocation`, `resource_read`, `server_registration`, `prompt` |
| Executions | `network_execution`, `filesystem_execution`, `tool_execution`, `resource_execution` |
| Other metadata | `pii_detection` ("a data detection result"), `c_score_report` ("a C-score report") |

"Parameter keys may appear when they help identify an action" (from the docs), but never their values.

### The hosted view, CSV and SIEM

With cloud delivery on, **AI Platform** > **Audit logs** > **Audit Events** in Docker Home shows tiles for total, allowed, denied and consent-required events, and a table (from the docs):

| Column | Shows |
|---|---|
| Time | When Docker recorded the event |
| Event | The event type or policy action |
| Principal | The Docker user |
| Resource | The target: a domain, file path or tool |
| Decision | Allow, deny or consent |
| Agent | The AI agent, when Docker knows it |

Filter by decision and time range, and search by principal, resource, event type or agent. **Export** makes a CSV of the filtered events: "CSV exports include up to 1 000 000 rows. Download links expire after 24 hours" (from the docs).

**SIEM forwarding** sends events on to your security platform, and "Docker verifies the endpoint is reachable with the supplied credential before saving" (from the docs). The destinations (from the docs):

| Destination | Needs |
|---|---|
| Splunk Cloud (HEC) | The HEC ingest URL and an HEC token, optionally an index |
| Dynatrace | The Log Ingest API URL and an API token with the `logs.ingest` scope |
| Datadog | The logs intake URL for your Datadog site and an API key |
| Sumo Logic | An HTTP Source URL and an auth token |

Two conditions: "SIEM forwarding requires Docker Sandboxes 0.39.0 or later. Earlier versions don't deliver audit records to a SIEM destination, even when forwarding is configured", and it "requires Docker Cloud delivery to be enabled" (from the docs). Add one under **Audit logs** > **Export & Connectors** > **Add destination**. Each destination can be edited, toggled off or deleted, and deleting "permanently removes the endpoint and its stored credential" (from the docs).

## Sign-in enforcement

Organization policy governs a user who signs in with an organization account. A developer who signs in with a personal account escapes it. **Sign-in enforcement** "restricts Docker Sandboxes to users who are members of specific Docker organizations" (from the docs), and it's set on the machine, "where users can't override it" (from the docs).

How it works (from the docs):

1. An admin deploys a configuration to managed machines, through MDM, Group Policy or configuration management, listing the allowed organizations.
2. The user runs `sbx login` and authenticates. "Credentials are saved temporarily, then Docker Sandboxes calls the Docker API to verify organization membership."
3. A member of at least one allowed organization is signed in.
4. Anyone else has the credentials revoked at once, and sees an error listing the required organizations.

"`sbx login` and `sbx logout` always run regardless of organization membership. Other commands require a valid signed-in session" (from the docs).

### The configuration

Every platform stores the same four fields. The docs' JSON form:

```json
{
  "allowedOrgs": ["docker", "acme-corp"],
  "adminEmail": "it-security@acme-corp.com",
  "adminURL": "https://acme-corp.atlassian.net/servicedesk/it",
  "adminName": "ACME IT Security Team"
}
```

| Field | Type | Required | Is (from the docs) |
|---|---|---|---|
| `allowedOrgs` | list of strings | Yes | Organization slugs. "The user must be a member of at least one. Matching is case-insensitive." |
| `adminName` | string | No | A display name in the denial message |
| `adminEmail` | string | No | A contact email in the denial message |
| `adminURL` | string | No | A help desk or access-request URL in the denial message |

"If `allowedOrgs` is empty or missing, enforcement is inactive and any authenticated user can use Docker Sandboxes" (from the docs). Each platform reads it from a place ordinary users can't write.

**macOS** uses the managed preferences domain `com.docker.sbx`, deployed by an MDM such as Jamf or Intune as a custom configuration profile. "MDM-deployed profiles take precedence over user-level preferences and can only be removed by removing the device from MDM management" (from the docs). The docs' `.mobileconfig` payload:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>PayloadContent</key>
  <array>
    <dict>
      <key>PayloadType</key>
      <string>com.apple.ManagedClient.preferences</string>
      <key>PayloadVersion</key>
      <integer>1</integer>
      <key>PayloadIdentifier</key>
      <string>com.docker.sbx.policy</string>
      <key>PayloadUUID</key>
      <string><!-- generate a UUID --></string>
      <key>PayloadEnabled</key>
      <true/>
      <key>PayloadDisplayName</key>
      <string>Docker Sandboxes Policy</string>
      <key>PayloadContent</key>
      <dict>
        <key>com.docker.sbx</key>
        <dict>
          <key>Forced</key>
          <array>
            <dict>
              <key>mcx_preference_settings</key>
              <dict>
                <key>allowedOrgs</key>
                <array>
                  <string>acme-corp</string>
                </array>
                <key>adminEmail</key>
                <string>it-security@acme-corp.com</string>
                <key>adminURL</key>
                <string>https://acme-corp.atlassian.net/servicedesk/it</string>
                <key>adminName</key>
                <string>ACME IT Security</string>
              </dict>
            </dict>
          </array>
        </dict>
      </dict>
    </dict>
  </array>
</dict>
</plist>
```

The outer `PayloadContent` holds one payload of type `com.apple.ManagedClient.preferences`, the managed-preferences kind. Its own `PayloadContent` names the domain, `com.docker.sbx`, and under `Forced`, the `mcx_preference_settings` are the four fields. `Forced` is what users can't change. `PayloadUUID` needs a fresh UUID, from `uuidgen`. To test without MDM, the docs write the user domain:

```console
$ defaults write com.docker.sbx allowedOrgs -array "acme-corp"
$ defaults write com.docker.sbx adminEmail "it@acme.com"
$ defaults delete com.docker.sbx
```

The last line removes it. That's a test only: "On a managed device, the MDM profile is authoritative and user-level settings in the same domain are ignored" (from the docs).

**Windows** reads registry values under `HKLM:\SOFTWARE\Policies\Docker\SBX`, deployed by Group Policy, Intune or any tool that writes the registry (from the docs):

| Value | Type |
|---|---|
| `allowedOrgs` | `REG_MULTI_SZ`, one slug per string |
| `adminName`, `adminEmail`, `adminURL` | `REG_SZ` |

The docs' test, in an elevated PowerShell:

```powershell
New-Item -Path "HKLM:\SOFTWARE\Policies\Docker\SBX" -Force

New-ItemProperty -Path "HKLM:\SOFTWARE\Policies\Docker\SBX" `
  -Name "allowedOrgs" -Value @("acme-corp") -PropertyType MultiString -Force
New-ItemProperty -Path "HKLM:\SOFTWARE\Policies\Docker\SBX" `
  -Name "adminEmail" -Value "it@acme.com" -PropertyType String -Force
```

Writing `HKLM` needs an administrator, which is the point. The backtick continues a PowerShell line. "Use `New-ItemProperty` to create values with an explicit type; `Set-ItemProperty` doesn't create new values" (from the docs). `Remove-Item -Path "HKLM:\SOFTWARE\Policies\Docker\SBX" -Recurse -Force` removes it.

**Linux** reads `/etc/docker-sbx/config.json`, deployed by Ansible, Puppet, Chef or Salt. The docs' commands:

```console
$ sudo mkdir -p /etc/docker-sbx
$ sudo tee /etc/docker-sbx/config.json <<'EOF'
{"allowedOrgs": ["acme-corp"], "adminEmail": "it@acme.com"}
EOF
$ sudo chown root:root /etc/docker-sbx/config.json
$ sudo chmod 644 /etc/docker-sbx/config.json
```

"The Linux loader fails closed if the file is a symlink, isn't a regular file, isn't owned by root, or is writable by group or other. Any deviation is treated as a configuration error and `sbx login` is denied with a descriptive message" (from the docs). A user who could edit the file could empty `allowedOrgs`, and enforcement would be off.

### When is the file read?

The lab image has `sbx`, so the Linux rules can be tried without an account, in a throwaway container with no network. `~/enf.sh` on the node:

```bash
t(){ echo "\$ $1"; timeout 60 bash -c "$1" 2>&1 | grep -v 'analytics: failed to get machine ID'; echo "[exit ${PIPESTATUS[0]}]"; }
mkdir -p /etc/docker-sbx
printf '{"allowedOrgs": ["acme-corp"], "adminEmail": "it@acme.example"}\n' > /etc/docker-sbx/config.json
t 'chmod 666 /etc/docker-sbx/config.json; ls -l /etc/docker-sbx/config.json'
t 'echo not-a-token | sbx login --username labuser --password-stdin'
t 'chmod 644 /etc/docker-sbx/config.json; echo not-a-token | sbx login --username labuser --password-stdin'
t 'mv /etc/docker-sbx/config.json /etc/docker-sbx/real.json; ln -s real.json /etc/docker-sbx/config.json; echo not-a-token | sbx login --username labuser --password-stdin'
t 'rm /etc/docker-sbx/config.json; mv /etc/docker-sbx/real.json /etc/docker-sbx/config.json; chown 1000 /etc/docker-sbx/config.json; echo not-a-token | sbx login --username labuser --password-stdin'
t 'chown 0 /etc/docker-sbx/config.json; printf "{not json" > /etc/docker-sbx/config.json; echo not-a-token | sbx login --username labuser --password-stdin'
t 'printf "{\"allowedOrgs\": []}" > /etc/docker-sbx/config.json; echo not-a-token | sbx login --username labuser --password-stdin'
t 'sbx ls'
```

`t` prints each command, runs it with a 60-second limit, drops a noisy analytics line, and prints the exit code. `labuser` and `not-a-token` are made up, and the container has no network, so nothing reaches Docker. After one login with the file world-writable and one with it fixed, the file is broken four more ways: a symlink, owned by UID 1000, not JSON, and an empty `allowedOrgs`. Run it:

```console runnable
$ docker run --rm --network none -v /home/learner/enf.sh:/enf.sh:ro lab/sbx:0.46.0 bash /enf.sh
$ chmod 666 /etc/docker-sbx/config.json; ls -l /etc/docker-sbx/config.json
-rw-rw-rw- 1 root root 64 Sep 29 06:06 /etc/docker-sbx/config.json
[exit 0]
$ echo not-a-token | sbx login --username labuser --password-stdin
error: auth login failed: docker login service unavailable: request failed: Post "https://hub.docker.com/v2/auth/token": dial tcp: lookup hub.docker.com on …: dial udp …: connect: network is unreachable
[exit 1]
…
$ sbx ls
error: Not authenticated to Docker
  try: sbx login
[exit 1]
```

(The DNS server's address is elided.) All six logins failed with that same line: world-writable, fixed, symlinked, wrongly owned, not JSON, and empty. `sbx login` went straight to `POST https://hub.docker.com/v2/auth/token`, the token exchange from the API section, and stopped there. None of the errors mentioned the file. That's step 2 of the docs' flow: the membership check, and the configuration it reads, come after authentication. A broken file doesn't stop a login early. It denies the login once Docker has accepted the credentials. And `sbx ls` without a session is refused, as the docs say.

### What a denied user sees

The docs' two messages. With no contact fields:

```text
Access denied: Your administrator requires you to be logged into an account
that is a member of one of the following Docker organizations:
  - acme-corp

Sign in with an account that belongs to one of these organizations, or
contact your administrator for access.
```

With them:

```text
Access denied: Your administrator requires you to be logged into an account
that is a member of one of the following Docker organizations:
  - acme-corp

For access, contact ACME IT Security:
  Email: it-security@acme-corp.com
  URL:   https://acme-corp.atlassian.net/servicedesk/it
```

"Only the contact fields you configure appear: if only `adminEmail` is set, the URL line is omitted" (from the docs). Docker Desktop has the equivalent control, sign-in enforcement for Desktop, with its own configuration. Deploying one doesn't deploy the other.

## Practice

```checklist
id: gov-checklist
title: Before you govern sandboxes
intro: Run through this list before you rely on sandbox policy, locally or across an organization.
items:
  - id: preset
    text: "Every machine and CI runner has a preset, set with `sbx policy init` where no one can answer the prompt."
  - id: root
    text: "Every domain rule has the root and the subdomains it needs, `example.com` and `**.example.com`, with a port where only one is meant."
  - id: http
    text: "HTTP rules are carved out of a network allow with denies, or stand alone as allows, and are checked with `sbx policy ls --type http`, not `sbx policy check network`."
  - id: cidr
    text: "Hosts that resolve into a denied CIDR range are denied by name too."
  - id: governance
    text: "`sbx policy ls` on a governed machine starts with `Governance: Managed by <org>` and `Sync: OK`."
  - id: signin
    text: "Sign-in enforcement is deployed to every managed machine: an MDM profile, the `HKLM` policy key, or a root-owned `644` file."
  - id: validate
    text: "Every MCP policy is validated against the MCP schema and tested with requests before it goes live, and every guardrail `forbid` has a test that it denies."
  - id: names
    text: "Use-time rules cover every name a server is registered under, and registration rules match `identityURL`."
  - id: approval
    text: "`@requireApproval` is only used as a confirmation for people, and anything that must never run is a `forbid`."
  - id: audit
    text: "The log shipper collects `.jsonl` files only, its field mappings are pinned to `schema_version`, and something deletes old files."
  - id: api
    text: "API automation uses an organization access token, gets a fresh JWT on `401`, and handles both error shapes."
```

```task
id: mcp-allowlist
title: An MCP allowlist
goal: |
  `~/lab/cedar` holds the Cedar lab from this lesson: the `Dockerfile`, `mcp.cedarschema`, `entities.json` and `check.py`, and the image `lab/cedar` is built.

  Write `~/lab/cedar/team.cedar`, an allowlist for the remote server registered as `example` at `https://mcp.example.com/mcp`:

  1. It can be registered only under the name `example` with that identity URL.
  2. Its read-only tools can be called.
  3. Calling any of its other tools asks for approval, with the reason `write tool call`.
  4. Its resources can be read. Its prompts can't be retrieved.
  5. Agents can use the gateway's `code-mode` tool, and no other gateway tool.

  Test it with `check() { docker run --rm -v "$PWD":/w lab/cedar "$@"; }` and `check team.cedar register 'MCP::Server::"example"'`.
hints:
  - "Start from the docs' four permits in `approve.cedar`, drop the prompt permit, and change the annotation's reason."
  - "An annotation goes on the line before the statement: `@requireApproval(\"write tool call\")`."
  - "Gateway tools use `invokePrimordial`. Name one in the scope with `resource == MCP::Primordial::\"code-mode\"`, or in a condition with `resource in …`."
  - "If `check` prints `invalid:`, the validator names the statement and the attribute or action it didn't recognize."
setup: |
  mkdir -p /home/learner/lab/cedar
  cd /home/learner/lab/cedar
  rm -f team.cedar
  cat > Dockerfile <<'D'
  FROM python:3.13-slim
  RUN pip install --no-cache-dir --root-user-action=ignore cedarpy==4.12.1
  WORKDIR /w
  ENTRYPOINT ["python", "check.py"]
  D
  cat > mcp.cedarschema <<'S'
  namespace MCP {
    entity User;
    entity Session in [User];

    entity Server {
      identityURL:     String,
      type:            String,
      requiresOAuth:   Bool,
      requiresNetwork: Bool,
      command:         String,
      args:            Set<String>,
    };

    entity Tool in [Server] {
      name:        String,
      readOnly:    Bool,
      destructive: Bool,
      idempotent:  Bool,
      openWorld:   Bool,
    };

    entity Resource in [Server] {
      uri: String,
    };

    entity Prompt in [Server] {
      name: String,
    };

    entity Primordial {
      name: String,
    };

    action register          appliesTo { principal: [User],    resource: [Server]      };
    action invokeTool        appliesTo { principal: [Session], resource: [Tool]        };
    action readResource      appliesTo { principal: [Session], resource: [Resource]    };
    action getPrompt         appliesTo { principal: [Session], resource: [Prompt]      };
    action invokePrimordial  appliesTo { principal: [Session], resource: [Primordial]  };
    action listTools         appliesTo { principal: [Session], resource: [Server]      };
    action listResources     appliesTo { principal: [Session], resource: [Server]      };
    action subscribeResource appliesTo { principal: [Session], resource: [Resource]    };
  }
  S
  cat > entities.json <<'J'
  [
    {"uid": {"type": "MCP::User", "id": "dev"}, "attrs": {}, "parents": []},
    {"uid": {"type": "MCP::Session", "id": "s1"}, "attrs": {},
     "parents": [{"type": "MCP::User", "id": "dev"}]},

    {"uid": {"type": "MCP::Server", "id": "example"}, "parents": [],
     "attrs": {"identityURL": "https://mcp.example.com/mcp", "type": "remote-dcr",
               "requiresOAuth": false, "requiresNetwork": true, "command": "", "args": []}},
    {"uid": {"type": "MCP::Server", "id": "copy"}, "parents": [],
     "attrs": {"identityURL": "https://mcp.example.com/mcp", "type": "remote-dcr",
               "requiresOAuth": false, "requiresNetwork": true, "command": "", "args": []}},
    {"uid": {"type": "MCP::Server", "id": "playwright"}, "parents": [],
     "attrs": {"identityURL": "/usr/local/bin/npx", "type": "local-stdio",
               "requiresOAuth": false, "requiresNetwork": false,
               "command": "npx", "args": ["@playwright/mcp"]}},

    {"uid": {"type": "MCP::Tool", "id": "example/search"},
     "parents": [{"type": "MCP::Server", "id": "example"}],
     "attrs": {"name": "search", "readOnly": true, "destructive": false,
               "idempotent": true, "openWorld": true}},
    {"uid": {"type": "MCP::Tool", "id": "example/delete_page"},
     "parents": [{"type": "MCP::Server", "id": "example"}],
     "attrs": {"name": "delete_page", "readOnly": false, "destructive": true,
               "idempotent": false, "openWorld": true}},
    {"uid": {"type": "MCP::Tool", "id": "example/approve_expense"},
     "parents": [{"type": "MCP::Server", "id": "example"}],
     "attrs": {"name": "approve_expense", "readOnly": false, "destructive": false,
               "idempotent": false, "openWorld": false}},
    {"uid": {"type": "MCP::Tool", "id": "copy/delete_page"},
     "parents": [{"type": "MCP::Server", "id": "copy"}],
     "attrs": {"name": "delete_page", "readOnly": false, "destructive": true,
               "idempotent": false, "openWorld": true}},
    {"uid": {"type": "MCP::Resource", "id": "example/guide"},
     "parents": [{"type": "MCP::Server", "id": "example"}],
     "attrs": {"uri": "https://mcp.example.com/docs/guide.md"}},
    {"uid": {"type": "MCP::Prompt", "id": "example/summarize"},
     "parents": [{"type": "MCP::Server", "id": "example"}],
     "attrs": {"name": "summarize"}},

    {"uid": {"type": "MCP::Primordial", "id": "code-mode"}, "parents": [],
     "attrs": {"name": "code-mode"}},
    {"uid": {"type": "MCP::Primordial", "id": "example-authorize"}, "parents": [],
     "attrs": {"name": "example-authorize"}}
  ]
  J
  cat > check.py <<'P'
  import json, sys, cedarpy

  # python check.py POLICIES ACTION RESOURCE [CONTEXT]
  policies = open(sys.argv[1]).read()
  action, resource = sys.argv[2], sys.argv[3]
  context = json.loads(sys.argv[4]) if len(sys.argv) > 4 else {}
  entities = json.load(open("entities.json"))
  schema = open("mcp.cedarschema").read()

  check = cedarpy.validate_policies(policies, schema)
  if not check.validation_passed:
      sys.exit("invalid: " + "; ".join(e.error for e in check.errors))

  principal = 'MCP::User::"dev"' if action == "register" else 'MCP::Session::"s1"'
  request = {"principal": principal, "action": f'MCP::Action::"{action}"',
             "resource": resource, "context": context}
  result = cedarpy.is_authorized(request, policies, entities)

  reasons = result.diagnostics.reasons
  notes = json.loads(cedarpy.policies_to_json_str(policies))["staticPolicies"]
  approvals = [notes[r].get("annotations", {}).get("requireApproval") for r in reasons]
  approvals = [a for a in approvals if a is not None]
  if result.decision == cedarpy.Decision.Allow and approvals:
      print(f"APPROVAL ({approvals[0]}) by", ", ".join(reasons))
  elif result.decision == cedarpy.Decision.Allow:
      print("ALLOW by", ", ".join(reasons))
  elif reasons:
      print("DENY by", ", ".join(reasons))
  else:
      print("DENY (no permit matched)")
  for error in result.diagnostics.errors:
      print("error:", error)
  P
  docker image inspect lab/cedar >/dev/null 2>&1 || docker build -q -t lab/cedar . >/dev/null
checks:
  - name: "`example` registers at its identity URL"
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar team.cedar register 'MCP::Server::"example"'
    match: 'ALLOW by policy\d+(, policy\d+)*'
  - name: The same endpoint under the name `copy` is denied
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar team.cedar register 'MCP::Server::"copy"'
    match: 'DENY.*'
  - name: "`example` at another URL is denied"
    run: |
      cd /home/learner/lab/cedar && d=$(mktemp -d) && cp team.cedar mcp.cedarschema check.py "$d" && sed 's#"https://mcp.example.com/mcp"#"https://mcp.example.net/mcp"#' entities.json > "$d/entities.json" && docker run --rm -v "$d":/w lab/cedar team.cedar register 'MCP::Server::"example"'; rm -rf "$d"
    match: 'DENY.*'
  - name: A host-run server can't register
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar team.cedar register 'MCP::Server::"playwright"'
    match: 'DENY.*'
  - name: The read-only `search` tool is allowed
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar team.cedar invokeTool 'MCP::Tool::"example/search"'
    match: 'ALLOW by policy\d+(, policy\d+)*'
  - name: "`delete_page` asks for approval, with the reason `write tool call`"
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar team.cedar invokeTool 'MCP::Tool::"example/delete_page"'
    match: 'APPROVAL \(write tool call\) by policy\d+(, policy\d+)*'
  - name: Resource reads are allowed
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar team.cedar readResource 'MCP::Resource::"example/guide"'
    match: 'ALLOW by policy\d+(, policy\d+)*'
  - name: Prompts are denied
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar team.cedar getPrompt 'MCP::Prompt::"example/summarize"'
    match: 'DENY.*'
  - name: "`code-mode` is allowed"
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar team.cedar invokePrimordial 'MCP::Primordial::"code-mode"'
    match: 'ALLOW by policy\d+(, policy\d+)*'
  - name: Other gateway tools are denied
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar team.cedar invokePrimordial 'MCP::Primordial::"example-authorize"'
    match: 'DENY.*'
solution: |
  cd /home/learner/lab/cedar
  cat > team.cedar <<'C'
  permit (principal, action == MCP::Action::"register", resource)
  when {
    resource in MCP::Server::"example" &&
    resource.identityURL == "https://mcp.example.com/mcp"
  };

  permit (principal, action == MCP::Action::"invokeTool", resource)
  when { resource in MCP::Server::"example" && resource.readOnly == true };

  @requireApproval("write tool call")
  permit (principal, action == MCP::Action::"invokeTool", resource)
  when { resource in MCP::Server::"example" && resource.readOnly == false };

  permit (principal, action == MCP::Action::"readResource", resource)
  when { resource in MCP::Server::"example" };

  permit (principal, action == MCP::Action::"invokePrimordial", resource == MCP::Primordial::"code-mode");
  C
```

```task
id: mcp-withdraw
title: Withdraw a server from a blocklist
goal: |
  `~/lab/cedar` holds the Cedar lab, and `lab/cedar` is built. Your organization runs an MCP blocklist, and the endpoint `https://mcp.example.com/mcp` must go. Developers registered it twice, as `example` and as `copy`.

  Write `~/lab/cedar/block.cedar`:

  1. It starts from a statement that permits every MCP action.
  2. No name can register that identity URL.
  3. Tool calls, resource reads and prompt retrieval are denied under both registered names.
  4. The gateway's OAuth helper for the server, `example-authorize`, is denied.
  5. Everything else stays allowed: `playwright` can still register, and `code-mode` still works.

  Every denial must come from a `forbid`, so `check` prints `DENY by policy…`.
hints:
  - "The docs' withdrawal in `withdraw.cedar` covers `example` only. Registration is matched by `resource.identityURL`, which both names share."
  - "Use-time rules match the registered name: `resource in MCP::Server::\"example\" || resource in MCP::Server::\"copy\"`."
  - "One statement can cover several actions: `action in [MCP::Action::\"invokeTool\", MCP::Action::\"readResource\", MCP::Action::\"getPrompt\"]`."
setup: |
  mkdir -p /home/learner/lab/cedar
  cd /home/learner/lab/cedar
  rm -f block.cedar
  cat > Dockerfile <<'D'
  FROM python:3.13-slim
  RUN pip install --no-cache-dir --root-user-action=ignore cedarpy==4.12.1
  WORKDIR /w
  ENTRYPOINT ["python", "check.py"]
  D
  cat > mcp.cedarschema <<'S'
  namespace MCP {
    entity User;
    entity Session in [User];

    entity Server {
      identityURL:     String,
      type:            String,
      requiresOAuth:   Bool,
      requiresNetwork: Bool,
      command:         String,
      args:            Set<String>,
    };

    entity Tool in [Server] {
      name:        String,
      readOnly:    Bool,
      destructive: Bool,
      idempotent:  Bool,
      openWorld:   Bool,
    };

    entity Resource in [Server] {
      uri: String,
    };

    entity Prompt in [Server] {
      name: String,
    };

    entity Primordial {
      name: String,
    };

    action register          appliesTo { principal: [User],    resource: [Server]      };
    action invokeTool        appliesTo { principal: [Session], resource: [Tool]        };
    action readResource      appliesTo { principal: [Session], resource: [Resource]    };
    action getPrompt         appliesTo { principal: [Session], resource: [Prompt]      };
    action invokePrimordial  appliesTo { principal: [Session], resource: [Primordial]  };
    action listTools         appliesTo { principal: [Session], resource: [Server]      };
    action listResources     appliesTo { principal: [Session], resource: [Server]      };
    action subscribeResource appliesTo { principal: [Session], resource: [Resource]    };
  }
  S
  cat > entities.json <<'J'
  [
    {"uid": {"type": "MCP::User", "id": "dev"}, "attrs": {}, "parents": []},
    {"uid": {"type": "MCP::Session", "id": "s1"}, "attrs": {},
     "parents": [{"type": "MCP::User", "id": "dev"}]},

    {"uid": {"type": "MCP::Server", "id": "example"}, "parents": [],
     "attrs": {"identityURL": "https://mcp.example.com/mcp", "type": "remote-dcr",
               "requiresOAuth": false, "requiresNetwork": true, "command": "", "args": []}},
    {"uid": {"type": "MCP::Server", "id": "copy"}, "parents": [],
     "attrs": {"identityURL": "https://mcp.example.com/mcp", "type": "remote-dcr",
               "requiresOAuth": false, "requiresNetwork": true, "command": "", "args": []}},
    {"uid": {"type": "MCP::Server", "id": "playwright"}, "parents": [],
     "attrs": {"identityURL": "/usr/local/bin/npx", "type": "local-stdio",
               "requiresOAuth": false, "requiresNetwork": false,
               "command": "npx", "args": ["@playwright/mcp"]}},

    {"uid": {"type": "MCP::Tool", "id": "example/search"},
     "parents": [{"type": "MCP::Server", "id": "example"}],
     "attrs": {"name": "search", "readOnly": true, "destructive": false,
               "idempotent": true, "openWorld": true}},
    {"uid": {"type": "MCP::Tool", "id": "example/delete_page"},
     "parents": [{"type": "MCP::Server", "id": "example"}],
     "attrs": {"name": "delete_page", "readOnly": false, "destructive": true,
               "idempotent": false, "openWorld": true}},
    {"uid": {"type": "MCP::Tool", "id": "example/approve_expense"},
     "parents": [{"type": "MCP::Server", "id": "example"}],
     "attrs": {"name": "approve_expense", "readOnly": false, "destructive": false,
               "idempotent": false, "openWorld": false}},
    {"uid": {"type": "MCP::Tool", "id": "copy/delete_page"},
     "parents": [{"type": "MCP::Server", "id": "copy"}],
     "attrs": {"name": "delete_page", "readOnly": false, "destructive": true,
               "idempotent": false, "openWorld": true}},
    {"uid": {"type": "MCP::Resource", "id": "example/guide"},
     "parents": [{"type": "MCP::Server", "id": "example"}],
     "attrs": {"uri": "https://mcp.example.com/docs/guide.md"}},
    {"uid": {"type": "MCP::Prompt", "id": "example/summarize"},
     "parents": [{"type": "MCP::Server", "id": "example"}],
     "attrs": {"name": "summarize"}},

    {"uid": {"type": "MCP::Primordial", "id": "code-mode"}, "parents": [],
     "attrs": {"name": "code-mode"}},
    {"uid": {"type": "MCP::Primordial", "id": "example-authorize"}, "parents": [],
     "attrs": {"name": "example-authorize"}}
  ]
  J
  cat > check.py <<'P'
  import json, sys, cedarpy

  # python check.py POLICIES ACTION RESOURCE [CONTEXT]
  policies = open(sys.argv[1]).read()
  action, resource = sys.argv[2], sys.argv[3]
  context = json.loads(sys.argv[4]) if len(sys.argv) > 4 else {}
  entities = json.load(open("entities.json"))
  schema = open("mcp.cedarschema").read()

  check = cedarpy.validate_policies(policies, schema)
  if not check.validation_passed:
      sys.exit("invalid: " + "; ".join(e.error for e in check.errors))

  principal = 'MCP::User::"dev"' if action == "register" else 'MCP::Session::"s1"'
  request = {"principal": principal, "action": f'MCP::Action::"{action}"',
             "resource": resource, "context": context}
  result = cedarpy.is_authorized(request, policies, entities)

  reasons = result.diagnostics.reasons
  notes = json.loads(cedarpy.policies_to_json_str(policies))["staticPolicies"]
  approvals = [notes[r].get("annotations", {}).get("requireApproval") for r in reasons]
  approvals = [a for a in approvals if a is not None]
  if result.decision == cedarpy.Decision.Allow and approvals:
      print(f"APPROVAL ({approvals[0]}) by", ", ".join(reasons))
  elif result.decision == cedarpy.Decision.Allow:
      print("ALLOW by", ", ".join(reasons))
  elif reasons:
      print("DENY by", ", ".join(reasons))
  else:
      print("DENY (no permit matched)")
  for error in result.diagnostics.errors:
      print("error:", error)
  P
  docker image inspect lab/cedar >/dev/null 2>&1 || docker build -q -t lab/cedar . >/dev/null
checks:
  - name: "`example` can't register again"
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar block.cedar register 'MCP::Server::"example"'
    match: 'DENY by policy\d+(, policy\d+)*'
  - name: Nor can the same URL under the name `copy`
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar block.cedar register 'MCP::Server::"copy"'
    match: 'DENY by policy\d+(, policy\d+)*'
  - name: "`example`'s tools are denied"
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar block.cedar invokeTool 'MCP::Tool::"example/search"'
    match: 'DENY by policy\d+(, policy\d+)*'
  - name: "`copy`'s tools are denied"
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar block.cedar invokeTool 'MCP::Tool::"copy/delete_page"'
    match: 'DENY by policy\d+(, policy\d+)*'
  - name: "`example`'s resources are denied"
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar block.cedar readResource 'MCP::Resource::"example/guide"'
    match: 'DENY by policy\d+(, policy\d+)*'
  - name: "`example`'s prompts are denied"
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar block.cedar getPrompt 'MCP::Prompt::"example/summarize"'
    match: 'DENY by policy\d+(, policy\d+)*'
  - name: The OAuth helper is denied
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar block.cedar invokePrimordial 'MCP::Primordial::"example-authorize"'
    match: 'DENY by policy\d+(, policy\d+)*'
  - name: "`playwright` can still register"
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar block.cedar register 'MCP::Server::"playwright"'
    match: 'ALLOW by policy\d+(, policy\d+)*'
  - name: "`code-mode` still works"
    run: |
      cd /home/learner/lab/cedar && docker run --rm -v "$PWD":/w lab/cedar block.cedar invokePrimordial 'MCP::Primordial::"code-mode"'
    match: 'ALLOW by policy\d+(, policy\d+)*'
solution: |
  cd /home/learner/lab/cedar
  cat > block.cedar <<'C'
  permit (principal, action, resource);

  forbid (principal, action == MCP::Action::"register", resource)
  when { resource.identityURL == "https://mcp.example.com/mcp" };

  forbid (principal, action in [MCP::Action::"invokeTool", MCP::Action::"readResource", MCP::Action::"getPrompt"], resource)
  when { resource in MCP::Server::"example" || resource in MCP::Server::"copy" };

  forbid (principal, action == MCP::Action::"invokePrimordial", resource == MCP::Primordial::"example-authorize");
  C
```

```mistakes Common mistakes
- **Expecting `example.com` to cover `api.example.com`.** A root and its subdomains don't cover each other. Write both.
- **Writing `"*"` or a URL as a pattern.** The CLI refuses both. Use `"**"` and host names.
- **Trusting `sbx policy check network` for an HTTP rule.** It answers for the host only. List HTTP rules with `--type http`.
- **Adding an HTTP allow to narrow a host that has a network allow.** HTTP allows can't narrow. Add HTTP denies, or remove the network allow.
- **Adding local allows on a governed machine.** They're inactive, shown only with `--include-inactive`. Ask for an organization rule.
- **Running `sbx policy reset` just to force a sync.** It also deletes every local rule, your local denies included.
- **Expecting a running sandbox to lose a mount.** Filesystem policy is checked at creation. Recreate the sandbox.
- **Writing `/data/*` for a directory tree.** One `*` matches one segment. Use `/data/**`.
- **Withdrawing a server by one name.** Use-time rules match the registered name, and a server can have several.
- **Guarding a `forbid` on `context.args`.** When the arguments are missing, the forbid doesn't match and the call goes through. Guard permits instead.
- **A typo in a `forbid`.** The statement errors, is skipped, and the request is allowed. Validate against the schema.
- **Spelling the annotation `@requireConsent`.** Only `@requireApproval` asks. Anything else is a plain permit.
- **Treating `@requireApproval` as an admin sign-off.** An autonomous client can answer it. Use `forbid`.
- **Copying the API spec's `call_tool` example.** The action is `invokeTool`.
- **Collecting `.tmp` audit files.** They're incomplete. Collect `.jsonl` only.
```
