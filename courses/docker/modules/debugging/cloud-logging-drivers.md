---
id: cloud-logging-drivers
title: awslogs, Splunk, gcplogs and etwlogs
summary: "Four drivers send logs to hosted services. This lesson runs awslogs and splunk against local stand-ins that print every API call: the region and credential lookups that run before a container starts, stream and group creation, batching, 256 KiB events, multi-line events, the undocumented EMF, entity and credentials-endpoint options, Splunk's three message formats, gzip, TLS, and where lines go when the service refuses them. Then gcplogs and etwlogs, which this machine can only show failing, with what the source says they send."
minutes: 45
objectives:
  - Explain what awslogs, splunk and gcplogs check before a container starts, and which errors come at create and which at start
  - Read the CloudWatch Logs calls awslogs makes, and choose the options for groups, streams, batching and multi-line events
  - Read the events Splunk's HTTP Event Collector receives in the inline, json and raw formats
  - Predict where lines go when the service is slow, refuses them or is unreachable
  - Recognize the gcplogs payload and why etwlogs exists only on Windows
sources:
  - title: Amazon CloudWatch Logs logging driver
    url: https://docs.docker.com/engine/logging/drivers/awslogs/
  - title: Splunk logging driver
    url: https://docs.docker.com/engine/logging/drivers/splunk/
  - title: Google Cloud Logging driver
    url: https://docs.docker.com/engine/logging/drivers/gcplogs/
  - title: ETW logging driver
    url: https://docs.docker.com/engine/logging/drivers/etwlogs/
resources:
  - title: Moby logging drivers source
    url: https://github.com/moby/moby/tree/master/daemon/logger
    kind: tool
    note: "awslogs/cloudwatchlogs.go, splunk/splunk.go and gcplogs/gcplogging.go: every default and limit quoted here."
  - title: PutLogEvents
    url: https://docs.aws.amazon.com/AmazonCloudWatchLogs/latest/APIReference/API_PutLogEvents.html
    kind: reference
    note: "The batch limits and the 26 bytes counted per event."
  - title: CloudWatch embedded metric format
    url: https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch_Embedded_Metric_Format_Specification.html
    kind: spec
    note: "What awslogs-format=json/emf is for."
  - title: AWS SDK for Go v2 credentials
    url: https://docs.aws.amazon.com/sdk-for-go/v2/developer-guide/configure-gosdk.html
    kind: docs
    note: "The chain the daemon walks: environment, shared files, container and instance credentials."
  - title: Splunk HTTP Event Collector
    url: https://docs.splunk.com/Documentation/Splunk/latest/Data/UsetheHTTPEventCollector
    kind: docs
    note: "Tokens, the event endpoint, channels and indexer acknowledgment."
  - title: Google Application Default Credentials
    url: https://cloud.google.com/docs/authentication/application-default-credentials
    kind: docs
    note: "Where gcplogs looks for credentials."
---

## The stand-ins

The previous lesson's drivers speak open protocols. These four talk to hosted services: Amazon CloudWatch Logs, Splunk, Google Cloud Logging and Windows' Event Tracing. As before, the **daemon** connects, not the container.

This lesson never contacts AWS, Splunk or Google. Two small Python programs stand in for them and print what they receive:

- **`cwrecv.py`** answers the three CloudWatch Logs calls Docker makes (`CreateLogGroup`, `CreateLogStream` and `PutLogEvents`), keeps a list of groups and streams, and answers with the same errors as AWS when one is missing. It prints the key ID from each request's signature, and messages longer than 80 characters as their length.
- **`hecrecv.py`** plays Splunk's HTTP Event Collector: it prints each request's headers and every event in it.

The keys and tokens are made up. Each driver is available on Linux except `etwlogs`:

```console runnable
$ docker info --format '{{json .Plugins.Log}}'
["awslogs","fluentd","gcplogs","gelf","journald","json-file","local","splunk","syslog"]
```

## awslogs

`awslogs` sends each line to a **log stream** inside a **log group** in CloudWatch Logs. It needs four things: a group, a region, credentials, and the right to create the stream.

### The group

The group is the only required option, and `awslogs` accepts only its own options and `tag`:

```console runnable
$ docker run --rm --log-driver awslogs busybox:1.37 true
docker: Error response from daemon: must specify a value for log opt 'awslogs-group'

Run 'docker run --help' for more information
$ docker run --rm --log-driver awslogs --log-opt awslogs-group=lab-logs --log-opt labels=team busybox:1.37 true
docker: Error response from daemon: unknown log opt 'labels' for awslogs log driver

Run 'docker run --help' for more information
```

`labels`, `env` and their `-regex` forms work with the other drivers, but a CloudWatch event is only a timestamp and a message, with no place for attributes.

### The region

Without `awslogs-region`, the driver uses the `AWS_REGION` variable **of the daemon**, and without that, it asks the EC2 instance metadata service at `169.254.169.254` (from the docs: "By default, if your Docker daemon is running on an EC2 instance and no region is set, the driver uses the instance's region"). This machine is not on EC2:

```console runnable
$ docker run --rm --log-driver awslogs --log-opt awslogs-group=lab-logs busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: cannot determine region for awslogs driver: operation error ec2imds: GetRegion, request canceled, context deadline exceeded

Run 'docker run --help' for more information
$ docker run --rm -e AWS_REGION=eu-west-1 --log-driver awslogs --log-opt awslogs-group=lab-logs busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: cannot determine region for awslogs driver: operation error ec2imds: GetRegion, exceeded maximum number of attempts, 3, request send failed, Get "http://169.254.169.254/latest/dynamic/instance-identity/document": dial tcp 169.254.169.254:80: connect: connection refused

Run 'docker run --help' for more information
```

- Both runs waited 4 to 5 seconds before failing: the first gave up at a deadline, the second after three attempts.
- `-e AWS_REGION` sets a variable **inside the container**, which the daemon never reads. The daemon's own environment, or the option, is what counts.

The daemon's log shows the lookup (from the daemon's log):

```text
time="2026-09-29T23:26:52.158159627Z" level=info msg="Trying to get region from IMDS"
time="2026-09-29T23:26:57.161522880Z" level=error msg="Could not get region from IMDS, environment, or log option" error="operation error ec2imds: GetRegion, request canceled, context deadline exceeded"
```

### The endpoint and credentials

`awslogs-endpoint` replaces the address the SDK builds from the region; here it points at the stand-in on port 4566. The region is still used to **sign** requests, so an endpoint in another region gives signature errors (from the docs).

The credentials come from the daemon's side too (from the docs): the `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` and `AWS_SESSION_TOKEN` variables of the daemon, the root user's `~/.aws/credentials`, or the EC2 instance profile. With none of them:

```console runnable
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: failed to create Cloudwatch log stream: operation error CloudWatch Logs: CreateLogStream, exceeded maximum number of attempts, 3, get identity: get credentials: failed to refresh cached credentials, no EC2 IMDS role found, operation error ec2imds: GetMetadata, exceeded maximum number of attempts, 3, request send failed, Get "http://169.254.169.254/latest/meta-data/iam/security-credentials/": dial tcp 169.254.169.254:80: connect: connection refused

Run 'docker run --help' for more information
```

This took 12 seconds, and nothing reached the stand-in: requests are signed before they are sent, so without credentials there is no request. A credentials file for the root user, whose home the daemon uses:

```console runnable
$ sudo cat /root/.aws/credentials | sed 's/= .*secret.*/= <secret>/'
[default]
aws_access_key_id = LABKEYID0000000001
aws_secret_access_key = <secret>
```

(The `sed` hides the secret.) The docs add that "Docker reads AWS credentials when the container starts": temporary credentials refreshed in the file later are not picked up until the container restarts. The IAM policy must allow `logs:CreateLogStream` and `logs:PutLogEvents` (from the docs).

### What CloudWatch receives

```console runnable
$ docker run --name a1 --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs busybox:1.37 sh -c 'echo to stdout; echo to stderr >&2'
to stdout
to stderr
$ docker inspect -f '{{.Id}}' a1
9710acb00a316cfc7cb8b9e0754cd4bd027d4283de301d7f8a68696a26e45491
$ cat cw.log
[23:27:13] POST Logs_20140328.CreateLogStream
  credential: LABKEYID0000000001/20260929/eu-west-1/logs/aws4_request
  user-agent includes: Docker/29.8.1
  {"logGroupName": "lab-logs", "logStreamName": "9710acb00a316cfc7cb8b9e0754cd4bd027d4283de301d7f8a68696a26e45491"}
[23:27:13] POST Logs_20140328.PutLogEvents
  credential: LABKEYID0000000001/20260929/eu-west-1/logs/aws4_request
  user-agent includes: Docker/29.8.1
  group=lab-logs stream=9710acb00a316cfc7cb8b9e0754cd4bd027d4283de301d7f8a68696a26e45491
  event timestamp=1790724433631 message="to stdout"
  event timestamp=1790724433631 message="to stderr"
```

