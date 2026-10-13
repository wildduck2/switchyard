---
id: events
title: The events stream
summary: "The Docker daemon announces everything it does as events: container created, started, killed, died, out of memory, healthcheck failed, image pulled, volume mounted, network connected, configuration reloaded. See what each event carries, how the daemon keeps only the last 256 in memory, which combinations of `--since` and `--until` replay, stream or fail, and how every filter really matches, prefixes, label AND and overwritten attributes included. Then read a container's whole life from its events, format them for scripts, and read the same stream from the API."
minutes: 35
objectives:
  - "Read an event's type, action, actor and attributes, and explain how long the daemon keeps events"
  - "Choose `--since` and `--until` to watch live, replay a window, or both, and predict when the command ends"
  - "Filter by type, event, container, image, label and the other keys, knowing which match by prefix, which must all match, and which typos pass silently"
  - "Reconstruct what happened to a container from its events: stop, kill and die, OOM kills, healthchecks, restart policies, exec, copy, commit and detach"
  - "Format events with templates and JSON, and read them from the API in each content type"
sources:
  - title: docker system events
    url: https://docs.docker.com/reference/cli/docker/system/events/
  - title: "Engine API: monitor events"
    url: https://docs.docker.com/reference/api/engine/latest/#tag/System/operation/SystemEvents
resources:
  - title: "Moby docker-v29.8.1: daemon/events/events.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/events/events.go
    kind: reference
    note: "The 256-event list, the 100 ms each listener gets, and which stored events a replay returns."
  - title: "Moby docker-v29.8.1: daemon/events/filter.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/events/filter.go
    kind: reference
    note: "How each filter key matches: exact, prefix, without the tag, or across all attributes."
  - title: "Moby docker-v29.8.1: api/types/events/events.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/api/types/events/events.go
    kind: reference
    note: "Every event type and action, and the Message fields a template can use."
  - title: "Docker CLI v29.8.1: cli/command/system/events.go"
    url: https://github.com/docker/cli/blob/v29.8.1/cli/command/system/events.go
    kind: reference
    note: "The default output format, and the template check that exits with status 64."
  - title: "JSON Lines"
    url: https://jsonlines.org/
    kind: reference
    note: "The format of `--format json` and of the API's stream."
---

## What the daemon announces

"Use `docker events` to get real-time events from the server" (from the docs). Each time the daemon creates, starts, stops or removes something, it records an **event** and sends it to everyone listening. `docker events` listens. Here it runs in the background, writing to a file, while a container runs and is removed:

```console runnable
$ docker events > /home/learner/lab/ev.txt 2>&1 & sleep 1; docker run --name evt busybox echo bye; docker rm evt >/dev/null; sleep 1; kill $!; cat /home/learner/lab/ev.txt | sed 's/[0-9a-f]\{64\}/<id>/g'
bye
2026-10-01T12:17:30.883737678Z container create <id> (image=busybox, name=evt)
2026-10-01T12:17:30.886764428Z container attach <id> (image=busybox, name=evt)
2026-10-01T12:17:31.006624012Z network connect <id> (container=<id>, name=bridge, type=bridge)
2026-10-01T12:17:31.023642220Z container start <id> (image=busybox, name=evt)
2026-10-01T12:17:31.100088679Z network disconnect <id> (container=<id>, name=bridge, type=bridge)
2026-10-01T12:17:31.105337470Z container die <id> (execDuration=0, exitCode=0, image=busybox, name=evt)
2026-10-01T12:17:31.119958304Z container destroy <id> (image=busybox, name=evt)
```

`bye` is the container's output, printed by the attached `docker run`. The file holds seven events for one `docker run` and one `docker rm`. `kill $!` ended the listener: without `--until`, `docker events` never stops by itself.

| Event | What happened |
|---|---|
| `container create` | `docker run` creates the container first |
| `container attach` | A foreground `docker run` attaches to the container's output, before starting it |
| `network connect` | The container joined the default `bridge` network. This event is about the **network**: its ID, `name=bridge`, `type=bridge`, and the container's ID in `container=` |
| `container start` | The process started |
| `network disconnect` | The process had exited, and the container left the network |
| `container die` | `exitCode=0` is the process's exit status. `execDuration=0` is how long it ran, in whole seconds |
| `container destroy` | `docker rm` removed the container |

Each line is printed by the CLI from these parts (from the source, `cli/command/system/events.go`):

```go
// rfc3339NanoFixed is similar to time.RFC3339Nano, except it pads nanoseconds
// zeros to maintain a fixed number of characters
const rfc3339NanoFixed = "2006-01-02T15:04:05.000000000Z07:00"

// prettyPrintEvent prints all types of event information.
// Each output includes the event type, actor id, name and action.
// Actor attributes are printed at the end if the actor has any.
func prettyPrintEvent(out io.Writer, event events.Message) error {
	if event.TimeNano != 0 {
		_, _ = fmt.Fprintf(out, "%s ", time.Unix(0, event.TimeNano).Format(rfc3339NanoFixed))
	} else if event.Time != 0 {
		_, _ = fmt.Fprintf(out, "%s ", time.Unix(event.Time, 0).Format(rfc3339NanoFixed))
	}

	_, _ = fmt.Fprintf(out, "%s %s %s", event.Type, event.Action, event.Actor.ID)

	if len(event.Actor.Attributes) > 0 {
		keys := slices.Sorted(maps.Keys(event.Actor.Attributes))
		attrs := make([]string, 0, len(keys))
		for _, k := range keys {
			attrs = append(attrs, k+"="+event.Actor.Attributes[k])
		}
		_, _ = fmt.Fprintf(out, " (%s)", strings.Join(attrs, ", "))
	}
	_, _ = fmt.Fprintln(out)
	return nil
}
```

1. **The time**, from `TimeNano`, with the nanoseconds always nine digits long (`rfc3339NanoFixed`), in the **client's** time zone. The node runs in UTC, so the times end in `Z`.
2. **The type**, the kind of object: `container`, `network` and so on.
3. **The action**, what happened to it.
4. **The actor's ID**, the object's full ID. The commands in this lesson replace 64-character IDs with `<id>`.
5. **The attributes**, sorted by name and joined with `, `, in parentheses.

The same event in another time zone:

```console runnable
$ t0=$(cat /home/learner/lab/t0); docker events --since $t0 --until 0s --filter event=die | sed 's/[0-9a-f]\{64\}/<id>/'; TZ=Asia/Tokyo docker events --since $t0 --until 0s --filter event=die | sed 's/[0-9a-f]\{64\}/<id>/'
2026-10-01T12:17:31.105337470Z container die <id> (execDuration=0, exitCode=0, image=busybox, name=evt)
2026-10-01T21:17:31.105337470+09:00 container die <id> (execDuration=0, exitCode=0, image=busybox, name=evt)
```

`--filter event=die` kept only the `die` event (filters come later). `TZ=Asia/Tokyo` changed the client's zone, and the same moment printed as `21:17:31.105337470+09:00`. The daemon stores one number; the client chooses how to show it.

### What an event is

Every event is one `Message` (from the source, `api/types/events/events.go`):

```go
// Actor describes something that generates events,
// like a container, or a network, or a volume.
// It has a defined name and a set of attributes.
// The container attributes are its labels, other actors
// can generate these attributes from other properties.
type Actor struct {
	ID         string
	Attributes map[string]string
}

// Message represents the information an event contains
type Message struct {
	Type   Type
	Action Action
	Actor  Actor
	// Engine events are local scope. Cluster events are swarm scope.
	Scope string `json:"scope,omitempty"`

	Time     int64 `json:"time,omitempty"`
	TimeNano int64 `json:"timeNano,omitempty"`
}
```

| Field | Meaning |
|---|---|
| `Type` | The kind of object |
| `Action` | What happened |
| `Actor.ID` | The object's ID. For a volume, its name; for an image, a digest or a reference |
| `Actor.Attributes` | Details as text: a container's labels, `image` and `name`; `exitCode` on `die`; `signal` on `kill`, and so on |
| `scope` | `local` for the engine's own events, `swarm` for cluster events |
| `time`, `timeNano` | When the daemon recorded it, in Unix seconds and in Unix nanoseconds |

The daemon fills these in when it records an event (from the source, `daemon/events/events.go`):

```go
// Log creates a local scope message and publishes it
func (e *Events) Log(action eventtypes.Action, eventType eventtypes.Type, actor eventtypes.Actor) {
	now := time.Now().UTC()
	e.PublishMessage(eventtypes.Message{
		Action:   action,
		Type:     eventType,
		Actor:    actor,
		Scope:    "local",
		Time:     now.Unix(),
		TimeNano: now.UnixNano(),
	})
}
```

The time is the daemon's clock, in UTC, and the scope is always `local` for events the engine makes itself. The types (from the source):

```go
const (
	BuilderEventType   Type = "builder"   // BuilderEventType is the event type that the builder generates.
	ConfigEventType    Type = "config"    // ConfigEventType is the event type that configs generate.
	ContainerEventType Type = "container" // ContainerEventType is the event type that containers generate.
	DaemonEventType    Type = "daemon"    // DaemonEventType is the event type that daemon generate.
	ImageEventType     Type = "image"     // ImageEventType is the event type that images generate.
	NetworkEventType   Type = "network"   // NetworkEventType is the event type that networks generate.
	NodeEventType      Type = "node"      // NodeEventType is the event type that nodes generate.
	PluginEventType    Type = "plugin"    // PluginEventType is the event type that plugins generate.
	SecretEventType    Type = "secret"    // SecretEventType is the event type that secrets generate.
	ServiceEventType   Type = "service"   // ServiceEventType is the event type that services generate.
	VolumeEventType    Type = "volume"    // VolumeEventType is the event type that volumes generate.
)
```

The docs list ten object types; the code has an eleventh, `builder`. Swarm's `service`, `node`, `secret` and `config` events appear only on a swarm manager, with `scope=swarm`: "Local scoped events are only seen on the node they take place on, and Swarm scoped events are seen on all managers" (from the docs).

A container's attributes are built from its labels, then its image and name (from the source, `daemon/events.go`):

```go
// LogContainerEvent generates an event related to a container with only the default attributes.
func (daemon *Daemon) LogContainerEvent(container *container.Container, action events.Action) {
	daemon.LogContainerEventWithAttributes(container, action, map[string]string{})
}

// LogContainerEventWithAttributes generates an event related to a container with specific given attributes.
func (daemon *Daemon) LogContainerEventWithAttributes(container *container.Container, action events.Action, attributes map[string]string) {
	if container.Config.Labels != nil {
		maps.Copy(attributes, container.Config.Labels)
	}
	if container.Config.Image != "" {
		attributes["image"] = container.Config.Image
	}
	attributes["name"] = strings.TrimPrefix(container.Name, "/")
	daemon.EventsService.Log(action, events.ContainerEventType, events.Actor{
		ID:         container.ID,
		Attributes: attributes,
	})
}
```

`maps.Copy` copies all the container's labels into the attributes, then `image` and `name` are set, overwriting a label with either name. The filters section shows what that does.

```quiz
id: event-parts
question: "In `container die 3f2a… (execDuration=4, exitCode=137, image=busybox, name=job)`, which part tells you how the process ended?"
options:
  - "`container`, the type"
  - text: "`exitCode=137`, an attribute of the `die` event: 128 + 9, killed by SIGKILL"
    correct: true
  - "`execDuration=4`, the exit status"
  - "`image=busybox`, the image's exit code"
explain: "`die` carries `exitCode` and `execDuration`, how long the process ran in whole seconds. The attributes are sorted by name and come after the actor's ID."
```

