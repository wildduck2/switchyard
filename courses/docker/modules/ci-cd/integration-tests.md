---
id: integration-tests
title: Integration tests
summary: "Unit tests check the code; integration tests check the image, started with the services it really talks to. Learn to test before pushing with build-push-action, to run an image and its dependencies with Compose in a job, wait for them to be healthy, run the tests, keep the logs and always clean up, and to start containers from the tests themselves with Testcontainers, which picks free ports, waits for readiness and has Ryuk remove everything when the tests end."
minutes: 36
objectives:
  - Build an image, test it and push the same image, with build-push-action's load and push
  - Run an image and its dependencies with Compose in a job, wait for health, run tests and clean up on failure
  - Start containers from test code with Testcontainers, and know what Ryuk does
  - Keep a failed run's logs, and keep parallel runs apart with a project name
sources:
  - title: "GitHub Actions: test before push"
    url: https://docs.docker.com/build/ci/github-actions/test-before-push/
  - title: "docker compose up"
    url: https://docs.docker.com/reference/cli/docker/compose/up/
  - title: Testcontainers
    url: https://testcontainers.com/
resources:
  - title: "Testcontainers for Python"
    url: https://testcontainers-python.readthedocs.io/
    kind: tool
    note: "DockerContainer, wait strategies, and the modules for databases and message brokers."
  - title: "Testcontainers: Ryuk, the resource reaper"
    url: https://java.testcontainers.org/features/configuration/#disabling-ryuk
    kind: reference
    note: "What Ryuk removes, and the TESTCONTAINERS_RYUK_DISABLED setting for environments that cannot run it."
  - title: "Compose: control startup order"
    url: https://docs.docker.com/compose/how-tos/startup-order/
    kind: guide
    note: "depends_on with condition: service_healthy, and health checks that make --wait mean something."
---

## Test the image, not only the code

Unit tests run the code on the runner. They say nothing about the image: a missing file in the `COPY`, a base image without a library, an `ENTRYPOINT` that does not start, a port nobody listens on. An **integration test** starts the image, with the database or cache it needs, and talks to it from outside, as a user would.

The pipeline's order stays the same: build once, test that image, push it only if the tests pass. With Docker's actions, that is build-push-action twice:

```yaml
      - uses: docker/setup-buildx-action@v4

      - name: Build for the tests
        uses: docker/build-push-action@v7
        with:
          context: .
          load: true
          tags: acme/api:test

      - name: Test
        run: ./test/integration.sh acme/api:test

      - name: Push
        if: github.event_name != 'pull_request'
        uses: docker/build-push-action@v7
        with:
          context: .
          push: true
          tags: acme/api:latest
```

`load: true` puts the image in the runner's Docker image store, where `docker run` and Compose find it. The second build has every layer in its builder's cache, so it rebuilds nothing and only pushes - which is the sort of claim worth timing rather than believing:

```console
build --load -t lab/web:ci          12.8s  exit 0
build --push -t …/lab/web:1          0.5s  exit 0
```

The second build's log is three `CACHED` lines and an export; no `RUN` step runs twice. Half a second, so there is no reason to build a separate image for the push - and every reason not to, since a second build is a second chance to produce something you did not test. A multi-platform image cannot be loaded into the classic image store, so test one platform, usually the runner's.

## Compose in a job

An image rarely runs alone. The Compose file that starts it with its dependencies locally starts them in CI too, with a service for the tests:

```yaml title="compose.yaml"
services:
  api:
    image: ${API_IMAGE:-acme/api:dev}
    depends_on:
      db:
        condition: service_healthy
    healthcheck:
      test: ["CMD", "wget", "-qO-", "http://localhost:8080/health"]
      interval: 2s
      retries: 15

  db:
    image: postgres:18-alpine
    environment:
      POSTGRES_PASSWORD: test
    healthcheck:
      test: ["CMD", "pg_isready", "-U", "postgres"]
      interval: 2s
      retries: 15

  tests:
    image: acme/api-tests:dev
    profiles: [test]
    environment:
      API_URL: http://api:8080
```

```yaml
      - name: Start the stack
        run: docker compose up -d --wait
        env:
          API_IMAGE: acme/api:test

      - name: Integration tests
        run: docker compose run --rm tests

      - name: Logs of a failed run
        if: failure()
        run: docker compose logs --no-color

      - name: Stop the stack
        if: always()
        run: docker compose down -v
```

