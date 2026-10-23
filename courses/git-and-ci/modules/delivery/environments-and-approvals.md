---
id: environments-and-approvals
title: "Environments and approvals"
summary: "The same bytes, in two places, under different rules. This lesson promotes one digest through a staging environment and a production environment, where production additionally requires a token the run was handed from outside the repository, an approval file named after the digest, and a staging record proving the digest has already run somewhere. It ends by rebuilding the same version, watching the approval stop applying, and running the whole promotion from a workflow with `act --secret-file`."
minutes: 120
objectives:
  - "Read a two-environment estate: the same digest answering on two ports, and the ledger that says how it got there"
  - "Write an approval that names a digest rather than a version, and say why that distinction is the whole of the idea"
  - "Hand a run a secret from outside the repository, and watch the runner mask it in the log"
  - "Refuse a promotion that was given no token, the wrong token, no approval, or no staging history"
  - "Enforce the order of the environments, so production is downstream of staging rather than beside it"
  - "Rebuild the same version, and watch the old approval stop applying because the bytes changed"
  - "Run a promotion workflow with `act --secret-file`, and know what `environment:` does here and on a hosted runner"
  - "Keep the secret out of the repository, and know what `.gitignore` can and cannot protect"
sources:
  - title: "GitHub Actions: using environments for deployment"
    url: https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments
  - title: "GitHub Actions: using secrets in GitHub Actions"
    url: https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/use-secrets
  - title: "act: command line reference"
    url: https://nektosact.com/usage/index.html
resources:
  - title: "GitHub Actions: reviewing deployments"
    url: https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/review-deployments
    kind: docs
    note: "What a required reviewer actually does to a run, on a service that has them."
  - title: "Docker: pulling by digest"
    url: https://docs.docker.com/reference/cli/docker/image/pull/#pull-an-image-by-digest-immutable-identifier
    kind: reference
    note: "The `repository@sha256:...` form every environment in this lesson is started from."
  - title: "Google SRE Book: release engineering"
    url: https://sre.google/sre-book/release-engineering/
    kind: docs
    note: "Hermetic builds, promotion between environments, and why the artifact must not be rebuilt on the way."
---

The previous lesson moved one digest into a running service and did it three ways. It did so with no permission from anybody and no record of who asked for it, which is fine for a lesson about traffic and useless as a description of how software reaches production.

An environment is two things at once. It is a place — a set of machines, a database, a hostname — and it is a set of rules about what may arrive there. The place is boring: this lesson's two environments are two containers on two ports. The rules are the lesson: a token the run must be given rather than hold, an approval that names the exact bytes, and an order between the environments that production refuses to break.

The thing worth keeping in mind throughout is that **nothing is rebuilt between environments**. The same digest that answered in staging is the digest that answers in production, byte for byte. Everything in this lesson exists to make that sentence true and to make it checkable afterwards.

## What is already running

The fixture leaves two environments serving, both on version 1.0.0.

```console runnable
$ sh tools/front.sh
stage app 1.0.0 d2e240eeaa45  sha256:2686a874cfbcd16ec8b02f95f4b4957c1fcd48fdfd2c888f3770fa321996e7ea
prod  app 1.0.0 d2e240eeaa45  sha256:2686a874cfbcd16ec8b02f95f4b4957c1fcd48fdfd2c888f3770fa321996e7ea

$ cat state/promotions.txt
stage 1.0.0 sha256:2686a874cfbcd16ec8b02f95f4b4957c1fcd48fdfd2c888f3770fa321996e7ea d2e240eeaa455ecc695399f17f7a4f873e79a415
prod 1.0.0 sha256:2686a874cfbcd16ec8b02f95f4b4957c1fcd48fdfd2c888f3770fa321996e7ea d2e240eeaa455ecc695399f17f7a4f873e79a415

$ cat state/releases.txt
1.0.0 sha256:2686a874cfbcd16ec8b02f95f4b4957c1fcd48fdfd2c888f3770fa321996e7ea d2e240eeaa455ecc695399f17f7a4f873e79a415

$ docker ps --format "{{.Names}} {{.Ports}}" --filter network=estate
env-prod 127.0.0.1:8082->80/tcp
env-stage 127.0.0.1:8081->80/tcp
reg 127.0.0.1:5000->5000/tcp
```

`front.sh` asks each environment's front door for its page and then asks Docker what that container was started from. Both answer `app 1.0.0 d2e240eeaa45` — the version baked in at build time and the first twelve characters of the commit it was built from — and both report the same digest, `sha256:2686a874cfbc…`. That is the point restated as output: staging and production are not two builds of 1.0.0, they are one build of 1.0.0 in two places.

The file `state/promotions.txt` is the promotion ledger. Each line is one environment receiving one version at one digest from one commit, appended at the moment the environment came up, and never edited afterwards. Two lines, in the order they happened: staging first, production second. The other ledger, `state/releases.txt`, is the one the previous lesson built — one line per published artifact, which at this point is a single line because only 1.0.0 has ever been built.

The last command shows the parts: a registry on `127.0.0.1:5000`, staging on `8081`, production on `8082`, all three on a network named `estate`. The two environments are published only on the loopback address, which is why `curl 127.0.0.1:8081` works from this machine and nothing outside it can reach them at all.

## An approval names bytes

Here is the approval that let 1.0.0 into production.

```console runnable
$ /bin/ls approvals
sha256:2686a874cfbcd16ec8b02f95f4b4957c1fcd48fdfd2c888f3770fa321996e7ea.prod

$ cat approvals/*.prod
digest sha256:2686a874cfbcd16ec8b02f95f4b4957c1fcd48fdfd2c888f3770fa321996e7ea
version 1.0.0
commit d2e240eeaa455ecc695399f17f7a4f873e79a415
environment prod
approved-by day@yard.example
```

The file name is the digest. The body repeats it, then records which version that digest was published as, which commit it was built from, which environment the approval is for, and who gave it. There is nothing clever in the format — it is five lines of text that a shell script can read — and the entire design decision is in the first word of the file name.

Think about what the alternative looks like. An approval that says `1.1.0 is approved for production` sounds like the same thing and is not, because `1.1.0` is a name someone chose and can choose again. A tag can be moved; a version string can be re-published from a different commit; a rebuild of the same source can produce different bytes for a dozen boring reasons. An approval that names a version is an approval of whatever that name points at when the deploy happens, which is to say it is an approval of something nobody has seen. An approval that names a digest is an approval of a specific set of bytes, and if those bytes change the approval simply stops matching. Later in this lesson you will watch exactly that happen.

One honest detail about the lab: `git status` in this repository reports `?? approvals/`, because the approvals are files on disk that nothing commits. On a real system they live wherever your audit trail lives — an artifact store, a protected branch, the deployment service's own database. What matters is not where they live but that the deploy reads them and refuses without them.

## The two tools

`approve.sh` is twenty-five lines.