## 256 events, in memory

"Only the last 256 log events are returned. You can use filters to further limit the number of events returned" (from the docs). The daemon keeps a list (from the source, `daemon/events/events.go`):

```go
const (
	eventsLimit = 256
	bufferSize  = 1024
)

// Events is pubsub channel for events generated by the engine.
type Events struct {
	mu     sync.Mutex
	events []eventtypes.Message
	pub    *pubsub.Publisher
}

// New returns new *Events instance
func New() *Events {
	return &Events{
		events: make([]eventtypes.Message, 0, eventsLimit),
		pub:    pubsub.NewPublisher(100*time.Millisecond, bufferSize),
	}
}
```

```go
// PublishMessage broadcasts event to listeners. Each listener has 100 milliseconds to
// receive the event or it will be skipped.
func (e *Events) PublishMessage(jm eventtypes.Message) {
	metrics.EventsCounter.Inc()

	e.mu.Lock()
	if len(e.events) == cap(e.events) {
		// discard oldest event
		copy(e.events, e.events[1:])
		e.events[len(e.events)-1] = jm
	} else {
		e.events = append(e.events, jm)
	}
	e.mu.Unlock()
	e.pub.Publish(jm)
}
```

`eventsLimit = 256` is the size of the list. When it is full, `PublishMessage` drops the oldest event (`copy(e.events, e.events[1:])`) and puts the new one at the end. The list is a variable in the daemon's memory, nothing is written to disk. Every event is also published to the listeners; each one has 100 milliseconds to take it, "or it will be skipped": a listener that reads too slowly loses events.

Filling the list:

```console runnable
$ for i in $(seq 1 150); do docker volume create v$i >/dev/null; docker volume rm v$i >/dev/null; done; docker events --since 10m --until $(( $(date +%s) + 1 )) | wc -l; docker events --since 10m --until 0s | wc -l; docker events --since 10m --until $(( $(date +%s) + 1 )) | head -2
256
256
2026-10-01T12:17:37.509628792Z volume create v23 (driver=local)
2026-10-01T12:17:37.518391501Z volume destroy v23 (driver=local)
```

150 volumes, each created and removed, are 300 events. The daemon returned 256, from the last ten minutes. The oldest left is `volume create v23`: the first 22 volumes, 44 events, were pushed out, along with everything before them.

```console runnable
$ docker events --since 10m --until $(( $(date +%s) + 1 )) --filter container=evt | wc -l
0
```

The container `evt` from the beginning had seven events a few seconds earlier. Now there are none. Filters choose among the 256 events, they can't reach the ones already dropped. 256 is for the whole daemon, all types together: a busy daemon, or a healthcheck that runs every second (three events per check, shown later), replaces the list in minutes. To keep events longer, a program has to listen all the time and store them itself.

```quiz
id: buffer-256
question: "An hour ago a container `api` died. `docker events --since 2h --until 0s --filter container=api` prints nothing. The daemon was not restarted. What is the most likely reason?"
options:
  - "`--since` can't go back more than one hour"
  - text: "The daemon keeps only the last 256 events of all kinds; newer events pushed out the ones about `api`"
    correct: true
  - "Filters only work on live events"
  - "`die` events are not kept"
explain: "150 volume pairs left 256 events starting at `v23`, and `--filter container=evt` found none of `evt`'s seven. Filters can only choose among the 256 the daemon still holds."
```

## Live, replayed, or both: `--since` and `--until`

`--since` and `--until` take the same values as in `docker logs`: durations (`10m`), dates and times, and Unix times (*Logs in depth* shows every format). The CLI turns them into Unix times before sending them (from the source, `client/system_events.go`):

```go
func buildEventsQueryParams(options EventsListOptions) (url.Values, error) {
	query := url.Values{}
	ref := time.Now()

	if options.Since != "" {
		ts, err := timestamp.GetTimestamp(options.Since, ref)
		if err != nil {
			return nil, err
		}
		query.Set("since", ts)
	}

	if options.Until != "" {
		ts, err := timestamp.GetTimestamp(options.Until, ref)
		if err != nil {
			return nil, err
		}
		query.Set("until", ts)
	}

	options.Filters.updateURLValues(query)

	return query, nil
}
```

The daemon decides from the two values what to send (from the source, `daemon/server/router/system/system_routes.go`):

```go
	since, err := timestamp.ParseUnixTimestamp(r.Form.Get("since"))
	if err != nil {
		return invalidRequestError{fmt.Errorf("invalid value for 'since': %w", err)}
	}
	until, err := timestamp.ParseUnixTimestamp(r.Form.Get("until"))
	if err != nil {
		return invalidRequestError{fmt.Errorf("invalid value for 'until': %w", err)}
	}

	var (
		timeout        <-chan time.Time
		onlyPastEvents bool
	)
	if !until.IsZero() {
		if until.Before(since) {
			return invalidRequestError{fmt.Errorf("`since` time (%s) cannot be after `until` time (%s)", r.Form.Get("since"), r.Form.Get("until"))}
		}

		now := time.Now()

		onlyPastEvents = until.Before(now)

		if !onlyPastEvents {
			dur := until.Sub(now)
			timer := time.NewTimer(dur)
			defer timer.Stop()
			timeout = timer.C
		}
	}
```

```go
	if onlyPastEvents {
		return nil
	}
```

and which stored events to replay (from the source, `daemon/events/events.go`):

```go
// loadBufferedEvents iterates over the cached events in the buffer
// and returns those that were emitted between two specific dates.
// It uses `time.Unix(seconds, nanoseconds)` to generate valid dates with those arguments.
// It filters those buffered messages with a topic function if it's not nil, otherwise it adds all messages.
func (e *Events) loadBufferedEvents(since, until time.Time, topic func(any) bool) []eventtypes.Message {
	if since.IsZero() && until.IsZero() {
		return nil
	}

	var sinceNanoUnix int64
	if !since.IsZero() {
		sinceNanoUnix = since.UnixNano()
	}

	var untilNanoUnix int64
	if !until.IsZero() {
		untilNanoUnix = until.UnixNano()
	}

	// Let append grow the result based on actual matches; the time range and topic
	// filter may exclude most or all buffered events. If dense results prove more
	// common, cloning and filtering the candidate range in place may be cheaper.
	var buffered []eventtypes.Message
	for _, ev := range slices.Backward(e.events) {
		if ev.TimeNano < sinceNanoUnix {
			break
		}
		if untilNanoUnix > 0 && ev.TimeNano > untilNanoUnix {
			continue
		}
		if topic == nil || topic(ev) {
			buffered = append(buffered, ev)
		}
	}
	slices.Reverse(buffered)
	return buffered
}
```

- With **neither** value, `loadBufferedEvents` returns `nil`: nothing is replayed, only new events stream. That was the first command of the lesson.
- An `until` **in the past** sets `onlyPastEvents`: the daemon sends the stored events and closes the stream (`return nil`).
- An `until` **in the future** starts a timer: stored events, then live ones, until the timer fires.
- `since` **after** `until` is an error.
- The loop walks the list from the newest event back, and stops at the first one older than `since`. An `until` without `since` leaves `sinceNanoUnix` at 0, and nothing is older than that.

A replay that ends:

```console runnable
$ t0=$(cat /home/learner/lab/t0); docker events --since $t0 --until 0s --format '{{.Type}} {{.Action}} {{.Actor.Attributes.name}}'; echo exit $?
container create evt
container attach evt
network connect bridge
container start evt
network disconnect bridge
container die evt
container destroy evt
exit 0
```

`t0` holds the Unix time taken before `evt` ran. `--since $t0 --until 0s` printed the seven events and returned with status 0. `0s` is a duration of zero: now. The format prints three fields per event (*Formats* below).

`--since` alone:

```console runnable
$ t0=$(cat /home/learner/lab/t0); date -u +%T; timeout 3 docker events --since $t0 --format '{{.Type}} {{.Action}}' | wc -l; date -u +%T
12:17:34
7
12:17:37
```

The same seven events, then `docker events` kept waiting for new ones until `timeout 3` stopped it three seconds later. `--since` without `--until` replays, then streams.

`--until` alone:

```console runnable
$ date -u +%T; docker events --until -2s --format '{{.Type}} {{.Action}} {{.Actor.Attributes.name}}' > /home/learner/lab/u.txt; echo exit $?; date -u +%T; wc -l < /home/learner/lab/u.txt; head -2 /home/learner/lab/u.txt
12:17:32
exit 0
12:17:34
256
volume destroy <no value>
volume create <no value>
```

The docs say "If you do not provide the `--since` option, the command returns only new and/or live events" (from the docs). Here `--until -2s` returned **256** events: the whole list, back to volume events left by an earlier run of these commands, with no `name` attribute (`<no value>`, shown later). `-2s` is a negative duration, so now **minus** minus two seconds: two seconds in the **future**. The command waited for those two seconds (12:17:32 to 12:17:34) and returned with status 0. Any `--until` turns the replay on, with or without `--since`.

A future `--until` with `--since`:

```console runnable
$ date -u +%T; docker events --since $(cat /home/learner/lab/t0) --until -3s --filter event=start --format '{{.Actor.Attributes.name}}'; echo exit $?; date -u +%T
00:40:28
a1
b1
c1
real
exit 0
00:40:31
```

The four `start` events since `t0` came at once, then the command waited three seconds for more and returned with status 0.

`--since` after `--until`:

```console runnable
$ docker events --since 0s --until 1h; echo exit $?
Error response from daemon: `since` time (1790857057) cannot be after `until` time (1790853457)
exit 1
```

`--since 0s` is now and `--until 1h` is an hour ago. The CLI sent both as Unix times, and the daemon refused them with status 1, quoting the two numbers: 1790857057 is 3,600 more than 1790853457.

| Options | Replays stored events | Streams new events | Ends |
|---|---|---|---|
| none | no | yes | never, until Ctrl-C |
| `--since T` | from T | yes | never |
| `--since T --until` past | from T to the end time | no | at once |
| `--since T --until` future | from T | yes | at the end time |
| `--until` past | **all 256** up to the end time | no | at once |
| `--until` future | **all 256** | yes | at the end time |
| `--since` after `--until` | | | error, status 1 |

### The current second

A duration such as `0s` becomes a whole number of seconds: the CLI drops the fraction (*Logs in depth* shows this). `--until 0s` run at 12:17:37.6 sends `12:17:37`, and an event recorded at 12:17:37.2 is **after** it, so it is left out. The commands in this lesson wait a second (`sleep 1`) before replaying. The other way is an end time one second ahead, `--until "$(( $(date +%s) + 1 ))"`, which includes the current second; being in the future, it also makes the command wait for up to a second before it returns.

```quiz
id: until-only
question: "What does `docker events --until -10s` do?"
options:
  - "Prints the events of the last 10 seconds and exits"
  - "Prints only new events, because `--since` is missing"
  - text: "Prints every event the daemon still holds (up to 256), then streams new ones for 10 seconds, and exits"
    correct: true
  - "Fails, because `--until` needs `--since`"
explain: "`-10s` is ten seconds in the future. Any `--until` turns on the replay, and without `--since` the replay starts at the oldest stored event: `--until -2s` returned 256 events and waited two seconds."
```