- **`up -d --wait`** returns when every service is running and healthy, and fails if one becomes unhealthy or exits. Without health checks it only waits for the containers to start, and the tests race the server.
- **`run --rm tests`** exits with the tests' exit code, which fails the step. The service is in a profile, so `up` does not start it.
- **`if: failure()`** prints the services' logs only when something failed, where they explain what did.
- **`if: always()`** takes the stack down even after a failure, with `-v` for its volumes. On a hosted runner the machine is thrown away anyway; on a self-hosted runner the next job would find the old database.

`docker compose up --abort-on-container-exit --exit-code-from tests` does it in one command: it starts everything with the tests in the foreground, stops all services when any container exits, and returns the tests' exit code. It prints every service's log as it goes, and it does not wait for health unless `depends_on` asks for it.

### The exit codes, measured

Every claim above turns on an exit code, which is the one thing a CI lesson has to get right. All
of them fit on one small stack: an `api` service, and a `tests` service in a profile whose tests
exit 3.

```console runnable
$ docker compose run --rm tests; echo "exit: $?"
tests ran
exit: 3
$ docker compose up -d >/dev/null && docker compose ps --services
api
```

The tests' code comes through, and the profile does keep the tests out of a plain `up`. The
one-command form carries it too, and says what it is doing as it goes:

```console runnable
$ docker compose up --abort-on-container-exit --exit-code-from tests; echo "exit: $?"
tests-1  | tests ran
tests-1 exited with code 3
 Compose Stopping Aborting on container exit...
 Container it-tests-1  Stopping
 Container it-api-1  Stopping
exit: 3
```

`--exit-code-from` also carries the code **without** `--abort-on-container-exit` beside it, which
is worth knowing before you debug a workflow that only passes one of the two:

```console runnable
$ docker compose up --exit-code-from tests; echo "exit: $?"
exit: 3
```

### What --wait promises, and what it does not

With a health check that passes, `--wait` returns 0 and the service really is healthy:

```console runnable
$ docker compose up -d --wait; echo "exit: $?"
exit: 0
$ docker compose ps --format '{{.Service}} {{.Health}}'
api healthy
```

With a health check that can never pass, it fails instead of hanging - after about three seconds
here, as soon as the check has failed enough times:

```console runnable
$ docker compose up -d --wait; echo "exit: $?"
container it-api-1 is unhealthy
exit: 1
$ docker inspect it-api-1 --format '{{.State.Health.Status}} FailingStreak={{.State.Health.FailingStreak}}'
unhealthy FailingStreak=2
```

Now the case the quiz below asks about. The same api with its `healthcheck` **removed**, and a
server that takes five seconds to bind its port:

```console runnable
$ docker compose up -d --wait; echo "exit: $?"
exit: 0
$ docker compose exec api wget -qO- -T 2 http://localhost:8080 >/dev/null; echo "exit: $?"
exit: 1
```

`--wait` returned 0 in about a second. The server needs five, and nothing is answering the port
when it returns. Without a health check `--wait` waits for the container to be **running**, which
a process that has not finished starting already is - so the step passes and the first test gets
`connection refused`. A health check is the only thing that closes that gap.

Jobs that share a self-hosted runner's Docker also share its container names and ports. `docker compose -p ci-${{ github.run_id }}`, or `COMPOSE_PROJECT_NAME` in the job's `env`, gives each run its own project, and publishing no ports keeps them from colliding: the tests reach the api over the project's network. Two runs of the same stack, at the same time, on one daemon:

```console runnable
$ docker compose -p ci-101 up -d --wait; echo "exit=$?"
exit=0
$ docker compose -p ci-102 up -d --wait; echo "exit=$?"
exit=0
$ docker compose ls --format json | jq -c '.[] | {Name, Status}'
{"Name":"ci-101","Status":"running(1)"}
{"Name":"ci-102","Status":"running(1)"}
$ docker ps --filter name=ci-10 --format '{{.Names}}  {{.Ports}}'
ci-101-api-1  8080/tcp
ci-102-api-1  8080/tcp
$ docker network ls --format '{{.Name}}' | grep ci-10
ci-101_default
ci-102_default
```

Both healthy, both on port 8080, neither published - `8080/tcp` with no host side is what makes
that possible. The names differ only by the project, and each project gets its own network, so
`http://api:8080` means a different container in each.

