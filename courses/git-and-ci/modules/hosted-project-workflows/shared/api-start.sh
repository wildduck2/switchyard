# A hosting service's REST API and its webhook deliveries, as files on this machine.
# API_DIR is the learner's working folder. It holds api.py (the service, a short Python program),
# store.json (everything the service knows), deliveries/ (the webhook POSTs the service would have
# sent, each a payload and a headers file), webhook-secret (the shared secret the signatures are
# made with) and work (a clone of the project with a second remote pointing at the contributor's
# fork). The repositories are under /srv/git/<the last part of API_DIR>.
# API_SHAPE decides whether the service has caught up with the fork:
#   queued   the store still names the first version of the proposal, the fork already holds the
#            second, and the push delivery that says so has not been applied yet
#   applied  the store names the second version, so the recorded approval and the recorded checks
#            both point at a commit that is no longer being proposed
# The commits have fixed dates and identities, so their hashes are the same for everybody. The
# service is not started here: the lesson and the solutions start it, so that stopping it is part of
# the exercise. An existing working folder is left alone.
set -eu
: "${API_DIR:=/home/learner/lab/hosted-project-workflows/api}"
: "${API_SHAPE:=queued}"
SRV="/srv/git/$(basename "$API_DIR")"
if [ -d "$API_DIR" ]; then
  exit 0
fi

pkill -x python3 || true

sudo mkdir -p /srv/git
sudo rm -rf "$SRV"
sudo mkdir -p "$SRV"
sudo chown learner:learner "$SRV"
git init -q --bare -b main "$SRV/yard.git"

mkdir -p "$API_DIR"
cd "$API_DIR"
git init -q -b main seed
cd "$API_DIR/seed"

day() {
  GIT_AUTHOR_NAME='Day Baker' GIT_AUTHOR_EMAIL=day@yard.example \
    GIT_COMMITTER_NAME='Day Baker' GIT_COMMITTER_EMAIL=day@yard.example \
    GIT_AUTHOR_DATE="$1T07:00:00+00:00" GIT_COMMITTER_DATE="$1T07:00:00+00:00" \
    git commit -q -a -m "$2"
}

printf 'The yard opens at five.\n' > yard.md
git add yard.md
day 2026-09-20 'Start the yard book'

printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
day 2026-09-21 'Add the oven list'

printf 'The yard opens at five.\nThe gate is locked at nine.\n' > yard.md
day 2026-09-22 'Note the gate hour'

git push -q "$SRV/yard.git" main
MAIN=$(git rev-parse main)
cd "$API_DIR"
rm -rf seed

git clone -q --bare "$SRV/yard.git" "$SRV/yard-fork.git"
git clone -q "$SRV/yard-fork.git" contributor
cd "$API_DIR/contributor"

night() {
  GIT_AUTHOR_NAME='Night Baker' GIT_AUTHOR_EMAIL=night@yard.example \
    GIT_COMMITTER_NAME='Night Baker' GIT_COMMITTER_EMAIL=night@yard.example \
    GIT_AUTHOR_DATE="$1T07:00:00+00:00" GIT_COMMITTER_DATE="$1T07:00:00+00:00" \
    git commit -q -a -m "$2"
}

git switch -q -c specials
printf 'Monday: rye\n' > specials.md
git add specials.md
night 2026-09-23 'Start the specials board'
C1=$(git rev-parse specials)

printf 'Monday: rye\nTuesday: olive\n' > specials.md
night 2026-09-24 'Add the Tuesday loaf'
V1=$(git rev-parse specials)
git push -q origin specials

# the reroll: the same change plus a Friday loaf, replacing the tip rather than adding to it
printf 'Monday: rye\nTuesday: olive\nFriday: seeded\n' > specials.md
GIT_AUTHOR_NAME='Night Baker' GIT_AUTHOR_EMAIL=night@yard.example \
  GIT_COMMITTER_NAME='Night Baker' GIT_COMMITTER_EMAIL=night@yard.example \
  GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
  git commit -q -a --amend -m 'Add the Tuesday and Friday loaves'
V2=$(git rev-parse specials)
git push -q --force origin specials

cd "$API_DIR"
rm -rf contributor