```quiz
id: events-replay
question: "What does `docker events --since 1h --until 0s` do?"
options:
  - Waits an hour for events
  - text: Prints the stored events of the last hour, up to the current whole second, then exits
    correct: true
  - Deletes old events
  - Streams events for one more hour
explain: "An end time in the past makes the daemon send the stored events and close the stream. `0s` is now without the fraction of a second, so events from the current second are left out; `$(( $(date +%s) + 1 ))` includes them."
```

## A container's life, event by event

```diagram container-lifecycle
```

One container, put through most of what the CLI can do to it:

```console runnable
$ date +%s > /home/learner/lab/t1; docker create --name life busybox sleep 1d >/dev/null; docker start life >/dev/null; docker pause life >/dev/null; docker unpause life >/dev/null; docker rename life life2; docker update --cpu-shares 512 life2 >/dev/null; docker top life2 >/dev/null; docker exec life2 sh -c 'exit 4'; docker cp life2:/etc/hostname - >/dev/null; docker cp /etc/hostname life2:/tmp/; docker export life2 >/dev/null; docker commit life2 lifeimg >/dev/null; sleep 1
```

```console runnable
$ docker events --since $(cat /home/learner/lab/t1) --until 0s --filter container=life --format '{{.Action}}  {{range $k, $v := .Actor.Attributes}}{{$k}}={{$v}} {{end}}'
create  image=busybox name=life
start  image=busybox name=life
pause  image=busybox name=life
unpause  image=busybox name=life
rename  image=busybox name=life2 oldName=/life
update  image=busybox name=life2
top  image=busybox name=life2
exec_create: sh -c exit 4  execID=cbad698026b5eee3bdab203f54061ba0757fd078b50c19ed3e7b5f419d670997 image=busybox name=life2
exec_start: sh -c exit 4  execID=cbad698026b5eee3bdab203f54061ba0757fd078b50c19ed3e7b5f419d670997 image=busybox name=life2
exec_die  execID=cbad698026b5eee3bdab203f54061ba0757fd078b50c19ed3e7b5f419d670997 exitCode=4 image=busybox name=life2
archive-path  image=busybox name=life2
extract-to-dir  image=busybox name=life2
export  image=busybox name=life2
pause  image=busybox name=life2
tag  name=lifeimg:latest
commit  comment= image=busybox imageID=sha256:91365e5d3b2fb74cd0b34231bd9e81bb9a7a7a86385bf46d01532058db6c387b imageRef=lifeimg:latest name=life2
unpause  image=busybox name=life2
```

The template prints the action, two spaces and every attribute (*Formats* below). Every event carries `image` and `name`; the rest are specific:

| Command | Event | Attributes of its own |
|---|---|---|
| `docker create` | `create` | |
| `docker start` | `start` | |
| `docker pause`, `docker unpause` | `pause`, `unpause` | |
| `docker rename life life2` | `rename` | `oldName=/life`, the old name with the daemon's leading `/`. `name` is already the new one |
| `docker update --cpu-shares 512` | `update` | none: the event doesn't say what changed |
| `docker top` | `top` | |
| `docker exec life2 sh -c 'exit 4'` | `exec_create: sh -c exit 4`, `exec_start: sh -c exit 4`, `exec_die` | `execID` on all three; `exitCode=4` on `exec_die`. The command is part of the **action's name** |
| `docker cp life2:/etc/hostname -` | `archive-path` | Copying **out of** the container |
| `docker cp /etc/hostname life2:/tmp/` | `extract-to-dir` | Copying **into** it |
| `docker export` | `export` | |
| `docker commit life2 lifeimg` | `pause`, then an **image** `tag` event, `commit`, `unpause` | `comment`, `imageID` and `imageRef` on `commit` |

The docs list `copy` for `docker cp`; Docker 29.8.1 records `archive-path` and `extract-to-dir`, both in the list of actions (from the source):

```go
	ActionCopy         Action = "copy"
	ActionArchivePath  Action = "archive-path"
	ActionExtractToDir Action = "extract-to-dir"
	ActionExport       Action = "export"
```

`docker commit` pauses the container while it saves the image (its `--pause` option defaults to `true`, from the docs of `docker commit`), so a `pause` and an `unpause` in the stream don't always mean someone typed them. The `tag` line in the middle is an image event with only `name=lifeimg:latest`; it matched `--filter container=life` because of its `name` attribute (*Filters* explains). The filter `container=life` also matched `life2`, the renamed container, for the same reason.

### Stop, kill and die

```console runnable
$ date +%s > /home/learner/lab/t2; docker stop -t 2 life2 >/dev/null; docker start life2 >/dev/null; docker restart -t 1 life2 >/dev/null; docker kill -s HUP life2 >/dev/null; sleep 1; docker rm -f life2 >/dev/null; sleep 1; docker events --since $(cat /home/learner/lab/t2) --until 0s --filter type=container --format '{{.Action}}  {{range $k, $v := .Actor.Attributes}}{{$k}}={{$v}} {{end}}'
kill  image=busybox name=life2 signal=15
kill  image=busybox name=life2 signal=9
stop  image=busybox name=life2
die  execDuration=3 exitCode=137 image=busybox name=life2
start  image=busybox name=life2
kill  image=busybox name=life2 signal=15
kill  image=busybox name=life2 signal=9
stop  image=busybox name=life2
die  execDuration=1 exitCode=137 image=busybox name=life2
start  image=busybox name=life2
restart  image=busybox name=life2
kill  image=busybox name=life2 signal=1
kill  image=busybox name=life2 signal=9
die  execDuration=1 exitCode=137 image=busybox name=life2
destroy  image=busybox name=life2
```

| Command | Events |
|---|---|
| `docker stop -t 2 life2` | `kill signal=15` (SIGTERM). `sleep`, running as PID 1, ignores it (*PID 1, init, and graceful shutdown*). After two seconds `kill signal=9` (SIGKILL), then `stop`, then `die` with `exitCode=137`, 128 + 9 |
| `docker start life2` | `start` |
| `docker restart -t 1 life2` | The same `kill`, `kill`, `stop`, `die`, then `start`, and `restart` last |
| `docker kill -s HUP life2` | `kill signal=1` and nothing else. The signal was sent; PID 1 ignored it, so nothing died |
| `docker rm -f life2` | `kill signal=9`, `die`, `destroy`. No `stop`: `rm -f` kills without stopping first |

`kill` events say what was **sent**, `die` says what **happened**. `execDuration=3` on the first `die` is the three seconds `life2` had been running since `docker start`.

The full lines of another stop, with their times:

```console runnable
$ date +%s > /home/learner/lab/t8; docker stop -t 1 bg >/dev/null; sleep 1; docker events --since $(cat /home/learner/lab/t8) --until 0s --filter container=bg | sed 's/[0-9a-f]\{64\}/<id>/'
2026-10-01T12:20:02.610934596Z container kill <id> (image=busybox, name=bg, signal=15)
2026-10-01T12:20:03.624522513Z container kill <id> (image=busybox, name=bg, signal=9)
2026-10-01T12:20:03.717473180Z container stop <id> (image=busybox, name=bg)
2026-10-01T12:20:03.720005180Z container die <id> (execDuration=3, exitCode=137, image=busybox, name=bg)
```

`-t 1`: SIGTERM at `:02.61`, SIGKILL one second later, `stop` at `:03.7174` and `die` at `:03.7200`, 2.5 milliseconds later. The docs' example shows `die` first, then `network disconnect`, then `stop`; in both stops here, `stop` came first. A script should not depend on the order of `stop` and `die`. It should read the exit code from `die`, the only event that has it.

### Out of memory

```console runnable
$ date +%s > /home/learner/lab/t3; docker run --name hog --memory 16m --memory-swap 16m busybox tail /dev/zero; echo exit $?; docker inspect -f 'OOMKilled={{.State.OOMKilled}} ExitCode={{.State.ExitCode}}' hog; sleep 1; docker events --since $(cat /home/learner/lab/t3) --until 0s --filter container=hog --format '{{.Action}}  {{range $k, $v := .Actor.Attributes}}{{$k}}={{$v}} {{end}}'
exit 137
OOMKilled=true ExitCode=137
create  image=busybox name=hog
attach  image=busybox name=hog
start  image=busybox name=hog
oom  image=busybox name=hog
die  execDuration=0 exitCode=137 image=busybox name=hog
```

`--memory 16m --memory-swap 16m` gives the container 16 MB and no swap (*Resource limits*). `tail /dev/zero` reads zero bytes, which contain no newline, and keeps the never-ending "last line" in memory until the kernel kills it. The events: `oom`, then `die` with `exitCode=137`; `docker run` returned 137 too, and `State.OOMKilled` is `true`. Without the `oom` event, a 137 looks exactly like a `docker kill`.

### Healthchecks

```console runnable
$ date +%s > /home/learner/lab/t4; docker run -d --name sick --health-cmd 'exit 1' --health-interval 1s --health-retries 2 busybox sleep 1d >/dev/null; sleep 4; docker events --since $(cat /home/learner/lab/t4) --until 0s --filter container=sick --format '{{.Action}}  {{range $k, $v := .Actor.Attributes}}{{$k}}={{$v}} {{end}}'
create  image=busybox name=sick
start  image=busybox name=sick
exec_create: /bin/sh -c exit 1  execID=014cafbfd5d15e37e60fc251c0a5011afae71b9a05718d2352ffd234abbbca62 image=busybox name=sick
exec_start: /bin/sh -c exit 1  execID=014cafbfd5d15e37e60fc251c0a5011afae71b9a05718d2352ffd234abbbca62 image=busybox name=sick
exec_die  execID=014cafbfd5d15e37e60fc251c0a5011afae71b9a05718d2352ffd234abbbca62 exitCode=1 image=busybox name=sick
exec_create: /bin/sh -c exit 1  execID=4af063c0427bc2ed9a8b0b11c966dc2abe59c86cfb21db745f08a5866f98b64f image=busybox name=sick
exec_start: /bin/sh -c exit 1  execID=4af063c0427bc2ed9a8b0b11c966dc2abe59c86cfb21db745f08a5866f98b64f image=busybox name=sick
exec_die  execID=4af063c0427bc2ed9a8b0b11c966dc2abe59c86cfb21db745f08a5866f98b64f exitCode=1 image=busybox name=sick
health_status: unhealthy  image=busybox name=sick
exec_create: /bin/sh -c exit 1  execID=94ad8d8a5080386eb84a62c8e5fa5e0df8267fd2fd04fa052078252d548a9106 image=busybox name=sick
exec_start: /bin/sh -c exit 1  execID=94ad8d8a5080386eb84a62c8e5fa5e0df8267fd2fd04fa052078252d548a9106 image=busybox name=sick
exec_die  execID=94ad8d8a5080386eb84a62c8e5fa5e0df8267fd2fd04fa052078252d548a9106 exitCode=1 image=busybox name=sick
```

`--health-cmd 'exit 1'` runs as `/bin/sh -c exit 1` every second (*Healthchecks*). Each check is an exec: `exec_create`, `exec_start` and `exec_die` with `exitCode=1`, one `execID` per check. After the second failure (`--health-retries 2`) came `health_status: unhealthy`, and the checks went on. A check that passes:

```console runnable
$ date +%s > /home/learner/lab/t5; docker run -d --name ok --health-cmd 'echo fine' --health-interval 1s busybox sleep 1d >/dev/null; sleep 3; docker events --since $(cat /home/learner/lab/t5) --until 0s --filter container=ok --format '{{.Action}}' | sort | uniq -c
      1 create
      2 exec_create: /bin/sh -c echo fine
      2 exec_die
      2 exec_start: /bin/sh -c echo fine
      1 health_status: healthy
      1 start
```

