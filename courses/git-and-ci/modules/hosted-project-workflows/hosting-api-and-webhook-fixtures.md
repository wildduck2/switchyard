---
id: hosting-api-and-webhook-fixtures
title: "Hosting APIs and webhook fixtures"
summary: "A hosting service is a database with HTTP in front of it, and the commits it talks about live in your repository. This lesson runs a small REST API on the loopback address, reads proposals, reviews and check runs with curl and jq, correlates every sha it reports against the clone with git cat-file and git merge-base, posts a review, then verifies the HMAC signature on each of four webhook deliveries, finds the tampered one, and applies a forced-push event to the service's store — after asking Git, rather than the payload, whether the push was a rewrite."
minutes: 65
objectives:
  - "Start a local REST API, wait for it properly, and read its log"
  - "Use curl -sS, --fail, --fail-with-body and -w to get a body, a status code or an error, and know which exit status each produces"
  - "Pull fields out of JSON answers with jq, including --arg and a sha prefix"
  - "Correlate a sha the API reports with the repository using git cat-file -t and git merge-base --is-ancestor"
  - "Create a record with curl -X POST, and read the service's refusal when the body is incomplete"
  - "Verify a webhook delivery's HMAC-SHA256 signature with openssl, and spot a payload that was changed after it was signed"
  - "Read a push event's before, after and forced fields, and confirm the rewrite with Git instead of trusting the payload"
  - "Apply an event to the service's store and explain why the recorded approval and check runs go stale"
sources:
  - title: "GitHub REST API, pull requests"
    url: https://docs.github.com/en/rest/pulls/pulls
  - title: "GitHub webhooks, validating deliveries"
    url: https://docs.github.com/en/webhooks/using-webhooks/validating-webhook-deliveries
  - title: "curl(1)"
    url: https://curl.se/docs/manpage.html
resources:
  - title: "curl(1), --fail and --fail-with-body"
    url: https://curl.se/docs/manpage.html#-f
    kind: reference
    note: "Both exit 22 on an HTTP error; only the second prints what the server said about it."
  - title: "jq manual, --arg and string slices"
    url: https://jqlang.github.io/jq/manual/
    kind: reference
    note: "--arg brings a shell value in as a string, and a slice like .sha[0:7] shortens a hash for reading."
  - title: "openssl-dgst(1)"
    url: https://docs.openssl.org/master/man1/openssl-dgst/
    kind: reference
    note: "With -hmac it computes the keyed digest webhook signatures are made of."
---

## A service is a database with HTTP in front of it

Everything a hosting service knows that is not in a repository — proposals, reviews, check runs, issues, who approved what and when — lives in its own database, and it hands that out over an HTTP API. The API is where automation actually meets the service: a script asks for the open proposals, reads the sha each one proposes, and then has to decide whether that sha means anything.

It means something only in a repository. The API gives you forty hex characters in a JSON field; whether that commit exists, what it contains, whether it is already merged, is a question for Git. This lesson keeps crossing that line on purpose, because almost every mistake in automation around hosting services is on it — trusting a sha the service reported, acting on a payload nobody verified, or believing a record that was written before the branch moved.

The service here is a short Python program serving JSON from one file, on the loopback address. The webhook deliveries are files, because a delivery is just a POST somebody else made: a payload and a few headers, one of which is a signature.

## What the lab holds

```console runnable
$ pwd
/home/learner/lab/hosted-project-workflows/api

$ ls -A
api.py
deliveries
store.json
webhook-secret
work

$ ls deliveries
0001-pull-request.headers
0001-pull-request.json
0002-push-main.headers
0002-push-main.json
0003-push-specials.headers
0003-push-specials.json
0004-pull-request.headers
0004-pull-request.json

$ jq -c '.repos.yard.pulls[0] | {number, state, head, reviews: (.reviews | length), checks: (.checks | length)}' store.json
{"number":7,"state":"open","head":{"repo":"yard-fork","ref":"specials","sha":"1698ef71212d69ff644b34721da935aeac23dfa2"},"reviews":1,"checks":2}

$ git -C work remote -v
fork	/srv/git/api/yard-fork.git (fetch)
fork	/srv/git/api/yard-fork.git (push)
origin	/srv/git/api/yard.git (fetch)
origin	/srv/git/api/yard.git (push)

$ git -C work rev-parse refs/review/7/head
1698ef71212d69ff644b34721da935aeac23dfa2
```

