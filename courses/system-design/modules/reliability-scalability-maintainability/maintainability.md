---
id: maintainability
title: "Maintainability"
summary: "Most of what a system costs is spent after it ships: keeping it running, understanding it well enough to change it safely, and adapting it as requirements move. DDIA names the three properties that govern that cost -- operability, simplicity and evolvability -- and this lesson treats each one as a measurable property of a running system rather than a virtue. You separate essential complexity from the accidental kind you can design away, and then make operability concrete by standing up a service whose state an operator can read from the outside, and proving it."
minutes: 30
objectives:
  - Explain why maintenance, not initial build, dominates the lifetime cost of a system
  - Name operability, simplicity and evolvability, and say what each one costs a system when it is missing
  - Distinguish essential complexity from accidental complexity, and name abstraction as the tool against the second
  - "Make operability concrete: stand up a service whose health and behaviour are readable from outside, and assert that they are"
  - Connect the three properties to the reliability and scalability properties from earlier in the module
sources:
  - title: "Designing Data-Intensive Applications, Chapter 1: Reliable, Scalable, and Maintainable Applications"
    url: https://dataintensive.net/
resources:
  - title: "No Silver Bullet: Essence and Accidents of Software Engineering (Fred Brooks, 1986)"
    url: https://www.cs.unc.edu/techreports/86-020.pdf
    kind: reference
    note: "The origin of the essential-versus-accidental complexity distinction this lesson leans on."
  - title: "Out of the Tar Pit (Moseley & Marks, 2006)"
    url: https://curtclifton.net/papers/MoseleyMarks06a.pdf
    kind: reference
    note: "A long, careful argument that state and control flow are the main sources of accidental complexity, and what to do about it."
---

The cost of a piece of software is not the cost of writing it. The initial build is the small,
visible part; the large, quiet part is everything that happens afterward, for as long as the system
lives. Keeping it running. Diagnosing it at 3 a.m. Onboarding the fourth engineer, and the tenth.
Adding the feature nobody imagined when the schema was designed. Paying down the shortcut that made
the first release on time. Maintenance is where the money goes, and a system optimised only for the
day it ships is optimised for the cheapest day of its life.

Maintainability is the property that governs that ongoing cost, and DDIA breaks it into three you
can reason about separately. The trick this lesson plays throughout is to refuse to treat them as
virtues -- "write simple code", "be operable" -- and instead ask, for each one, *what does its
absence cost, and can I see it from outside the system?* A virtue you can only exhort; a property
you can measure and defend.

```mermaid
flowchart TB
  M["Maintainability<br/>(lifetime cost of change)"] --> O["Operability<br/>keep it running smoothly"]
  M --> S["Simplicity<br/>manage complexity"]
  M --> E["Evolvability<br/>make change easy"]
  O -.->|"missing"| OC["toil, surprise outages,<br/>tribal knowledge"]
  S -.->|"missing"| SC["every change risky,<br/>slow onboarding, bugs"]
  E -.->|"missing"| EC["ossified, cannot follow<br/>the requirements"]
```

## Operability: can the system be run?

Operability is how easy it is for the people responsible for the system to keep it running well. The
honest test is not whether the system runs when everything is fine -- anything runs when everything
is fine -- but whether, when something is wrong, an operator can find out *what* is wrong from the
outside, without reading the source, attaching a debugger, or phoning the one person who remembers.

A system with good operability exposes its own state. It has a health endpoint that distinguishes
"process is up" from "process is ready to serve". It emits logs that a machine can parse, not just a
human squinting at a terminal. It surfaces the metrics that matter -- request rate, error rate,
latency -- as numbers something can graph and alert on. It behaves predictably: the same input does
the same thing, and the degraded modes are documented rather than discovered. None of that is about
the feature the system delivers; all of it is about whether a tired human at 3 a.m. can tell what it
is doing.

What does missing operability cost? Toil -- the manual, repetitive work that scales with traffic
instead of being automated away. Surprise outages, because nothing was watching the signal that
would have warned you. And a dangerous concentration of knowledge in whoever happens to understand
the system, which turns every incident into a search for that person and every departure into a
risk. The cost is real and it compounds, and the cruel part is that it is invisible on launch day,
when the system that logs nothing and the system that logs everything look identical.

The crucial move is that operability is **observable from outside**, which means it is measurable,
which means you can assert it. That is exactly what the lab does.

## Simplicity: can the system be understood?

