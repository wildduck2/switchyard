---
id: wait-for-not-sleep
title: "Wait, do not sleep"
summary: "A fixed sleep in a test is a bet on how fast the machine was feeling that second, and under load it is a bet you lose. This lesson replaces the bet with wait-for, which polls a readiness signal until it is true or a bounded timeout expires, and prints the last thing it saw when it gives up instead of hanging forever. You start a service that only begins serving after a few seconds, watch a too-short wait give up loudly, and then wait for the real signal. The habit you build here -- wait for the thing to be ready, never sleep and hope -- is the one every later chaos lab depends on."
minutes: 24
objectives:
  - "Poll for a readiness signal with wait-for instead of sleeping, and read its exit status"
  - "Explain why a fixed sleep is a bet on load: too short races, too long wastes every run"
  - "Set a bounded timeout and interval, and read the state wait-for prints when it gives up"
  - "Pick a readiness signal that means the thing is actually serving, not merely started"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems (timeouts and unbounded delays)"
    url: https://dataintensive.net/
  - title: "Site Reliability Engineering -- Testing for Reliability"
    url: https://sre.google/sre-book/testing-reliability/
resources:
  - title: "Principles of Chaos Engineering"
    url: https://principlesofchaos.org/
    kind: reference
    note: "The discipline of running experiments against a system; everything here is one small piece of its tooling."
---

Every test in this course starts something and then does something to it, and between those two steps
there is a question that will quietly ruin you if you answer it wrong: *is the thing ready yet?* You
started a container, a database, a replica, a leader election. The command returned. But the command
returning means the process was launched, not that it is serving. A Postgres container returns from
`docker run` in milliseconds and then spends seconds initialising before it accepts a connection. A
web server forks into the background before it has bound its port. The gap between "started" and
"ready" is real, it is variable, and it is exactly where flaky tests are born.

The wrong fix is the one everybody reaches for first: `sleep 5`. It looks like it works, because on
your laptop, on a quiet afternoon, five seconds is plenty. Then the test runs on a loaded CI box
sharing a kernel and a disk with ten other jobs, the service takes seven seconds to come up, and the
test fails for a reason that has nothing to do with the code it was testing. So someone bumps it to
`sleep 15`, the flakiness goes away, and now every single run of that test wastes ten seconds waiting
for something that was ready in five. Multiply by a thousand tests and a hundred runs a day and the
sleep has cost you more than the bug ever would have.

A fixed sleep is a bet on load. Too short and you race the thing you are waiting for; too long and
you pay the worst case on every run even when the machine was fast. There is no good number, because
the right number is different every time.

```mermaid
flowchart TB
  START[Service started] --> Q{How long until ready?}
  Q -->|varies with load| V["Unknown and different<br/>every run"]
  V --> S1["sleep 5: too short on a<br/>busy box, test flakes"]
  V --> S2["sleep 30: wastes 25s<br/>every run on a fast box"]
  V --> W["wait-for: returns the<br/>instant it is ready, gives<br/>up loudly if it never is"]
```

## Poll for the signal instead

The answer is to stop guessing the duration and start checking the condition. Ask the service, over
and over, "are you ready?" and proceed the moment it says yes. That is a readiness poll, and
`wait-for` is the helper that does it:

```
wait-for [--timeout S] [--interval S] [--] <cmd...>
```

It runs `<cmd>` and looks at its exit status. Zero means ready, and `wait-for` returns zero
immediately. Non-zero means not yet, so it waits `interval` seconds (default 1) and tries again. It
keeps doing this until the command succeeds or `timeout` seconds (default 30) have passed. If the
timeout wins the race, `wait-for` prints the last attempt's output to standard error and exits 1 --
it gives up, but it gives up *loudly*, telling you what it last saw, rather than hanging forever or
returning a lie. The `--` separates the flags from the command, which matters when the command itself
starts with a dash.

The command you give it is the readiness signal, and choosing it well is the whole craft. A good
signal means the thing is actually doing its job, not merely that a process exists. "The port is
open" is better than "the process is running." "An HTTP request returns 200" is better than "the port
is open." "A replica reports zero lag" is better still for a replica. The signal should be the
cheapest check that is true exactly when the thing is ready and false before.

## A service that is slow to wake

Start a web server that deliberately takes its time. It sleeps before it writes its index page and
starts serving, which stands in for the real initialisation a database or a broker does:

```console runnable
$ docker rm -f slowsvc >/dev/null 2>&1; echo cleaned
cleaned
```