git clone -q "$SRV/yard.git" work
cd "$API_DIR/work"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
git remote add fork "$SRV/yard-fork.git"
if [ "$API_SHAPE" = applied ]; then
  HEAD_SHA=$V2
  git fetch -q fork "+refs/heads/specials:refs/review/7/head"
else
  HEAD_SHA=$V1
  # the maintainer read the first version before the contributor replaced it, which is why that
  # commit is in this clone and the second one is not
  git fetch -q fork "+$V1:refs/review/7/head"
fi
cd "$API_DIR"

printf '%s\n' \
  '{' \
  '  "repos": {' \
  '    "yard": {' \
  '      "pulls": [' \
  '        {' \
  '          "number": 7,' \
  '          "title": "A specials board",' \
  '          "state": "open",' \
  '          "user": "night-baker",' \
  "          \"base\": { \"ref\": \"main\", \"sha\": \"$MAIN\" }," \
  "          \"head\": { \"repo\": \"yard-fork\", \"ref\": \"specials\", \"sha\": \"$HEAD_SHA\" }," \
  '          "commits": [' \
  "            { \"sha\": \"$C1\", \"message\": \"Start the specials board\" }," \
  "            { \"sha\": \"$V1\", \"message\": \"Add the Tuesday loaf\" }" \
  '          ],' \
  '          "reviews": [' \
  '            {' \
  '              "id": 1,' \
  '              "user": "day-baker",' \
  '              "state": "approved",' \
  "              \"commit_id\": \"$V1\"," \
  '              "submitted_at": "2026-09-24T09:00:00Z"' \
  '            }' \
  '          ],' \
  '          "checks": [' \
  "            { \"name\": \"lint\", \"sha\": \"$V1\", \"conclusion\": \"success\" }," \
  "            { \"name\": \"tests\", \"sha\": \"$V1\", \"conclusion\": \"success\" }" \
  '          ]' \
  '        }' \
  '      ]' \
  '    }' \
  '  }' \
  '}' \
  > "$API_DIR/store.json"

cat > "$API_DIR/api.py" <<'PY'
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
import os
import re
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

STORE = os.environ.get("LAB_STORE", "store.json")
PORT = int(os.environ.get("LAB_PORT", "8092"))

ROUTES = (
    ("pulls", re.compile(r"^/api/repos/([^/]+)/pulls$")),
    ("pull", re.compile(r"^/api/repos/([^/]+)/pulls/(\d+)$")),
    ("commits", re.compile(r"^/api/repos/([^/]+)/pulls/(\d+)/commits$")),
    ("reviews", re.compile(r"^/api/repos/([^/]+)/pulls/(\d+)/reviews$")),
    ("status", re.compile(r"^/api/repos/([^/]+)/pulls/(\d+)/status$")),
)
NESTED = ("commits", "reviews", "checks")


def load():
    with open(STORE) as f:
        return json.load(f)


def save(data):
    nxt = STORE + ".next"
    with open(nxt, "w") as f:
        json.dump(data, f, indent=2)
        f.write("\n")
    os.replace(nxt, STORE)


def pulls_of(data, repo):
    return data.get("repos", {}).get(repo, {}).get("pulls")


def find(data, repo, number):
    for pull in pulls_of(data, repo) or ():
        if pull["number"] == int(number):
            return pull
    return None