The store is the service's whole database: one proposal, with a head, a review and two check runs. The clone has two remotes, the project and the contributor's fork, and the proposal's commits have already been fetched into `refs/review/7/head` — the ref from the previous lessons.

## Starting the service

```console runnable
$ sed -n '1,16p' api.py
#!/usr/bin/env python3
"""A stand-in for a hosting service's REST API, over the loopback address.

    GET  /api/repos/<repo>/pulls              the proposals, without their nested records
    GET  /api/repos/<repo>/pulls/<n>          one proposal
    GET  /api/repos/<repo>/pulls/<n>/commits  the commits the proposal carries
    GET  /api/repos/<repo>/pulls/<n>/reviews  the reviews, each naming the commit it was given for
    GET  /api/repos/<repo>/pulls/<n>/status   the check runs recorded for the proposal's head commit
    POST /api/repos/<repo>/pulls/<n>/reviews  add a review; the body is JSON with user, state
                                              and commit_id

Everything else answers 404, and every answer is JSON. The store is read on every request and
written after a successful POST, so the file on disk is always what the API would tell you.
LAB_STORE names the file and LAB_PORT the port.
"""
import json

$ LAB_STORE=store.json LAB_PORT=8092 python3 api.py > api.log 2>&1 &

$ API=http://127.0.0.1:8092/api/repos/yard; echo $API
http://127.0.0.1:8092/api/repos/yard

$ curl -sS --retry 10 --retry-connrefused --retry-delay 1 -o /dev/null -w '%{http_code}\n' $API/pulls
curl: (7) Failed to connect to 127.0.0.1 port 8092 after 0 ms: Could not connect to server
200

$ curl -sS $API/pulls | jq -c '.[] | {number, title, state, head: .head.sha}'
{"number":7,"title":"A specials board","state":"open","head":"1698ef71212d69ff644b34721da935aeac23dfa2"}

$ cat api.log
127.0.0.1 - - [20/Oct/2026 07:24:34] "GET /api/repos/yard/pulls HTTP/1.1" 200 -
127.0.0.1 - - [20/Oct/2026 07:24:34] "GET /api/repos/yard/pulls HTTP/1.1" 200 -
```

The program's own docstring is the API reference: five GET endpoints and one POST, all answering JSON. It reads the store on every request, so anything that edits `store.json` changes what the API says, with nothing to restart.

It is started in the background with its output redirected, which is how every server in this course is run — the terminal comes back and the log is a file you can read.

Then the wait. The first attempt failed, because the program had not finished binding the port: `curl: (7) Failed to connect`. `--retry-connrefused` makes curl treat that as a reason to try again rather than a reason to stop, `--retry 10` and `--retry-delay 1` bound how long it will keep at it, and the `200` on the next line is the first answer. That is what waiting for a service looks like — not a fixed sleep, which is a guess about how fast the machine is.

`-sS` is the pair worth learning first: `-s` turns off the progress meter, and `-S` puts error messages back, because `-s` alone hides them too.

## Reading a proposal

```console runnable
$ curl -sS --fail $API/pulls/7 | jq .
{
  "number": 7,
  "title": "A specials board",
  "state": "open",
  "user": "night-baker",
  "base": {
    "ref": "main",
    "sha": "12046512a7427441fb44c932b3392f8731f9ea5c"
  },
  "head": {
    "repo": "yard-fork",
    "ref": "specials",
    "sha": "1698ef71212d69ff644b34721da935aeac23dfa2"
  }
}

$ curl -sS --fail $API/pulls/9
curl: (22) The requested URL returned error: 404

$ curl -sS --fail-with-body $API/pulls/9
curl: (22) The requested URL returned error: 404
{
  "message": "no such proposal",
  "number": 9
}

$ curl -sS -o /dev/null -w '%{http_code}\n' $API/pulls/9
404

$ curl -sS -i $API/pulls/7/status | sed -n '1,5p'
HTTP/1.0 200 OK
Server: yard-api/1 
Date: Tue, 20 Oct 2026 07:24:34 GMT
Content-Type: application/json
Content-Length: 345
```

Four ways to ask, and four different things to get back.

`--fail` makes curl exit non-zero on an HTTP error instead of printing the body and exiting 0. The status it exits with is 22, and the body is thrown away — useful in a script that only cares whether the request worked, and infuriating when you are trying to find out why it did not.