```console runnable
$ docker run -d --name slowsvc -w /www alpine:3.21 \
    sh -c 'sleep 6; echo "svc ready" > index.html; apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
0de178a6bc0bc2394d1c95a8ef80b294baa1c650ad3ae6b16b2837da9e8afd79
```

`docker run -d` returned in well under a second. The service is not ready; it is six seconds from
ready. Ask it right now and you get a connection refused, because nothing is listening on port 80
yet:

```console runnable
$ docker exec slowsvc wget -q -O- http://localhost/ ; echo "exit=$?"
wget: can't connect to remote host: Connection refused
exit=1
```

That non-zero exit is the readiness signal saying *not yet*. A `sleep 3` here would have raced it and
lost. Instead, watch `wait-for` give up when you do not give it long enough. A two-second budget
cannot cover a six-second start, so it polls, fails, and tells you so:

```console runnable
$ wait-for --timeout 2 -- docker exec slowsvc wget -q -O- http://localhost/
wait-for: timed out after 2s waiting for: docker exec slowsvc wget -q -O- http://localhost/
--- last attempt ---
wget: can't connect to remote host: Connection refused
$ echo "exit=$?"
exit=1
```

Read that output. It did not hang and it did not pretend. It said it timed out, named the command it
was waiting on, and printed the last attempt -- the connection refused -- so you can see *why* it is
not ready rather than guessing. A loud give-up is a debuggable give-up.

Now give it a real budget. The service wakes at six seconds, well inside thirty, so `wait-for` polls
until the request succeeds and then returns zero the instant it does -- not a second later:

```console runnable
$ wait-for --timeout 30 -- docker exec slowsvc wget -q -O- http://localhost/
$ echo "exit=$?"
exit=0
```

The exit status is the contract. In a script you chain on it: `wait-for ... && run_the_real_test`.
The test body does not run until the readiness poll has returned zero, and it runs the moment it can.
No wasted seconds on a fast box, no flake on a slow one.

```mermaid
stateDiagram-v2
  [*] --> Polling
  Polling --> Polling: cmd exits non-zero,<br/>sleep interval, retry
  Polling --> Ready: cmd exits 0
  Polling --> GaveUp: timeout reached
  Ready --> [*]: exit 0, run the test
  GaveUp --> [*]: exit 1, print last attempt
```

## Tuning the budget and the interval

Two knobs, and they trade different things. `--timeout` is your patience: how long you are willing to
wait before declaring the thing broken. Set it to comfortably more than the worst honest start-up
time, so a loaded box does not trip it, but not so high that a genuinely dead service wastes minutes
before the test fails. `--interval` is how often you poll: a short interval returns sooner after the
thing becomes ready but asks the question more often, which costs more if the question is expensive.
The defaults -- thirty seconds and one second -- are right for almost everything in this course.

The one thing you must not do is set the timeout so low that it becomes a sleep in disguise. If you
write `wait-for --timeout 1` against something that reliably takes two seconds, you have reinvented
the too-short sleep, with extra steps. The timeout is an upper bound for the pathological case, not a
guess at the normal case.

Put the service away:

```console runnable
$ docker rm -f slowsvc
slowsvc
```

## Why this is a distributed-systems lesson, not a testing tip

It looks like a testing convenience, and it is, but it rests on the deepest fact in the course. You
cannot tell a slow node from a dead one from the outside -- silence looks the same either way, and the
only tool you have for the distinction is a timeout, which is a guess. `wait-for` is that guess made
honest and bounded. It waits, because the thing might just be slow. It gives up after a fixed budget,
because the thing might be dead and you cannot wait forever. And it prints what it last saw, because
when it gives up you need to know whether you were looking at a slow start or a real failure. Every
failure detector in every real distributed system is this same shape: a bounded, tunable guess that
trades declaring healthy nodes dead against leaving dead nodes in rotation. You are learning the
pattern on a test helper before you meet it in a leader election.

```quiz
id: wfs-why-not-sleep
question: "Why is `sleep 15` before testing a freshly started service a bad habit, even though it makes the test pass?"
options:
  - text: "The right wait is different every run, so a fixed sleep either races a slow start or wastes time on a fast one; there is no number that is both safe and not wasteful"
    correct: true
  - text: "sleep is not available in the sandbox, so the test will error"
    correct: false
  - text: "sleep blocks the whole machine, so other containers cannot start during it"
    correct: false
  - text: "15 seconds is always too short for a service to become ready"
    correct: false
explain: "Start-up time varies with load, so the honest duration is unknown and changes between runs. Any fixed sleep is a bet: short enough to be fast means short enough to race a loaded box, and long enough to be safe means wasting the difference on every fast run. Polling a readiness signal sidesteps the bet entirely -- it returns the instant the thing is ready and no sooner."
```