```console runnable
$ cat tools/approve.sh
#!/bin/sh
# approve.sh — one approval, naming one digest, for one environment
set -e
v=${1:?approve.sh needs a version}
env=${2:?approve.sh needs an environment}
who=${APPROVER:-day@yard.example}
[ -f "state/digest-$v.txt" ] || {
	echo "approve: nothing has been built for $v; there is no digest to approve" >&2
	exit 1
}
d=$(cat "state/digest-$v.txt")
grep -q "^$v $d " state/releases.txt || {
	echo "approve: $d is not in the release ledger" >&2
	exit 1
}
c=$(grep "^$v $d " state/releases.txt | tail -n 1 | cut -d" " -f3)
mkdir -p approvals
{
	printf 'digest %s\n' "$d"
	printf 'version %s\n' "$v"
	printf 'commit %s\n' "$c"
	printf 'environment %s\n' "$env"
	printf 'approved-by %s\n' "$who"
} > "approvals/$d.$env"
printf 'approved %s for %s by %s\n' "$d" "$env" "$who"
```

It takes a version and an environment, not a digest, which may look like it contradicts everything above. It does not: the first thing it does is resolve the version to a digest by reading `state/digest-$v.txt`, the file the build wrote. A human approves "the 1.1.0 we built", and the tool immediately turns that into bytes and writes the bytes down. If nothing has been built for that version there is no digest file and the tool says so rather than inventing one. The second check looks the digest up in the release ledger, so an approval can only ever name something that was actually published, and the commit written into the approval is read from that same ledger line rather than from the current checkout — the approval records where the bytes came from, not where you happen to be standing.

`promote.sh` is sixty-two lines and is the gate.

```console runnable
$ cat tools/promote.sh
#!/bin/sh
# promote.sh — the same digest into one environment, if this environment will have it
set -e
env=${1:?promote.sh needs an environment}
v=${2:?promote.sh needs a version}
: "${REGISTRY:=127.0.0.1:5000}"
case $env in
stage) port=8081 ;;
prod) port=8082 ;;
*)
	echo "promote: there is no environment called $env" >&2
	exit 1
	;;
esac
[ -f "state/digest-$v.txt" ] || {
	echo "promote: nothing has been built for $v; there is no digest to promote" >&2
	exit 1
}
d=$(cat "state/digest-$v.txt")

# the environment's secret: given to the run, never stored in the repository
[ -n "${DEPLOY_TOKEN:-}" ] || {
	echo "promote: this run was given no deploy token for $env" >&2
	exit 1
}
[ "$DEPLOY_TOKEN" = "$(cat "state/tokens/$env")" ] || {
	echo "promote: the deploy token this run was given is not $env's" >&2
	exit 1
}

if [ "$env" = prod ]; then
	[ -f "approvals/$d.prod" ] || {
		echo "promote: nobody has approved $d for prod" >&2
		exit 1
	}
	grep -q "^digest $d$" "approvals/$d.prod" || {
		echo "promote: the approval does not name $d" >&2
		exit 1
	}
	grep -q "^stage $v $d " state/promotions.txt 2> /dev/null || {
		echo "promote: $d has never been in stage; production is downstream of staging" >&2
		exit 1
	}
	printf 'approval %s\n' "$(sed -n 's/^approved-by //p' "approvals/$d.prod")"
fi

docker rm -f "env-$env" > /dev/null 2>&1 || true
docker run -d --name "env-$env" --network estate -p "127.0.0.1:$port:80" \
	"$REGISTRY/app@$d" > /dev/null
i=0
while [ "$i" -lt 50 ]; do
	curl -fsS -m 2 "http://127.0.0.1:$port/health" > /dev/null 2>&1 && break
	i=$((i + 1))
	sleep 0.2
done
[ "$i" -lt 50 ] || {
	echo "promote: env-$env never answered on $port" >&2
	exit 1
}
c=$(grep "^$v $d " state/releases.txt | tail -n 1 | cut -d" " -f3)
printf '%s %s %s %s\n' "$env" "$v" "$d" "$c" >> state/promotions.txt
printf 'promoted %s to %s: %s\n' "$v" "$env" "$(curl -s "http://127.0.0.1:$port/")"
```

Read it as a sequence of refusals with a deployment at the end. The environment name is resolved to a port first, and an unknown name is refused before anything else happens — a typo should never be a deployment. Then the version must have a digest file. Then the token:

- `DEPLOY_TOKEN` must be set at all. The run is given the token; the repository does not contain it. A run that was not given one cannot deploy, which is what makes the environment a boundary rather than a label.
- The token must be the one that belongs to this environment. The staging token does not open production. The comparison is against a file the environment's own side holds, and notice what is not printed in either failure path: the value. The refusal says whose token it is not, never what was sent.

For production there are three more conditions, and the order matters. An approval file for this digest must exist; it must name this digest in its own body, so a renamed file is not an approval; and the digest must already appear in the ledger as having been promoted to staging. That last one is the environments having an order instead of merely existing: production is downstream of staging, and the proof is a line in a file written by an earlier, successful promotion.

Only after all of that does anything run. The container is recreated from `$REGISTRY/app@$d` — a digest, never a tag — the health page is polled until it answers, and only then is the ledger appended to and the front page printed. An environment that never came up produces no ledger line, which keeps the ledger a record of what happened rather than of what was attempted.

## A new version

Build one.

```console runnable
$ printf "%s\n" "" "Staging and production run the same bytes." >> README.md; git commit -q -am "docs: say that both environments run the same bytes"; sh tools/build.sh 1.1.0 HEAD
built 1.1.0 sha256:4cb604620030c6af82261612be11a78cd74e3098bf79b850426fadd349d7cecb
```

A commit to the README, then a build of 1.1.0 from `HEAD`, which publishes `sha256:4cb604620030…`. That is a new artifact in the registry and in the release ledger, and it is approved by nobody and running nowhere.

## Four refusals

Try to deploy it carelessly, four ways.

```console runnable
$ sh tools/promote.sh stage 1.1.0; echo "notoken exit status $?"
promote: this run was given no deploy token for stage
notoken exit status 1

$ DEPLOY_TOKEN=labtoken-prod sh tools/promote.sh stage 1.1.0; echo "wrongtoken exit status $?"
promote: the deploy token this run was given is not stage's
wrongtoken exit status 1

$ DEPLOY_TOKEN=labtoken-prod sh tools/promote.sh prod 1.1.0; echo "noapproval exit status $?"
promote: nobody has approved sha256:4cb604620030c6af82261612be11a78cd74e3098bf79b850426fadd349d7cecb for prod
noapproval exit status 1

$ sh tools/promote.sh nowhere 1.1.0; echo "noenv exit status $?"
promote: there is no environment called nowhere
noenv exit status 1

$ sh tools/approve.sh 9.9.9 prod; echo "nobuild exit status $?"
approve: nothing has been built for 9.9.9; there is no digest to approve
nobuild exit status 1

$ sh tools/front.sh
stage app 1.0.0 d2e240eeaa45  sha256:2686a874cfbcd16ec8b02f95f4b4957c1fcd48fdfd2c888f3770fa321996e7ea
prod  app 1.0.0 d2e240eeaa45  sha256:2686a874cfbcd16ec8b02f95f4b4957c1fcd48fdfd2c888f3770fa321996e7ea
```