`--fail-with-body` is the same refusal with the body kept: the error line goes to standard error as before, and the server's own explanation follows on standard output. A service that explains its refusals in the body, as most do, is worth reading.

`-w` writes out a variable of your choosing after the transfer; `%{http_code}` with the body sent to `/dev/null` is how a script asks for nothing but the status.

`-i` prints the response headers before the body. The `Content-Type` is how you know it is JSON; `Content-Length` is the size of the body in bytes; `Server` is whatever the program calls itself.

## Asking the repository about the service's answer

```console runnable
$ HEAD_SHA=$(curl -sS $API/pulls/7 | jq -r .head.sha); echo $HEAD_SHA
1698ef71212d69ff644b34721da935aeac23dfa2

$ git -C work cat-file -t $HEAD_SHA
commit

$ git -C work log --format="%h  %an  %ad  %s" --date=short -1 $HEAD_SHA
1698ef7  Night Baker  2026-09-24  Add the Tuesday loaf

$ git -C work merge-base --is-ancestor $HEAD_SHA main; echo "already in main: $?"
already in main: 1

$ git -C work rev-list --count main..$HEAD_SHA
2

$ git ls-remote /srv/git/api/yard-fork.git refs/heads/specials
4e396e476b73ecb6aa7fe90fb36fad7ceac98347	refs/heads/specials

$ test "$(git ls-remote /srv/git/api/yard-fork.git refs/heads/specials | cut -f1)" = "$HEAD_SHA" && echo "the fork is at the commit the service names" || echo "the fork and the service disagree"
the fork and the service disagree
```

The service reported a sha. Everything after that is Git.

`git cat-file -t` answers with the object's type if it is in this repository, and fails if it is not: that is the existence check, and it is the first thing a script should do with a sha it was given. Then the commit can be read like any other, and `git merge-base --is-ancestor` answers whether it is already in `main` — exit 1 here, so it is not.

The last pair of commands is the interesting one. The fork's branch is at a different commit from the one the service names. Neither is wrong, exactly: the service last heard about the branch at some point in the past, and the fork has moved since. Everything below is about finding out what happened and catching the service up — but notice that the disagreement was discovered by asking both, not by trusting either.

## The reviews, and what they are about

```console runnable
$ curl -sS $API/pulls/7/reviews | jq -c '.[]'
{"id":1,"user":"day-baker","state":"approved","commit_id":"1698ef71212d69ff644b34721da935aeac23dfa2","submitted_at":"2026-09-24T09:00:00Z"}

$ curl -sS $API/pulls/7/reviews | jq -r --arg head "$HEAD_SHA" '.[] | select(.state == "approved") | if .commit_id == $head then "the approval is for the commit being proposed" else "the approval is for " + .commit_id[0:7] + ", which is not the head" end'
the approval is for the commit being proposed
```

A review is a row naming a person, a verdict, and a commit. That last field is the one that matters: an approval is not for a proposal, it is for the exact commit that was proposed when the approval was given. Right now that commit is the head, and the comparison says so.

## The check runs

```console runnable
$ curl -sS $API/pulls/7/status | jq .
{
  "sha": "1698ef71212d69ff644b34721da935aeac23dfa2",
  "state": "success",
  "check_runs": [
    {
      "name": "lint",
      "sha": "1698ef71212d69ff644b34721da935aeac23dfa2",
      "conclusion": "success"
    },
    {
      "name": "tests",
      "sha": "1698ef71212d69ff644b34721da935aeac23dfa2",
      "conclusion": "success"
    }
  ]
}

$ curl -sS $API/pulls/7/status | jq -r '.state + "  " + (.check_runs | length | tostring) + " runs for " + .sha[0:7]'
success  2 runs for 1698ef7
```

Checks are also recorded against a commit. The endpoint looks up the runs whose sha is the proposal's head, and reports `success` because both of them passed. It would report `pending` if there were none — which is exactly what happens to a proposal whose head has just moved, as this one is about to.

## Creating something with the API

```console runnable
$ curl -sS --fail -X POST -H 'Content-Type: application/json' -d "{\"user\":\"day-baker\",\"state\":\"commented\",\"commit_id\":\"$HEAD_SHA\"}" $API/pulls/7/reviews
{
  "id": 2,
  "user": "day-baker",
  "state": "commented",
  "commit_id": "1698ef71212d69ff644b34721da935aeac23dfa2"
}

$ curl -sS $API/pulls/7/reviews | jq -c '.[] | {id, user, state}'
{"id":1,"user":"day-baker","state":"approved"}
{"id":2,"user":"day-baker","state":"commented"}

$ curl -sS --fail-with-body -X POST -d '{"user":"day-baker"}' $API/pulls/7/reviews
curl: (22) The requested URL returned error: 422
{
  "message": "fields are missing",
  "fields": [
    "state",
    "commit_id"
  ]
}
```