```quiz
id: wfs-giveup
question: "A `wait-for --timeout 2` against a service that takes six seconds to start does what?"
options:
  - text: "Polls for two seconds, never sees success, prints the last attempt's output to standard error and exits non-zero"
    correct: true
  - text: "Blocks until the service is ready, then returns zero, because wait-for always waits as long as it takes"
    correct: false
  - text: "Returns zero immediately, because the command was launched successfully"
    correct: false
  - text: "Hangs forever, because the readiness check never succeeds"
    correct: false
explain: "The timeout is an upper bound on patience. When it expires before the command succeeds, wait-for does not hang and does not lie -- it prints what the last attempt saw (here, a connection refused) so you can tell a slow start from a real failure, and exits 1. That loud give-up is the whole point: a script can chain on the exit status and a human can read why it failed."
```

```quiz
id: wfs-signal
question: "You are waiting for a web service. Which readiness signal is the best choice?"
options:
  - text: "An HTTP request to the service returns success, because that is true exactly when the service is actually serving"
    correct: true
  - text: "The container exists in `docker ps`, because that is the cheapest thing to check"
    correct: false
  - text: "Three seconds have passed since `docker run`, because that is usually enough"
    correct: false
  - text: "The container's main process has a PID, because a running process means a ready service"
    correct: false
explain: "The signal should be true exactly when the thing is ready and false before. A running process or an existing container is true long before the service binds its port and starts answering, so those race. An actual request succeeding is the cheapest check that means what you need it to mean: it is serving. The elapsed-time option is just a sleep wearing a poll's clothes."
```

## Practice

```task
id: wait-not-sleep
title: "Wait for a slow service instead of sleeping"
goal: |
  Work in `/home/learner/lab/readiness/wait`. The setup starts a service `latesvc` that only begins
  serving on port 80 after several seconds -- it is deliberately slow to wake, the way a real database
  is.

  Do not sleep and hope. Use `wait-for` for both of these and write two files:

  1. `giveup.txt`: run `wait-for` with a one-second timeout against the service's HTTP endpoint
     (`docker exec latesvc wget -q -O- http://localhost/`), immediately, before it can possibly be
     ready, and write only its exit status (a single number) to the file. A bounded wait that is too
     short must give up non-zero.
  2. Then wait properly, with a thirty-second timeout, so the poll blocks until the service answers
     and returns zero the instant it does.

  The readiness signal is the HTTP request succeeding, not the container existing.
folder: /home/learner/lab/readiness/wait
setup: |
  mkdir -p /home/learner/lab/readiness/wait
  rm -f /home/learner/lab/readiness/wait/*.txt
  docker rm -f latesvc >/dev/null 2>&1
  docker run -d --name latesvc -w /www alpine:3.21 \
    sh -c 'sleep 6; echo "svc ready" > index.html; apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
hints:
  - "Capture an exit status with `wait-for ... ; echo $? > giveup.txt` -- the echo runs after wait-for returns."
  - "Put the flags before the command and separate them with `--`: `wait-for --timeout 1 -- docker exec latesvc wget -q -O- http://localhost/`."
  - "The one-second wait has to run first, while the service is still asleep, or it will not give up."
checks:
  - name: "The one-second wait gave up non-zero"
    run: cd /home/learner/lab/readiness/wait && test -s giveup.txt && cat giveup.txt
    expect: "1"
  - name: "A bounded wait then reaches the ready service"
    run: wait-for --timeout 30 -- docker exec latesvc test -f /www/index.html && docker exec latesvc wget -q -O- http://localhost/
    expect: "svc ready"
    within: 40
solution: |
  cd /home/learner/lab/readiness/wait
  wait-for --timeout 1 -- docker exec latesvc wget -q -O- http://localhost/ ; echo $? > giveup.txt
  wait-for --timeout 30 -- docker exec latesvc wget -q -O- http://localhost/
```

```console runnable
$ docker rm -f latesvc >/dev/null 2>&1; echo cleaned
cleaned
```

The rule to carry out of here is small and absolute: in this course you wait for readiness, you never
sleep and hope. The next lesson is about the other half of a chaos experiment -- once the thing is
ready and you start breaking it, how you record what happened so a check can judge it without racing
the breakage live.