`uniq -c` counted: two checks in three seconds, each with its three events, and **one** `health_status: healthy`. The second success didn't send another: a `health_status` event comes when the status changes. The possible actions (from the source):

```go
	// ActionHealthStatus is the prefix to use for health_status events.
	//
	// Health-status events can either have a pre-defined status, in which
	// case the "health_status" action is followed by a colon, or can be
	// "free-form", in which case they're followed by the output of the
	// health-check output.
	//
	// This is far form ideal, and a compromise to allow filtering, and
	// to preserve backward-compatibility.
	ActionHealthStatus          Action = "health_status"
	ActionHealthStatusRunning   Action = "health_status: running"
	ActionHealthStatusHealthy   Action = "health_status: healthy"
	ActionHealthStatusUnhealthy Action = "health_status: unhealthy"
)
```

Three events per check add up. A check every second fills the 256-event list in under a minute and a half, pushing everything else out.

### Restart policies

```console runnable
$ date +%s > /home/learner/lab/t6; docker run -d --name flaky --restart on-failure:2 busybox sh -c 'exit 3' >/dev/null; sleep 6; docker events --since $(cat /home/learner/lab/t6) --until 0s --filter container=flaky --format '{{.Action}}  {{range $k, $v := .Actor.Attributes}}{{$k}}={{$v}} {{end}}'; docker inspect -f '{{.RestartCount}} {{.State.Status}} {{.State.ExitCode}}' flaky
create  image=busybox name=flaky
start  image=busybox name=flaky
die  execDuration=0 exitCode=3 image=busybox name=flaky
start  image=busybox name=flaky
die  execDuration=0 exitCode=3 image=busybox name=flaky
start  image=busybox name=flaky
die  execDuration=0 exitCode=3 image=busybox name=flaky
2 exited 3
```

`--restart on-failure:2` restarts a container that exits with a non-zero status, at most twice (*Restart policies*). The stream has three `start` and `die` pairs, each `exitCode=3`, and **no** `restart` event: `RestartCount` is 2, and the container stayed `exited` with status 3. The `restart` event comes from `docker restart`, not from a restart policy. A container that keeps crashing shows as `start`, `die`, `start`, `die`.

### `--rm` and attach

```console runnable
$ docker rm -f sick ok flaky hog >/dev/null; sleep 1; date +%s > /home/learner/lab/t7; docker run --rm --name brief busybox true; docker run -d --name bg busybox sleep 1d >/dev/null; docker attach --no-stdin --sig-proxy=false bg & sleep 1; kill %1; sleep 1; docker events --since $(cat /home/learner/lab/t7) --until 0s --filter type=container --format '{{.Action}} {{.Actor.Attributes.name}}'
create brief
attach brief
start brief
die brief
destroy brief
create bg
start bg
attach bg
```

`brief`, run with `--rm`: `create`, `attach`, `start`, `die`, `destroy`. `--rm` removed it right after it died. `bg` was started with `-d`, so there was no `attach` until `docker attach --no-stdin --sig-proxy=false bg` ran. Killing that client (`kill %1`) recorded nothing: no `detach` event.

### Detaching

Ctrl-P Ctrl-Q detaches a terminal from a container and leaves it running. To type the keys from a script, `drive.py` runs a command on a pseudo-terminal, as a person at a terminal would, sends the two bytes 0x10 and 0x11 after two seconds, and prints the last line of output and the exit status:

```python
import os, pty, re, sys, time
def drive(argv, keys):
    pid, fd = pty.fork()
    if pid == 0:
        os.execvp(argv[0], argv)
    time.sleep(2)
    os.write(fd, keys)
    out = b''
    try:
        while True:
            d = os.read(fd, 1024)
            if not d: break
            out += d
    except OSError:
        pass
    _, st = os.waitpid(pid, 0)
    text = re.sub(r'\x1b\[[0-9;?]*[A-Za-z]', '', out.decode(errors='replace')).replace('\r', '')
    print(' '.join(argv[:3]), 'printed', repr(text.strip().split('\n')[-1]), 'exit', os.waitstatus_to_exitcode(st))
if sys.argv[1] == 'run':
    drive(['docker', 'run', '-it', '--name', 'dt', 'busybox', 'sh'], b'\x10\x11')
else:
    drive(['docker', 'exec', '-it', 'dt', 'sh'], b'\x10\x11')
```

```console runnable
$ date +%s > /home/learner/lab/t1; python3 /home/learner/lab/drive.py run; python3 /home/learner/lab/drive.py exec; docker ps --filter name=dt --format '{{.Names}} {{.Status}}'; sleep 1; docker events --since $(cat /home/learner/lab/t1) --until 0s --filter container=dt --format '{{.Action}}  {{range $k, $v := .Actor.Attributes}}{{$k}}={{$v}} {{end}}' | sed 's/[0-9a-f]\{64\}/<id>/'
docker run -it printed '/ #' exit 0
docker exec -it printed '/ # read escape sequence' exit 1
dt Up 4 seconds
create  image=busybox name=dt
attach  image=busybox name=dt
start  image=busybox name=dt
exec_create: sh   execID=<id> image=busybox name=dt
exec_start: sh   execID=<id> image=busybox name=dt
```

`docker run -it` detached with status 0, at the shell's prompt `/ #`. `docker exec -it` detached with status 1 and printed `read escape sequence`. The container stayed up. The events show neither a `detach` nor an `exec_detach`, though both are in the docs' list. The CLI watches for the keys itself when it has a terminal (from the source, `cli/command/container/hijack.go`):

```go
	// Wrap the input to detect detach escape sequence.
	// Use default escape keys if an invalid sequence is given.
	escapeKeys := defaultEscapeKeys
	if h.detachKeys != "" {
		var err error
		escapeKeys, err = term.ToBytes(h.detachKeys)
		if err != nil {
			restore()
			return nil, err
		}
	}

	h.inputStream = &readCloserWrapper{
		Reader: term.NewEscapeProxy(h.inputStream, escapeKeys),
		closer: h.inputStream.Close,
	}

	return restore, nil
```

`term.NewEscapeProxy` reads what you type and stops at the key sequence, which is never sent: the CLI just closes its connection. The daemon records `detach` only when **it** reads the keys (from the source, `daemon/attach.go`):

```go
	ctx := ctr.AttachContext()
	err := <-ctr.StreamConfig.CopyStreams(ctx, cfg)
	if err != nil {
		var ierr term.EscapeError
		if errors.Is(err, context.Canceled) || errors.As(err, &ierr) {
			daemon.LogContainerEvent(ctr, events.ActionDetach)
		} else {
			log.G(ctx).WithFields(log.Fields{
				"error":     err,
				"container": ctr.ID,
			}).Error("attach failed with error")
		}
	}
```

A program that talks to the API directly and sends the keys itself makes the daemon do that. `raw.py` opens the daemon's socket, sends the request the CLI would send to attach (or to start an exec) with `detachKeys=ctrl-p,ctrl-q`, waits for `101 UPGRADED`, the answer that turns the HTTP connection into a raw stream, and sends the two bytes:

```python
import json, socket, sys, time
def hijack(path, body=b''):
    s = socket.socket(socket.AF_UNIX)
    s.connect('/var/run/docker.sock')
    head = 'POST %s HTTP/1.1\r\nHost: docker\r\nConnection: Upgrade\r\nUpgrade: tcp\r\nContent-Type: application/json\r\nContent-Length: %d\r\n\r\n' % (path, len(body))
    s.sendall(head.encode() + body)
    time.sleep(1)
    print(s.recv(4096).split(b'\r\n')[0].decode())
    s.sendall(b'\x10\x11')
    time.sleep(1)
    s.settimeout(2)
    try:
        print('after keys:', repr(s.recv(4096)))
    except socket.timeout:
        print('after keys: nothing')
def post(path, obj):
    s = socket.socket(socket.AF_UNIX)
    s.connect('/var/run/docker.sock')
    body = json.dumps(obj).encode()
    s.sendall(('POST %s HTTP/1.1\r\nHost: docker\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: %d\r\n\r\n' % (path, len(body))).encode() + body)
    data = b''
    while True:
        d = s.recv(4096)
        if not d: break
        data += d
    return json.loads(data.split(b'\r\n\r\n', 1)[1].split(b'\r\n')[1] if b'chunked' in data else data.split(b'\r\n\r\n', 1)[1])
if sys.argv[1] == 'attach':
    hijack('/containers/tt/attach?stream=1&stdin=1&stdout=1&detachKeys=ctrl-p,ctrl-q')
else:
    ex = post('/containers/tt/exec', {'Cmd': ['sh'], 'AttachStdin': True, 'AttachStdout': True, 'Tty': True, 'DetachKeys': 'ctrl-p,ctrl-q'})
    hijack('/exec/%s/start' % ex['Id'], json.dumps({'Tty': True}).encode())
```

```console runnable
$ docker run -d -it --name tt busybox sh >/dev/null; date +%s > /home/learner/lab/t1; python3 /home/learner/lab/raw.py attach; python3 /home/learner/lab/raw.py exec; sleep 1; docker ps --filter name=tt --format '{{.Names}} {{.Status}}'; docker events --since $(cat /home/learner/lab/t1) --until 0s --filter container=tt --format '{{.Action}}  {{range $k, $v := .Actor.Attributes}}{{$k}}={{$v}} {{end}}' | sed 's/[0-9a-f]\{64\}/<id>/'
HTTP/1.1 101 UPGRADED
after keys: b''
HTTP/1.1 101 UPGRADED
after keys: b'exec attach failed: error on attach stdin: read escape sequence\r\n'
tt Up 5 seconds
create  image=busybox name=tt
start  image=busybox name=tt
attach  image=busybox name=tt
detach  image=busybox name=tt
exec_create: sh   execID=<id> image=busybox name=tt
exec_start: sh   execID=<id> image=busybox name=tt
```

The attach: the daemon closed the connection after the keys (`b''`, nothing more to read) and recorded `attach`, then `detach`. The exec: the daemon answered `exec attach failed: error on attach stdin: read escape sequence`, and recorded no `exec_detach` (from the source, `daemon/exec.go`):

```go
	case err := <-attachErr:
		if err != nil {
			if _, ok := err.(term.EscapeError); !ok {
				return errdefs.System(errors.Wrap(err, "exec attach failed"))
			}
			daemon.LogContainerEventWithAttributes(ec.Container, events.ActionExecDetach, map[string]string{
				"execID": ec.ID,
			})
		}
	}
	return nil
```

`err.(term.EscapeError)` is true only when the error **is** an `EscapeError`. The one that arrived was wrapped in `error on attach stdin: …`, so the check failed and the daemon returned the error instead of recording `exec_detach`. `daemon/attach.go` uses `errors.As`, which looks inside wrapped errors, and records its `detach`. In Docker 29.8.1, `exec_detach` doesn't appear, and `detach` appears only for API clients that let the daemon read the keys.

```quiz
id: die-code
question: Which event tells you the exit code of a container's main process?
options:
  - "`stop`"
  - "`kill`"
  - text: "`die`, in its `exitCode` attribute"
    correct: true
  - "`destroy`"
explain: "`kill` says which signal was sent and `stop` that `docker stop` finished. Only `die` has `exitCode`, with `execDuration`."
```