`-X POST` with `-d` sends a body; `-H 'Content-Type: application/json'` tells the service what the body is. The service answers 201 with the record it created, including the id it chose, and the next GET shows it in place.

The last request leaves two fields out, and the service refuses with 422 and a body naming them. Without `--fail-with-body` that body would have been thrown away and the script would have known only that something was wrong. A real service also wants an authorization header on a request like this — a token, sent as a header, never in the URL where it would land in logs and shell history.

## The deliveries

```console runnable
$ ls deliveries
0001-pull-request.headers
0001-pull-request.json
0002-push-main.headers
0002-push-main.json
0003-push-specials.headers
0003-push-specials.json
0004-pull-request.headers
0004-pull-request.json

$ cat deliveries/0003-push-specials.headers
X-Yard-Delivery: 0003
X-Yard-Event: push
X-Hub-Signature-256: sha256=1fc27a1f0dbda59bacef6ce6dfb61201f8fd253a3cb8069316f8489dfc899971
Content-Type: application/json

$ cat deliveries/0003-push-specials.json
{
  "event": "push",
  "repository": "yard-fork",
  "sender": "night-baker",
  "ref": "refs/heads/specials",
  "before": "1698ef71212d69ff644b34721da935aeac23dfa2",
  "after": "4e396e476b73ecb6aa7fe90fb36fad7ceac98347",
  "forced": true,
  "commits": [
    { "sha": "4e396e476b73ecb6aa7fe90fb36fad7ceac98347", "message": "Add the Tuesday and Friday loaves" }
  ]
}

$ jq -r '.event + "  " + .repository + "  " + .ref + "  forced=" + (.forced | tostring)' deliveries/0003-push-specials.json
push  yard-fork  refs/heads/specials  forced=true
```

A webhook delivery is a POST the service makes to you. The payload is the body, and the headers carry the delivery id, the event name, and a signature over the body computed with a secret the two sides share.

These four are sitting in a folder because that is all a delivery is once it has arrived. The third one is a push event, and it says the fork's `specials` branch moved from one commit to another, with `forced` set.

## Verifying a delivery before believing it

```console runnable
$ SIG=$(sed -n 's/^X-Hub-Signature-256: //p' deliveries/0003-push-specials.headers); echo $SIG
sha256=1fc27a1f0dbda59bacef6ce6dfb61201f8fd253a3cb8069316f8489dfc899971

$ MINE=sha256=$(openssl dgst -sha256 -hmac "$(cat webhook-secret)" deliveries/0003-push-specials.json | sed 's/.*= //'); echo $MINE
sha256=1fc27a1f0dbda59bacef6ce6dfb61201f8fd253a3cb8069316f8489dfc899971

$ test "$SIG" = "$MINE" && echo "the payload is the one that was signed"
the payload is the one that was signed

$ for d in deliveries/*.json; do h=${d%.json}.headers; want=$(sed -n 's/^X-Hub-Signature-256: //p' $h); mine=sha256=$(openssl dgst -sha256 -hmac "$(cat webhook-secret)" $d | sed 's/.*= //'); if [ "$want" = "$mine" ]; then printf '%s  ok\n' $d; else printf '%s  BAD\n' $d; fi; done
deliveries/0001-pull-request.json  ok
deliveries/0002-push-main.json  ok
deliveries/0003-push-specials.json  ok
deliveries/0004-pull-request.json  BAD

$ diff deliveries/0001-pull-request.json deliveries/0004-pull-request.json
7c7
<     "number": 7,
---
>     "number": 9,
```

The signature is `sha256=` followed by an HMAC-SHA256 of the payload bytes, keyed with the shared secret. `openssl dgst -sha256 -hmac` computes exactly that, and the only work left is to cut the label off the front of openssl's output and compare.

Three of the four match. The fourth does not, and `diff` shows why: one field was changed after the delivery was signed. The signature is over the bytes, so any change at all — a different value, reformatted JSON, an extra space — makes it fail, which is the whole point. An unverified payload is a message from anybody who could reach your endpoint, and acting on one is how an automation gets told that a branch moved when it did not.