The first run was given no token and is refused for staging. The second was given production's token and is refused for staging, which is the more interesting of the two: a run holding a real, valid, powerful credential is still refused, because it is not this environment's credential. The third asks production for a digest nobody has approved, and the refusal names the digest, so the message tells you exactly what you would have to approve. The fourth misspells the environment and is refused before any of the rest of the logic runs. The fifth is the other tool refusing: there is no 9.9.9, so there is nothing to approve, and `approve.sh` says so rather than writing an approval for a digest file that does not exist.

Every one of them exits 1, and the closing `front.sh` is the part to actually look at: both environments are still on 1.0.0 at the same digest they started on. Five refused operations changed nothing. A gate that leaves the system half-moved is not a gate.

## Approve, and then discover the order

Now approve it properly and try production again.

```console runnable
$ sh tools/approve.sh 1.1.0 prod
approved sha256:4cb604620030c6af82261612be11a78cd74e3098bf79b850426fadd349d7cecb for prod by day@yard.example

$ cat approvals/$(cat state/digest-1.1.0.txt).prod
digest sha256:4cb604620030c6af82261612be11a78cd74e3098bf79b850426fadd349d7cecb
version 1.1.0
commit 130d5f08deb1c1f42847e4dc3491f5bb7bb36d5f
environment prod
approved-by day@yard.example

$ DEPLOY_TOKEN=labtoken-prod sh tools/promote.sh prod 1.1.0; echo "nostage exit status $?"
promote: sha256:4cb604620030c6af82261612be11a78cd74e3098bf79b850426fadd349d7cecb has never been in stage; production is downstream of staging
nostage exit status 1
```

The approval is written and names `sha256:4cb604620030…`, the digest built from commit `130d5f08deb1`. The promotion is still refused — and this is the refusal most worth sitting with:

```
promote: sha256:4cb604620030... has never been in stage; production is downstream of staging
```

Someone with production's token, holding a valid approval from a real approver for exactly these bytes, is told no. The missing thing is not permission, it is evidence: nothing anywhere says these bytes have ever run. Staging is not a formality to be waived when the release is urgent; it is the only reason anyone believes the artifact works. The check is one `grep` against the promotion ledger, which is possible only because the ledger records digests rather than version names — a ledger of versions would have matched 1.0.0's line and let the wrong bytes through.

## In order

```console runnable
$ DEPLOY_TOKEN=labtoken-stage sh tools/promote.sh stage 1.1.0
promoted 1.1.0 to stage: app 1.1.0 130d5f08deb1

$ DEPLOY_TOKEN=labtoken-prod sh tools/promote.sh prod 1.1.0
approval day@yard.example
promoted 1.1.0 to prod: app 1.1.0 130d5f08deb1

$ sh tools/front.sh
stage app 1.1.0 130d5f08deb1  sha256:4cb604620030c6af82261612be11a78cd74e3098bf79b850426fadd349d7cecb
prod  app 1.1.0 130d5f08deb1  sha256:4cb604620030c6af82261612be11a78cd74e3098bf79b850426fadd349d7cecb

$ cat state/promotions.txt
stage 1.0.0 sha256:2686a874cfbcd16ec8b02f95f4b4957c1fcd48fdfd2c888f3770fa321996e7ea d2e240eeaa455ecc695399f17f7a4f873e79a415
prod 1.0.0 sha256:2686a874cfbcd16ec8b02f95f4b4957c1fcd48fdfd2c888f3770fa321996e7ea d2e240eeaa455ecc695399f17f7a4f873e79a415
stage 1.1.0 sha256:4cb604620030c6af82261612be11a78cd74e3098bf79b850426fadd349d7cecb 130d5f08deb1c1f42847e4dc3491f5bb7bb36d5f
prod 1.1.0 sha256:4cb604620030c6af82261612be11a78cd74e3098bf79b850426fadd349d7cecb 130d5f08deb1c1f42847e4dc3491f5bb7bb36d5f
```

Staging first, with staging's token, and it comes up. Then production, with production's token, and now every condition holds: the digest has a digest file, the token matches, the approval exists and names these bytes, and the ledger says the bytes have been in staging. The run prints `approval day@yard.example` before deploying, which is the deploy reading the approval out loud — if you are going to require a human, record which one.

`front.sh` now reports both environments on 1.1.0 at the same digest, and the ledger has grown to four lines: 1.0.0 to stage, 1.0.0 to prod, 1.1.0 to stage, 1.1.0 to prod. Read top to bottom it is the history of the estate, and every line names bytes.

## The same version, different bytes

This is the experiment the whole design was built for. Rebuild 1.1.0 — same version, one more commit — and see what the approval is worth.

```console runnable
$ cat state/digest-1.1.0.txt
sha256:4cb604620030c6af82261612be11a78cd74e3098bf79b850426fadd349d7cecb

$ printf "%s\n" "" "The health page answers on /health." >> README.md; git commit -q -am "docs: mention the health page"; sh tools/build.sh 1.1.0 HEAD
built 1.1.0 sha256:48f7d7c805da1726978b6d56dd7f8027c57743469e782f4c497e4baa4d68b0a0

$ crane digest --insecure 127.0.0.1:5000/app:1.1.0
sha256:48f7d7c805da1726978b6d56dd7f8027c57743469e782f4c497e4baa4d68b0a0

$ DEPLOY_TOKEN=labtoken-prod sh tools/promote.sh prod 1.1.0; echo "rebuilt exit status $?"
promote: nobody has approved sha256:48f7d7c805da1726978b6d56dd7f8027c57743469e782f4c497e4baa4d68b0a0 for prod
rebuilt exit status 1

$ /bin/ls approvals
sha256:2686a874cfbcd16ec8b02f95f4b4957c1fcd48fdfd2c888f3770fa321996e7ea.prod
sha256:4cb604620030c6af82261612be11a78cd74e3098bf79b850426fadd349d7cecb.prod

$ cat state/releases.txt
1.0.0 sha256:2686a874cfbcd16ec8b02f95f4b4957c1fcd48fdfd2c888f3770fa321996e7ea d2e240eeaa455ecc695399f17f7a4f873e79a415
1.1.0 sha256:4cb604620030c6af82261612be11a78cd74e3098bf79b850426fadd349d7cecb 130d5f08deb1c1f42847e4dc3491f5bb7bb36d5f
1.1.0 sha256:48f7d7c805da1726978b6d56dd7f8027c57743469e782f4c497e4baa4d68b0a0 0d5e4508bab3d033c3dec3e9ace371f801abed0b
```

The digest file said `sha256:4cb604620030…` before the rebuild. The rebuild publishes `sha256:48f7d7c805da…` from commit `0d5e4508bab3`, and `crane digest` confirms that the registry's tag `1.1.0` now resolves to the new digest: the tag moved, exactly as the lesson on building artifacts showed it could.

Then production refuses. Nothing was revoked, no rule changed, nobody logged in and withdrew anything. The approval for `sha256:4cb604620030…` is still on disk and still perfectly valid — it is just not an approval of the bytes that `1.1.0` now means. This is the difference between approving a name and approving an artifact, demonstrated rather than argued: a system that approved "1.1.0" would have let the new, unreviewed image into production under cover of the old decision.