```quiz
id: restart-policy-events
question: "A container with `--restart on-failure:3` crashed four times and gave up. Which events does it leave?"
options:
  - "Four `die` events and three `restart` events"
  - text: "Four `start` and `die` pairs, and no `restart` event"
    correct: true
  - "One `die` and a `restart` event with `count=3`"
  - "Only `oom` events"
explain: "`on-failure:2` left three `start` and `die` pairs and no `restart`: that event comes only from `docker restart`. `RestartCount` in `docker inspect` counts the restarts."
```

```quiz
id: oom-137
question: "Two containers died with `exitCode=137`. How do you tell which one ran out of memory?"
options:
  - "137 always means out of memory"
  - text: "Look for an `oom` event just before its `die`, or `State.OOMKilled` in `docker inspect`"
    correct: true
  - "The OOM one has `signal=9` in its `die` event"
  - "Only `docker logs` can tell"
explain: "137 is 128 + 9, SIGKILL, from the kernel's OOM killer or from `docker kill`, `docker stop` or `rm -f`. `hog` had `oom` then `die`; `life2` had `kill signal=9` then `die`."
```

## Volumes, networks, images and the daemon

The next commands replay events made by this setup, with `t0` taken first:

```bash runnable
docker run --name web --label team=shop busybox true
docker run --name webcache busybox true
docker run --name api --label team=pay busybox:latest true
docker run --name db -v dbdata:/data busybox true
docker rm db >/dev/null; docker volume rm dbdata >/dev/null
docker network create appnet >/dev/null; docker network connect appnet api; docker network disconnect appnet api; docker network rm appnet >/dev/null
docker pull -q busybox:1.36 >/dev/null; docker tag busybox:1.36 mybox:v1; docker rmi mybox:v1 busybox:1.36 >/dev/null
```

### Volumes

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter type=volume | sed 's/[0-9a-f]\{64\}/<id>/g'
2026-10-01T12:20:19.903870673Z volume create dbdata (driver=local)
2026-10-01T12:20:19.921475382Z volume mount dbdata (container=<id>, destination=/data, driver=local, propagation=, read/write=true)
2026-10-01T12:20:20.056185673Z volume unmount dbdata (container=<id>, driver=local)
2026-10-01T12:20:20.085266548Z volume destroy dbdata (driver=local)
```

`-v dbdata:/data` created the volume (`create`), and starting `db` mounted it (`mount`): `container` is the container's ID, `destination` the path inside it, `propagation` empty (the default), `read/write=true`. When `db` exited, `unmount`; `docker volume rm`, `destroy`. The actor's ID is the volume's **name**, and volume events have no `name` attribute: `{{.Actor.Attributes.name}}` prints `<no value>` for them, as in the 256-event replay earlier. The docs' example shows `propagation=rprivate`; here it was empty.

### Networks

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter type=network --filter network=appnet | sed 's/[0-9a-f]\{64\}/<id>/g'
2026-10-01T12:20:20.109081090Z network create <id> (name=appnet, type=bridge)
2026-10-01T12:20:20.265932507Z network destroy <id> (name=appnet, type=bridge)
```

`appnet` was created and removed, but the `connect` and `disconnect` of `api` are missing: `api` had already exited. A stopped container is connected in its configuration only; the network endpoint, and the event, come when it starts. With a running container:

```console runnable
$ docker network create appnet >/dev/null; docker network connect appnet svc; docker network disconnect appnet svc; docker network rm appnet >/dev/null; sleep 1; docker events --since $(cat /home/learner/lab/t0) --until 0s --filter network=appnet --format '{{.Type}} {{.Action}} {{.Actor.Attributes.name}} container={{.Actor.Attributes.container}}' | sed 's/[0-9a-f]\{64\}/<id>/'
network create appnet container=<no value>
network connect appnet container=<id>
network disconnect appnet container=<id>
network destroy appnet container=<no value>
```

`svc` was running: `connect` and `disconnect` appeared, each with the container's ID in `container=`. `create` and `destroy` have no `container` attribute. Every network event has `name` and `type`, the network's name and driver (from the source):

```go
// LogNetworkEvent generates an event related to a network with only the default attributes.
func (daemon *Daemon) LogNetworkEvent(nw *libnetwork.Network, action events.Action) {
	daemon.LogNetworkEventWithAttributes(nw, action, map[string]string{})
}

// LogNetworkEventWithAttributes generates an event related to a network with specific given attributes.
func (daemon *Daemon) LogNetworkEventWithAttributes(nw *libnetwork.Network, action events.Action, attributes map[string]string) {
	attributes["name"] = nw.Name()
	attributes["type"] = nw.Type()
	daemon.EventsService.Log(action, events.NetworkEventType, events.Actor{
		ID:         nw.ID(),
		Attributes: attributes,
	})
}
```

The docs list a `remove` action for networks; `docker network rm` recorded `destroy`.

### Images

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter type=image | sed 's/sha256:[0-9a-f]\{64\}/sha256:<digest>/g'
2026-10-01T12:20:22.694216175Z image pull busybox:1.36 (name=busybox)
2026-10-01T12:20:22.718240341Z image tag sha256:<digest> (name=mybox:v1)
2026-10-01T12:20:22.729473716Z image untag sha256:<digest> (name=mybox:v1)
2026-10-01T12:20:22.734195383Z image untag sha256:<digest> (name=busybox:1.36)
2026-10-01T12:20:22.734325675Z image delete sha256:<digest> (name=sha256:<digest>)
```

| Command | Events |
|---|---|
| `docker pull -q busybox:1.36` | `pull`. The actor's ID is the reference that was pulled, `busybox:1.36`, and `name` the repository, `busybox` |
| `docker tag busybox:1.36 mybox:v1` | `tag`, actor the image's digest, `name=mybox:v1`, the new name |
| `docker rmi mybox:v1 busybox:1.36` | `untag` for each name, then `delete` when no name is left |

Saving, loading and importing:

```console runnable
$ date +%s > /home/learner/lab/t2; docker save busybox -o /home/learner/lab/bb.tar; docker load -i /home/learner/lab/bb.tar >/dev/null; docker export a1 | docker import - imported:v1 >/dev/null; docker rmi imported:v1 >/dev/null; sleep 1; docker events --since $(cat /home/learner/lab/t2) --until 0s --filter type=image | sed 's/sha256:[0-9a-f]\{64\}/sha256:<digest>/g'
2026-10-05T00:40:31.054982005Z image save sha256:<digest> (name=sha256:<digest>)
2026-10-05T00:40:31.122334005Z image load sha256:<digest> (name=sha256:<digest>)
2026-10-05T00:40:31.230261672Z image tag sha256:<digest> (name=imported:v1)
2026-10-05T00:40:31.255169630Z image import sha256:<digest> (name=sha256:<digest>)
2026-10-05T00:40:31.263423005Z image untag sha256:<digest> (name=imported:v1)
2026-10-05T00:40:31.263493505Z image delete sha256:<digest> (name=sha256:<digest>)
```

`docker save` recorded `save` and `docker load` `load`, both with the image's digest as the name. `docker export a1 | docker import - imported:v1` made a new image from a container's files: `tag` for the name, then `import`. `docker rmi imported:v1` gave `untag` and `delete`.

### Prune events

```console runnable
$ date +%s > /home/learner/lab/t3; docker commit a1 >/dev/null; docker container prune -f >/dev/null; docker image prune -f >/dev/null; docker network prune -f >/dev/null; docker volume prune -f >/dev/null; docker builder prune -f >/dev/null; sleep 1; docker events --since $(cat /home/learner/lab/t3) --until 0s --filter event=prune; docker events --since $(cat /home/learner/lab/t3) --until 0s --filter type=image --format '{{.Action}} {{.Actor.Attributes.name}}' | sed 's/sha256:[0-9a-f]\{64\}/sha256:<digest>/g'
2026-10-05T00:40:32.397285756Z container prune  (reclaimed=16384)
2026-10-05T00:40:32.411370964Z network prune  (reclaimed=0)
2026-10-05T00:40:32.416377756Z volume prune  (reclaimed=0)
create sha256:<digest>
untag sha256:<digest>
delete sha256:<digest>
```

`docker commit a1`, without a name, made an image with no tag. `docker image prune -f` removed it: `untag` and `delete`, and before them the commit's image `create`. Image `create` events exist from API 1.46 on (from the source):

```go
	shouldSkip := func(ev events.Message) bool { return false }
	if versions.LessThan(httputils.VersionFromContext(ctx), "1.46") {
		// Image create events were added in API 1.46
		shouldSkip = func(ev events.Message) bool {
			return ev.Type == events.ImageEventType && ev.Action == events.ActionCreate
		}
	}
```

Each `prune` command recorded one event with `reclaimed`, the bytes it freed, except two: `container prune` freed 16,384 bytes from the stopped containers, `network prune` and `volume prune` freed 0 and still recorded their event, while `image prune` and `builder prune` recorded no `prune` event in this run.

### The daemon

```console runnable
$ kill -HUP $(pidof dockerd); sleep 1; docker events --since $(cat /home/learner/lab/t0) --until 0s --filter type=daemon --format '{{.Type}} {{.Action}} {{.Actor.Attributes.name}} {{len .Actor.Attributes}} attributes'
daemon reload node1 18 attributes
```

`kill -HUP` makes `dockerd` reload its configuration file (*Configuring the daemon with daemon.json*), and the reload is an event of type `daemon`, action `reload`, with 18 attributes. Some of them:

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter type=daemon --format '{{range $k, $v := .Actor.Attributes}}{{$k}}={{$v}}{{println}}{{end}}' | grep -E '^(debug|labels|registry-mirrors|insecure-registries|live-restore|max-concurrent-downloads|default-runtime|name)='
debug=false
default-runtime=runc
insecure-registries=[]
labels=[]
live-restore=false
max-concurrent-downloads=3
name=node1
registry-mirrors=["http://mirror:5000"]
```

The attributes describe the daemon's configuration, as text: `registry-mirrors=["http://mirror:5000"]` is the node's mirror. `name` is the daemon's host name (from the source):

```go
// LogDaemonEventWithAttributes generates an event related to the daemon itself with specific given attributes.
func (daemon *Daemon) LogDaemonEventWithAttributes(action events.Action, attributes map[string]string) {
	if daemon.EventsService != nil {
		if name := hostName(context.TODO()); name != "" {
			attributes["name"] = name
		}
		daemon.EventsService.Log(action, events.DaemonEventType, events.Actor{
			ID:         daemon.id,
			Attributes: attributes,
		})
	}
}
```

### Swarm and plugins

`service`, `node`, `secret` and `config` events exist only on swarm managers, with `scope=swarm` (*Build a swarm* sets one up). `plugin` events (`install`, `enable`, `disable`, `remove`) come from managed plugins (*Managed plugins*). This node is not in a swarm:

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter scope=local --filter container=svc | wc -l; docker events --since $(cat /home/learner/lab/t0) --until 0s --filter scope=swarm | wc -l
2
0
```

Two events for `svc` with `scope=local`, `create` and `start` (its `network connect` is about the network), and none at all with `scope=swarm`.

## Filters

"The filtering flag (`-f` or `--filter`) format is of "key=value"" (from the docs). "Using the same filter multiple times is interpreted as a logical `OR`" and "Using multiple filters is interpreted as a logical `AND`" (from the docs). The daemon checks every event against all of them (from the source, `daemon/events/filter.go`):

```go
// Include returns true when the event ev is included by the filters
func (ef *Filter) Include(ev events.Message) bool {
	return ef.matchEvent(ev) &&
		ef.filter.ExactMatch("type", string(ev.Type)) &&
		ef.matchScope(ev.Scope) &&
		ef.matchDaemon(ev) &&
		ef.matchContainer(ev) &&
		ef.matchPlugin(ev) &&
		ef.matchVolume(ev) &&
		ef.matchNetwork(ev) &&
		ef.matchImage(ev) &&
		ef.matchNode(ev) &&
		ef.matchService(ev) &&
		ef.matchSecret(ev) &&
		ef.matchConfig(ev) &&
		ef.matchLabels(ev.Actor.Attributes)
}