Two practical notes. The comparison should be of the raw bytes you received, not of the JSON after your program has parsed and re-serialized it. And a real receiver compares digests in a way that does not leak timing, with a function made for it; the shell comparison here is fine for reading a delivery by hand.

## What the push event says, and what Git says

```console runnable
$ jq -r '.before, .after, (.forced | tostring)' deliveries/0003-push-specials.json
1698ef71212d69ff644b34721da935aeac23dfa2
4e396e476b73ecb6aa7fe90fb36fad7ceac98347
true

$ BEFORE=$(jq -r .before deliveries/0003-push-specials.json); AFTER=$(jq -r .after deliveries/0003-push-specials.json); echo $BEFORE $AFTER
1698ef71212d69ff644b34721da935aeac23dfa2 4e396e476b73ecb6aa7fe90fb36fad7ceac98347

$ git -C work cat-file -t $AFTER
fatal: git cat-file: could not get object info

$ git -C work fetch fork '+refs/heads/specials:refs/review/7/head'
From /srv/git/api/yard-fork
 + 1698ef7...4e396e4 specials   -> refs/review/7/head  (forced update)
 * [new branch]      specials   -> fork/specials

$ git -C work cat-file -t $AFTER
commit

$ git -C work merge-base --is-ancestor $BEFORE $AFTER; echo "a fast-forward: $?"
a fast-forward: 1

$ git -C work log --format="%h  %s" main..$AFTER
4e396e4  Add the Tuesday and Friday loaves
5611aaf  Start the specials board

$ git -C work range-diff main $BEFORE $AFTER
1:  5611aaf = 1:  5611aaf Start the specials board
2:  1698ef7 < -:  ------- Add the Tuesday loaf
-:  ------- > 2:  4e396e4 Add the Tuesday and Friday loaves
```

The event names a `before` and an `after`. The `after` commit is not in the clone at all — `git cat-file -t` fails — because the service is telling us about a push to the fork that this clone has never fetched. One fetch with a forcing refspec later, the commit is here and can be examined.

Now the payload's claim can be checked instead of believed. `git merge-base --is-ancestor` exits 1: the old commit is not an ancestor of the new one, so this was not a fast-forward, it was a rewrite. The payload said `forced: true` and the payload was right — but the payload is the thing being checked, and a script that only reads the field cannot tell a true one from a false one. `git range-diff` then says what the rewrite did: the first commit survived unchanged, the second was replaced.

## Applying the event

```console runnable
$ jq --arg sha "$AFTER" '.repos.yard.pulls[0].head.sha = $sha' store.json > store.next && mv store.next store.json

$ curl -sS $API/pulls/7 | jq -c '.head'
{"repo":"yard-fork","ref":"specials","sha":"4e396e476b73ecb6aa7fe90fb36fad7ceac98347"}

$ curl -sS $API/pulls/7/status | jq -c '{sha: .sha[0:7], state, runs: (.check_runs | length)}'
{"sha":"4e396e4","state":"pending","runs":0}

$ curl -sS $API/pulls/7/reviews | jq -r --arg head "$AFTER" '.[] | select(.state == "approved") | if .commit_id == $head then "the approval is for the commit being proposed" else "the approval is for " + .commit_id[0:7] + ", which is not the head" end'
the approval is for 1698ef7, which is not the head
```

Updating the store is one `jq` and a `mv`, and the API answers differently immediately, because it reads the file on every request. What changed is worth stating plainly:

- the head is the new commit;
- the check runs, which were recorded against the old commit, do not cover the new one, so the status is `pending` with no runs at all;
- the approval, which was given for the old commit, is no longer for the commit being proposed.

None of that is a Git operation. It is the bookkeeping a service does when a webhook arrives, and the reason a hosting service can say a proposal is approved one minute and not the next without anybody changing their mind. The same arithmetic is what a protected branch rule consults before allowing a merge, which is where the next lesson goes; the check runs themselves belong to [[ci-fundamentals]].

## Stopping it