Simplicity is about managing complexity so that the next person -- often you, in six months -- can
understand the system well enough to change it without breaking it. The enemy is the big ball of
mud: tangled dependencies, inconsistent naming, state threaded everywhere, special cases bolted onto
special cases, so that touching any part risks every other part.

The distinction that makes this precise comes from Fred Brooks: complexity is either **essential**
or **accidental**. Essential complexity is inherent in the problem -- a tax system is complicated
because tax law is complicated, and no amount of clever code makes it simple. Accidental complexity
is the complexity your solution adds on top of the problem: the complexity that comes from the tools,
the history, the shortcuts, the five ways the codebase does the same thing. Simplicity is not about
removing essential complexity, which you cannot, but about driving the accidental kind toward zero.

The main tool against accidental complexity is **abstraction**: a good abstraction hides a pile of
implementation behind a clean, honest interface, so that the next engineer reasons about the
interface and never has to open the pile. A relational database is an abstraction -- you say what
rows you want and never think about B-tree pages. The danger is that a *leaky* or badly chosen
abstraction adds complexity instead of removing it, so finding the right abstractions is genuinely
hard and genuinely valuable. "Out of the Tar Pit" argues, at length, that most accidental complexity
comes specifically from mutable state and from control flow, which is why the designs that age well
tend to push state to the edges and keep the core as close to pure transformation as the problem
allows.

What does missing simplicity cost? Every change gets slower and riskier, because the blast radius of
any edit is the whole system. New engineers take months instead of weeks to become productive. Bugs
multiply, because a complex system has more corners for them to hide in and fewer people who
understand any given corner. Simplicity is the property that keeps the other two affordable: an
unoperable system is hard to run, but an incomprehensible one is hard to do *anything* to.

## Evolvability: can the system be changed?

Evolvability -- DDIA also calls it extensibility, and the agile crowd calls it agility -- is how
easily the system adapts as requirements change. And requirements always change: you learn things,
the business pivots, a regulation lands, a platform you depend on moves. A system that was perfect
for the requirements of two years ago and cannot absorb the requirements of today is not a success
that got unlucky; it is a system that was built without evolvability.

Evolvability is not a separate thing you add -- it falls out of the first two. A simple system is
easy to change because you can understand what a change will do. An operable system is safe to change
because you can watch the change land and catch it going wrong. The techniques are the familiar ones
seen in a new light: loose coupling so a change stays local; tests so a change that breaks something
tells you immediately; small, reversible deployments so a change that turns out wrong can be undone
before it becomes an outage. Each of those is evolvability expressed as a property of the system
rather than a hope about the team.

What does missing evolvability cost? The system ossifies. Changes that should take a day take a
quarter, or get refused outright because nobody dares touch the code. Eventually the organisation
routes around the system -- a second system is built beside it to do the thing the first one cannot
be made to do -- and now you maintain two. The cost of missing evolvability is ultimately that the
software stops being able to follow the problem it exists to solve, which is the one thing software
is for.

## Making operability concrete

Simplicity and evolvability are hard to measure in a sandbox lesson, but operability is defined by
being observable from outside, so you can measure it directly. You will stand up a service and prove
two operability properties an operator depends on: it tells you whether it is ready, and it emits
logs a machine can parse.

The readiness part is an endpoint that means "ready to serve", which is a stronger claim than "the
process started". The parseability part is the one people skip: a log line a human can read is a log
line a machine cannot, and at scale the only logs that matter are the ones a machine can aggregate,
filter and alert on. nginx can emit structured JSON access logs, so configure it to.

```console runnable
$ docker network create opsnet
836d572c0fb9fa8fa4f499f99d620ed0cf813739f9caf007b6dc444a9b8dab7d
$ docker run -d --name app --network opsnet traefik/whoami
d7f1ef9840a4fcc90a392db178695a99702fe425176368af650ed44a962470a2
$ cat > /tmp/ops.conf <<'EOF'
events {}
http {
  log_format json escape=json
    '{"ts":"$time_iso8601","status":$status,"method":"$request_method","uri":"$uri","rt":$request_time}';
  access_log /var/log/nginx/access.json json;
  upstream app { server app:80; }
  server {
    listen 80;
    location /healthz { return 200 "ready\n"; }
    location / { proxy_pass http://app; }
  }
}
EOF
$ docker run -d --name lb --network opsnet -p 8080:80 \
    -v /tmp/ops.conf:/etc/nginx/nginx.conf:ro nginx
c48caca9f397f55aba7a0d21db7cc49549987a9c1687ef0dd374fb718fca6365
$ wait-for --timeout 30 "curl -fsS http://localhost:8080/healthz"
```