The listing shows two approvals and the release ledger shows three published artifacts, including two distinct digests both published under the name 1.1.0. The ledger is the reason that is discoverable rather than confusing.

```console runnable
$ sh tools/approve.sh 1.1.0 prod
approved sha256:48f7d7c805da1726978b6d56dd7f8027c57743469e782f4c497e4baa4d68b0a0 for prod by day@yard.example

$ /bin/ls approvals | wc -l
3
```

Approving again writes a third approval file, for the new digest. Both old files remain, because an approval is a historical fact: somebody approved those bytes on that day, and deleting the record when the bytes stop being current would destroy the only evidence of the decision.

## The pipeline

Everything above was run by hand. Here is the workflow that does it.

```console runnable
$ cat .github/workflows/promote.yml
name: promote
on: push
env:
  # the version this run carries from one environment to the next
  VERSION: "1.1.0"
jobs:
  build:
    runs-on: self-hosted
    steps:
      - name: build and publish the version
        run: |
          cd "$REPO"
          sh tools/build.sh "$VERSION" HEAD
  staging:
    runs-on: self-hosted
    needs: build
    # on a hosted runner this name carries the service's protection rules; here it is a label
    environment: staging
    env:
      DEPLOY_TOKEN: ${{ secrets.STAGE_TOKEN }}
    steps:
      - name: the token arrives from outside the repository
        run: |
          echo "the run was given a token of ${#DEPLOY_TOKEN} characters"
          echo "printing it gives $DEPLOY_TOKEN"
      - name: promote to staging
        run: |
          cd "$REPO"
          sh tools/promote.sh stage "$VERSION"
  production:
    runs-on: self-hosted
    needs: staging
    environment: production
    env:
      DEPLOY_TOKEN: ${{ secrets.PROD_TOKEN }}
    steps:
      - name: promote to production
        run: |
          cd "$REPO"
          sh tools/promote.sh prod "$VERSION"

$ act push -l
time="2026-10-21T15:21:45Z" level=info msg="Using docker host 'unix:///var/run/docker.sock', and daemon socket 'unix:///var/run/docker.sock'"
Stage  Job ID      Job name    Workflow name  Workflow file  Events
0      build       build       promote        promote.yml    push  
1      staging     staging     promote        promote.yml    push  
2      production  production  promote        promote.yml    push  
```

Three jobs in a chain: `build`, then `staging` with `needs: build`, then `production` with `needs: staging`. The dependency arrows are doing the same work the promotion ledger does — they put the environments in an order — and `act push -l` prints the result as three stages, 0, 1 and 2, one job each.

Two things in the staging job deserve attention. The first is `environment: staging`. Here it is almost a comment: `act` records the name and runs the job. On a hosted runner it is the hook that the service's own protection rules hang from — required reviewers, a wait timer, a branch restriction — and that is the honest division of labour between this lab and a real service. The rules this lesson enforces are the ones a repository can enforce by itself, in a script, visibly. The rules a hosted environment adds are the ones that need a service holding state your workflow cannot touch: a run that is paused until a named human clicks approve is not something a shell script can do to itself.

The second is the pair of `echo` lines, which exist only to show what a secret looks like from inside a job: a variable with a length and no visible content.

## A run with no secret

Give the workflow an empty secret file and watch the gate work from inside a pipeline.

```console runnable
$ : > ../empty.secrets; /bin/ls -l ../empty.secrets
-rw-r--r-- 1 learner learner 0 Oct 21 15:21 ../empty.secrets

$ act push --job staging -P self-hosted=-self-hosted --env REPO="$PWD" --secret-file ../empty.secrets > ../secretless.log 2>&1; echo "act exit status $?"
act exit status 1

$ grep -E "Run Set up job|  \| |Job succeeded|Job failed|Error:" ../secretless.log
[promote/build] ⭐ Run Set up job
[promote/build]   | built 1.1.0 sha256:48f7d7c805da1726978b6d56dd7f8027c57743469e782f4c497e4baa4d68b0a0
[promote/build] 🏁  Job succeeded
[promote/staging] ⭐ Run Set up job
[promote/staging]   | the run was given a token of 0 characters
[promote/staging]   | printing it gives 
[promote/staging]   | promote: this run was given no deploy token for stage
[promote/staging] 🏁  Job failed
Error: Job 'staging' failed
```

`--secret-file` names the file `act` reads secrets from, and this one is empty, so `secrets.STAGE_TOKEN` expands to nothing and the job's `DEPLOY_TOKEN` is an empty string. The build job still succeeds — it needs no secret, and it republishes the same digest, because the same context and the same build arguments produce the same bytes. Then staging reports a token of 0 characters, `promote.sh` refuses, the step exits non-zero, the job fails, and `act` itself exits 1 with `Error: Job 'staging' failed`.

Note what did not happen: production never ran. It needed staging, staging failed, and the rest of the pipeline simply did not occur. A failed gate stops the run rather than being reported at the end of it.

One trap is worth knowing about, because it will bite you in exactly this situation and look like magic. `act` reads a file named `.secrets` from the working directory by default; `--secret-file` only points it at a different one. The empty file is how this run was made secretless — had the flag been left off entirely, `act` would have found the repository's own `.secrets` and the job would have succeeded, demonstrating nothing. That default is also why `.secrets` is in `.gitignore` here: the convenient local name for a secret file is a name you must never commit.

## The run that works

```console runnable
$ act push --job production -P self-hosted=-self-hosted --env REPO="$PWD" --secret-file .secrets > ../pipeline.log 2>&1; echo "act exit status $?"
act exit status 0

$ grep -E "Run Set up job|  \| |Job succeeded|Job failed" ../pipeline.log
[promote/build] ⭐ Run Set up job
[promote/build]   | built 1.1.0 sha256:48f7d7c805da1726978b6d56dd7f8027c57743469e782f4c497e4baa4d68b0a0
[promote/build] 🏁  Job succeeded
[promote/staging] ⭐ Run Set up job
[promote/staging]   | the run was given a token of 14 characters
[promote/staging]   | printing it gives ***
[promote/staging]   | promoted 1.1.0 to stage: app 1.1.0 0d5e4508bab3
[promote/staging] 🏁  Job succeeded
[promote/production] ⭐ Run Set up job
[promote/production]   | approval day@yard.example
[promote/production]   | promoted 1.1.0 to prod: app 1.1.0 0d5e4508bab3
[promote/production] 🏁  Job succeeded
```

Now with the real secret file. Build publishes `sha256:48f7d7c805da…`, staging reports a token of **14 characters** and prints it as `***`, and both promotions happen in order with the approval named on the way into production.

The masking is worth being precise about. `act` knows the values it loaded as secrets and replaces them in whatever the run writes to its log, which is why `echo "printing it gives $DEPLOY_TOKEN"` produced three asterisks. That is a safety net for accidents, not a permission to be careless: the length still leaked, and anything that transforms the value — reversing it, hashing it, printing it one character per line, sending it somewhere — defeats the replacement entirely, because what reaches the log is no longer the string being searched for. Treat masking as the thing that saves you from a forgotten debug line, and nothing more.