```console runnable
$ tail -4 api.log
127.0.0.1 - - [20/Oct/2026 07:24:34] "POST /api/repos/yard/pulls/7/reviews HTTP/1.1" 422 -
127.0.0.1 - - [20/Oct/2026 07:24:34] "GET /api/repos/yard/pulls/7 HTTP/1.1" 200 -
127.0.0.1 - - [20/Oct/2026 07:24:34] "GET /api/repos/yard/pulls/7/status HTTP/1.1" 200 -
127.0.0.1 - - [20/Oct/2026 07:24:34] "GET /api/repos/yard/pulls/7/reviews HTTP/1.1" 200 -

$ pkill -x python3

$ curl -sS --retry 2 --retry-delay 1 $API/pulls/7
curl: (7) Failed to connect to 127.0.0.1 port 8092 after 0 ms: Could not connect to server

$ ls -A
api.log
api.py
deliveries
store.json
webhook-secret
work
```

`pkill -x python3` matches the program name exactly, which is how to stop a background server without matching your own shell command. Afterwards the port answers nothing, and the lab folder holds what it started with plus the log.

## The whole loop

1. The service's database holds proposals, reviews and check runs; every one of them names a commit by sha.
2. `curl -sS` with `--fail`, `--fail-with-body` or `-w '%{http_code}'` gets a body, an explanation or a status; all of the failing forms exit 22.
3. A sha from the API is a string until the repository says otherwise: `git cat-file -t` for existence, `git merge-base --is-ancestor` for containment.
4. Webhook deliveries are payloads plus headers, signed with HMAC-SHA256 over the raw bytes; verify before acting, always.
5. A push event's `before`, `after` and `forced` can be confirmed with `git merge-base --is-ancestor` and read with `git range-diff`.
6. Applying a push event moves the head, and leaves approvals and check runs pointing at a commit that is no longer being proposed.

```quiz
id: api-fail-forms
question: "A request to a service answers 422 with a JSON body explaining what is missing. Which curl form shows you that body and still fails the script?"
options:
  - text: "curl --fail-with-body, which prints the body and exits 22"
    correct: true
  - "curl --fail, which prints the body and exits 22"
  - "curl -s, which prints the body and exits 0"
  - "curl -w '%{http_code}', which prints the body and the status and exits 22"
explain: "`--fail` throws the body away. `-s` alone keeps the body but reports success, so a script cannot tell. `--fail-with-body` is the one that does both."
```

```quiz
id: api-sha-authority
question: "An automation reads `head.sha` from a proposal and needs to know whether that commit is already in `main`. What should it do?"
options:
  - text: "Ask the repository: git cat-file -t to see whether the object is there at all, then git merge-base --is-ancestor against main"
    correct: true
  - "Compare the string with the sha the API reports for main"
  - "Trust the proposal's state field, which says merged once it is in main"
  - "Fetch the proposal and check whether git log prints the commit"
explain: "The service's records can be out of date, and a sha it reports may not even be in your clone yet. Existence and containment are questions only the repository can answer."
```

```quiz
id: api-signature-bytes
question: "You receive a webhook, parse the JSON, re-serialize it with your own formatter, and compute the HMAC over that. The signature never matches. Why?"
options:
  - text: "The signature is over the exact bytes that were sent, and re-serializing changes them"
    correct: true
  - "The signature covers the headers as well as the body"
  - "HMAC cannot be computed over JSON"
  - "The secret has to be sent with the request for the digest to match"
explain: "Spacing, key order and number formatting all change the bytes. Keep the raw body, verify that, and parse afterwards."
```

```quiz
id: api-stale-after-push
question: "A push event moves a proposal's head. The service applies it. What happens to the approval and the check runs that were recorded for the old commit?"
options:
  - text: "They stay in the database, still naming the old commit, so the new head has no approval and no checks"
    correct: true
  - "They move to the new commit, because they belong to the proposal"
  - "They are deleted, because the commit they named is gone"
  - "They apply to the new commit if the change was only a rebase"
explain: "Records name commits. The proposal's head moved; nothing else did. That is why a force-push resets a review and why checks run again."
```