class Handler(BaseHTTPRequestHandler):
    server_version = "yard-api/1"
    sys_version = ""

    def reply(self, code, payload):
        body = (json.dumps(payload, indent=2) + "\n").encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def route(self):
        for name, pattern in ROUTES:
            found = pattern.match(self.path)
            if found:
                return name, found.groups()
        return None, ()

    def do_GET(self):
        name, parts = self.route()
        if name is None:
            return self.reply(404, {"message": "no such endpoint", "path": self.path})
        data = load()
        if name == "pulls":
            pulls = pulls_of(data, parts[0])
            if pulls is None:
                return self.reply(404, {"message": "no such repository", "repo": parts[0]})
            return self.reply(200, [
                {k: v for k, v in pull.items() if k not in NESTED} for pull in pulls
            ])
        pull = find(data, parts[0], parts[1])
        if pull is None:
            return self.reply(404, {"message": "no such proposal", "number": int(parts[1])})
        if name == "pull":
            return self.reply(200, {k: v for k, v in pull.items() if k not in NESTED})
        if name == "commits":
            return self.reply(200, pull["commits"])
        if name == "reviews":
            return self.reply(200, pull["reviews"])
        sha = pull["head"]["sha"]
        runs = [run for run in pull["checks"] if run["sha"] == sha]
        if not runs:
            state = "pending"
        elif all(run["conclusion"] == "success" for run in runs):
            state = "success"
        else:
            state = "failure"
        return self.reply(200, {"sha": sha, "state": state, "check_runs": runs})

    def do_POST(self):
        name, parts = self.route()
        if name != "reviews":
            return self.reply(404, {"message": "no such endpoint", "path": self.path})
        length = int(self.headers.get("Content-Length") or 0)
        try:
            sent = json.loads(self.rfile.read(length) or b"{}")
        except ValueError:
            return self.reply(400, {"message": "the body is not JSON"})
        missing = [k for k in ("user", "state", "commit_id") if k not in sent]
        if missing:
            return self.reply(422, {"message": "fields are missing", "fields": missing})
        data = load()
        pull = find(data, parts[0], parts[1])
        if pull is None:
            return self.reply(404, {"message": "no such proposal", "number": int(parts[1])})
        review = {
            "id": max([r["id"] for r in pull["reviews"]] or [0]) + 1,
            "user": sent["user"],
            "state": sent["state"],
            "commit_id": sent["commit_id"],
        }
        pull["reviews"].append(review)
        save(data)
        return self.reply(201, review)


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
PY

printf 'labsecret\n' > "$API_DIR/webhook-secret"
SECRET=$(cat "$API_DIR/webhook-secret")
mkdir -p "$API_DIR/deliveries"
cd "$API_DIR/deliveries"

printf '%s\n' \
  '{' \
  '  "event": "pull_request",' \
  '  "action": "opened",' \
  '  "repository": "yard",' \
  '  "sender": "night-baker",' \
  '  "pull_request": {' \
  '    "number": 7,' \
  '    "title": "A specials board",' \
  "    \"head\": { \"ref\": \"specials\", \"sha\": \"$V1\" }," \
  "    \"base\": { \"ref\": \"main\", \"sha\": \"$MAIN\" }" \
  '  }' \
  '}' \
  > 0001-pull-request.json

printf '%s\n' \
  '{' \
  '  "event": "push",' \
  '  "repository": "yard",' \
  '  "sender": "day-baker",' \
  '  "ref": "refs/heads/main",' \
  "  \"before\": \"$MAIN\"," \
  "  \"after\": \"$MAIN\"," \
  '  "forced": false,' \
  '  "commits": []' \
  '}' \
  > 0002-push-main.json

printf '%s\n' \
  '{' \
  '  "event": "push",' \
  '  "repository": "yard-fork",' \
  '  "sender": "night-baker",' \
  '  "ref": "refs/heads/specials",' \
  "  \"before\": \"$V1\"," \
  "  \"after\": \"$V2\"," \
  '  "forced": true,' \
  '  "commits": [' \
  "    { \"sha\": \"$V2\", \"message\": \"Add the Tuesday and Friday loaves\" }" \
  '  ]' \
  '}' \
  > 0003-push-specials.json

for payload in 0001-pull-request.json 0002-push-main.json 0003-push-specials.json; do
  id=${payload%%-*}
  event=$(sed -n 's/.*"event": "\([a-z_]*\)".*/\1/p' "$payload" | head -1)
  sig=$(openssl dgst -sha256 -hmac "$SECRET" -hex "$payload" | sed 's/.*= //')
  printf 'X-Yard-Delivery: %s\nX-Yard-Event: %s\nX-Hub-Signature-256: sha256=%s\nContent-Type: application/json\n' \
    "$id" "$event" "$sig" > "${payload%.json}.headers"
done

# a fourth delivery: the first one with the proposal's number changed after it was signed
sed 's/"number": 7,/"number": 9,/' 0001-pull-request.json > 0004-pull-request.json
sed 's/^X-Yard-Delivery: 0001/X-Yard-Delivery: 0004/' 0001-pull-request.headers > 0004-pull-request.headers