```console runnable
$ sh tools/front.sh
stage app 1.1.0 0d5e4508bab3  sha256:48f7d7c805da1726978b6d56dd7f8027c57743469e782f4c497e4baa4d68b0a0
prod  app 1.1.0 0d5e4508bab3  sha256:48f7d7c805da1726978b6d56dd7f8027c57743469e782f4c497e4baa4d68b0a0

$ cat state/promotions.txt
stage 1.0.0 sha256:2686a874cfbcd16ec8b02f95f4b4957c1fcd48fdfd2c888f3770fa321996e7ea d2e240eeaa455ecc695399f17f7a4f873e79a415
prod 1.0.0 sha256:2686a874cfbcd16ec8b02f95f4b4957c1fcd48fdfd2c888f3770fa321996e7ea d2e240eeaa455ecc695399f17f7a4f873e79a415
stage 1.1.0 sha256:4cb604620030c6af82261612be11a78cd74e3098bf79b850426fadd349d7cecb 130d5f08deb1c1f42847e4dc3491f5bb7bb36d5f
prod 1.1.0 sha256:4cb604620030c6af82261612be11a78cd74e3098bf79b850426fadd349d7cecb 130d5f08deb1c1f42847e4dc3491f5bb7bb36d5f
stage 1.1.0 sha256:48f7d7c805da1726978b6d56dd7f8027c57743469e782f4c497e4baa4d68b0a0 0d5e4508bab3d033c3dec3e9ace371f801abed0b
prod 1.1.0 sha256:48f7d7c805da1726978b6d56dd7f8027c57743469e782f4c497e4baa4d68b0a0 0d5e4508bab3d033c3dec3e9ace371f801abed0b

$ grep -c . state/releases.txt
5
```

Both environments end on 1.1.0 at `sha256:48f7d7c805da…` — the digest the pipeline built, promoted to staging, and then promoted to production, with no rebuild in between. The promotion ledger has six lines and tells the whole story including the part where 1.1.0 meant two different things. The release ledger has five lines, which is more than the three distinct artifacts in it, because the two `act` runs each rebuilt the same bytes and honestly recorded doing so. The next lesson in this module is about exactly that: a release that is published twice should be the same release, and proving it is a matter of comparing digests rather than trusting that nothing changed.