```task
id: api-read-the-proposal
title: Read the service
goal: |
  The service is not running. Start it from `api.py` with `LAB_STORE=store.json` and `LAB_PORT=8093`, in the background with its output in `api.log`, and wait for it to answer rather than sleeping.

  Then write three files in the lab folder, each holding one line:

  - `head-sha.txt`: the head sha the API reports for proposal 7
  - `status.txt`: the one word the status endpoint reports as its `state` for that proposal
  - `missing.txt`: the HTTP status code the API answers for proposal 9
hints:
  - 'Environment assignments go in front of the command, and & puts it in the background.'
  - 'curl --retry-connrefused --retry 10 --retry-delay 1 keeps trying while the port is not open yet.'
  - 'curl -o /dev/null -w the http_code variable prints a status code and nothing else.'
setup: |
  API_DIR=/home/learner/lab/hosted-project-workflows/api-read
  API_SHAPE=queued
  @include shared/api-start.sh
checks:
  - name: The head sha is the one the store holds
    run: cd /home/learner/lab/hosted-project-workflows/api-read && test "$(cat head-sha.txt)" = "$(jq -r '.repos.yard.pulls[0].head.sha' store.json)" && echo same
    expect: |
      same
  - name: The checks for that commit are reported as successful
    run: cat /home/learner/lab/hosted-project-workflows/api-read/status.txt
    expect: |
      success
  - name: A proposal that does not exist answers 404
    run: cat /home/learner/lab/hosted-project-workflows/api-read/missing.txt
    expect: |
      404
solution: |
  cd ~/lab/hosted-project-workflows/api-read
  pkill -x python3 || true
  LAB_STORE=store.json LAB_PORT=8093 python3 api.py > api.log 2>&1 &
  API=http://127.0.0.1:8093/api/repos/yard
  curl -sS --retry 10 --retry-connrefused --retry-delay 1 -o /dev/null -w '%{http_code}\n' $API/pulls
  curl -sS --fail $API/pulls/7 | jq -r .head.sha > head-sha.txt
  curl -sS --fail $API/pulls/7/status | jq -r .state > status.txt
  curl -sS -o /dev/null -w '%{http_code}\n' $API/pulls/9 > missing.txt
  cat head-sha.txt status.txt missing.txt
```

```task
id: api-verify-the-deliveries
title: Verify four deliveries
goal: |
  The `deliveries` folder holds four webhook deliveries, each a `.json` payload and a `.headers` file. One of them was changed after it was signed.

  Write `signatures.txt` in the lab folder: one line per delivery, in file-name order, holding the payload's file name (without the folder) and then `ok` or `bad`, separated by a single space.

  Write `tampered.txt` holding the delivery id of the one that does not verify, as the `X-Yard-Delivery` header gives it.
hints:
  - 'The secret is in webhook-secret, and openssl dgst -sha256 -hmac takes the key as its argument.'
  - 'The header value has sha256= in front of the digest, and openssl prints a label in front of its own.'
  - 'A for loop over deliveries/*.json gives you both names, since the headers file differs only in its extension.'
setup: |
  API_DIR=/home/learner/lab/hosted-project-workflows/api-verify
  API_SHAPE=queued
  @include shared/api-start.sh
checks:
  - name: Three deliveries verify and one does not
    run: cat /home/learner/lab/hosted-project-workflows/api-verify/signatures.txt
    expect: |
      0001-pull-request.json ok
      0002-push-main.json ok
      0003-push-specials.json ok
      0004-pull-request.json bad
  - name: The tampered delivery is named by its id
    run: cat /home/learner/lab/hosted-project-workflows/api-verify/tampered.txt
    expect: |
      0004
solution: |
  cd ~/lab/hosted-project-workflows/api-verify
  SECRET=$(cat webhook-secret)
  rm -f signatures.txt
  for d in deliveries/*.json; do
    want=$(sed -n 's/^X-Hub-Signature-256: //p' ${d%.json}.headers)
    mine=sha256=$(openssl dgst -sha256 -hmac "$SECRET" $d | sed 's/.*= //')
    if [ "$want" = "$mine" ]; then verdict=ok; else verdict=bad; fi
    printf '%s %s\n' "$(basename $d)" "$verdict" >> signatures.txt
  done
  cat signatures.txt
  sed -n 's/^X-Yard-Delivery: //p' deliveries/0004-pull-request.headers > tampered.txt
  cat tampered.txt
```