func (ef *Filter) matchEvent(ev events.Message) bool {
	// #25798 if an event filter contains either health_status, exec_create or exec_start without a colon
	// Let's to a FuzzyMatch instead of an ExactMatch.
	if ef.filterContains("event", map[string]struct{}{"health_status": {}, "exec_create": {}, "exec_start": {}}) {
		return ef.filter.FuzzyMatch("event", string(ev.Action))
	}
	return ef.filter.ExactMatch("event", string(ev.Action))
}
```

```go
func (ef *Filter) matchScope(scope string) bool {
	if !ef.filter.Contains("scope") {
		return true
	}
	return ef.filter.ExactMatch("scope", scope)
}

func (ef *Filter) matchLabels(attributes map[string]string) bool {
	if !ef.filter.Contains("label") {
		return true
	}
	return ef.filter.MatchKVList("label", attributes)
}
```

```go
func (ef *Filter) fuzzyMatchName(ev events.Message, eventType events.Type) bool {
	return ef.filter.FuzzyMatch(string(eventType), ev.Actor.ID) || ef.filter.FuzzyMatch(string(eventType), ev.Actor.Attributes["name"])
}

// matchImage matches against both event.Actor.ID (for image events)
// and event.Actor.Attributes["image"] (for container events), so that any container that was created
// from an image will be included in the image events. Also compare both
// against the stripped repo name without any tags.
func (ef *Filter) matchImage(ev events.Message) bool {
	id := ev.Actor.ID
	nameAttr := "image"
	var imageName string

	if ev.Type == events.ImageEventType {
		nameAttr = "name"
	}

	if n, ok := ev.Actor.Attributes[nameAttr]; ok {
		imageName = n
	}
	return ef.filter.ExactMatch("image", id) ||
		ef.filter.ExactMatch("image", imageName) ||
		ef.filter.ExactMatch("image", stripTag(id)) ||
		ef.filter.ExactMatch("image", stripTag(imageName))
}
```

Every key must match (`&&`). How each key matches:

| Key | Compared with | How |
|---|---|---|
| `type` | the event's type | exactly |
| `event` | the action | exactly; by **prefix** when one of the values is `health_status`, `exec_create` or `exec_start` |
| `scope` | `local` or `swarm` | exactly |
| `container`, `network`, `volume`, `daemon`, `plugin`, `service`, `node`, `secret`, `config` | the actor's ID, or its `name` attribute, of **every** event, whatever its type | by **prefix** |
| `image` | the actor's ID and its `image` attribute (`name` for image events), each also without its tag | exactly |
| `label` | all the attributes, not only labels | `key` or `key=value`; **every** `label` value must match |

The filter is used twice: on the stored events for a replay, and on the subscription for live ones (from the source):

```go
// SubscribeTopic adds new listener to events, returns slice of 256 stored
// last events, a channel in which you can expect new events (in form
// of interface{}, so you need type assertion).
func (e *Events) SubscribeTopic(since, until time.Time, ef *Filter) ([]eventtypes.Message, chan any) {
	var topic func(m any) bool
	if ef != nil && ef.filter.Len() > 0 {
		topic = func(m any) bool { return ef.Include(m.(eventtypes.Message)) }
	}

	// Hold e.mu while loading buffered events and registering the subscriber so
	// that an event cannot fall between the buffered snapshot and the live stream.
	e.mu.Lock()
	defer metrics.EventSubscribers.Inc()
	defer e.mu.Unlock()

	buffered := e.loadBufferedEvents(since, until, topic)
	// Subscribe to all events if there are no filters (topic=nil).
	ch := e.pub.SubscribeTopic(topic)
	return buffered, ch
}
```

### Prefixes

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter container=web --format '{{.Action}} {{.Actor.Attributes.name}}' | sort | uniq -c
      1 attach web
      1 attach webcache
      1 create web
      1 create webcache
      1 die web
      1 die webcache
      1 start web
      1 start webcache
```

`--filter container=web` matched `webcache` too: `webcache` begins with `web`. Use the full ID, or check `name` in a template, when it matters.

Two values of one key, and a second key:

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter container=web --filter container=api --filter event=die --format '{{.Action}} {{.Actor.Attributes.name}}'
die web
die webcache
die api
```

`container=web` or `container=api`, and `event=die`: three deaths, `webcache` again among them.

Prefixes on names apply to **every** event, whatever its type. No container's name begins with `br`:

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter container=br --format '{{.Type}} {{.Action}} {{.Actor.Attributes.name}}' | sort | uniq -c
      4 network connect bridge
      4 network disconnect bridge
```

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter type=container --filter container=br | wc -l
0
```

`container=br` returned eight **network** events: their actor is the network named `bridge`, and `bridge` begins with `br`. With `type=container` added, nothing is left. The prefix is also compared with the actor's **ID**:

```console runnable
$ p=$(docker inspect -f '{{.Id}}' a1 | cut -c1-2); echo $p; docker events --since $(cat /home/learner/lab/t0) --until 0s --filter type=container --filter container=$p --format '{{.Actor.ID}} {{.Actor.Attributes.name}}' | cut -c1-12,65- | sort -u
6d
6da14e306566 a1
```

`a1`'s ID begins with `6d`, and `--filter container=6d` found it, though its name doesn't begin with `6d`. A short value can match containers you never meant, by their IDs, and objects of other types, by their names. Add `type=` and use full names.

`container=api`, without `type`, still left out `api`'s network events:

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter container=api --format '{{.Type}} {{.Action}}'
container create
container attach
container start
container die
```

`network connect` and `network disconnect` for `api` are network events: their actor is the network, with `name=bridge`, and `api` appears only in the `container` attribute, which the filter doesn't look at. To see a container's network events, filter on the network, or on the event and read `container` in a template.

### Images

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter image=busybox --filter event=start --format '{{.Actor.Attributes.name}} image={{.Actor.Attributes.image}}'
web image=busybox
webcache image=busybox
api image=busybox:latest
db image=busybox
```

`--filter image=busybox` matched `api`, whose `image` attribute is `busybox:latest`: the filter also compares the name without its tag (`stripTag`). The other way round:

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter image=busybox:latest --filter event=start --format '{{.Actor.Attributes.name}} image={{.Actor.Attributes.image}}'
api image=busybox:latest
```

`image=busybox:latest` matched only `api`, not a container started from plain `busybox`: the tag is removed from the event's value, never from the filter's. `--filter image=busybox` is the one that catches both.

### Events

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter event=connect --filter event=disconnect --format '{{.Type}} {{.Action}} {{.Actor.Attributes.name}}'
network connect bridge
network disconnect bridge
network connect bridge
network disconnect bridge
network connect bridge
network disconnect bridge
network connect bridge
network disconnect bridge
```

Two values of `event` are an OR: the eight `connect` and `disconnect` events of the four containers on `bridge`. `event` is compared with the whole action, except for three prefixes. A container with a failing healthcheck, counted with several values:

```console runnable
$ for e in health_status 'health_status: unhealthy' health exec_start exec_die exec; do printf '%-26s %s\n' "event=$e" "$(docker events --since $(cat /home/learner/lab/t0) --until 0s --filter container=sick --filter "event=$e" | wc -l)"; done
event=health_status        1
event=health_status: unhealthy 1
event=health               0
event=exec_start           3
event=exec_die             3
event=exec                 0
```

| Value | Matched | Why |
|---|---|---|
| `health_status` | 1 | One of the three special values: compared as a prefix, so it matches `health_status: unhealthy` |
| `health_status: unhealthy` | 1 | The whole action |
| `health` | 0 | Not special: compared exactly, and no action is just `health` |
| `exec_start` | 3 | Special: matches `exec_start: /bin/sh -c exit 1` |
| `exec_die` | 3 | The whole action: `exec_die` has no command after it |
| `exec` | 0 | Not special, and no action is just `exec` |

### Labels

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter label=team --filter event=start --format '{{.Actor.Attributes.name}} team={{index .Actor.Attributes "team"}}'; docker events --since $(cat /home/learner/lab/t0) --until 0s --filter label=team=pay --filter event=start --format '{{.Actor.Attributes.name}}'
web team=shop
api team=pay
api
```

`label=team` matched the containers that have a `team` label, whatever its value; `label=team=pay` only `api`. `{{index .Actor.Attributes "team"}}` read the label from the attributes (*Formats* below). Two label values:

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter event=start --filter label=team=shop --filter label=tier=web --format '{{.Actor.Attributes.name}}'
a1
```

`a1` has `team=shop` and `tier=web`, `b1` has `team=shop` and `tier=db`, `c1` has `team=pay` and `tier=web`. Two `label` values returned only `a1`: unlike every other key, several `label` values must **all** match (`MatchKVList`). Two values of `container` are an OR:

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter event=start --filter container=a1 --filter container=c1 --format '{{.Actor.Attributes.name}}'
a1
c1
```

The `label` filter looks at all the attributes, not just the labels:

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter label=name=webcache --format '{{.Type}} {{.Action}} {{.Actor.Attributes.name}}'
container create webcache
container attach webcache
container start webcache
container die webcache
```

`webcache` has no labels at all, and `label=name=webcache` matched its events through the `name` attribute. And a label called `name` or `image` is lost:

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter event=start --filter container=real --format '{{range $k, $v := .Actor.Attributes}}{{$k}}={{$v}} {{end}}'; docker inspect -f '{{json .Config.Labels}}' real
app=x image=busybox name=real
{"app":"x","image":"other","name":"fake"}
```

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter label=name=fake | wc -l; docker events --since $(cat /home/learner/lab/t0) --until 0s --filter label=name=real --filter event=start --format '{{.Actor.Attributes.name}}'
0
real
```

`real` was started with the labels `name=fake`, `image=other` and `app=x`, and `docker inspect` still shows them. Its events have `app=x`, but `image=busybox` and `name=real`: the daemon copies the labels first and then sets `image` and `name` over them. `label=name=fake` found nothing; `label=name=real` found it.

### Mistakes the daemon accepts

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s | wc -l; docker events --since $(cat /home/learner/lab/t0) --until 0s --filter foo=bar | wc -l; docker events --since $(cat /home/learner/lab/t0) --until 0s --filter foo=bar >/dev/null; echo exit $?; docker events --since $(cat /home/learner/lab/t0) --until 0s --filter type=box | wc -l
20
20
exit 0
0
```

Twenty events since `t0`. `--filter foo=bar`, a key that doesn't exist, returned the same twenty with status 0: the daemon ignores keys it doesn't know. `--filter type=box`, a type that doesn't exist, returned nothing, also with status 0. A typo in a filter gives you either everything or nothing, without an error. The CLI checks only the shape:

```console runnable
$ docker events --filter foo; echo exit $?
invalid argument "foo" for "-f, --filter" flag: bad format of filter (expected name=value)

Usage:  docker events [OPTIONS]

Run 'docker events --help' for more information
exit 125
```