Readiness is the first property. The endpoint says `ready`, which an operator's health check -- and
a load balancer's, and a Kubernetes probe's -- reads to decide whether to send traffic:

```console runnable
$ curl -fsS http://localhost:8080/healthz
ready
```

Now drive a few requests so the access log fills, and record from the client side that they
happened:

```console runnable
$ for i in $(seq 1 10); do code=$(curl -s -o /dev/null -w '%{http_code}' http://localhost:8080/); cap request status=$code; done
```

The second property is the one that separates an operable service from a merely running one: every
access-log line is valid JSON with the fields an operator needs. Pull the log out of the container
and test that `jq` can parse every line and that each has a status. The invariant is "every line
parses", not any particular count of lines or any particular status distribution -- those vary; the
parseability does not.

```console runnable
$ docker exec lb cat /var/log/nginx/access.json | jq -e -s 'length>0 and all(.[]; has("status") and has("ts"))' >/dev/null && echo logs-parseable
logs-parseable
```

`logs-parseable` is operability you can point at. A service that printed `GET / 200 0.001` to stdout
would look fine to a human and fail this test, and that gap -- between looking fine and being
operable -- is the whole point.

```task
id: mt-prove-operability
title: "Prove a service is operable from outside"
goal: |
  Work in `/home/learner/lab/maintainability/ops`. The setup has built a service on port 8080 whose
  nginx is configured to write JSON access logs, and has waited for it to be ready.

  Prove the two operability properties:

  1. Drive 10 requests at `http://localhost:8080/`, recording each as `cap request status=<code>`.
  2. Confirm the readiness endpoint answers, and confirm every line of the access log is valid JSON
     carrying at least a `status` and a `ts` field.

  The checks assert invariants -- the endpoint is ready, and every log line parses -- not any
  particular latency, line count or status mix, which all vary.