```task
id: api-apply-the-push-event
title: Apply a push event
goal: |
  Delivery `0003-push-specials` says the fork's `specials` branch moved. The service has not caught up: `store.json` still names the old commit.

  Fetch the commit the event names into `refs/review/7/head` in `work`, decide from the repository whether the push was a rewrite or a fast-forward, and write that word — `rewrite` or `fast-forward` — into `rewrite.txt`.

  Then bring the store up to date, by setting the proposal's head sha to the event's `after`.
hints:
  - 'A ref that has to follow a rewritten branch needs a forcing refspec.'
  - 'git merge-base --is-ancestor before after answers with its exit status: 0 for a fast-forward.'
  - 'jq --arg brings the sha in, and writing to a new file then moving it keeps the store intact if jq fails.'
setup: |
  API_DIR=/home/learner/lab/hosted-project-workflows/api-apply
  API_SHAPE=queued
  @include shared/api-start.sh
checks:
  - name: The commit the event names is in the clone, on the review ref
    run: cd /home/learner/lab/hosted-project-workflows/api-apply && A=$(jq -r .after deliveries/0003-push-specials.json) && git -C work cat-file -t "$A" && test "$(git -C work rev-parse refs/review/7/head)" = "$A" && echo the ref followed it
    expect: |
      commit
      the ref followed it
  - name: The push is recorded as a rewrite
    run: cat /home/learner/lab/hosted-project-workflows/api-apply/rewrite.txt
    expect: |
      rewrite
  - name: The store names the commit the event ended at
    run: cd /home/learner/lab/hosted-project-workflows/api-apply && test "$(jq -r '.repos.yard.pulls[0].head.sha' store.json)" = "$(jq -r .after deliveries/0003-push-specials.json)" && echo caught up
    expect: |
      caught up
solution: |
  cd ~/lab/hosted-project-workflows/api-apply
  BEFORE=$(jq -r .before deliveries/0003-push-specials.json)
  AFTER=$(jq -r .after deliveries/0003-push-specials.json)
  git -C work fetch fork '+refs/heads/specials:refs/review/7/head'
  git -C work merge-base --is-ancestor $BEFORE $AFTER
  echo rewrite > rewrite.txt
  jq --arg sha "$AFTER" '.repos.yard.pulls[0].head.sha = $sha' store.json > store.next
  mv store.next store.json
  jq -c '.repos.yard.pulls[0].head' store.json
```

```task
id: api-record-the-approval
title: Approve the commit that is actually proposed
goal: |
  This store has already caught up with the reroll: the proposal's head is the second version of the branch, while the one recorded approval is for the first.

  Start the service with `LAB_PORT=8094`, and use the API to add an approval from `day-baker` for the commit that is being proposed now. Post it; do not edit the store by hand.

  Also write `stale.txt`, holding the commit id of the approval that is no longer for the head.
hints:
  - 'The POST takes a JSON body with user, state and commit_id, and the state for an approval is approved.'
  - 'Shell quoting is easier if you read the head sha into a variable first.'
  - 'The service writes the store itself, so the file changes when the POST succeeds.'
setup: |
  API_DIR=/home/learner/lab/hosted-project-workflows/api-record
  API_SHAPE=applied
  @include shared/api-start.sh
checks:
  - name: One approval names the commit being proposed
    run: cd /home/learner/lab/hosted-project-workflows/api-record && jq -r '.repos.yard.pulls[0] as $p | [$p.reviews[] | select(.state == "approved" and .commit_id == $p.head.sha)] | length' store.json
    expect: |
      1
  - name: The service recorded it, with the next id, for day-baker
    run: cd /home/learner/lab/hosted-project-workflows/api-record && jq -c '.repos.yard.pulls[0].reviews[1] | {id, user, state}' store.json
    expect: |
      {"id":2,"user":"day-baker","state":"approved"}
  - name: The approval that went stale is written down
    run: cd /home/learner/lab/hosted-project-workflows/api-record && test "$(cat stale.txt)" = "$(jq -r '.repos.yard.pulls[0].reviews[0].commit_id' store.json)" && echo same
    expect: |
      same
solution: |
  cd ~/lab/hosted-project-workflows/api-record
  pkill -x python3 || true
  LAB_STORE=store.json LAB_PORT=8094 python3 api.py > api.log 2>&1 &
  API=http://127.0.0.1:8094/api/repos/yard
  curl -sS --retry 10 --retry-connrefused --retry-delay 1 -o /dev/null -w '%{http_code}\n' $API/pulls
  H=$(curl -sS --fail $API/pulls/7 | jq -r .head.sha)
  curl -sS --fail-with-body -X POST -H 'Content-Type: application/json' -d "{\"user\":\"day-baker\",\"state\":\"approved\",\"commit_id\":\"$H\"}" $API/pulls/7/reviews
  curl -sS $API/pulls/7/reviews | jq -c '.[] | {id, user, state, commit_id}'
  jq -r '.repos.yard.pulls[0].reviews[0].commit_id' store.json > stale.txt
  cat stale.txt
```