`--filter foo` without `=` failed in the CLI with status 125, before anything was sent.

```quiz
id: filter-prefix
question: "`docker events --filter container=web` also prints events of `webcache` and of `website`. Why?"
options:
  - "The filter is a regular expression"
  - text: "Name filters match by prefix, on the actor's name and on its ID"
    correct: true
  - "The filter matches any container on the same network"
  - "`container=` matches the image name"
explain: "`container=web` matched `webcache`, `container=br` matched the network `bridge`, and `container=6d` matched `a1` by its ID. Add `type=container` and use full names or IDs."
```

```quiz
id: label-and
question: "Which containers' events does `docker events --filter label=team=shop --filter label=tier=web` show?"
options:
  - "Those with `team=shop` or `tier=web`"
  - text: "Only those with both `team=shop` and `tier=web`"
    correct: true
  - "None: the second `label` replaces the first"
  - "It fails: `label` can be given only once"
explain: "It returned only `a1`. Repeating any other key is an OR, as `container=a1` and `container=c1` showed, but every `label` value must match."
```

```command
id: events-cmd
question: Stream only the `die` events of containers, live.
accept:
  - docker events --filter type=container --filter event=die
  - docker events --filter event=die --filter type=container
  - docker events -f type=container -f event=die
  - docker system events --filter type=container --filter event=die
  - docker events --filter event=die
  - docker events -f event=die
pattern: '^docker (system )?events ((--filter|-f)[ =]type=container (--filter|-f)[ =]event=die|(--filter|-f)[ =]event=die( (--filter|-f)[ =]type=container)?)$'
```

```command
id: health-events-cmd
question: Stream, live, the healthcheck status changes of the container `api`, and nothing else.
accept:
  - docker events --filter container=api --filter event=health_status
  - docker events --filter event=health_status --filter container=api
  - docker events -f container=api -f event=health_status
  - docker system events --filter container=api --filter event=health_status
  - docker events --filter type=container --filter container=api --filter event=health_status
pattern: '^docker (system )?events( (--filter|-f)[ =]type=container)? ((--filter|-f)[ =]container=api (--filter|-f)[ =]event=health_status|(--filter|-f)[ =]event=health_status (--filter|-f)[ =]container=api)$'
```

## Formats

"If you specify a format (`--format`), the given template is executed instead of the default format" (from the docs). The template runs on each `Message`, so its fields are the Go names from the type: `.Type`, `.Action`, `.Actor.ID`, `.Actor.Attributes`, `.Scope`, `.Time` and `.TimeNano` (*Inspect and Go templates* covers the template language).

### JSON lines

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter container=svc --filter event=start --format '{{json .}}' | sed 's/[0-9a-f]\{64\}/<id>/'
{"Type":"container","Action":"start","Actor":{"ID":"<id>","Attributes":{"image":"busybox","name":"svc","team":"shop"}},"scope":"local","time":1791159990,"timeNano":1791159990888601880}
```

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter container=svc --filter event=start --format json | jq .
{
  "Type": "container",
  "Action": "start",
  "Actor": {
    "ID": "28ff2e75349d2c628bfd8580d4bee35bce2dc19ec2a9871359d10333cb1c3be4",
    "Attributes": {
      "image": "busybox",
      "name": "svc",
      "team": "shop"
    }
  },
  "scope": "local",
  "time": 1791159990,
  "timeNano": 1791159990888601880
}
```

`{{json .}}` and `--format json` print the same thing, one JSON object per event and per line (JSON Lines). The JSON keys follow the type's tags: `Type`, `Action` and `Actor` with capitals, `scope`, `time` and `timeNano` in lower case. `jq .` spread one object over several lines.