folder: /home/learner/lab/maintainability/ops
setup: |
  mkdir -p /home/learner/lab/maintainability/ops
  : > /tmp/evidence.jsonl
  docker rm -f app lb >/dev/null 2>&1 || true
  docker network rm opsnet >/dev/null 2>&1 || true
  docker network create opsnet >/dev/null
  docker run -d --name app --network opsnet traefik/whoami >/dev/null
  cat > /tmp/ops.conf <<'EOF'
  events {}
  http {
    log_format json escape=json
      '{"ts":"$time_iso8601","status":$status,"method":"$request_method","uri":"$uri","rt":$request_time}';
    access_log /var/log/nginx/access.json json;
    upstream app { server app:80; }
    server {
      listen 80;
      location /healthz { return 200 "ready\n"; }
      location / { proxy_pass http://app; }
    }
  }
  EOF
  docker run -d --name lb --network opsnet -p 8080:80 -v /tmp/ops.conf:/etc/nginx/nginx.conf:ro nginx >/dev/null
  wait-for --timeout 30 "curl -fsS http://localhost:8080/healthz"
hints:
  - "The readiness endpoint is /healthz and it returns the word ready; curl -fsS fails loudly on a non-200 so it doubles as a check."
  - "jq -s slurps every log line into one array; all(.[]; cond) is true only when cond holds for every element."
  - "docker exec lb cat /var/log/nginx/access.json reads the log from inside the running container."
checks:
  - name: "The service reports ready"
    run: curl -fsS http://localhost:8080/healthz
    expect: ready
  - name: "Requests were driven and recorded"
    run: assert-evidence request --where status=200 && echo recorded
    expect: recorded
  - name: "Every access-log line is valid JSON with the operator's fields"
    run: docker exec lb cat /var/log/nginx/access.json | jq -e -s 'length>0 and all(.[]; has("status") and has("ts"))' >/dev/null && echo logs-parseable
    expect: logs-parseable
solution: |
  cd /home/learner/lab/maintainability/ops
  curl -fsS http://localhost:8080/healthz
  for i in $(seq 1 10); do
    code=$(curl -s -o /dev/null -w '%{http_code}' http://localhost:8080/)
    cap request status=$code
  done
  docker exec lb cat /var/log/nginx/access.json | jq -e -s 'length>0 and all(.[]; has("status") and has("ts"))' >/dev/null && echo logs-parseable
```

## The three properties are one argument

Reliability, scalability and maintainability are the three properties DDIA opens with, and having
worked through all three you can see they are not a checklist of unrelated goods. They lean on each
other. A maintainable system is easier to make reliable, because you can operate it, understand its
failure modes and change it when a fault teaches you something. A simple system is easier to scale,
because you can reason about where the load actually lands instead of guessing. And the operability
you measured in this lesson is the same observability that let you measure a tolerated fault two
lessons ago and a latency curve one lesson ago -- a system you cannot observe is a system you can
neither make reliable nor honestly call scalable, because you cannot measure either claim.

That is the quiet thesis of this whole module: these are not slogans to agree with but properties to
measure. You tell a fault from a failure by watching the system serve through the fault. You answer
"does it scale" by naming an axis and a load and measuring the curve. And you call a system
maintainable when its state is readable, its complexity is accidental-free, and its changes are safe
-- each of which you can point at, not just hope for.

## Putting it away

```console runnable
$ docker rm -f app lb
app
lb
$ docker network rm opsnet
opsnet
$ rm -f /tmp/ops.conf
```

```quiz
id: mt-lifetime-cost
question: "Why does DDIA treat maintainability as a first-class property on par with reliability and scalability?"
options:
  - text: "Most of a system's lifetime cost is incurred after it ships -- operating it, understanding it, and changing it -- not during the initial build"
    correct: true
  - text: "Maintainable code runs faster, so it scales better at no extra hardware cost"
    correct: false
  - text: "Maintainability is a legal requirement for production software"
    correct: false
  - text: "An unmaintainable system cannot be deployed at all"
    correct: false
explain: "The initial build is the small, visible part of the cost. The large, quiet part is everything afterward: keeping it running, diagnosing it, onboarding people, and adapting it as requirements move, for as long as it lives. A system optimised only for launch day is optimised for the cheapest day of its life, which is why the property that governs ongoing cost sits beside reliability and scalability rather than below them."
```

```quiz
id: mt-essential-accidental
question: "A payroll system is complicated because payroll law has many rules and exceptions. The codebase is also tangled, with the same calculation done four different ways. Which complexity can simplicity actually reduce?"
options:
  - text: "The accidental complexity -- the four tangled implementations -- not the essential complexity of the law itself"
    correct: true
  - text: "Both equally, since all complexity can be refactored away with enough effort"
    correct: false
  - text: "The essential complexity, by simplifying the payroll rules in code"
    correct: false
  - text: "Neither; a complicated domain forces a complicated codebase"
    correct: false
explain: "Essential complexity is inherent in the problem -- payroll law is complicated and no code makes it simple. Accidental complexity is what the solution adds on top: the four ways of doing one calculation, the tangled state, the special cases. Simplicity drives the accidental kind toward zero, mainly through good abstractions, while leaving the essential kind intact. Confusing the two leads either to despair ('it must be complex') or to the fantasy that the domain can be refactored away."
```

```quiz
id: mt-operability-missing
question: "A service runs fine but logs only human-readable lines to stdout, exposes no readiness endpoint, and surfaces no metrics. Which maintainability property is weak, and what does it cost?"
options:
  - text: "Operability -- an operator cannot read the system's state from outside, which costs toil, surprise outages and knowledge concentrated in one person"
    correct: true
  - text: "Simplicity -- the code is too complex to understand"
    correct: false
  - text: "Evolvability -- the system cannot absorb new requirements"
    correct: false
  - text: "None -- a service that runs fine is maintainable by definition"
    correct: false
explain: "Operability is how easily the people responsible can keep the system running, and its test is whether they can find out what is wrong from outside. Human-only logs, no readiness signal and no metrics mean nothing can aggregate, alert or probe the system, so problems are found late and diagnosed by whoever happens to understand it. The cost is toil, surprise outages and dangerous reliance on tribal knowledge -- all invisible on launch day, when the observable and the opaque service look identical."
```

```quiz
id: mt-why-json-logs
question: "In the lab, why assert that every access-log line is valid JSON rather than asserting the service logged exactly 10 lines with status 200?"
options:
  - text: "Parseability is the operability invariant and holds regardless of run; a line count and status mix vary with timing and retries"
    correct: true
  - text: "jq cannot count lines, only validate JSON"
    correct: false
  - text: "Ten lines is too few to be a meaningful sample"
    correct: false
  - text: "The status code is never recorded in an access log"
    correct: false
explain: "The operability property is that the logs are machine-parseable -- that an aggregator can read every line -- and that is true or false independent of how many requests landed or what status each got. A fixed line count and status distribution vary with timing, buffering and any retry, so asserting them would make the check flaky without testing anything about operability. The invariant 'every line parses and carries the operator's fields' is exactly the property that separates an operable service from one that merely runs."
```