```quiz
id: wait-health
question: "`docker compose up -d --wait` returns, and the first test gets `connection refused` from the api. The api service has no `healthcheck`. What happened?"
options:
  - "`--wait` only works with `--abort-on-container-exit`"
  - text: "Without a health check, `--wait` only waited for the container to start, not for the server in it to listen"
    correct: true
  - "The tests ran on the host instead of the network"
  - "`-d` makes `--wait` return at once"
explain: "`--wait` waits for `running`, or `healthy` when there is a health check. Give every service a test that means ready."
```

## Testcontainers

Compose describes the stack beside the tests. **Testcontainers** starts it from inside them: a library for Java, Go, Python, Node.js, .NET, Rust and others that creates a container for a test, waits until it is ready, tells the test where to reach it, and removes it afterwards.

```python title="test_web.py"
import urllib.request

from testcontainers.core.container import DockerContainer


def test_health():
    with DockerContainer("lab/web:ci").with_exposed_ports(8080) as web:
        url = f"http://{web.get_container_host_ip()}:{web.get_exposed_port(8080)}/health"
        assert urllib.request.urlopen(url, timeout=5).read().decode().strip() == "ok"
```

That test as written has the same hole as `--wait` without a health check, and it fails the same way:

```console runnable
$ python3 -m pytest -q t_naive.py
E               ConnectionRefusedError: [Errno 111] Connection refused
```

`DockerContainer.__enter__` returns when the container is **running**. The server inside needs a moment more, and the test does not wait for it. Waiting is a strategy you ask for:

```python
from testcontainers.core.waiting_utils import wait_for_logs

with DockerContainer("lab/web:ci").with_exposed_ports(8080) as web:
    wait_for_logs(web, "listening on 8080", timeout=30)
    host, port = web.get_container_host_ip(), web.get_exposed_port(8080)
```

```console runnable
$ python3 -m pytest -q -s t_wait.py
reaching it at 172.17.0.1:32778
1 passed, 1 warning in 1.58s
```

The warning is the library telling you this spelling is on its way out - recent versions prefer
`container.waiting_for(LogMessageWaitStrategy("listening on 8080"))`, and both do the same thing
today. Note the address: `get_container_host_ip()` returned the bridge gateway, `172.17.0.1`,
rather than `localhost`. Always ask the library where to connect; a test that hardcodes
`localhost` works on a laptop and fails in a container, which is exactly where CI runs it.

- **Ports** are published on free host ports, so tests never collide with each other or with anything on the runner. `get_exposed_port(8080)` returns the one Docker chose, and it is different every time:

  ```console
  8080 published on 32780
  8080 published on 32781
  ```

- **Waiting** is part of the library: a health check, a log line, a listening port or an HTTP answer.
- **Modules** know common services. `PostgresContainer("postgres:18-alpine")` starts PostgreSQL and hands the test a connection URL.
- **Docker** is whatever `DOCKER_HOST` or the default socket reaches, so the same test runs on a laptop and on a runner.

In Go, from the library that Docker maintains:

```go
ctr, err := testcontainers.Run(ctx, "lab/web:ci",
	testcontainers.WithExposedPorts("8080/tcp"),
	testcontainers.WithWaitStrategy(wait.ForHTTP("/health").WithPort("8080/tcp")),
)
testcontainers.CleanupContainer(t, ctr)
```

## Ryuk

A test that crashes, or a runner that cancels a job, never reaches the code that removes its containers. So the first time a test process starts a container, Testcontainers also starts **Ryuk**, `testcontainers/ryuk`, which holds a connection to the test process and labels what it should reap. When that connection closes, for any reason, Ryuk waits a few seconds and removes every container, network and volume with the session's label, then exits.

```console runnable
$ docker ps --format '{{.Image}}  {{.Ports}}'
lab/web:ci  0.0.0.0:32783->8080/tcp, [::]:32783->8080/tcp
testcontainers/ryuk:0.8.1  0.0.0.0:32782->8080/tcp, [::]:32782->8080/tcp
```

Two containers for a one-container test, and Ryuk publishes a port of its own - that port is the
connection the test process holds open. The library pins which Ryuk it starts, so the tag follows
the library's version rather than anything you choose; this run was testcontainers-python 4.15.0
with `ryuk:0.8.1`.

What it reaps by is labels, which every container the session creates carries:

```console runnable
$ docker inspect -f '{{json .Config.Labels}}' <the test's container>
org.testcontainers=true
org.testcontainers.lang=python
org.testcontainers.session-id=82f2e7c4-…
org.testcontainers.version=4.15.0
```

The session id is the one that matters: Ryuk removes what its own session labelled, so two test
processes on one runner do not reap each other's containers.

The claim worth testing is the hard case - not a test that fails, but a process that never gets to
run any cleanup code at all. Start a container, then `kill -9` the Python process:

```console runnable
$ docker ps --format '{{.Image}}'          # while the test process lives
lab/web:ci
testcontainers/ryuk:0.8.1
$ kill -9 <the test process>
$ docker ps --format '{{.Image}}'          # a few seconds later
$ docker ps -a --filter label=org.testcontainers=true --format '{{.Image}} {{.Status}}'
```

Both are gone, and the second command - which would list stopped containers too - prints nothing:
Ryuk **removed** them rather than stopping them, and then exited itself. SIGKILL gave the test
process no chance to clean up, which is the point; the socket Ryuk was holding closed, and that is
all Ryuk needs.

Ryuk mounts the Docker socket, and some CI systems forbid that or run without a privileged container. `TESTCONTAINERS_RYUK_DISABLED=true` turns it off, and then it really is absent:

```console runnable
$ TESTCONTAINERS_RYUK_DISABLED=true python3 ryuk.py
$ docker ps --format '{{.Image}}'
lab/web:ci
```

The job must then clean up itself, which a hosted runner does by being thrown away. On a shared runner it does not clean up at all.

```quiz
id: ryuk
question: "A job running Testcontainers tests is cancelled halfway, on a self-hosted runner. Which containers are left?"
options:
  - text: "None: Ryuk sees the test process's connection close and removes the session's containers"
    correct: true
  - "The database containers, because they have volumes"
  - "All of them, until the next run starts"
  - "Only Ryuk itself"
explain: "Cleaning up on disconnect, whatever the reason, is what Ryuk is for. With Ryuk disabled, a cancelled job leaves them."
```

```command
id: compose-exit-code
question: Start the Compose project with the tests in the foreground, stop everything when a container exits, and exit with the `tests` service's exit code.
accept:
  - docker compose up --abort-on-container-exit --exit-code-from tests
  - docker compose up --exit-code-from tests --abort-on-container-exit
  - docker compose up --exit-code-from tests
pattern: '^docker compose up ((--abort-on-container-exit )?--exit-code-from tests|--exit-code-from tests --abort-on-container-exit)$'
```

```mistakes
- **Testing a rebuilt image.** Test the image you will push: load it, test it, push it from the cache.
- **`--wait` without health checks.** It returns when containers start, not when they are ready.
- **Cleaning up only on success.** Stop the stack with `if: always()`, and print logs with `if: failure()`.
- **Fixed host ports in tests.** Parallel jobs collide. Let Testcontainers pick, or talk over the Compose network.
- **Disabling Ryuk on a shared runner.** Cancelled jobs leave containers behind.
```

## Practice