### Fields

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter container=svc --filter event=start --format '{{.Time}} {{.TimeNano}} {{.Scope}}'; docker events --since $(cat /home/learner/lab/t0) --until 0s --filter container=svc --filter event=start --format '{{.ID}}'; echo exit $?
1791159990 1791159990888601880 local
Error parsing format: template: :1:2: executing "" at <.ID>: can't evaluate field ID in type *events.Message
exit 64
```

`.Time` is the Unix time in seconds, `.TimeNano` the same moment in nanoseconds, `.Scope` is `local`. `{{.ID}}` failed with status 64: a `Message` has no `ID` field, the ID is `.Actor.ID`. The CLI tests the template before it asks for anything (from the source, `cli/command/system/events.go`):

```go
func runEvents(ctx context.Context, dockerCLI command.Cli, options *eventsOptions) error {
	tmpl, err := makeTemplate(options.format)
	if err != nil {
		return cli.StatusError{
			StatusCode: 64,
			Status:     "Error parsing format: " + err.Error(),
		}
	}
```

```go
func makeTemplate(format string) (*template.Template, error) {
	switch format {
	case "":
		return nil, nil
	case formatter.JSONFormatKey:
		format = formatter.JSONFormat
	}
	tmpl, err := templates.Parse(format)
	if err != nil {
		return tmpl, err
	}
	// execute the template on an empty message to validate a bad
	// template like "{{.badFieldString}}"
	return tmpl, tmpl.Execute(io.Discard, &events.Message{})
}
```

`makeTemplate` runs the template once on an empty `Message`. A field that doesn't exist fails there, and `runEvents` returns status 64 with `Error parsing format:`. The same with a made-up field:

```console runnable
$ docker events --since 1m --format '{{.Bad}}'; echo exit $?
Error parsing format: template: :1:2: executing "" at <.Bad>: can't evaluate field Bad in type *events.Message
exit 64
```

The docs' own example uses fields that no longer exist:

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter 'type=container' --format 'Type={{.Type}}  Status={{.Status}}  ID={{.ID}}'; echo exit $?
Error parsing format: template: :1:25: executing "" at <.Status>: can't evaluate field Status in type *events.Message
exit 64
```

`Status` and `ID` were fields of the old event format, and Docker 29.8.1's `Message` has neither (the API section shows where they went). The same output, with today's names:

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter type=container --filter event=create --format 'Type={{.Type}}  Action={{.Action}}  ID={{.Actor.ID}}' | sed 's/[0-9a-f]\{64\}/<id>/'
Type=container  Action=create  ID=<id>
Type=container  Action=create  ID=<id>
Type=container  Action=create  ID=<id>
Type=container  Action=create  ID=<id>
```

### Attributes

`.Actor.Attributes` is a map. `{{.Actor.Attributes.exitCode}}` reads one key, and prints `<no value>` when the event doesn't have it. `range` walks all of them, in key order, as the commands above did with `{{range $k, $v := .Actor.Attributes}}{{$k}}={{$v}} {{end}}`. A key with characters a template name can't have, such as the `/` in `read/write` or the dots in a Compose label, needs `index`:

```console runnable
$ docker events --since $(cat /home/learner/lab/t0) --until 0s --filter event=mount --format '{{.Actor.Attributes.read/write}}'; echo exit $?; docker events --since $(cat /home/learner/lab/t0) --until 0s --filter event=mount --format '{{.Actor.ID}} rw={{index .Actor.Attributes "read/write"}} dest={{.Actor.Attributes.destination}}'
Error parsing format: template: :1: bad character U+002F '/'
exit 64
dbdata rw=true dest=/data
```

`{{.Actor.Attributes.read/write}}` doesn't parse: `/` ends the name, and the template fails with status 64 before anything is sent. `{{index .Actor.Attributes "read/write"}}` reads the key as a string. Compose's labels, such as `com.docker.compose.project`, are read the same way.

## The events API

`docker events` is a client of one endpoint, `GET /events`, with `since`, `until` and `filters` as query parameters:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -D - -G 'http://localhost/v1.56/events' --data-urlencode "since=$(cat /home/learner/lab/t0)" --data-urlencode "until=$(date +%s)" --data-urlencode 'filters={"container":["svc"],"event":["start"]}' | grep -v -i -e '^date' -e '^api-version' -e '^docker-' -e '^ostype' -e '^server' | sed 's/[0-9a-f]\{64\}/<id>/g'
HTTP/1.1 200 OK
Content-Type: application/jsonl
Transfer-Encoding: chunked

{"Type":"container","Action":"start","Actor":{"ID":"<id>","Attributes":{"image":"busybox","name":"svc","team":"shop"}},"scope":"local","time":1791159990,"timeNano":1791159990888601880}
```

`-G` with `--data-urlencode` builds the query string: `since` and `until` as Unix times, `filters` as JSON, one list of values per key. The answer: `200 OK`, `Content-Type: application/jsonl` and `Transfer-Encoding: chunked`, the body sent in pieces as events happen, one JSON object per line. With an `until` in the past, the daemon closed the stream after the stored events and curl returned. The content type depends on the API version and on what the client accepts (from the source, `daemon/server/router/system/system_routes.go`):

```go
var jsonTypes = []string{
	types.MediaTypeJSONLines,
	types.MediaTypeNDJSON,
	types.MediaTypeJSONSequence,
}
```

```go
	contentType := types.MediaTypeJSONLines
	if versions.LessThan(httputils.VersionFromContext(ctx), "1.52") {
		// output isn't actually JSON but API used to use this content-type.
		contentType = types.MediaTypeJSON
	}
	if ct := contenttype.MatchAcceptStrict(r.Header, jsonTypes); ct != "" {
		contentType = ct
	}
	w.Header().Set("Content-Type", contentType)
```

The CLI asks for JSON Lines first (from the source, `client/system_events.go`):

```go
		headers := http.Header{}
		headers.Add("Accept", types.MediaTypeJSONLines) // Implicit q=1.0; in case server doesn't parse correctly.
		headers.Add("Accept", types.MediaTypeNDJSON+";q=0.9")
		headers.Add("Accept", types.MediaTypeJSONSequence+";q=0.5")
```

A client that asks for JSON text sequences gets them:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -H 'Accept: application/json-seq' -D - -o /home/learner/lab/seq.bin -G http://localhost/events --data-urlencode "since=$(cat /home/learner/lab/t0)" --data-urlencode "until=$(date +%s)" --data-urlencode 'filters={"container":["a1"],"event":["start"]}' | grep -i content-type; od -An -c /home/learner/lab/seq.bin | head -2
Content-Type: application/json-seq
 036   {   "   T   y   p   e   "   :   "   c   o   n   t   a   i
   n   e   r   "   ,   "   A   c   t   i   o   n   "   :   "   s
```

`application/json-seq`: each object begins with the byte 036 in octal, 30, the ASCII record separator (`od -c` printed it as `036`). The middle choice:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -H 'Accept: application/x-ndjson' -D - -o /home/learner/lab/nd.bin -G http://localhost/events --data-urlencode "since=$(cat /home/learner/lab/t0)" --data-urlencode "until=$(date +%s)" --data-urlencode 'filters={"container":["api"],"event":["start"]}' | grep -i content-type; od -An -c /home/learner/lab/nd.bin | tail -2
Content-Type: application/x-ndjson
   i   m   e   N   a   n   o   "   :   1   7   9   1   1   6   0
   7   4   7   9   4   5   9   8   1   7   5   8   }  \n
```

`application/x-ndjson`, newline-delimited JSON: the body ends with `}` and `\n`, like JSON Lines.

### Old API versions

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -D - -G 'http://localhost/v1.51/events' --data-urlencode "since=$(cat /home/learner/lab/t0)" --data-urlencode "until=$(date +%s)" --data-urlencode 'filters={"container":["svc"],"event":["start"]}' | grep -i -e content-type -e '^{' | sed 's/[0-9a-f]\{64\}/<id>/g'
Content-Type: application/json
{"Action":"start","Actor":{"Attributes":{"image":"busybox","name":"svc","team":"shop"},"ID":"<id>"},"Type":"container","from":"busybox","id":"<id>","scope":"local","status":"start","time":1791159990,"timeNano":1791159990888601900}
```

At `/v1.51/`, the content type is `application/json`, though the body is the same stream of objects ("output isn't actually JSON but API used to use this content-type", from the source). The object has three more keys, `from`, `id` and `status`, and `timeNano` came out as `1791159990888601900` instead of `1791159990888601880`: its last digits were rounded away. The extra keys (from the source):

```go
// These fields were deprecated in docker v1.10, API v1.22, but not removed
// from the API responses. Unfortunately, the Docker CLI (and compose indirectly),
// continued using these fields up until v25.0.0, and panic if the fields are
// omitted, or left empty (due to a bug), see: https://github.com/moby/moby/pull/50832#issuecomment-3276600925
func backFillLegacy(ev *events.Message) any {
	switch ev.Type {
	case events.ContainerEventType:
		return compat.Wrap(ev, compat.WithExtraFields(map[string]any{
			"id":     ev.Actor.ID,
			"status": ev.Action,
			"from":   ev.Actor.Attributes["image"],
		}))
	case events.ImageEventType:
		return compat.Wrap(ev, compat.WithExtraFields(map[string]any{
			"id":     ev.Actor.ID,
			"status": ev.Action,
		}))
	default:
		return &ev
	}
}
```

`status`, `id` and `from` are the fields of the docs' `{{.Status}}` and `{{.ID}}` example; the API still adds them for clients older than API 1.52, and only to container and image events.

### Errors

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -w ' %{http_code}\n' 'http://localhost/v1.56/events?since=abc'; curl -s --unix-socket /var/run/docker.sock -w ' %{http_code}\n' 'http://localhost/v1.56/events?since=1&until=1&filters=%7B%22foo%22%3A%5B%22bar%22%5D%7D'
{"message":"invalid value for 'since': invalid timestamp \"abc\": invalid seconds \"abc\": invalid syntax"}
 400
 200
```

`since=abc` failed with 400 and the reason. A filter key the daemon doesn't know (`{"foo":["bar"]}`) returned 200 with no events in that one-second window, as the CLI showed.

```quiz
id: format-id
question: "`docker events --format '{{.ID}} {{.Status}}'`, copied from an old script, exits with status 64. What should it use?"
options:
  - "`--format json`, because templates no longer work with events"
  - text: "`{{.Actor.ID}} {{.Action}}`: the `Message` type has no `ID` or `Status` field"
    correct: true
  - "`{{.Id}} {{.State}}`, as in `docker inspect`"
  - "Nothing: status 64 means no events matched"
explain: "The CLI runs the template on an empty `Message` first and refuses it with `Error parsing format` and status 64. The API adds `id` and `status` to the JSON only below API 1.52."
```

```quiz
id: events-content-type
question: "A monitoring tool reads `GET /v1.56/events` and expects `Content-Type: application/json`, but gets `application/jsonl`. What changed?"
options:
  - "The daemon now sends one JSON array at the end"
  - text: "From API 1.52 the daemon labels the stream as JSON Lines, which it always was; older versions labelled it `application/json`"
    correct: true
  - "The events are now compressed"
  - "The daemon switched to Server-Sent Events"
explain: "At `/v1.51/` the type is `application/json` and the objects carry the old `status`, `id` and `from` keys. An `Accept` header can ask for `application/x-ndjson` or `application/json-seq`."
```

```mistakes
- **Replaying without `--until`.** `--since` alone replays, then streams forever.
- **`--until` without `--since`, expecting only new events.** Any `--until` replays everything the daemon still holds.
- **`--until 0s` for "up to now".** It ends at the last whole second; events from the current second are left out.
- **Expecting events from long ago.** The daemon keeps the last 256 events of all kinds, in memory. Listen continuously and store them if you need history.
- **Short name filters.** `container=web` matches `webcache`, a short value can match IDs, and name filters apply to networks and volumes too. Add `type=` and use full names.
- **Two `label` filters, expecting OR.** Every `label` value must match.
- **A typo in a filter key or a type.** Unknown keys are ignored (everything comes back), unknown types match nothing, both with status 0.
- **Reading `kill` as a crash.** `docker stop` sends signals too; the exit code is only on `die`, and `oom` tells memory kills apart.
- **Waiting for `restart` events from a restart policy.** Policies show as `start` and `die` pairs.
- **`{{.ID}}` and `{{.Status}}` from old examples.** Use `{{.Actor.ID}}` and `{{.Action}}`.
- **Waiting for `detach` or `exec_detach` after Ctrl-P Ctrl-Q in the CLI.** The CLI handles the keys itself; the daemon records nothing.
- **Polling `docker ps` in a loop** to notice changes. Subscribe to events.
```

## Practice

```task
id: evt
title: A container's short life
goal: |
  Run `busybox` in the foreground as `evt`, printing `bye`, and keep the container. Then look at its events.
setup: |
  docker rm -f evt >/dev/null 2>&1
  true
checks:
  - name: The events show create, start and die for evt
    run: c=$(docker inspect -f '{{.Created}}' evt) && docker events --since "$c" --until "$(( $(date +%s) + 1 ))" --filter type=container --filter container=evt --format '{{.Action}}' | sort -u | grep -E -x 'create|start|die' | paste -sd ' '
    expect: create die start
  - name: The die event carries exit code 0
    run: c=$(docker inspect -f '{{.Created}}' evt) && docker events --since "$c" --until "$(( $(date +%s) + 1 ))" --filter type=container --filter container=evt --filter event=die --format '{{.Actor.Attributes.exitCode}}' | tail -1
    expect: "0"
solution: |
  docker run --name evt busybox echo bye
  docker events --since 5m --until "$(( $(date +%s) + 1 ))" --filter type=container --filter container=evt
```

```task
id: sick
title: Catch a failing healthcheck
goal: |
  Run `busybox` in the background as `sick` (`sleep 1d`) with a healthcheck that always fails (`exit 1`), checking every **2 seconds** and turning unhealthy after **2** failures. Wait about 10 seconds, then find the event that reports it.
hints:
  - "`--health-cmd 'exit 1' --health-interval 2s --health-retries 2`"
setup: |
  docker rm -f sick >/dev/null 2>&1
  true
checks:
  - name: A health_status unhealthy event exists for sick
    run: c=$(docker inspect -f '{{.Created}}' sick) && docker events --since "$c" --until "$(( $(date +%s) + 1 ))" --filter type=container --filter container=sick --filter event=health_status --format '{{.Action}}' | sort -u
    expect: 'health_status: unhealthy'
  - name: sick is unhealthy now
    run: docker inspect -f '{{.State.Health.Status}}' sick
    expect: unhealthy
solution: |
  docker run -d --name sick --health-cmd 'exit 1' --health-interval 2s --health-retries 2 busybox sleep 1d
  sleep 10
  docker events --since 5m --until "$(( $(date +%s) + 1 ))" --filter container=sick --filter event=health_status
```

```task
id: flaky-codes
title: How a crashing container ended
goal: |
  The button below starts `flaky`, which exits with an error, and its restart policy restarts it until it gives up. It exits with a different status each time. From the events of **this** `flaky` only, save the exit status of every `die`, one per line, in order, into `~/lab/m09/flaky.txt`.
hints:
  - "`--filter event=die` and `{{.Actor.Attributes.exitCode}}`"
  - "An earlier `flaky` may have left `die` events too. `docker inspect -f '{{.Created}}' flaky` is a time `--since` accepts."
  - End the replay with an `--until` in the past or one second ahead, so the command returns.
setup: |
  mkdir -p /home/learner/lab/m09
  docker rm -f -v flaky >/dev/null 2>&1
  docker volume rm -f flakydata >/dev/null 2>&1
  rm -f /home/learner/lab/m09/flaky.txt
  docker run -d --name flaky --restart on-failure:2 -v flakydata:/d busybox sh -c 'n=$(cat /d/n 2>/dev/null || echo 0); n=$((n+1)); echo $n > /d/n; exit $((n+2))' >/dev/null
  sleep 6
checks:
  - name: flaky.txt has the three exit statuses, in order
    run: cat /home/learner/lab/m09/flaky.txt
    expect: |-
      3
      4
      5
solution: |
  docker events --since "$(docker inspect -f '{{.Created}}' flaky)" --until "$(( $(date +%s) + 1 ))" \
    --filter type=container --filter container=flaky --filter event=die \
    --format '{{.Actor.Attributes.exitCode}}' > /home/learner/lab/m09/flaky.txt
```

```task
id: oom-who
title: Which one ran out of memory?
goal: |
  The button below runs three jobs, `job-a`, `job-b` and `job-c`, each limited to 16 MB of memory. Two of them end with exit status 137, but only one was killed for running out of memory. Write its name, and nothing else, into `~/lab/m09/oom.txt`.
hints:
  - "137 is 128 + 9: SIGKILL, from the kernel or from `docker kill`."
  - "Look for the event that only an out-of-memory kill records."
setup: |
  mkdir -p /home/learner/lab/m09
  docker rm -f job-a job-b job-c >/dev/null 2>&1
  rm -f /home/learner/lab/m09/oom.txt
  docker run -d --name job-a --memory 16m --memory-swap 16m busybox sleep 1d >/dev/null
  docker run -d --name job-b --memory 16m --memory-swap 16m busybox tail /dev/zero >/dev/null
  docker run -d --name job-c --memory 16m --memory-swap 16m busybox true >/dev/null
  sleep 3
  docker kill job-a >/dev/null
checks:
  - name: oom.txt names the job the kernel killed
    run: cat /home/learner/lab/m09/oom.txt
    expect: job-b
solution: |
  docker events --since 10m --until "$(( $(date +%s) + 1 ))" --filter type=container --filter event=oom \
    --format '{{.Actor.Attributes.name}}' | tail -1 > /home/learner/lab/m09/oom.txt
```

```exercise
id: deaths
title: Who died recently, and how
prompt: |
  Write `deaths.sh MINUTES`, printing one line `NAME EXITCODE` for every container `die` event of the last `MINUTES` minutes, in the order they happened, and then exiting.

  The checker runs three short containers that exit with codes 0, 3 and 137.
file: /home/learner/lab/m09/deaths.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: deaths.sh MINUTES
lint:
  - name: Stops at the current time
    match: '--until'
before: |
  docker rm -f d-ok d-three d-killed >/dev/null 2>&1
  docker run --name d-ok busybox true
  docker run --name d-three busybox sh -c 'exit 3'
  docker run -d --name d-killed busybox sleep 1d >/dev/null
  docker kill d-killed >/dev/null
  true
checks:
  - name: The three deaths, in order, with exit codes
    run: sh /home/learner/lab/m09/deaths.sh 5 | grep -E '^d-(ok|three|killed) ' | tail -3
    expect: |-
      d-ok 0
      d-three 3
      d-killed 137
solution: |
  #!/bin/sh
  # usage: deaths.sh MINUTES
  docker events --since "${1}m" --until "$(( $(date +%s) + 1 ))" \
    --filter type=container --filter event=die \
    --format '{{.Actor.Attributes.name}} {{.Actor.Attributes.exitCode}}'
```