For the hosted side of all this — who may approve, how a run waits for them, and what a protection rule looks like when the service rather than the script enforces it — see [[github-actions]]. For the question of who signed the thing being approved, see [[signing-and-releases]]. And for where a token lives when it is not in the repository, see [[configuration-and-credentials]].
```task
id: env-the-approval-that-names-the-bytes
title: The approval that names the bytes
goal: |
  `~/lab/delivery/approving` holds the lab: a project in `work` whose tools build and publish an image, approve a digest for an environment, promote a digest into an environment and report what each environment is serving; a registry on `127.0.0.1:5000`; staging on `127.0.0.1:8081` and production on `127.0.0.1:8082`, both already serving `1.0.0`.

  Take a new version all the way through. Build `1.1.0` from `HEAD`, approve it for production, and get it into both environments in the order the tools insist on. Write three files in the lab directory:

  - `digest.txt`: the digest `1.1.0` was published at, in `sha256:…` form and nothing else on the line;
  - `approval.txt`: the contents of the approval file that let it into production;
  - `front.txt`: what both environments were serving once you were done.

  Nothing may be rebuilt between the two environments: the digest that answers in staging must be the digest that answers in production.
hints:
  - '`sh tools/build.sh 1.1.0 HEAD` builds, publishes, appends to `state/releases.txt` and writes the digest into `state/digest-1.1.0.txt`.'
  - '`sh tools/approve.sh <version> <environment>` writes the approval, whose name is the digest.'
  - 'A promotion must be given the environment''s token: the values this lab uses are in `state/tokens/stage` and `state/tokens/prod`.'
  - '`DEPLOY_TOKEN=$(cat state/tokens/stage) sh tools/promote.sh stage 1.1.0` is the shape of one promotion.'
  - '`sh tools/front.sh` prints each environment, its page and its digest.'
checks:
  - name: The version was published and its digest written down
    run: 'cd /home/learner/lab/delivery/approving && grep -qE "^sha256:[0-9a-f]{64}$" digest.txt && echo one-digest'
    expect: "one-digest"
  - name: The approval names that digest, for production
    run: 'cd /home/learner/lab/delivery/approving/work && d=$(cat ../digest.txt) && grep -c -e "^digest $d$" -e "^environment prod$" "approvals/$d.prod"'
    expect: "2"
  - name: And the saved approval is that file
    run: 'cd /home/learner/lab/delivery/approving && d=$(cat digest.txt) && cmp -s approval.txt "work/approvals/$d.prod" && echo the-same'
    expect: "the-same"
  - name: The approval records the commit the bytes were built from
    run: 'cd /home/learner/lab/delivery/approving/work && d=$(cat ../digest.txt) && a=$(sed -n "s/^commit //p" "approvals/$d.prod") && r=$(grep " $d " state/releases.txt | tail -n 1 | cut -d" " -f3) && [ -n "$a" ] && [ "$a" = "$r" ] && echo matches'
    expect: "matches"
  - name: Both environments are running that one digest
    run: 'cd /home/learner/lab/delivery/approving && d=$(cat digest.txt) && docker inspect --format "{{.Config.Image}}" env-stage env-prod | grep -c "@$d$"'
    expect: "2"
  - name: And production received it after staging
    run: 'cd /home/learner/lab/delivery/approving/work && d=$(cat ../digest.txt) && s=$(grep -n "^stage 1.1.0 $d " state/promotions.txt | head -n 1 | cut -d: -f1) && p=$(grep -n "^prod 1.1.0 $d " state/promotions.txt | head -n 1 | cut -d: -f1) && [ -n "$s" ] && [ -n "$p" ] && [ "$s" -lt "$p" ] && echo stage-first'
    expect: "stage-first"
  - name: The recorded front door shows both on the new version
    run: 'cd /home/learner/lab/delivery/approving && grep -c "app 1.1.0" front.txt'
    expect: "2"
setup: |
  APPROVE_DIR=/home/learner/lab/delivery/approving
  @include shared/approve-start.sh
solution: |
  D=/home/learner/lab/delivery/approving
  cd $D/work
  sh tools/build.sh 1.1.0 HEAD
  cp state/digest-1.1.0.txt $D/digest.txt
  sh tools/approve.sh 1.1.0 prod
  cp approvals/$(cat $D/digest.txt).prod $D/approval.txt
  DEPLOY_TOKEN=$(cat state/tokens/stage) sh tools/promote.sh stage 1.1.0
  DEPLOY_TOKEN=$(cat state/tokens/prod) sh tools/promote.sh prod 1.1.0
  sh tools/front.sh > $D/front.txt
```
```task
id: env-the-runs-that-are-refused
title: The runs that are refused
goal: |
  `~/lab/delivery/gating` holds the same lab, with `1.0.0` serving in both environments.

  Collect the refusals, and prove they cost nothing. Build `1.1.0` from `HEAD`, then try to deploy it four ways that must all fail — with no token at all, with the other environment's token, into production with nobody having approved it, and into production with an approval but no staging history — keeping each refusal. Write six files in the lab directory:

  - `digest.txt`: the digest `1.1.0` was published at, and nothing else on the line;
  - `notoken.txt`: the refusal when staging was asked for without a token;
  - `wrongtoken.txt`: the refusal when staging was asked for with production's token;
  - `noapproval.txt`: the refusal when production was asked for before anybody had approved the digest;
  - `nostage.txt`: the refusal when production was asked for after the digest had been approved but had never run in staging;
  - `still.txt`: what both environments were serving after all four.

  Each refusal goes to the standard error stream, and at the end both environments must still be serving exactly what they were serving at the start.
hints:
  - 'A tool''s complaint can be captured with `2>` — for instance `sh tools/promote.sh stage 1.1.0 2> notoken.txt`.'
  - 'The token values this lab uses are in `state/tokens/stage` and `state/tokens/prod`.'
  - 'Production asks for more than staging does: read `tools/promote.sh` and work out the order of its conditions.'
  - 'The fourth refusal needs an approval to exist first: `sh tools/approve.sh 1.1.0 prod`.'
checks:
  - name: A run with no token is told so
    run: 'cd /home/learner/lab/delivery/gating && grep -c "^promote: this run was given no deploy token for stage$" notoken.txt'
    expect: "1"
  - name: A run with the other environment's token is told whose it is not
    run: 'cd /home/learner/lab/delivery/gating && grep -c "^promote: the deploy token this run was given is not stage''s$" wrongtoken.txt'
    expect: "1"
  - name: And no refusal printed a token value
    run: 'cd /home/learner/lab/delivery/gating && [ -s notoken.txt ] && [ -s wrongtoken.txt ] && cat notoken.txt wrongtoken.txt | grep -c "$(cat work/state/tokens/prod)"; true'
    expect: "0"
  - name: An unapproved digest is refused by name
    run: 'cd /home/learner/lab/delivery/gating && d=$(cat digest.txt) && grep -c "^promote: nobody has approved $d for prod$" noapproval.txt'
    expect: "1"
  - name: An approved digest that has never run in staging is refused too
    run: 'cd /home/learner/lab/delivery/gating && d=$(cat digest.txt) && grep -c "^promote: $d has never been in stage; production is downstream of staging$" nostage.txt'
    expect: "1"
  - name: And that refusal came after the approval was written
    run: 'cd /home/learner/lab/delivery/gating && d=$(cat digest.txt) && [ -f "work/approvals/$d.prod" ] && echo approved'
    expect: "approved"
  - name: The refused digest is nowhere in the promotion ledger
    run: 'cd /home/learner/lab/delivery/gating && grep -qE "^sha256:[0-9a-f]{64}$" digest.txt && grep -c "$(cat digest.txt)" work/state/promotions.txt; true'
    expect: "0"
  - name: Both environments are still running what they started on
    run: 'cd /home/learner/lab/delivery/gating && grep -qE "^sha256:[0-9a-f]{64}$" digest.txt && first=$(head -n 1 work/state/promotions.txt | cut -d" " -f3) && docker inspect --format "{{.Config.Image}}" env-stage env-prod | grep -c "@$first$"'
    expect: "2"
  - name: And the recorded front door agrees
    run: 'cd /home/learner/lab/delivery/gating && grep -c "app 1.0.0" still.txt'
    expect: "2"
setup: |
  APPROVE_DIR=/home/learner/lab/delivery/gating
  @include shared/approve-start.sh
solution: |
  D=/home/learner/lab/delivery/gating
  cd $D/work
  sh tools/build.sh 1.1.0 HEAD
  cp state/digest-1.1.0.txt $D/digest.txt
  sh tools/promote.sh stage 1.1.0 2> $D/notoken.txt
  DEPLOY_TOKEN=$(cat state/tokens/prod) sh tools/promote.sh stage 1.1.0 2> $D/wrongtoken.txt
  DEPLOY_TOKEN=$(cat state/tokens/prod) sh tools/promote.sh prod 1.1.0 2> $D/noapproval.txt
  sh tools/approve.sh 1.1.0 prod
  DEPLOY_TOKEN=$(cat state/tokens/prod) sh tools/promote.sh prod 1.1.0 2> $D/nostage.txt
  sh tools/front.sh > $D/still.txt
```
```task
id: env-the-rebuild-that-unapproves-itself
title: The rebuild that unapproves itself
goal: |
  `~/lab/delivery/rebinding` holds the same lab, with `1.0.0` serving in both environments.

  Show what an approval is really attached to. Build `1.1.0`, approve it, and put it in both environments. Then commit something and build `1.1.0` again — the same version name, different bytes — and try to promote it to production without approving anything new. Finally approve the new digest and finish the promotion properly. Write five files in the lab directory:

  - `old.txt`: the digest `1.1.0` was published at the first time;
  - `new.txt`: the digest `1.1.0` was published at the second time;
  - `tag.txt`: what the registry's `1.1.0` tag resolves to after the second build;
  - `refusal.txt`: the refusal production gave for the rebuilt image;
  - `end.txt`: what both environments were serving once everything was finished.

  Each of the three digest files holds one `sha256:…` line and nothing else, and no approval may be deleted along the way.
hints:
  - '`sh tools/build.sh 1.1.0 HEAD` can be run twice; each run rewrites `state/digest-1.1.0.txt`, so copy it before building again.'
  - 'Any commit will do for the second build — `git commit --allow-empty -m "rebuild"` is enough to change the commit the image records.'
  - '`crane digest --insecure 127.0.0.1:5000/app:1.1.0` asks the registry what the tag points at now.'
  - 'The refusal goes to the standard error stream, so capture it with `2>`.'
  - 'The token values this lab uses are in `state/tokens/stage` and `state/tokens/prod`.'
checks:
  - name: Two different digests were published under one version
    run: 'cd /home/learner/lab/delivery/rebinding && grep -qE "^sha256:[0-9a-f]{64}$" old.txt && grep -qE "^sha256:[0-9a-f]{64}$" new.txt && [ "$(cat old.txt)" != "$(cat new.txt)" ] && echo two-digests'
    expect: "two-digests"
  - name: And the release ledger has both of them as 1.1.0
    run: 'cd /home/learner/lab/delivery/rebinding/work && grep -c -e "^1.1.0 $(cat ../old.txt) " -e "^1.1.0 $(cat ../new.txt) " state/releases.txt'
    expect: "2"
  - name: The tag now resolves to the second digest
    run: 'cd /home/learner/lab/delivery/rebinding && grep -qE "^sha256:[0-9a-f]{64}$" tag.txt && [ "$(cat tag.txt)" = "$(cat new.txt)" ] && [ "$(cat tag.txt)" = "$(crane digest --insecure 127.0.0.1:5000/app:1.1.0)" ] && echo moved'
    expect: "moved"
  - name: Production refused the rebuilt image by its new digest
    run: 'cd /home/learner/lab/delivery/rebinding && grep -c "^promote: nobody has approved $(cat new.txt) for prod$" refusal.txt'
    expect: "1"
  - name: The approval of the first digest is still on disk
    run: 'cd /home/learner/lab/delivery/rebinding/work && [ -f "approvals/$(cat ../old.txt).prod" ] && [ -f "approvals/$(cat ../new.txt).prod" ] && echo both-kept'
    expect: "both-kept"
  - name: Both environments ended on the second digest
    run: 'cd /home/learner/lab/delivery/rebinding && d=$(cat new.txt) && docker inspect --format "{{.Config.Image}}" env-stage env-prod | grep -c "@$d$"'
    expect: "2"
  - name: Each digest reached production only after staging
    run: 'cd /home/learner/lab/delivery/rebinding/work && for d in $(cat ../old.txt) $(cat ../new.txt); do s=$(grep -n "^stage 1.1.0 $d " state/promotions.txt | head -n 1 | cut -d: -f1); p=$(grep -n "^prod 1.1.0 $d " state/promotions.txt | head -n 1 | cut -d: -f1); [ -n "$s" ] && [ -n "$p" ] && [ "$s" -lt "$p" ] && echo in-order; done | grep -c "^in-order$"'
    expect: "2"
  - name: And the recorded front door shows the version
    run: 'cd /home/learner/lab/delivery/rebinding && grep -c "app 1.1.0" end.txt'
    expect: "2"
setup: |
  APPROVE_DIR=/home/learner/lab/delivery/rebinding
  @include shared/approve-start.sh
solution: |
  D=/home/learner/lab/delivery/rebinding
  cd $D/work
  sh tools/build.sh 1.1.0 HEAD
  cp state/digest-1.1.0.txt $D/old.txt
  sh tools/approve.sh 1.1.0 prod
  DEPLOY_TOKEN=$(cat state/tokens/stage) sh tools/promote.sh stage 1.1.0
  DEPLOY_TOKEN=$(cat state/tokens/prod) sh tools/promote.sh prod 1.1.0
  git commit -q --allow-empty -m "chore: a reason to rebuild"
  sh tools/build.sh 1.1.0 HEAD
  cp state/digest-1.1.0.txt $D/new.txt
  crane digest --insecure 127.0.0.1:5000/app:1.1.0 > $D/tag.txt
  DEPLOY_TOKEN=$(cat state/tokens/prod) sh tools/promote.sh prod 1.1.0 2> $D/refusal.txt
  sh tools/approve.sh 1.1.0 prod
  DEPLOY_TOKEN=$(cat state/tokens/stage) sh tools/promote.sh stage 1.1.0
  DEPLOY_TOKEN=$(cat state/tokens/prod) sh tools/promote.sh prod 1.1.0
  sh tools/front.sh > $D/end.txt
```
```task
id: env-the-pipeline-that-is-given-a-secret
title: The pipeline that is given a secret
goal: |
  `~/lab/delivery/pipelining` holds the same lab, with `1.0.0` serving in both environments and a workflow in `.github/workflows/promote.yml` that builds a version and promotes it through staging and then production. The tokens it needs come from secrets, and the repository's own secret file is `work/.secrets`.

  Run that workflow twice with `act`, once starved of secrets and once not, and keep both logs. The first run must be given a secret file with nothing in it; the second must be given the repository's. Approve whatever production needs beforehand so that only the secret is in question. Write five files in the lab directory:

  - `empty.log`: everything the first run printed;
  - `empty-status.txt`: the exit status of that first `act`, on a line by itself;
  - `full.log`: everything the second run printed;
  - `full-status.txt`: the exit status of the second `act`;
  - `end.txt`: what both environments were serving at the end.

  Ask for the production job both times; the first run must get no further than staging.
hints:
  - '`act push --job production -P self-hosted=-self-hosted --env REPO="$PWD"` runs the chain; selecting a job also runs what that job needs.'
  - '`--secret-file <path>` tells `act` where to read secrets from. Without it, `act` reads `.secrets` from the working directory on its own, which would defeat the first run.'
  - 'An empty file can be made with `: > empty.secrets`.'
  - 'The version the workflow carries is in the `env:` block at the top of the workflow file; build and approve that version before the second run if production is to accept it.'
  - '`echo "$?"` immediately after a command is its exit status; redirect a run with `> log 2>&1` to keep everything it printed.'
checks:
  - name: The run with no secret failed
    run: 'cd /home/learner/lab/delivery/pipelining && [ "$(cat empty-status.txt)" = "1" ] && echo failed'
    expect: "failed"
  - name: Its staging job was given a token of no length
    run: 'cd /home/learner/lab/delivery/pipelining && grep -c "the run was given a token of 0 characters" empty.log'
    expect: "1"
  - name: And the promotion was refused for having no token
    run: 'cd /home/learner/lab/delivery/pipelining && grep -c "promote: this run was given no deploy token for stage" empty.log'
    expect: "1"
  - name: And production never ran at all
    run: 'cd /home/learner/lab/delivery/pipelining && grep -q "promote/staging" empty.log && grep -c "promote/production" empty.log; true'
    expect: "0"
  - name: The run with the real secret file succeeded, every job
    run: 'cd /home/learner/lab/delivery/pipelining && [ "$(cat full-status.txt)" = "0" ] && grep -c "Job succeeded" full.log'
    expect: "3"
  - name: And the token it was given was masked where it was printed
    run: 'cd /home/learner/lab/delivery/pipelining && grep -c "printing it gives \*\*\*" full.log'
    expect: "1"
  - name: Both environments ended on the digest that run built
    run: 'cd /home/learner/lab/delivery/pipelining/work && v=$(sed -n "s/^  VERSION: \"\(.*\)\"$/\1/p" .github/workflows/promote.yml) && d=$(cat "state/digest-$v.txt") && grep -q "$d" ../full.log && docker inspect --format "{{.Config.Image}}" env-stage env-prod | grep -c "@$d$"'
    expect: "2"
  - name: And production received it after staging
    run: 'cd /home/learner/lab/delivery/pipelining/work && v=$(sed -n "s/^  VERSION: \"\(.*\)\"$/\1/p" .github/workflows/promote.yml) && d=$(cat "state/digest-$v.txt") && s=$(grep -n "^stage $v $d " state/promotions.txt | head -n 1 | cut -d: -f1) && p=$(grep -n "^prod $v $d " state/promotions.txt | tail -n 1 | cut -d: -f1) && [ -n "$s" ] && [ -n "$p" ] && [ "$s" -lt "$p" ] && echo stage-first'
    expect: "stage-first"
  - name: The recorded front door shows the workflow's version
    run: 'cd /home/learner/lab/delivery/pipelining && grep -c "app 1.1.0" end.txt'
    expect: "2"
setup: |
  APPROVE_DIR=/home/learner/lab/delivery/pipelining
  @include shared/approve-start.sh
solution: |
  D=/home/learner/lab/delivery/pipelining
  cd $D/work
  sh tools/build.sh 1.1.0 HEAD
  sh tools/approve.sh 1.1.0 prod
  : > $D/empty.secrets
  act push --job production -P self-hosted=-self-hosted --env REPO="$PWD" --secret-file $D/empty.secrets > $D/empty.log 2>&1
  echo "$?" > $D/empty-status.txt
  act push --job production -P self-hosted=-self-hosted --env REPO="$PWD" --secret-file .secrets > $D/full.log 2>&1
  echo "$?" > $D/full-status.txt
  sh tools/front.sh > $D/end.txt
```
```quiz
id: env-why-an-approval-names-a-digest
question: "`1.1.0` was approved for production and promoted there. A commit later, `1.1.0` was rebuilt and production refused it: `promote: nobody has approved sha256:48f7d7c805da... for prod`. Nothing was revoked. Why is this the behaviour you want?"
options:
  - id: a
    text: "Because the approval was of a specific set of bytes, and the rebuild produced different bytes under the same name — so the old decision simply does not describe the new image, and letting it through would deploy something nobody has looked at"
    correct: true
  - id: b
    text: "Because an approval expires when a newer artifact exists for the same version, which is what keeps approvals from accumulating"
  - id: c
    text: "Because the registry tag moved, and an approval is invalidated whenever the tag it was issued against stops pointing at the same image"
  - id: d
    text: "Because the second build came from a different commit, and the approval records a commit that the promotion compares against the current `HEAD`"
explanation: |
  The approval is a file whose name is `sha256:4cb604620030....prod` and whose first line repeats that digest. The promotion resolves `1.1.0` to the digest the latest build wrote down, looks for an approval with that name, and finds none — not because anything was cancelled, but because the question "has anyone approved these bytes?" has a different answer for different bytes. That is the entire argument for approving artifacts rather than names: a version string is a label someone chooses, and a system that approves labels can be made to deploy anything by re-using one. Answer **b** invents an expiry rule; both approvals are still on disk and the old one remains perfectly valid for the old digest, which is what makes the audit trail honest. Answer **c** gets the mechanism backwards — the tag moving is a symptom, and the promotion never consults the tag at all; it reads the digest file the build wrote. Answer **d** describes a check the tool does not make: the commit is recorded in the approval for the humans, and comparing it to `HEAD` would refuse every promotion made from a branch that has moved on, which is most of them.
```
```quiz
id: env-what-downstream-means
question: "A run holding production's token, with an approval on disk naming exactly the digest it is deploying, was still refused: `promote: sha256:4cb604620030... has never been in stage; production is downstream of staging`. What was missing?"
options:
  - id: a
    text: "Evidence that these bytes have ever run anywhere: the promotion ledger had no staging line for this digest, so nothing in the system could say the artifact works, however much permission the run had"
    correct: true
  - id: b
    text: "Permission: the approval covered the digest but not the environment order, so a second approval from staging's owner was required first"
  - id: c
    text: "The image itself — production pulls from staging's registry, so the digest has to be cached there by a staging deploy before production can start it"
  - id: d
    text: "A newer token: tokens are scoped to one environment at a time, and production's token only works once staging has released its claim on the digest"
explanation: |
  Permission and evidence are different things, and this refusal is about the second. The run had the right credential and a valid human decision attached to the right bytes; what it did not have was any record that the artifact had been deployed and come up somewhere less important first. The check is a single `grep` for a line beginning `stage <version> <digest> ` in `state/promotions.txt`, and that line can only have been written by a staging promotion that actually succeeded — the tool appends to the ledger after the container answers its health page, never before. This is why the ledger stores digests: a ledger of version names would have matched an older line for a different artifact published under the same name. Answer **b** turns an ordering requirement into a second approval, which the tool neither asks for nor would be helped by. Answer **c** invents a registry topology; both environments pull from the same registry on `127.0.0.1:5000`, and production's `docker run` would have fetched the image perfectly well. Answer **d** describes a locking scheme that does not exist: the two tokens are independent, and staging has no claim to release.
```
```quiz
id: env-what-masking-is-worth
question: "The staging job printed `the run was given a token of 14 characters` and then `printing it gives ***`. What has the masking actually bought you?"
options:
  - id: a
    text: "Protection against the accident of a forgotten debug line, and nothing more: the runner replaces the exact secret string in what the job writes, so the length still leaked, and any transformation of the value — hashing it, reversing it, printing it a character at a time — reaches the log unmasked"
    correct: true
  - id: b
    text: "A guarantee that the secret cannot leave the job, since the runner filters the job's network traffic and its log through the same replacement"
  - id: c
    text: "Nothing at all — the asterisks are produced by the shell rather than the runner, and the real value is still in the log file on disk under the formatting"
  - id: d
    text: "Encryption of the log: lines mentioning a secret are stored encrypted and decrypted only for viewers who are allowed to see that environment's secrets"
explanation: |
  Masking is a string replacement. The runner knows the values it loaded as secrets, scans what each step writes, and substitutes `***` for exact occurrences — which is genuinely useful, because the most common way a secret escapes is a debugging `echo` nobody meant to commit. It is also the whole of what it does. The length got through in this very job, printed deliberately to make the point. A secret that is transformed before printing is no longer the string being searched for, so `rev`, `base64`, `cut -c1-4` and a hash all produce output the replacement cannot recognise. Answer **b** credits the runner with watching the network, which nothing in a job's `run:` step is subject to; a secret handed to `curl` goes wherever the job sends it. Answer **c** is wrong about both the source and the storage: the shell knows nothing about secrets, and the substitution happens before the line is written down. Answer **d** describes per-viewer log encryption, which no runner implements — logs are plain text, which is precisely why masking exists at all.
```
```quiz
id: env-what-environment-declares
question: "Both the `staging` and `production` jobs carry an `environment:` key. Under `act` in this lesson it changed nothing about what ran. What is it for on a hosted runner, and what does that say about the rules this lesson's scripts enforce?"
options:
  - id: a
    text: "It names the place the service holds rules for — required reviewers, a wait timer, a branch restriction — so the run can be paused or rejected by something outside the repository; the script's own checks are the rules a repository can enforce by itself, and a run cannot pause itself for a human"
    correct: true
  - id: b
    text: "It selects which machine the job runs on, which is why `act` ignored it: with one local runner there is only one environment to choose from"
  - id: c
    text: "It scopes the secrets the job can read, and nothing else; on a hosted runner `secrets.STAGE_TOKEN` resolves only inside a job whose environment declares it"
  - id: d
    text: "It is purely documentation on every runner, hosted or not — the deployment rules always live in the workflow file, and the key exists so the user interface can group runs by name"
explanation: |
  The division is the useful part of the answer. Everything this lesson refuses — no token, the wrong token, no approval for these bytes, no staging history — is checkable by a script reading files, and so it belongs in the repository where you can read it, test it and watch it fail. What a script cannot do is stop itself and wait for a named person to click a button: that needs a service holding state the workflow cannot reach, and `environment:` is the name under which it holds it. Answer **c** is half right in a way worth separating out: hosted environments really can carry their own secrets, and that is one of the rules they hold — but it is not all the key does, and the protection rules are the reason it matters here. Answer **b** confuses it with `runs-on:`, which is the key that selects a runner; `act` ignored `environment:` because it implements no protection rules, not because there was only one machine. Answer **d** denies that anything outside the workflow file can govern a deployment, which would make required reviewers impossible to implement — and reviewers are the main thing anyone wants from an environment.
```