```exercise
id: compose-tests
title: Test with Compose, clean up either way
prompt: |
  The button below creates `~/lab/ci/stack`, a Git repository with a web server's Dockerfile and a `compose.yaml` whose `web` service has a health check and whose `tests` service, in the `test` profile, checks `web` from the project's network.

  Write `.github/workflows/test.yml` with one job, `test`, that runs for pushes to `main` and:

  - builds the image `lab/stack:ci`, which `compose.yaml` runs
  - starts the stack and waits until it is healthy
  - runs the `tests` service, failing the job if the tests fail
  - prints the services' logs if something failed
  - always takes the stack down with its volumes

  The checker runs `act push` in the folder, then breaks the web server and runs it again, which must fail and still leave nothing behind. The runs' output is in `/tmp/act-pass.log` and `/tmp/act-fail.log`.
file: /home/learner/lab/ci/stack/.github/workflows/test.yml
lang: yaml
starter: |
  name: test

  on:
    push:
      branches: [main]

  jobs:
    test:
      runs-on: ubuntu-latest
      steps:
        - uses: actions/checkout@v7
        - run: docker build -t lab/stack:ci .
lint:
  - name: It waits for the stack
    match: '--wait'
  - name: Something runs whatever happened
    match: 'if: always\(\)'
setup: |
  @include shared/stack.sh
before: |
  @include shared/stack.sh
  act push > /tmp/act-pass.log 2>&1; echo $? > /tmp/act-pass.exit
  docker ps -aq --filter label=com.docker.compose.project=stack | wc -l > /tmp/act-pass.left
  echo broken > www/health
  act push > /tmp/act-fail.log 2>&1; echo $? > /tmp/act-fail.exit
  docker ps -aq --filter label=com.docker.compose.project=stack | wc -l > /tmp/act-fail.left
  docker volume ls -q --filter label=com.docker.compose.project=stack | wc -l >> /tmp/act-fail.left
  echo ok > www/health
checks:
  - name: actionlint finds nothing
    run: cd /home/learner/lab/ci/stack && actionlint && echo clean
    expect: clean
  - name: With a working server, the job succeeds and leaves no containers
    run: |
      echo "$(cat /tmp/act-pass.exit) $(cat /tmp/act-pass.left)"
      [ "$(cat /tmp/act-pass.exit)" = 0 ] || grep -aE 'Job failed|::error|❌|Error: ' /tmp/act-pass.log | tail -4
    expect: 0 0
  - name: With a broken server, the job fails
    run: '[ "$(cat /tmp/act-fail.exit)" != 0 ] && grep -q "health check said: broken" /tmp/act-fail.log && echo failed'
    expect: failed
  - name: The failed run printed the services' logs
    run: grep -c 'web-1 *|' /tmp/act-fail.log
    match: '[1-9][0-9]*'
  - name: The failed run left no containers or volumes
    run: cat /tmp/act-fail.left | tr '\n' ' ' | sed 's/ $//'
    expect: 0 0
solution: |
  name: test

  on:
    push:
      branches: [main]

  jobs:
    test:
      runs-on: ubuntu-latest
      steps:
        - uses: actions/checkout@v7
        - run: docker build -t lab/stack:ci .

        - name: Start the stack
          run: docker compose up -d --wait

        - name: Integration tests
          run: docker compose run --rm tests

        - name: Logs of a failed run
          if: failure()
          run: docker compose logs --no-color

        - name: Stop the stack
          if: always()
          run: docker compose down -v
```

```task
id: testcontainers-run
title: Run a Testcontainers test
goal: "`~/lab/ci/tc` holds `test_web.py`, the Testcontainers test above, and the button below builds the `lab/web:ci` image it starts. Run the test with pytest in that folder, writing a JUnit report to `report.xml`, then wait for Ryuk to clean up."
hints:
  - "`python3 -m pytest` takes `--junitxml=report.xml`."
  - "Ryuk removes the test's container a few seconds after pytest exits, then exits itself."
setup: |
  mkdir -p /home/learner/lab/ci/tc && cd /home/learner/lab/ci/tc
  printf 'FROM busybox:1.37\nRUN mkdir /www && echo ok > /www/health\nEXPOSE 8080\nCMD ["httpd", "-f", "-p", "8080", "-h", "/www"]\n' > Dockerfile
  docker build -q -t lab/web:ci . >/dev/null
  cat > test_web.py <<'EOF'
  import urllib.request

  from testcontainers.core.container import DockerContainer


  def test_health():
      with DockerContainer("lab/web:ci").with_exposed_ports(8080) as web:
          url = f"http://{web.get_container_host_ip()}:{web.get_exposed_port(8080)}/health"
          assert urllib.request.urlopen(url, timeout=5).read().decode().strip() == "ok"
  EOF
  rm -f report.xml
  docker pull -q testcontainers/ryuk:0.14.0 >/dev/null
checks:
  - name: report.xml records one test and no failures
    run: f=/home/learner/lab/ci/tc/report.xml; echo "$(grep -o 'tests="[0-9]*"' $f | head -1) $(grep -o 'failures="[0-9]*"' $f | head -1)"
    expect: tests="1" failures="0"
  - name: No lab/web:ci container is left
    run: docker ps -aq --filter ancestor=lab/web:ci | wc -l
    expect: "0"
    within: 30
  - name: Ryuk has exited too
    run: docker ps -q --filter ancestor=testcontainers/ryuk:0.14.0 | wc -l
    expect: "0"
    within: 30
solution: cd /home/learner/lab/ci/tc && python3 -m pytest -q --junitxml=report.xml
```