- **Two calls.** `CreateLogStream` ran when the container started, before any line: `Logs_20140328` is the API version in the `X-Amz-Target` header. `PutLogEvents` sent both lines together when the container stopped.
- **The credential** is the key ID, the date, the region, the service (`logs`) and `aws4_request`: the scope of the AWS Signature Version 4.
- **The user agent** names the Engine version, `Docker/29.8.1`.
- **The stream** is the full 64-character container ID (from the source: the default template is `{{.FullID}}`).
- **Each event** has only a timestamp, in milliseconds, and the message. Nothing says which line came from standard error, or which container: the stream name is the only link.

`docker logs` reads the dual logging cache, as with the drivers of the previous lesson:

```console runnable
$ docker logs a1
to stdout
to stderr
$ sudo ls /var/lib/docker/containers/$(docker inspect -f '{{.Id}}' a1)/ | grep cached
container-cached.log
$ docker inspect -f '{{json .HostConfig.LogConfig}}' a1
{"Type":"awslogs","Config":{"awslogs-endpoint":"http://127.0.0.1:4566","awslogs-group":"lab-logs","awslogs-region":"eu-west-1"}}
```

But `a1` has stopped, so `docker logs` created the driver again, and the driver called `CreateLogStream` again:

```console runnable
$ docker run --name a2 --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs busybox:1.37 echo once
once
$ grep -E "^\[" cw.log
[23:29:23] POST Logs_20140328.CreateLogStream
[23:29:23] POST Logs_20140328.PutLogEvents
$ : > cw.log
$ docker logs a2
once
$ grep -E "^\[|->" cw.log
[23:29:23] POST Logs_20140328.CreateLogStream
  -> 400 ResourceAlreadyExistsException
```

`: > cw.log` empties the stand-in's file between the two. The stream already existed, which the driver accepts. Reading the logs of a stopped container needs credentials and a reachable endpoint.

### Groups and streams

A group that does not exist stops the container:

```console runnable
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=team-logs busybox:1.37 echo first
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: failed to create Cloudwatch log stream: operation error CloudWatch Logs: CreateLogStream, https response error StatusCode: 400, RequestID: lab-request-5, ResourceNotFoundException: The specified log group does not exist.

Run 'docker run --help' for more information
```

The daemon logs the error with the group and the stream (from the daemon's log, the container ID removed):

```text
time="2026-09-29T23:27:13.958350055Z" level=error msg="Failed to create log stream" errorCode=ResourceNotFoundException logGroupName=team-logs logStreamName=43ee00a255e6121ce81c2943f7720e0ef1acd706e1805063ed7b1d4b33d1529d message="The specified log group does not exist."
```

`awslogs-create-group=true` creates it, and the IAM policy then needs `logs:CreateLogGroup` (from the docs):

```console runnable
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=team-logs --log-opt awslogs-create-group=true busybox:1.37 echo created the group
created the group
$ cat cw.log
[23:27:14] POST Logs_20140328.CreateLogStream
  credential: LABKEYID0000000001/20260929/eu-west-1/logs/aws4_request
  user-agent includes: Docker/29.8.1
  {"logGroupName": "team-logs", "logStreamName": "74cb6e46f93280eaf3d1d5041b07c4df77eb5d9422870ae138b64f54317f90fc"}
  -> 400 ResourceNotFoundException
[23:27:14] POST Logs_20140328.CreateLogGroup
  credential: LABKEYID0000000001/20260929/eu-west-1/logs/aws4_request
  user-agent includes: Docker/29.8.1
  {"logGroupName": "team-logs"}
[23:27:14] POST Logs_20140328.CreateLogStream
  credential: LABKEYID0000000001/20260929/eu-west-1/logs/aws4_request
  user-agent includes: Docker/29.8.1
  {"logGroupName": "team-logs", "logStreamName": "74cb6e46f93280eaf3d1d5041b07c4df77eb5d9422870ae138b64f54317f90fc"}
[23:27:14] POST Logs_20140328.PutLogEvents
  credential: LABKEYID0000000001/20260929/eu-west-1/logs/aws4_request
  user-agent includes: Docker/29.8.1
  group=team-logs stream=74cb6e46f93280eaf3d1d5041b07c4df77eb5d9422870ae138b64f54317f90fc
  event timestamp=1790724434258 message="created the group"
```

The driver always tries the stream first, and creates the group only when that fails with `ResourceNotFoundException`.

`awslogs-stream` names the stream. Two containers with the same name share it; the second one's `CreateLogStream` fails with `ResourceAlreadyExistsException`, which the driver accepts:

```console runnable
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs --log-opt awslogs-stream=web busybox:1.37 echo first run
first run
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs --log-opt awslogs-stream=web busybox:1.37 echo second run
second run
```

The daemon notes it at the `info` level (from the daemon's log, the container ID removed):

```text
time="2026-09-29T23:27:14.763129638Z" level=info msg="Log stream already exists" errorCode=ResourceAlreadyExistsException logGroupName=lab-logs logStreamName=web message="The specified log stream already exists"
```

The docs warn that a stream "should only be used by one container at a time": containers writing to one stream at once slow each other down.

`awslogs-create-stream=false` skips `CreateLogStream`, for when another process creates streams. If nobody did, the container runs normally and its lines are lost:

```console runnable
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs --log-opt awslogs-stream=nobody-made-this --log-opt awslogs-create-stream=false busybox:1.37 echo lost
lost
$ cat cw.log
[23:27:15] POST Logs_20140328.PutLogEvents
  credential: LABKEYID0000000001/20260929/eu-west-1/logs/aws4_request
  user-agent includes: Docker/29.8.1
  group=lab-logs stream=nobody-made-this
  event timestamp=1790724435150 message="lost"
  -> 400 ResourceNotFoundException
```

The daemon's log, from the start to the failed put (from the daemon's log, selected lines, the container IDs removed):

```text
time="2026-09-29T23:27:15.059057263Z" level=info msg="Skipping creating log stream" logCreateStream=false logGroupName=lab-logs logStreamName=nobody-made-this
time="2026-09-29T23:27:15.178394097Z" level=error msg="Failed to put log events" errorCode=ResourceNotFoundException logGroupName=lab-logs logStreamName=nobody-made-this message="The specified log stream does not exist."
time="2026-09-29T23:27:15.178446847Z" level=error msg="operation error CloudWatch Logs: PutLogEvents, https response error StatusCode: 400, RequestID: lab-request-14, ResourceNotFoundException: The specified log stream does not exist."
```

This is the "`Failed to put log events` error messages in daemon logs" the docs describe.

### Stream names from tags

`tag` is another way to name the stream, with the templates of the previous lessons. The docs point out that CloudWatch does not allow `:` in stream names, so an image name must be rewritten. Their example:

```console runnable
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs --log-opt tag='{{ with split .ImageName ":" }}{{join . "_"}}{{end}}-{{.ID}}' busybox:1.37 echo tagged
tagged
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs --log-opt tag='{{.Name}}' --log-opt awslogs-stream=wins --name loser busybox:1.37 echo stream wins
stream wins
$ grep -E "CreateLogStream|logStreamName" cw.log
[23:27:15] POST Logs_20140328.CreateLogStream
  {"logGroupName": "lab-logs", "logStreamName": "busybox_1.37-88ccf9f12d15"}
[23:27:15] POST Logs_20140328.CreateLogStream
  {"logGroupName": "lab-logs", "logStreamName": "wins"}
```

- `split .ImageName ":"` gives `busybox` and `1.37`; `join . "_"` puts them back with `_`; `-{{.ID}}` adds the short ID.
- With both `awslogs-stream` and `tag`, `awslogs-stream` wins (from the docs).

### Batches

```diagram aws-batch
Each line waits in a queue, then in a batch that one PutLogEvents call sends.
```

Lines are not sent one by one:

```console runnable
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs busybox:1.37 sh -c 'for i in 1 2 3 4 5 6 7 8; do echo tick $i; sleep 1; done'
tick 1
tick 2
tick 3
tick 4
tick 5
tick 6
tick 7
tick 8
$ grep -E "^\[|event" cw.log
[23:27:16] POST Logs_20140328.CreateLogStream
[23:27:21] POST Logs_20140328.PutLogEvents
  event timestamp=1790724436269 message="tick 1"
  event timestamp=1790724437272 message="tick 2"
  event timestamp=1790724438275 message="tick 3"
  event timestamp=1790724439279 message="tick 4"
  event timestamp=1790724440281 message="tick 5"
[23:27:24] POST Logs_20140328.PutLogEvents
  event timestamp=1790724441282 message="tick 6"
  event timestamp=1790724442286 message="tick 7"
  event timestamp=1790724443292 message="tick 8"
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs --log-opt awslogs-force-flush-interval-seconds=2 busybox:1.37 sh -c 'for i in 1 2 3 4 5 6; do echo tick $i; sleep 1; done'
tick 1
tick 2
tick 3
tick 4
tick 5
tick 6
$ grep -E "^\[|event" cw.log
[23:27:24] POST Logs_20140328.CreateLogStream
[23:27:26] POST Logs_20140328.PutLogEvents
  event timestamp=1790724444582 message="tick 1"
  event timestamp=1790724445589 message="tick 2"
[23:27:28] POST Logs_20140328.PutLogEvents
  event timestamp=1790724446591 message="tick 3"
  event timestamp=1790724447597 message="tick 4"
[23:27:30] POST Logs_20140328.PutLogEvents
  event timestamp=1790724448601 message="tick 5"
  event timestamp=1790724449607 message="tick 6"
```

- The first container's lines went out five seconds after the stream was created, then the rest when it stopped. `awslogs-force-flush-interval-seconds=2` sent a batch every two seconds.
- Each event keeps the time Docker read the line, not the time of the batch: 1790724436269 is 23:27:16.269.
- A batch also goes out early when it reaches 10,000 events or 1,048,576 bytes, counting 26 bytes per event on top of the message (from the source, after the PutLogEvents limits). The events in a batch are sorted by timestamp.
- Before the batch, lines wait in a queue of `awslogs-max-buffered-events` (4,096). When it is full, the container's writes wait, in blocking mode.

### Empty and long lines

```console runnable
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs busybox:1.37 sh -c 'echo; echo after-empty'

after-empty
$ grep event cw.log
  event timestamp=1790724450829 message="after-empty"
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs busybox:1.37 sh -c 'head -c 20000 /dev/zero | tr "\0" x; echo' > /dev/null
$ grep event cw.log
  event timestamp=1790724451035 message="<20000 characters>"
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs busybox:1.37 sh -c 'head -c 300000 /dev/zero | tr "\0" x; echo' > /dev/null
$ grep event cw.log
  event timestamp=1790724451237 message="<262118 characters>"
  event timestamp=1790724451237 message="<37882 characters>"
```

- The empty line produced no event.
- The 20,000-character line was **not** split into 16 KiB pieces, as it was with every driver so far. `awslogs` tells Docker to read up to its own event limit: 262,144 − 26 = 262,118 bytes (from the source: `maximumBytesPerEvent = 262144 - perEventBytes`).
- A 300,000-character line became two events, 262,118 + 37,882. The driver counts bytes as they would be after invalid UTF-8 is replaced by the 3-byte `U+FFFD`, and never splits a character (from the source).

### Multi-line events

A stack trace written as several lines becomes several events, unless the driver is told where an event starts. The docs' example stream starts each message with a date:

```console runnable
$ cat stack.sh
echo "[May 01, 2017 19:00:01] A message was logged"
echo "[May 01, 2017 19:00:04] Another multi-line message was logged"
echo "Some random message"
echo "with some random words"
echo "[May 01, 2017 19:01:32] Another message was logged"
$ docker run --rm -v /home/learner/lab/rl/stack.sh:/stack.sh --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs --log-opt awslogs-datetime-format='\[%b %d, %Y %H:%M:%S\]' busybox:1.37 sh /stack.sh > /dev/null
$ grep event cw.log
  event timestamp=1790724563046 message="[May 01, 2017 19:00:01] A message was logged\n"
  event timestamp=1790724563046 message="[May 01, 2017 19:00:04] Another multi-line message was logged\nSome random message\nwith some random words\n"
  event timestamp=1790724563046 message="[May 01, 2017 19:01:32] Another message was logged\n"
```

- A line that matches the pattern starts a new event; the lines that do not match are added to the current one. So three events, as the docs show.
- In this mode every line keeps a newline, `\n`, even the last one of an event. Without a pattern, events have none.
- `\[` and `\]` are needed because the format becomes a regular expression, where `[` has a meaning.

`awslogs-datetime-format` is written with `strftime` codes, which the driver turns into a regular expression (the codes from the docs, the expressions from the source):

| Code | Meaning | Expression |
| --- | --- | --- |
| `%a`, `%A` | weekday, `Mon` / `Monday` | `(?:Mon\|Tue\|…)`, `(?:Monday\|…)` |
| `%w` | weekday number, 0 is Sunday | `[0-6]` |
| `%d` | day of the month, `08` | `(?:0[1-9]\|[1,2][0-9]\|3[0,1])` |
| `%b`, `%B` | month, `Feb` / `February` | `(?:Jan\|Feb\|…)`, `(?:January\|…)` |
| `%m` | month number, `02` | `(?:0[1-9]\|1[0-2])` |
| `%Y`, `%y` | year, `2008` / `08` | `\d{4}`, `\d{2}` |
| `%H`, `%I` | hour, 24-hour / 12-hour | `(?:[0,1][0-9]\|2[0-3])`, `(?:0[0-9]\|1[0-2])` |
| `%p` | `AM` or `PM` | `[A,P]M` |
| `%M`, `%S` | minute, second | `[0-5][0-9]` |
| `%f` | microseconds, `000345` | `\d{6}` |
| `%L` | milliseconds with a period, `.123` | `\.\d{3}` |
| `%z`, `%Z` | offset `+1300`, zone `PST` | `[+-]\d{4}`, `[A-Z]{1,4}T` |
| `%j` | day of the year, `363` | `(?:0[0-9][1-9]\|[1,2][0-9][0-9]\|3[0-5][0-9]\|36[0-6])` |

(The `,` inside some classes, such as `[0,1]`, also matches a comma: a quirk of the source.) `awslogs-multiline-pattern` takes a regular expression directly. The docs' second example:

```console runnable
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs --log-opt awslogs-multiline-pattern='^INFO' busybox:1.37 sh -c 'echo INFO A message was logged; echo INFO Another multi-line message was logged; echo "     Some random message"; echo INFO Another message was logged'
INFO A message was logged
INFO Another multi-line message was logged
     Some random message
INFO Another message was logged
$ grep event cw.log
  event timestamp=1790724451630 message="INFO A message was logged\n"
  event timestamp=1790724451630 message="INFO Another multi-line message was logged\n     Some random message\n"
  event timestamp=1790724451630 message="INFO Another message was logged\n"
```

Both streams feed one buffer, so a line from standard error joins whatever event is open:

```console runnable
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs --log-opt awslogs-multiline-pattern='^INFO' busybox:1.37 sh -c 'echo INFO out; echo "  more out"; echo "  err line" >&2; echo INFO last'
INFO out
  more out
INFO last
  err line
$ grep event cw.log
  event timestamp=1790724451839 message="INFO out\n  more out\n"
  event timestamp=1790724451839 message="INFO last\n  err line\n"
```

`  err line` was written before `INFO last`, but the two streams are read separately and it arrived later, so it ended up in the wrong event.

An event is sent when the next matching line arrives, when the container stops, or when it has waited one flush interval; a comment in the source puts the worst case at twice the interval, 10 seconds by default.

The docs say that when both options are set, `awslogs-datetime-format` "always takes precedence". In fact the pair is refused:

```console runnable
$ docker run --rm --log-driver awslogs --log-opt awslogs-group=lab-logs --log-opt awslogs-datetime-format='%Y' --log-opt awslogs-multiline-pattern='^INFO' busybox:1.37 true
docker: Error response from daemon: you cannot configure log opt 'awslogs-datetime-format' and 'awslogs-multiline-pattern' at the same time

Run 'docker run --help' for more information
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs --log-opt awslogs-multiline-pattern='[' busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: awslogs could not parse multiline pattern key <nil>: error parsing regexp: missing closing ]: `[`

Run 'docker run --help' for more information
```

An invalid expression is found only at start, and the message says `<nil>` where the pattern should be: the source prints the compiled expression, which is empty after the failure.

### Embedded metrics, entities and ECS credentials

Three sets of options are in the source but not on the docs page.

**`awslogs-format=json/emf`** marks each request with the header `x-amzn-logs-format: json/emf`, so CloudWatch reads lines in the embedded metric format as metrics:

```console runnable
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs --log-opt awslogs-format=json/emf busybox:1.37 echo '{"_aws":{"Timestamp":1790000000000,"CloudWatchMetrics":[{"Namespace":"lab","Dimensions":[["svc"]],"Metrics":[{"Name":"hits"}]}]},"svc":"web","hits":1}'
{"_aws":{"Timestamp":1790000000000,"CloudWatchMetrics":[{"Namespace":"lab","Dimensions":[["svc"]],"Metrics":[{"Name":"hits"}]}]},"svc":"web","hits":1}
$ cat cw.log
[23:27:32] POST Logs_20140328.CreateLogStream
  credential: LABKEYID0000000001/20260929/eu-west-1/logs/aws4_request
  x-amzn-logs-format: json/emf
  user-agent includes: Docker/29.8.1
  {"logGroupName": "lab-logs", "logStreamName": "efab372476b13363c35963a81961234f7e0d607ac977be96d13e91360264419c"}
[23:27:32] POST Logs_20140328.PutLogEvents
  credential: LABKEYID0000000001/20260929/eu-west-1/logs/aws4_request
  x-amzn-logs-format: json/emf
  user-agent includes: Docker/29.8.1
  group=lab-logs stream=efab372476b13363c35963a81961234f7e0d607ac977be96d13e91360264419c
  event timestamp=1790724452110 message="<150 characters>"
$ docker run --rm --log-driver awslogs --log-opt awslogs-group=lab-logs --log-opt awslogs-format=json busybox:1.37 true
docker: Error response from daemon: unsupported log format 'json'

Run 'docker run --help' for more information
$ docker run --rm --log-driver awslogs --log-opt awslogs-group=lab-logs --log-opt awslogs-format=json/emf --log-opt awslogs-multiline-pattern='^INFO' busybox:1.37 true
docker: Error response from daemon: you cannot configure log opt 'awslogs-datetime-format' or 'awslogs-multiline-pattern' when log opt 'awslogs-format' is set to 'json/emf'

Run 'docker run --help' for more information
```

The line declares a metric `hits` in the namespace `lab` with the dimension `svc`. Docker only adds the header; the line itself is unchanged.

**`awslogs-entity-service-name`, `awslogs-entity-environment`** and **`awslogs-entity-attributes`** attach a CloudWatch *entity*, which links the logs to a service in CloudWatch's views. The first two take templates:

```console runnable
$ docker run --rm --name pay-api --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs --log-opt awslogs-entity-service-name='{{.Name}}' --log-opt awslogs-entity-environment=prod --log-opt awslogs-entity-attributes='team=payments,tier=1' busybox:1.37 echo with entity
with entity
$ grep -E "entity|event" cw.log
  entity={"attributes": {"team": "payments", "tier": "1"}, "keyAttributes": {"Environment": "prod", "Name": "pay-api", "Type": "Service"}}
  event timestamp=1790724452298 message="with entity"
$ docker run --rm --log-driver awslogs --log-opt awslogs-group=lab-logs --log-opt awslogs-entity-service-name=pay busybox:1.37 true
docker: Error response from daemon: log opts 'awslogs-entity-service-name' and 'awslogs-entity-environment' must be configured together

Run 'docker run --help' for more information
```

`Type` is always `Service`; the attributes are `key=value` pairs separated by commas, at most 10 (from the source).

**`awslogs-credentials-endpoint`** is what Amazon ECS uses: the value is a path, appended to `http://169.254.170.2`, where the ECS agent serves each task's credentials (from the source). With a stand-in at that address:

```console runnable
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 --log-opt awslogs-group=lab-logs --log-opt awslogs-credentials-endpoint=/v2/credentials/lab-task busybox:1.37 echo endpoint credentials
endpoint credentials
$ cat cred.log
[23:27:50] GET /v2/credentials/lab-task
$ grep credential cw.log
  credential: LABECSKEY0000000001/20260929/eu-west-1/logs/aws4_request
  credential: LABECSKEY0000000001/20260929/eu-west-1/logs/aws4_request
```

The daemon fetched the credentials from the endpoint and signed with them, not with the key in `/root/.aws/credentials`.

### When CloudWatch cannot be reached

In the default blocking mode, the stream is created before the container starts, so an unreachable API stops it:

```console runnable
$ docker run --rm --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4599 --log-opt awslogs-group=lab-logs busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: failed to create Cloudwatch log stream: operation error CloudWatch Logs: CreateLogStream, exceeded maximum number of attempts, 3, https response error StatusCode: 0, RequestID: , request send failed, Post "http://127.0.0.1:4599/": dial tcp 127.0.0.1:4599: connect: connection refused

Run 'docker run --help' for more information
```

With `mode=non-blocking`, the stream is created in the background, and the container starts at once:

```console runnable
$ docker run -d --name nbw --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4599 --log-opt awslogs-group=lab-logs --log-opt mode=non-blocking busybox:1.37 sh -c 'echo started; sleep 1d'
3f4aeb5a3fb0c72b355ed56b1fc26cedd3002e86f066e77bacb5cd8f2a460fd6
$ docker inspect -f '{{.State.Status}}' nbw
running
$ docker logs nbw
started
```

Meanwhile, the daemon keeps trying (from the daemon's log):

```text
time="2026-09-29T23:27:35.892268342Z" level=error msg="Error while trying to initialize awslogs. Retrying in: 2 seconds" container-id=3f4aeb5a3fb0c72b355ed56b1fc26cedd3002e86f066e77bacb5cd8f2a460fd6 container-name=/nbw error="<nil>"
time="2026-09-29T23:27:39.503925386Z" level=error msg="Error while trying to initialize awslogs. Retrying in: 4 seconds" container-id=3f4aeb5a3fb0c72b355ed56b1fc26cedd3002e86f066e77bacb5cd8f2a460fd6 container-name=/nbw error="<nil>"
```

- The driver retries with a doubling wait, up to 32 seconds, until the stream exists or the container stops (from the source).
- `error="<nil>"` hides the real reason: the source logs a variable that is always empty at that point. The reason is the one the blocking run printed.
- Lines wait meanwhile in the driver's queue (4,096 events). When it is full, they pile up in the non-blocking ring buffer (`max-buffer-size`, 1 MB by default), and are dropped when that is full too.

### awslogs options

| Option | Default | Checked |
| --- | --- | --- |
| `awslogs-group` | required | at create |
| `awslogs-region` | the daemon's `AWS_REGION`, then EC2 metadata | at start |
| `awslogs-endpoint` | built from the region | at start |
| `awslogs-stream` | `tag`, else the full container ID | |
| `awslogs-create-group` | `false` | a boolean, at create |
| `awslogs-create-stream` | `true` | a boolean, at create |
| `awslogs-datetime-format`, `awslogs-multiline-pattern` | none; not both | the expression at start |
| `awslogs-force-flush-interval-seconds` | `5` | a positive integer, at create |
| `awslogs-max-buffered-events` | `4096` | a positive integer, at create |
| `awslogs-format` | none; only `json/emf` | at create (not in the docs) |
| `awslogs-credentials-endpoint` | none | (not in the docs) |
| `awslogs-entity-service-name`, `-environment`, `-attributes` | none; the first two together | at create (not in the docs) |
| `tag` | `{{.FullID}}` | |

```console runnable
$ docker run --rm --log-driver awslogs --log-opt awslogs-group=lab-logs --log-opt awslogs-create-group=maybe busybox:1.37 true
docker: Error response from daemon: must specify valid value for log opt 'awslogs-create-group': strconv.ParseBool: parsing "maybe": invalid syntax

Run 'docker run --help' for more information
$ docker run --rm --log-driver awslogs --log-opt awslogs-group=lab-logs --log-opt awslogs-force-flush-interval-seconds=0 busybox:1.37 true
docker: Error response from daemon: must specify a positive integer for log opt 'awslogs-force-flush-interval-seconds': 0

Run 'docker run --help' for more information
$ docker run --rm --log-driver awslogs --log-opt awslogs-group=lab-logs --log-opt awslogs-max-buffered-events=lots busybox:1.37 true
docker: Error response from daemon: must specify a positive integer for log opt 'awslogs-max-buffered-events': lots

Run 'docker run --help' for more information
```

```quiz
id: aws-region-env
question: "A container runs with `-e AWS_REGION=eu-west-1 --log-driver awslogs --log-opt awslogs-group=app` on a laptop. What happens?"
options:
  - text: "It fails after a few seconds with cannot determine region: the daemon never reads the container's variables and falls back to EC2 metadata"
    correct: true
  - text: "It logs to eu-west-1"
    why: "AWS_REGION is read from the daemon's environment, not the container's."
  - text: "It logs to us-east-1, the SDK's default"
    why: "There is no default region; without one the driver asks the instance metadata service."
  - text: "It is refused at create because awslogs-region is required"
    why: "Only awslogs-group is required."
explain: "Set --log-opt awslogs-region, or AWS_REGION in the daemon's environment."
```

```quiz
id: aws-long-line
question: "A container writes one 100,000-character line. How many events do awslogs and gelf send?"
options:
  - text: "awslogs one, gelf seven"
    correct: true
  - text: "Both seven"
    why: "awslogs reads lines up to 262,118 bytes; only the other drivers get 16 KiB pieces."
  - text: "Both one"
    why: "gelf gets 16 KiB pieces, and each piece is a message: 100,000 / 16,384 is 6.1, so seven."
  - text: "awslogs two, gelf one"
    why: "One awslogs event holds up to 262,118 bytes."
explain: "awslogs sets its own read size, CloudWatch's event limit of 256 KiB minus 26 bytes."
```

```quiz
id: aws-both-patterns
question: "What does Docker do with `--log-opt awslogs-datetime-format='%Y-%m-%d' --log-opt awslogs-multiline-pattern='^ERROR'`?"
options:
  - text: "Refuses the container: the two options cannot be set together"
    correct: true
  - text: "Uses the datetime format, as the docs say"
    why: "The docs say it takes precedence, but the validator refuses the pair."
  - text: "Uses the multiline pattern"
    why: "Neither is used; the container is not created."
  - text: "Starts an event at a line that matches either one"
    why: "The options are never combined."
explain: "Pick one. A format becomes a regular expression anyway."
```

## Splunk

The `splunk` driver posts events to Splunk's **HTTP Event Collector** (HEC). It needs a URL and a token, and both are checked only when the container starts, as are the formats and levels:

```console runnable
$ docker run --rm --log-driver splunk busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: splunk: splunk-url is expected

Run 'docker run --help' for more information
$ docker run --rm --log-driver splunk --log-opt splunk-url=http://127.0.0.1:8088 busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: splunk: splunk-token is expected

Run 'docker run --help' for more information
$ docker run --rm --log-driver splunk --log-opt splunk-url=http://127.0.0.1:8088/services/collector --log-opt splunk-token=labtoken busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: splunk: expected format scheme://dns_name_or_ip:port for splunk-url

Run 'docker run --help' for more information
$ docker run --rm --log-driver splunk --log-opt splunk-url=127.0.0.1:8088 --log-opt splunk-token=labtoken busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: splunk: failed to parse 127.0.0.1:8088 as url value in splunk-url

Run 'docker run --help' for more information
$ docker run --rm --log-driver splunk --log-opt splunk-url=http://127.0.0.1:8088 --log-opt splunk-token=labtoken --log-opt splunk-host=x busybox:1.37 true
docker: Error response from daemon: unknown log opt 'splunk-host' for splunk log driver

Run 'docker run --help' for more information
```

`splunk-url` is only a scheme, `http` or `https`, a host and a port, with no path: the driver adds its own, `/services/collector/event/1.0`. Only unknown option names fail at create.

### Verifying the connection

Before the container starts, the driver sends an `OPTIONS` request to the collector, unless `splunk-verify-connection=false`:

```console runnable
$ docker run --rm --log-driver splunk --log-opt splunk-url=http://127.0.0.1:8088 --log-opt splunk-token=labtoken busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: Options "http://127.0.0.1:8088/services/collector/event/1.0": dial tcp 127.0.0.1:8088: connect: connection refused

Run 'docker run --help' for more information
```

The request carries no token, so it proves only that the collector answers. A collector that answers with an error code stops the container too; the stand-in on port 8090 answers `403`:

```console runnable
$ docker run --rm --log-driver splunk --log-opt splunk-url=http://127.0.0.1:8090 --log-opt splunk-token=wrong busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: splunk: failed to verify connection - 403 Forbidden - {"text": "Invalid token", "code": 4}

Run 'docker run --help' for more information
```

### The inline format

With the stand-in on port 8088, a script writes to both streams, an empty line and a JSON line:

```console runnable
$ cat lines.sh
echo to stdout
echo to stderr >&2
echo
echo '{"level":"info","msg":"a json line"}'
$ docker run --rm --name sp1 -v /home/learner/lab/rl/lines.sh:/lines.sh --log-driver splunk --log-opt splunk-url=http://127.0.0.1:8088 --log-opt splunk-token=labtoken --label team=web --log-opt labels=team -e REGION=eu --log-opt env=REGION busybox:1.37 sh /lines.sh
to stderr
to stdout

{"level":"info","msg":"a json line"}
$ cat hec.log
[23:29:26] OPTIONS /services/collector/event/1.0
[23:29:26] POST /services/collector/event/1.0
  Authorization: Splunk labtoken
  [618 bytes]
{
  "event": {
    "attrs": {
      "REGION": "eu",
      "team": "web"
    },
    "line": "to stderr",
    "source": "stderr",
    "tag": "ecccdd0c9baf"
  },
  "host": "node1",
  "time": "1790724566.266248"
}
{
  "event": {
    "attrs": {
      "REGION": "eu",
      "team": "web"
    },
    "line": "to stdout",
    "source": "stdout",
    "tag": "ecccdd0c9baf"
  },
  "host": "node1",
  "time": "1790724566.266304"
}
{
  "event": {
    "attrs": {
      "REGION": "eu",
      "team": "web"
    },
    "line": "",
    "source": "stdout",
    "tag": "ecccdd0c9baf"
  },
  "host": "node1",
  "time": "1790724566.266306"
}
{
  "event": {
    "attrs": {
      "REGION": "eu",
      "team": "web"
    },
    "line": "{\"level\":\"info\",\"msg\":\"a json line\"}",
    "source": "stdout",
    "tag": "ecccdd0c9baf"
  },
  "host": "node1",
  "time": "1790724566.266307"
}
  (4 events)
$ hostname
node1
```

- **One request** carried all four events, as 618 bytes of JSON objects written back to back, with nothing between them; HEC accepts that.
- **`Authorization: Splunk labtoken`** is how HEC takes the token.
- **`host`** is the daemon's host name, and **`time`** is when Docker read the line, in seconds with microseconds, as a string.
- **`event`** holds the line, its stream in `source`, the tag (the short ID by default) and the labels and variables in `attrs`.
- **The empty line** was sent, as `""`.

### The json and raw formats

`splunk-format=json` sends a line that parses as JSON as an object, and any other line as a string:

```console runnable
$ docker run --rm --name sp2 -v /home/learner/lab/rl/lines.sh:/lines.sh --log-driver splunk --log-opt splunk-url=http://127.0.0.1:8088 --log-opt splunk-token=labtoken --log-opt splunk-format=json busybox:1.37 sh /lines.sh
to stderr
to stdout

{"level":"info","msg":"a json line"}
$ grep -A12 '"line": {' hec.log | head -14
    "line": {
      "level": "info",
      "msg": "a json line"
    },
    "source": "stdout",
    "tag": "3df1d2395922"
  },
  "host": "node1",
  "time": "1790724566.499400"
}
  (4 events)
$ grep '"line"' hec.log
    "line": "to stderr",
    "line": "to stdout",
    "line": "",
    "line": {
```

Splunk can then search `line.level` as a field.

`splunk-format=raw` sends each event as plain text: the tag, then each attribute as `key=value`, then the line:

```console runnable
$ docker run --rm --name sp3 -v /home/learner/lab/rl/lines.sh:/lines.sh --log-driver splunk --log-opt splunk-url=http://127.0.0.1:8088 --log-opt splunk-token=labtoken --log-opt splunk-format=raw --label team=web --log-opt labels=team -e REGION=eu --log-opt env=REGION --log-opt tag='{{.Name}}' busybox:1.37 sh /lines.sh
to stderr
to stdout

{"level":"info","msg":"a json line"}
$ cat hec.log
[23:29:26] OPTIONS /services/collector/event/1.0
[23:29:26] POST /services/collector/event/1.0
  Authorization: Splunk labtoken
  [293 bytes]
{
  "event": "sp3 team=web REGION=eu to stderr",
  "host": "node1",
  "time": "1790724566.732422"
}
{
  "event": "sp3 team=web REGION=eu to stdout",
  "host": "node1",
  "time": "1790724566.732437"
}
{
  "event": "sp3 team=web REGION=eu {\"level\":\"info\",\"msg\":\"a json line\"}",
  "host": "node1",
  "time": "1790724566.732446"
}
  (3 events)
```

- Three events: raw drops empty and blank lines, because HEC refuses them (from the source).
- The stream is gone: raw has no `source` field.
- The attributes come from a Go map, whose order is random, so another container may get `REGION=eu team=web`.

`tag=` with an empty value removes the tag, and `splunk-source`, `splunk-sourcetype` and `splunk-index` become fields of the event, next to `host`:

```console runnable
$ docker run --rm --log-driver splunk --log-opt splunk-url=http://127.0.0.1:8088 --log-opt splunk-token=labtoken --log-opt tag= --log-opt splunk-source=web --log-opt splunk-sourcetype=docker:web --log-opt splunk-index=main busybox:1.37 echo fields
fields
$ cat hec.log
[23:29:26] OPTIONS /services/collector/event/1.0
[23:29:26] POST /services/collector/event/1.0
  Authorization: Splunk labtoken
  [143 bytes]
{
  "event": {
    "line": "fields",
    "source": "stdout"
  },
  "host": "node1",
  "index": "main",
  "source": "web",
  "sourcetype": "docker:web",
  "time": "1790724566.965565"
}
  (1 events)
```

There are now two `source` fields: the event's own, the stream, and Splunk's, `web`.

### Compression and channels

```console runnable
$ docker run --rm --log-driver splunk --log-opt splunk-url=http://127.0.0.1:8088 --log-opt splunk-token=labtoken --log-opt splunk-gzip=true --log-opt splunk-gzip-level=9 --log-opt splunk-index-acknowledgment=true busybox:1.37 sh -c 'for i in 1 2 3; do echo compressed line $i; done'
compressed line 1
compressed line 2
compressed line 3
$ grep -E '^\[|^  ' hec.log
[23:29:27] OPTIONS /services/collector/event/1.0
[23:29:27] POST /services/collector/event/1.0
  Authorization: Splunk labtoken
  Content-Encoding: gzip
  X-Splunk-Request-Channel: 3c34e3a1-046a-47ae-8bc8-58ff04ac6faa
  [gzip 144 bytes, 357 bytes]
  "event": {
    "line": "compressed line 1",
    "source": "stdout",
    "tag": "3fb2216edaa7"
  },
  "host": "node1",
  "time": "1790724567.163480"
  "event": {
    "line": "compressed line 2",
    "source": "stdout",
    "tag": "3fb2216edaa7"
  },
  "host": "node1",
  "time": "1790724567.163488"
  "event": {
    "line": "compressed line 3",
    "source": "stdout",
    "tag": "3fb2216edaa7"
  },
  "host": "node1",
  "time": "1790724567.163504"
  (3 events)
```

- `splunk-gzip=true` compresses the whole request, `Content-Encoding: gzip`: 357 bytes became 144. `splunk-gzip-level` goes from -1, the default, to 9.
- `splunk-index-acknowledgment=true` (not in the docs' table) adds `X-Splunk-Request-Channel`, a new random UUID for each request. A token with indexer acknowledgment turned on refuses requests without a channel. The driver does not ask HEC whether the events were indexed (from the source), so it gains no delivery guarantee.

### Batches

The driver sends every 5 seconds, or as soon as 1,000 messages are waiting:

```console runnable
$ docker run --rm --log-driver splunk --log-opt splunk-url=http://127.0.0.1:8088 --log-opt splunk-token=labtoken busybox:1.37 sh -c 'for i in 1 2 3 4 5 6 7 8; do echo tick $i; sleep 1; done'
tick 1
tick 2
tick 3
tick 4
tick 5
tick 6
tick 7
tick 8
$ grep -E '^\[|"line"|events\)' hec.log
[23:29:27] OPTIONS /services/collector/event/1.0
[23:29:32] POST /services/collector/event/1.0
    "line": "tick 1",
    "line": "tick 2",
    "line": "tick 3",
    "line": "tick 4",
    "line": "tick 5",
  (5 events)
[23:29:35] POST /services/collector/event/1.0
    "line": "tick 6",
    "line": "tick 7",
    "line": "tick 8",
  (3 events)
```

These numbers are not log options but variables of the **daemon's** environment (from the docs):

| Variable | Default | Meaning |
| --- | --- | --- |
| `SPLUNK_LOGGING_DRIVER_POST_MESSAGES_FREQUENCY` | `5s` | how long to wait for more messages |
| `SPLUNK_LOGGING_DRIVER_POST_MESSAGES_BATCH_SIZE` | `1000` | messages per request |
| `SPLUNK_LOGGING_DRIVER_BUFFER_MAX` | `10 * 1000` | messages kept for retries |
| `SPLUNK_LOGGING_DRIVER_CHANNEL_SIZE` | `4 * 1000` | messages waiting for the batching worker |

### When HEC refuses or is gone

The stand-in now accepts `OPTIONS` but answers every `POST` with `503`:

```console runnable
$ docker run --rm --log-driver splunk --log-opt splunk-url=http://127.0.0.1:8088 --log-opt splunk-token=labtoken busybox:1.37 sh -c 'echo one; echo two'
one
two
$ grep -E '^\[|events\)' hecfail.log
[23:29:37] OPTIONS /services/collector/event/1.0
[23:29:37] POST /services/collector/event/1.0
  (2 events)
```

What the daemon logs (from the daemon's log, the container ID removed):

```text
time="2026-09-29T23:29:37.918512677Z" level=warning msg="Error while sending logs" error="splunk: failed to send event - 503 Service Unavailable - {\"text\": \"Server is busy\", \"code\": 9}" module=logger/splunk
time="2026-09-29T23:29:37.918532010Z" level=error msg="Failed to send a message" message="{\"event\":{\"line\":\"one\",\"source\":\"stdout\",\"tag\":\"8873ec548716\"},\"time\":\"1790724577.902041\",\"host\":\"node1\"}"
time="2026-09-29T23:29:37.918545635Z" level=error msg="Failed to send a message" message="{\"event\":{\"line\":\"two\",\"source\":\"stdout\",\"tag\":\"8873ec548716\"},\"time\":\"1790724577.902053\",\"host\":\"node1\"}"
```

Here the container had already stopped, so this was the driver's last attempt. While a container runs, a failed batch stays in memory and is tried again with the next one; once 10,000 messages are waiting, the oldest batch of 1,000 is written to the daemon's log and dropped. When the container stops, **every unsent message is written, in full, to the daemon's log** (from the source). The lines are not lost, but they now sit in the daemon's log, secrets included.

`splunk-verify-connection=false` lets a container start with no collector at all, and its lines end up there too:

```console runnable
$ docker run --rm --log-driver splunk --log-opt splunk-url=http://127.0.0.1:8088 --log-opt splunk-token=labtoken --log-opt splunk-verify-connection=false busybox:1.37 echo into the void
into the void
```

The daemon logs the refused connection, then the line (from the daemon's log, the container ID removed):

```text
time="2026-09-29T23:29:39.176405719Z" level=warning msg="Error while sending logs" error="Post \"http://127.0.0.1:8088/services/collector/event/1.0\": dial tcp 127.0.0.1:8088: connect: connection refused" module=logger/splunk
time="2026-09-29T23:29:39.176434011Z" level=error msg="Failed to send a message" message="{\"event\":{\"line\":\"into the void\",\"source\":\"stdout\",\"tag\":\"b038c3f2a07b\"},\"time\":\"1790724579.159995\",\"host\":\"node1\"}"
```

And, as with every remote driver, `docker logs` on a stopped container starts the driver again, which verifies the connection:

```console runnable
$ docker run --name sp4 --log-driver splunk --log-opt splunk-url=http://127.0.0.1:8088 --log-opt splunk-token=labtoken busybox:1.37 echo cached copy
cached copy
$ docker logs sp4
cached copy
$ cat hec.log
[23:29:35] OPTIONS /services/collector/event/1.0
$ docker logs sp4
Error response from daemon: Options "http://127.0.0.1:8088/services/collector/event/1.0": dial tcp 127.0.0.1:8088: connect: connection refused
```

The second `docker logs` ran after the collector stopped.

### TLS

Splunk ships with a certificate for the name `SplunkServerDefaultCert`, signed by its own CA, which is why the docs' example passes both `splunk-capath` and `splunk-caname`. A stand-in on port 8089 presents such a certificate:

```console runnable
$ docker run --rm --log-driver splunk --log-opt splunk-url=https://127.0.0.1:8089 --log-opt splunk-token=labtoken busybox:1.37 echo no ca
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: Options "https://127.0.0.1:8089/services/collector/event/1.0": tls: failed to verify certificate: x509: cannot validate certificate for 127.0.0.1 because it doesn't contain any IP SANs

Run 'docker run --help' for more information
$ docker run --rm --log-driver splunk --log-opt splunk-url=https://127.0.0.1:8089 --log-opt splunk-token=labtoken --log-opt splunk-capath=/home/learner/lab/rl/tls/ca.pem busybox:1.37 echo ca only
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: Options "https://127.0.0.1:8089/services/collector/event/1.0": tls: failed to verify certificate: x509: cannot validate certificate for 127.0.0.1 because it doesn't contain any IP SANs

Run 'docker run --help' for more information
$ docker run --rm --log-driver splunk --log-opt splunk-url=https://127.0.0.1:8089 --log-opt splunk-token=labtoken --log-opt splunk-capath=/home/learner/lab/rl/tls/ca.pem --log-opt splunk-caname=SplunkServerDefaultCert busybox:1.37 echo ca and name
ca and name
$ docker run --rm --log-driver splunk --log-opt splunk-url=https://127.0.0.1:8089 --log-opt splunk-token=labtoken --log-opt splunk-insecureskipverify=true busybox:1.37 echo skip verify
skip verify
$ docker run --rm --log-driver splunk --log-opt splunk-url=https://127.0.0.1:8089 --log-opt splunk-token=labtoken --log-opt splunk-capath=/home/learner/lab/rl/tls/nope.pem busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: open /home/learner/lab/rl/tls/nope.pem: no such file or directory

Run 'docker run --help' for more information
```

- The certificate is valid for a name, not for the address `127.0.0.1` in the URL, so trusting the CA is not enough.
- `splunk-caname` is the name to check the certificate against instead of the URL's host (from the docs: "by default the hostname of the `splunk-url` is used").
- `splunk-insecureskipverify=true` skips the check. Unlike syslog's option, it reads the value, so `false` means false (from the source).

### Splunk options

| Option | Default | Checked |
| --- | --- | --- |
| `splunk-url` | required: `http(s)://host:port` | at start |
| `splunk-token` | required | at start |
| `splunk-source`, `splunk-sourcetype`, `splunk-index` | none | |
| `splunk-capath`, `splunk-caname` | the system's CAs, the URL's host | at start |
| `splunk-insecureskipverify` | `false` | a boolean, at start |
| `splunk-format` | `inline`; or `json`, `raw` | at start |
| `splunk-verify-connection` | `true` | a boolean, at start |
| `splunk-gzip`, `splunk-gzip-level` | `false`, `-1` | at start |
| `splunk-index-acknowledgment` | `false` | a boolean, at start (not in the docs' table) |
| `tag`, `labels`, `labels-regex`, `env`, `env-regex` | tag `{{.ID}}` | |

```console runnable
$ docker run --rm --log-driver splunk --log-opt splunk-url=http://127.0.0.1:8088 --log-opt splunk-token=labtoken --log-opt splunk-verify-connection=false --log-opt splunk-format=xml busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: unknown format specified xml, supported formats are inline, json and raw

Run 'docker run --help' for more information
$ docker run --rm --log-driver splunk --log-opt splunk-url=http://127.0.0.1:8088 --log-opt splunk-token=labtoken --log-opt splunk-verify-connection=false --log-opt splunk-gzip-level=10 busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: not supported level '10' for splunk-gzip-level (supported values between -1 and 9)

Run 'docker run --help' for more information
$ docker run --rm --log-driver splunk --log-opt splunk-url=http://127.0.0.1:8088 --log-opt splunk-token=labtoken --log-opt splunk-verify-connection=maybe busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: strconv.ParseBool: parsing "maybe": invalid syntax

Run 'docker run --help' for more information
```

```quiz
id: splunk-lost-lines
question: "HEC answers every POST from a container with 503, and the container exits. Where are its lines?"
options:
  - text: "In the daemon's log, one Failed to send a message error per line, with the full event"
    correct: true
  - text: "Nowhere: the driver drops them"
    why: "On its last attempt the driver writes every unsent message to the daemon's log."
  - text: "In the dual logging cache only"
    why: "They are in the cache too, but the cache is written only when the driver accepts a line, and it did: sending happens later, in batches."
  - text: "In a retry queue that survives a daemon restart"
    why: "The retry buffer is in memory."
explain: "Anything a container logs to splunk can end up in the daemon's log, secrets included."
```

```quiz
id: splunk-raw-empty
question: "A container writes `ready`, an empty line, and `done` with `splunk-format=raw`. How many events reach HEC?"
options:
  - text: "Two: raw skips empty and blank lines"
    correct: true
  - text: "Three"
    why: "That is the inline and json formats, which send the empty line as an empty string."
  - text: "One, with all three lines"
    why: "Every line is its own event; they only share a request."
  - text: "None: raw needs splunk-sourcetype"
    why: "No option is needed."
explain: "HEC refuses empty events, so the raw format leaves them out."
```

## gcplogs

`gcplogs` writes to Google Cloud Logging. On a Google Compute Engine machine, it reads the project, zone, instance name and ID from the metadata server; anywhere else, it needs `gcp-project` and credentials (from the docs). This machine has neither:

```console runnable
$ docker run --rm --log-driver gcplogs busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: No project was specified and couldn't read project from the metadata server. Please specify a project

Run 'docker run --help' for more information
$ docker run --rm --log-driver gcplogs --log-opt gcp-project=lab-project busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: credentials: could not find default credentials. See https://cloud.google.com/docs/authentication/external/set-up-adc for more information

Run 'docker run --help' for more information
$ docker run --rm --log-driver gcplogs --log-opt gcp-project=lab-project --log-opt tag=web busybox:1.37 true
docker: Error response from daemon: "tag" is not a valid option for the gcplogs driver

Run 'docker run --help' for more information
```

- The credentials are Google's *Application Default Credentials*: the file named by `GOOGLE_APPLICATION_CREDENTIALS` in the **daemon's** environment, the gcloud user's default file, or the machine's service account on Google Cloud. The docs' systemd example sets the variable to `uQWVCPkMTI34bpssr1HI`, but its value must be the path of a JSON key file.
- With credentials, the driver sends a test request (a `Ping`) before the container starts (from the source).
- `gcplogs` has no `tag`: only `gcp-project`, `gcp-log-cmd`, `gcp-meta-zone`, `gcp-meta-name`, `gcp-meta-id` and the attribute options.

Each line becomes one entry in the log `gcplogs-docker-driver`, with this payload (from the source):

```json
{
  "instance": { "zone": "…", "name": "…", "id": "…" },
  "container": {
    "name": "/web",
    "id": "<full container ID>",
    "imageName": "…",
    "imageId": "sha256:…",
    "created": "…",
    "command": "…",
    "metadata": { "location": "west", "TEST": "false" }
  },
  "message": "the line"
}
```

- `instance` comes from the metadata server on Google Cloud. Elsewhere it comes from the `gcp-meta-*` options, which "don't override the values from metadata server" (from the docs).
- `command` is filled only when `gcp-log-cmd` is exactly `true` (from the source).
- `metadata` holds the `labels` and `env` attributes; on a collision, the variable wins (from the docs).
- The stream is not in the payload.
- The client library sends entries in the background and drops them when its buffer overflows; the daemon logs `gcplogs driver has dropped N logs` at the first drop and every 1,000 after (from the source).

## etwlogs

`etwlogs` exists only in Docker Engine for Windows. On Linux, Docker takes an unknown driver name for a logging plugin, the subject of the next lesson:

```console runnable
$ docker run --rm --log-driver etwlogs busybox:1.37 true
docker: Error response from daemon: error looking up logging plugin etwlogs: plugin "etwlogs" not found

Run 'docker run --help' for more information
```

On Windows, it emits each line as an event of *Event Tracing for Windows*, from a provider with the GUID `{a3693192-9ed6-46d2-a981-f8226c8363bd}` (from the docs). The docs' way to record them:

```text
logman start -ets DockerContainerLogs -p "{a3693192-9ed6-46d2-a981-f8226c8363bd}" 0x0 -o trace.etl
logman stop -ets DockerContainerLogs
tracerpt -y trace.etl
```

`logman start` begins recording that provider's events to `trace.etl`; containers then run with `--log-driver=etwlogs`; `logman stop` ends the recording, and `tracerpt` converts the file to readable form. Each event is one string (from the docs):

```text
container_name: %s, image_name: %s, container_id: %s, image_id: %s, source: [stdout | stderr], log: %s
```

The docs' example event, split over lines for reading (from the docs):

```text
container_name: backstabbing_spence,
image_name: windowsservercore,
container_id: f14bb55aa862d7596b03a33251c1be7dbbec8056bbdead1da8ec5ecebbe29731,
image_id: sha256:2f9e19bd998d3565b4f345ac9aaf6e3fc555406239a4fb1b1ba879673713824b,
source: stdout,
log: Hello world!
```

- `container_name` is the name the container had when it started; a later rename does not change it.
- Both IDs are full, 64 hexadecimal characters.
- The event's time is not in the string: ETW stores a timestamp with every event.
- The provider emits only this string, not a structured ETW event, so no manifest has to be registered to read it (from the docs). A listener can even start before Docker registers the provider.

```command
id: awslogs-cmd
question: "Run `myapp:1.0` in the background as `api`, logging to CloudWatch in `eu-west-1`, group `prod-api`, created if missing, with events starting at lines that begin with `ERROR` or `INFO`."
accept:
  - docker run -d --name api --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-group=prod-api --log-opt awslogs-create-group=true --log-opt awslogs-multiline-pattern='^(ERROR|INFO)' myapp:1.0
  - docker run -d --name api --log-driver awslogs --log-opt awslogs-region=eu-west-1 --log-opt awslogs-group=prod-api --log-opt awslogs-create-group=true --log-opt "awslogs-multiline-pattern=^(ERROR|INFO)" myapp:1.0
pattern: '^docker (container )?run -d --name api --log-driver[ =]awslogs( --log-opt[ =](awslogs-region=eu-west-1|awslogs-group=prod-api|awslogs-create-group=true|[''"]?awslogs-multiline-pattern=[''"]?\^\((ERROR\|INFO|INFO\|ERROR)\)[''"]?)){4} myapp:1\.0$'
placeholder: docker run -d --name api …
```

## Practice

Nothing here reaches AWS or Splunk: both tasks point at local addresses where nothing listens, and use the options that let a container start anyway.

```task
id: aws-nonblocking
title: CloudWatch logging that does not block startup
goal: |
  Run `busybox` in the background as `api`, running `sh -c 'echo api up; sleep 1d'`, with the `awslogs` driver:

  - region `eu-west-1`, endpoint `http://127.0.0.1:4566` (a CloudWatch stand-in that is not running)
  - group `lab-logs`, created if missing, and the stream `api`
  - a delivery mode in which the container starts although nothing answers

  Then check that `docker logs api` shows its line.
hints:
  - "In blocking mode the stream is created before the container starts."
checks:
  - name: api is running
    run: docker inspect -f '{{.State.Running}}' api
    expect: "true"
  - name: It uses awslogs to the local endpoint in eu-west-1
    run: docker inspect -f '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "awslogs-region"}} {{index .HostConfig.LogConfig.Config "awslogs-endpoint"}}' api
    expect: awslogs eu-west-1 http://127.0.0.1:4566
  - name: Group lab-logs, created if missing, stream api, non-blocking
    run: docker inspect -f '{{index .HostConfig.LogConfig.Config "awslogs-group"}} {{index .HostConfig.LogConfig.Config "awslogs-create-group"}} {{index .HostConfig.LogConfig.Config "awslogs-stream"}} {{index .HostConfig.LogConfig.Config "mode"}}' api
    expect: lab-logs true api non-blocking
  - name: docker logs reads the cache
    run: sleep 1; docker logs api
    expect: api up
solution: |
  docker run -d --name api --log-driver awslogs \
    --log-opt awslogs-region=eu-west-1 --log-opt awslogs-endpoint=http://127.0.0.1:4566 \
    --log-opt awslogs-group=lab-logs --log-opt awslogs-create-group=true \
    --log-opt awslogs-stream=api --log-opt mode=non-blocking \
    busybox sh -c 'echo api up; sleep 1d'
  docker logs api
```

```task
id: splunk-json
title: Splunk events as JSON objects
goal: |
  Run `busybox` in the background as `events`, running `sh -c 'echo ready; sleep 1d'`, with the `splunk` driver:

  - to `http://127.0.0.1:8088` with the token `labtoken`
  - in the format that sends JSON lines as objects
  - with the source type `docker:events` and the index `main`
  - compressed with gzip
  - starting even though no collector runs
checks:
  - name: events is running
    run: docker inspect -f '{{.State.Running}}' events
    expect: "true"
  - name: splunk to 127.0.0.1:8088 with labtoken
    run: docker inspect -f '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "splunk-url"}} {{index .HostConfig.LogConfig.Config "splunk-token"}}' events
    expect: splunk http://127.0.0.1:8088 labtoken
  - name: json format, docker:events, index main, gzip
    run: docker inspect -f '{{index .HostConfig.LogConfig.Config "splunk-format"}} {{index .HostConfig.LogConfig.Config "splunk-sourcetype"}} {{index .HostConfig.LogConfig.Config "splunk-index"}} {{index .HostConfig.LogConfig.Config "splunk-gzip"}}' events
    expect: json docker:events main true
  - name: The connection is not verified
    run: docker inspect -f '{{index .HostConfig.LogConfig.Config "splunk-verify-connection"}}' events
    expect: "false"
solution: |
  docker run -d --name events --log-driver splunk \
    --log-opt splunk-url=http://127.0.0.1:8088 --log-opt splunk-token=labtoken \
    --log-opt splunk-format=json --log-opt splunk-sourcetype=docker:events \
    --log-opt splunk-index=main --log-opt splunk-gzip=true \
    --log-opt splunk-verify-connection=false \
    busybox sh -c 'echo ready; sleep 1d'
```

```exercise
id: compose-cloud-logging
title: Cloud logging in Compose
prompt: |
  Write a Compose file for the project `cloudlog` with two `busybox` services that run `sleep 1d`:

  - `api`: `awslogs` in `eu-west-1` through the endpoint `http://127.0.0.1:4566`, group `lab-logs` created if missing, the container's name as the stream through a `tag` template, and non-blocking delivery
  - `web`: `splunk` to `http://127.0.0.1:8088` with the token `labtoken`, in the `raw` format, without verifying the connection

  Neither service exists here, so both must start without it. Log option values are strings: quote `true` and `false`.
file: /home/learner/lab/m09/cloudlog/compose.yaml
lang: yaml
starter: |
  name: cloudlog
  services:
before: cd /home/learner/lab/m09/cloudlog 2>/dev/null && docker compose down >/dev/null 2>&1; true
checks:
  - name: The project starts
    run: cd /home/learner/lab/m09/cloudlog && docker compose up -d >/dev/null 2>&1 && echo started
    expect: started
  - name: api uses awslogs, non-blocking, with the name as tag
    run: docker inspect -f '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "awslogs-group"}} {{index .HostConfig.LogConfig.Config "awslogs-create-group"}} {{index .HostConfig.LogConfig.Config "mode"}} {{index .HostConfig.LogConfig.Config "tag"}} {{.State.Running}}' cloudlog-api-1
    expect: awslogs lab-logs true non-blocking {{.Name}} true
  - name: web uses splunk raw without verification
    run: docker inspect -f '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "splunk-format"}} {{index .HostConfig.LogConfig.Config "splunk-verify-connection"}} {{.State.Running}}' cloudlog-web-1
    expect: splunk raw false true
solution: |
  name: cloudlog
  services:
    api:
      image: busybox
      command: ["sleep", "1d"]
      logging:
        driver: awslogs
        options:
          awslogs-region: eu-west-1
          awslogs-endpoint: "http://127.0.0.1:4566"
          awslogs-group: lab-logs
          awslogs-create-group: "true"
          tag: "{{.Name}}"
          mode: non-blocking
    web:
      image: busybox
      command: ["sleep", "1d"]
      logging:
        driver: splunk
        options:
          splunk-url: "http://127.0.0.1:8088"
          splunk-token: labtoken
          splunk-format: raw
          splunk-verify-connection: "false"
```

```mistakes Common mistakes
- **Passing `-e AWS_REGION` or AWS keys to the container.** The daemon reads its own environment, its `/root/.aws` files, or the instance's role.
- **Expecting a container to start while CloudWatch or Splunk is unreachable.** Use `mode=non-blocking` for awslogs, `splunk-verify-connection=false` for splunk, and accept that lines can be lost.
- **Giving `labels` or `env` to awslogs.** It refuses them; put what you need in the stream name with `tag`.
- **Setting both `awslogs-datetime-format` and `awslogs-multiline-pattern`**, as the docs suggest you may. The container is refused.
- **Forgetting that multi-line events mix streams.** A line from standard error joins the open event.
- **Adding a path to `splunk-url`.** The driver adds `/services/collector/event/1.0` and refuses any other.
- **Trusting the CA and connecting by IP to a certificate issued for a name.** Add `splunk-caname`.
- **Assuming failed Splunk lines vanish.** They are written, in full, to the daemon's log.
- **Expecting `docker logs` to work on a stopped container while the service is down.** It starts the driver, which checks the service first.
- **Looking for etwlogs on Linux.** It exists only on Windows.
```
