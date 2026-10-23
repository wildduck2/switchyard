---
id: bundle-uris-and-bootstrap
title: "Bundle URIs and clone bootstrap"
summary: "A bundle URI lets a clone take most of its objects from a static file and ask the server only for the remainder. This lesson clones with `--bundle-uri`, finds the hidden refs the bundle leaves behind, counts the objects each side supplied, drives repeat fetches from a bundle list with creation tokens, turns the advertisement on at the server, and finds the options a bundle URI cannot be combined with."
minutes: 105
objectives:
  - "Clone with `git clone --bundle-uri` and find the ref the bundle left under `refs/bundles/`"
  - "Count the objects the bundle supplied against the objects the server supplied"
  - "Read the bundle list format: `bundle.version`, `bundle.mode`, `bundle.heuristic` and the per-bundle `uri` and `creationToken`"
  - "Explain what a clone from a bundle list records in `fetch.bundleURI` and `fetch.bundleCreationToken`"
  - "Watch a later `git fetch` pick up a new bundle from the recorded list and advance the token"
  - "Advertise a bundle from a server with `uploadpack.advertiseBundleURIs` and opt in from the client with `transfer.bundleURI`"
  - "Recognise the options a bundle URI refuses to work with, and the ones it works with happily"
  - "Explain why every bundle URI failure is a warning and not an error"
sources:
  - title: "git-clone(1), --bundle-uri"
    url: https://git-scm.com/docs/git-clone#Documentation/git-clone.txt---bundle-uriltURIgt
  - title: "git-config(1), bundle.*"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-bundleltidgturi
  - title: "git-config(1), fetch.bundleURI"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-fetchbundleURI
resources:
  - title: "Bundle URIs design document"
    url: https://git-scm.com/docs/bundle-uri
    kind: reference
    note: "The protocol side: how a server advertises bundles and how a client chooses between them."
  - title: "git-bundle(1)"
    url: https://git-scm.com/docs/git-bundle
    kind: reference
    note: "The files a bundle URI serves are ordinary bundles, made with the commands from this module."
---

## A mirror beside the server

```console runnable
$ ls
mirror
srv.git
yard

$ ls mirror
list.txt
new.bundle
old.bundle

$ git -C yard log --oneline -1
9bb9d29 yard: entry 6

$ git -C srv.git log --oneline -1
9bb9d29 yard: entry 6

$ git -C srv.git count-objects -v | sed -n "1p;3p"
count: 0
in-pack: 18

$ git bundle list-heads mirror/old.bundle
d903c96e7b6a1e7eb530c88ca9f59dba2cab2014 refs/heads/main
d903c96e7b6a1e7eb530c88ca9f59dba2cab2014 HEAD

$ git bundle list-heads mirror/new.bundle
9bb9d2935ab5278f900b83e50fa41c5a11c4856f refs/heads/main

$ for f in mirror/*.bundle; do printf "%6d  %s\n" "$(wc -c < $f)" "$f"; done
   883  mirror/new.bundle
   792  mirror/old.bundle
```

The lab has three things in it. `yard` is the working repository with six entries, `srv.git` is the bare repository a clone will talk to over `file://`, and `mirror` is a plain directory of static files: `old.bundle`, a complete bundle cut when `main` was three entries long, `new.bundle`, an incremental for the three entries after it, and `list.txt`, which names both.

This is the shape of the real thing. A large hosting provider cannot afford to let every clone walk its object store, so it publishes bundles on a file server or an object store — somewhere cheap that can serve the same bytes to thousands of clients — and tells the clone where to find them. The clone takes the bulk from there and asks the Git server only for what the bundle is missing. The objects are identical either way; only the route changes.

Note which file is which. A complete bundle can bootstrap anything; an incremental one has a prerequisite and is only usable by somebody who already has the earlier history. A bundle URI mirror almost always contains both kinds, which is what the list is for.

## What the option says it does

```console runnable
$ git clone -h 2>&1 | grep -A1 bundle-uri
    --[no-]bundle-uri <uri>
                          a URI for downloading bundles before fetching from origin remote

$ MANWIDTH=78 git help clone 2>/dev/null | col -bx | sed -n "/^       --bundle-uri=/,+6p"
       --bundle-uri=<uri>
           Before fetching from the remote, fetch a bundle from the given
           <uri> and unbundle the data into the local repository. The refs in
           the bundle will be stored under the hidden refs/bundle/*
           namespace. This option is incompatible with --depth,
           --shallow-since, and --shallow-exclude.


$ MANWIDTH=78 git help config 2>/dev/null | col -bx > config.txt

$ sed -n "/^       bundle.mode/,+4p" config.txt
       bundle.mode
           This string value should be either all or any. This value
           describes whether all of the advertised bundles are required to
           unbundle a complete understanding of the bundled information (all)
           or if any one of the listed bundle URIs is sufficient (any).

$ sed -n "/^       bundle.heuristic/,+5p" config.txt
       bundle.heuristic
           If this string-valued key exists, then the bundle list is designed
           to work well with incremental git fetch commands. The heuristic
           signals that there are additional keys available for each bundle
           that help determine which subset of bundles the client should
           download. The only value currently understood is creationToken.

$ sed -n "/^       transfer.bundleURI/,+4p" config.txt
       transfer.bundleURI
           When true, local git clone commands will request bundle
           information from the remote server (if advertised) and download
           bundles before continuing the clone through the Git protocol.
           Defaults to false.
```

Two sentences of option help and a short paragraph of manual. Three things in it matter: the bundle is fetched *before* the remote, the objects are unbundled into the local repository, and the refs are stored in a hidden namespace. The last sentence is the restriction this lesson ends on.

The manual says `refs/bundle/*`; this Git writes `refs/bundles/*`, as the clones below show. Trust the output over the prose when they disagree, and check with `git for-each-ref` rather than assuming either.

`git help config` is where the rest of the vocabulary lives. `bundle.mode` is the one worth reading twice: `all` means the bundles together make a whole, so a client needs every one of them, while `any` means they are alternatives — mirrors of the same content in different places — and one is enough. `bundle.heuristic` names the only scheme Git understands for picking a subset, `creationToken`, which is what makes repeat fetches cheap. `transfer.bundleURI` is the client switch for server-advertised bundles, and it defaults to false.

## The baseline

```console runnable
$ git clone "file://$PWD/srv.git" plain; print "status $?"
Cloning into 'plain'...
status 0

$ git -C plain log --oneline -1
9bb9d29 yard: entry 6

$ ls plain/.git/objects/pack/*.pack | wc -l
1

$ for p in plain/.git/objects/pack/*.idx; do git show-index < $p | wc -l; done | sort -n
18

$ git -C plain count-objects -v | sed -n "1p;3p"
count: 0
in-pack: 18

$ git -C plain for-each-ref
9bb9d2935ab5278f900b83e50fa41c5a11c4856f commit	refs/heads/main
9bb9d2935ab5278f900b83e50fa41c5a11c4856f commit	refs/remotes/origin/HEAD
9bb9d2935ab5278f900b83e50fa41c5a11c4856f commit	refs/remotes/origin/main
```

An ordinary clone over `file://` for comparison. One pack, eighteen objects in it, eighteen objects in the repository, three refs: the branch, the tracking ref and the symbolic `origin/HEAD`. Every one of those objects came down the Git protocol from `srv.git`. [[protocols-and-negotiation]] is the module for what that conversation looks like.

## The same clone, bootstrapped

```console runnable
$ git clone --bundle-uri="file://$PWD/mirror/old.bundle" "file://$PWD/srv.git" boot; print "status $?"
Cloning into 'boot'...
status 0

$ git -C boot log --oneline -1
9bb9d29 yard: entry 6

$ git -C boot for-each-ref
d903c96e7b6a1e7eb530c88ca9f59dba2cab2014 commit	refs/bundles/heads/main
9bb9d2935ab5278f900b83e50fa41c5a11c4856f commit	refs/heads/main
9bb9d2935ab5278f900b83e50fa41c5a11c4856f commit	refs/remotes/origin/HEAD
9bb9d2935ab5278f900b83e50fa41c5a11c4856f commit	refs/remotes/origin/main

$ git -C boot branch -a
* main
  remotes/origin/HEAD -> origin/main
  remotes/origin/main

$ ls boot/.git/objects/pack/*.pack | wc -l
2

$ for p in boot/.git/objects/pack/*.idx; do git show-index < $p | wc -l; done | sort -n
9
9

$ git -C boot count-objects -v | sed -n "1p;3p"
count: 0
in-pack: 18

$ ls -A boot/.git/objects/bundles | wc -l
0

$ git -C boot config list --local | grep -i -E "^(bundle|fetch|transfer)\." ; print "status $?"
status 1
```

The same repository, the same tip, the same eighteen objects — and two packs instead of one, nine objects in each. The first nine are the bundle's: three commits, three trees and three blobs for the first three entries. The other nine came from the server, which was asked for the rest and nothing more, because by the time the fetch started the clone could already say it had everything up to `d903c96`.

The ref is how it says so. `refs/bundles/heads/main` points at the third entry — the bundle's idea of `main` — while `refs/heads/main` and `origin/main` are at the sixth. The bundle's refs are kept, under their own hierarchy, as the record of what arrived that way; `git branch -a` does not show them, which is why the namespace is called hidden, and `git for-each-ref` with no pattern does.

Two details for the tidy-minded. `.git/objects/bundles` is where a downloaded bundle lands, and it is empty afterwards — the file is unbundled and removed. And a clone from a single bundle records nothing in its config: there is no list, no token, nothing to come back to. A one-off bundle URI is a one-off.

## A list, and a token

```console runnable
$ cat mirror/list.txt
[bundle]
	version = 1
	mode = all
	heuristic = creationToken
[bundle "old"]
	uri = old.bundle
	creationToken = 1
[bundle "new"]
	uri = new.bundle
	creationToken = 2

$ git clone --bundle-uri="file://$PWD/mirror/list.txt" "file://$PWD/srv.git" site; print "status $?"
Cloning into 'site'...
status 0

$ git -C site log --oneline -1
9bb9d29 yard: entry 6

$ git -C site for-each-ref refs/bundles
9bb9d2935ab5278f900b83e50fa41c5a11c4856f commit	refs/bundles/heads/main

$ git -C site config list --local | grep -i -E "^(bundle|fetch|transfer)\."
fetch.bundlecreationtoken=2
fetch.bundleuri=file:///home/learner/lab/bundles-and-backups/uris/mirror/list.txt

$ ls site/.git/objects/pack/*.pack | wc -l
2
```

The list is a config file. The `[bundle]` section carries the settings — version 1, mode `all`, heuristic `creationToken` — and each `[bundle "<id>"]` section names one file with a `uri` and, because of the heuristic, a `creationToken`. The uris here are relative, which is the point of resolving them against the list's own uri: the whole `mirror` directory can be moved or mirrored without rewriting anything.

Clone with the list as the URI and both bundles are applied, in token order, so `refs/bundles/heads/main` lands on the sixth entry rather than the third. The clone then writes two things into its own config: `fetch.bundleURI`, the list it came from, and `fetch.bundleCreationToken`, the highest token it managed to download. That pair is the subscription. Note that `git config list` prints the keys it stores in lower case, which is how Git treats config key names; the documentation spells them `fetch.bundleURI` and `fetch.bundleCreationToken`.

## The next fetch takes the short route

```console runnable
$ cd yard

$ printf "entry 7\n" > entry7.md; git add entry7.md

$ GIT_AUTHOR_DATE="2026-09-07T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-07T07:00:00+00:00" git commit -q -m "yard: entry 7"; git log --oneline -1
d8cb441 yard: entry 7

$ git push -q ../srv.git main; git -C ../srv.git log --oneline -1
d8cb441 yard: entry 7

$ git bundle create -q ../mirror/more.bundle main~1..main; git bundle list-heads ../mirror/more.bundle
d8cb441e75f1c61b75253727da3423b2b4006a63 refs/heads/main

$ cd ..

$ printf "[bundle \"more\"]\n\turi = more.bundle\n\tcreationToken = 3\n" >> mirror/list.txt; tail -3 mirror/list.txt
[bundle "more"]
	uri = more.bundle
	creationToken = 3

$ git -C site fetch origin; print "status $?"
From file:///home/learner/lab/bundles-and-backups/uris/srv
   9bb9d29..d8cb441  main       -> origin/main
status 0

$ git -C site for-each-ref refs/bundles
d8cb441e75f1c61b75253727da3423b2b4006a63 commit	refs/bundles/heads/main

$ git -C site config list --local | grep -i -E "^(bundle|fetch|transfer)\."
fetch.bundlecreationtoken=3
fetch.bundleuri=file:///home/learner/lab/bundles-and-backups/uris/mirror/list.txt

$ ls site/.git/objects/pack/*.pack | wc -l
3

$ git -C site log --oneline -1 origin/main
d8cb441 yard: entry 7
```

An entry is added at the yard, pushed into `srv.git`, bundled on its own as `more.bundle`, and published in the list with the next token. Nobody tells the clone any of this.

Then a plain `git fetch origin` — no options, no uri on the command line — and three things happen at once. The tracking branch advances to the seventh entry, as it would from any fetch. `refs/bundles/heads/main` also advances to the seventh entry, which only a bundle download can explain. And `fetch.bundleCreationToken` goes from 2 to 3, the token of the file it took. The pack count goes from two to three: the new bundle is the third pack.

That is the whole mechanism for keeping a repository up to date from static files. The token is a watermark — the client only downloads bundles whose token is strictly greater than the one it recorded — so the provider adds files and bumps numbers, and every client pulls down exactly the ones it has not seen. [[packs-and-performance]] explains why serving a pack from a file server is so much cheaper than building one per client.

## Advertised by the server

```console runnable
$ sed -n "/^       bundle.\*/,+5p" config.txt
       bundle.*
           The bundle.*  keys may appear in a bundle list file found via the
           git clone --bundle-uri option. These keys currently have no effect
           if placed in a repository config file, though this will change in
           the future. See the bundle URI design document[1] for more
           details.

$ git -C srv.git config set uploadpack.advertiseBundleURIs true

$ git -C srv.git config set bundle.version 1

$ git -C srv.git config set bundle.mode all

$ git -C srv.git config set bundle.old.uri "file://$PWD/mirror/old.bundle"

$ git -C srv.git config list --local | grep -i -E "^(bundle|uploadpack)\."
uploadpack.advertisebundleuris=true
bundle.version=1
bundle.mode=all
bundle.old.uri=file:///home/learner/lab/bundles-and-backups/uris/mirror/old.bundle

$ grep -c -i advertisebundle config.txt; print "status $?"
0
status 1

$ git clone -q "file://$PWD/srv.git" noopt; git -C noopt for-each-ref refs/bundles | wc -l
0

$ git -c transfer.bundleURI=true clone -q "file://$PWD/srv.git" withopt; git -C withopt for-each-ref refs/bundles
d903c96e7b6a1e7eb530c88ca9f59dba2cab2014 commit	refs/bundles/heads/main

$ git -c transfer.bundleURI=true clone -q --no-bundle-uri "file://$PWD/srv.git" noadv; git -C noadv for-each-ref refs/bundles
d903c96e7b6a1e7eb530c88ca9f59dba2cab2014 commit	refs/bundles/heads/main

$ git -c transfer.bundleURI=false clone -q "file://$PWD/srv.git" off; git -C off for-each-ref refs/bundles | wc -l
0
```

So far every URI came from the command line. A server can offer one instead. `uploadpack.advertiseBundleURIs` turns the advertisement on, and the list it advertises is a `bundle.*` section in the server repository's own config: a version, a mode, and a section per bundle. Four `git config set` commands and `srv.git` is a bundle provider.

Note the manual paragraph above those commands, which says `bundle.*` keys have no effect in a repository config file. That is written for the receiving end — your own repository's config is not a bundle list — and it is exactly what the server side does with them, so read it as a statement about clients and check the behaviour you care about.

The client half is opt-in, and strictly so. A plain clone of the same url gets no bundle refs at all: `transfer.bundleURI` defaults to false, the advertisement is ignored, and nothing is downloaded from the mirror. The same clone with `-c transfer.bundleURI=true` takes the advertised bundle and ends up with `refs/bundles/heads/main` at the third entry. And `grep` says the server-side key is not in `git help config` in this version at all — it lives in the design document rather than the manual page.

The last two clones are the pair to be careful with. `--no-bundle-uri` with the client setting on still used the advertised bundle: the option governs the uri you pass, not the server's offer. `-c transfer.bundleURI=false` is what declines the offer, and it is the default, so the way to turn this off is to not turn it on.

## What it will not combine with

```console runnable
$ git clone --depth=1 --bundle-uri="file://$PWD/mirror/old.bundle" "file://$PWD/srv.git" d1; print "status $?"
fatal: options '--bundle-uri' and '--depth/--shallow-since/--shallow-exclude' cannot be used together
status 128

$ git clone --shallow-since=2026-09-04 --bundle-uri="file://$PWD/mirror/old.bundle" "file://$PWD/srv.git" d2; print "status $?"
fatal: options '--bundle-uri' and '--depth/--shallow-since/--shallow-exclude' cannot be used together
status 128

$ git -C srv.git config set uploadpack.allowFilter true

$ git clone -q --filter=blob:none --bundle-uri="file://$PWD/mirror/old.bundle" "file://$PWD/srv.git" part; print "status $?"
status 0

$ git -C part for-each-ref refs/bundles
d903c96e7b6a1e7eb530c88ca9f59dba2cab2014 commit	refs/bundles/heads/main

$ git -C part count-objects -v | sed -n "3p"
in-pack: 30

$ git -C part config get remote.origin.partialclonefilter
blob:none

$ git clone -q --single-branch --bundle-uri="file://$PWD/mirror/old.bundle" "file://$PWD/srv.git" one; print "status $?"
status 0

$ git -C one for-each-ref
d903c96e7b6a1e7eb530c88ca9f59dba2cab2014 commit	refs/bundles/heads/main
d8cb441e75f1c61b75253727da3423b2b4006a63 commit	refs/heads/main
d8cb441e75f1c61b75253727da3423b2b4006a63 commit	refs/remotes/origin/HEAD
d8cb441e75f1c61b75253727da3423b2b4006a63 commit	refs/remotes/origin/main
```

Shallow and bundle URIs are mutually exclusive, and Git says so before it does any work: one message naming all three shallow options, status 128, for `--depth` and for `--shallow-since` alike. The reason is structural rather than stylistic — a bundle carries whole history and a shallow clone is defined by the history it refuses to take, so there is no sensible way to combine a cut-off with a file that ignores it.

Everything else combines. A partial clone works: with `uploadpack.allowFilter` on at the server, `--filter=blob:none` plus a bundle URI gives a repository with the bundle's objects, a promisor remote and `remote.origin.partialclonefilter` set to `blob:none` — the bundle fills in what it can and the filter governs the fetch. [[sparse-and-partial]] is the module for what that repository is like to work in. A `--single-branch` clone keeps the bundle ref too, and so do `--bare` and `--mirror`.

## Failures are warnings

```console runnable
$ git clone --bundle-uri="file://$PWD/mirror/nope.bundle" "file://$PWD/srv.git" miss; print "status $?"
Cloning into 'miss'...
warning: failed to download bundle from URI 'file:///home/learner/lab/bundles-and-backups/uris/mirror/nope.bundle'
warning: failed to fetch objects from bundle URI 'file:///home/learner/lab/bundles-and-backups/uris/mirror/nope.bundle'
status 0

$ git -C miss log --oneline -1
d8cb441 yard: entry 7

$ printf "not a bundle\n" > mirror/bogus.bundle

$ git clone --bundle-uri="file://$PWD/mirror/bogus.bundle" "file://$PWD/srv.git" bog 2>&1 | sed -e "s|/tmp_uri_[A-Za-z0-9]*|/tmp_uri_xxxxxx|"
Cloning into 'bog'...
error: bad config line 1 in file /home/learner/lab/bundles-and-backups/uris/bog/.git/objects/bundles/tmp_uri_xxxxxx
warning: file at URI 'file:///home/learner/lab/bundles-and-backups/uris/mirror/bogus.bundle' is not a bundle or bundle list
warning: failed to fetch objects from bundle URI 'file:///home/learner/lab/bundles-and-backups/uris/mirror/bogus.bundle'

$ ls -A bog/.git/objects/bundles | wc -l
0

$ cp mirror/list.txt mirror/broken.txt; printf "[bundle \"gone\"]\n\turi = gone.bundle\n\tcreationToken = 4\n" >> mirror/broken.txt

$ git clone --bundle-uri="file://$PWD/mirror/broken.txt" "file://$PWD/srv.git" brk; print "status $?"
Cloning into 'brk'...
warning: failed to download bundle from URI 'file:///home/learner/lab/bundles-and-backups/uris/mirror/gone.bundle'
status 0

$ git -C brk for-each-ref refs/bundles
d8cb441e75f1c61b75253727da3423b2b4006a63 commit	refs/bundles/heads/main

$ git -C brk config get fetch.bundleCreationToken
3
```

Every bundle URI failure is a warning, and the clone finishes the ordinary way. A uri that points at nothing gives two warnings — the download failed, then fetching objects from that uri failed — and the repository that comes out is a complete, correct clone with the seventh entry at its tip, because everything came from the Git server instead. That is the design: a bundle URI is an optimisation, and an optimisation that fails must not take the clone with it.

The second case shows how a file is identified. A file that is not a bundle is tried as a bundle list, which means parsed as config, which is why the complaint is about a bad config line in a temporary file under `.git/objects/bundles` — the random part of that name is rewritten by the `sed` here so the transcript stays comparable. Two warnings follow, the clone completes, and the temporary directory is left empty.

The third case is the interesting one for a provider. A list with one missing file warns about that file only; the bundles that were there are applied, the clone succeeds, and the recorded token is 3 — the highest token it actually got, not the 4 the list advertised. A client that fails to download one piece will try again for it next time rather than skipping forward, which is what you want from a watermark. [[hosting-and-transports]] has the server side of publishing files like these.

```task
id: bub-bootstrap-from-a-bundle
title: Bootstrap a clone from a bundle
goal: |
  `~/lab/bundles-and-backups/bootstrap` holds `yard`, the bare `srv.git` and a `mirror` directory. `mirror/old.bundle` is a complete bundle cut when `main` was three entries long.

  Clone `srv.git` over `file://` into a directory called `boot`, taking as much as possible from that bundle instead of from the server. Then write four files in the lab directory:

  - `bundleref.txt`: the full name of the ref the bundle left behind;
  - `bundletip.txt`: the one-line log of the commit that ref points at;
  - `tip.txt`: the one-line log of the clone's own `HEAD`;
  - `packs.txt`: how many pack files the clone ended up with.
hints:
  - 'A bundle URI has to be a URI, not a path: `--bundle-uri="file://$PWD/mirror/old.bundle"`, and the repository url wants `file://` too or the clone will take a local shortcut.'
  - '`git -C boot for-each-ref refs/bundles` prints the hidden refs; `git branch -a` will not show them.'
  - '`--format="%(refname)"` gives the ref name on its own.'
  - 'Pack files are `boot/.git/objects/pack/*.pack`, and there should be one for each side of the exchange.'
checks:
  - name: The bundle left a ref of its own
    run: "cd /home/learner/lab/bundles-and-backups/bootstrap && cat bundleref.txt"
    expect: "refs/bundles/heads/main"
  - name: Pointing at the bundle's idea of main
    run: "cd /home/learner/lab/bundles-and-backups/bootstrap && cat bundletip.txt"
    expect: "d903c96 yard: entry 3"
  - name: While the clone itself is up to date
    run: "cd /home/learner/lab/bundles-and-backups/bootstrap && cat tip.txt"
    expect: "9bb9d29 yard: entry 6"
  - name: Two packs, one from each side
    run: "cd /home/learner/lab/bundles-and-backups/bootstrap && cat packs.txt"
    expect: "2"
setup: |
  URI_DIR=/home/learner/lab/bundles-and-backups/bootstrap
  @include shared/uri-start.sh
solution: |
  cd ~/lab/bundles-and-backups/bootstrap
  git clone -q --bundle-uri="file://$PWD/mirror/old.bundle" "file://$PWD/srv.git" boot
  git -C boot for-each-ref --format="%(refname)" refs/bundles > bundleref.txt
  git -C boot log --oneline -1 refs/bundles/heads/main > bundletip.txt
  git -C boot log --oneline -1 > tip.txt
  ls boot/.git/objects/pack/*.pack | wc -l > packs.txt
  cat bundleref.txt bundletip.txt tip.txt packs.txt
```

```task
id: bub-record-the-list
title: Subscribe to a bundle list
goal: |
  `~/lab/bundles-and-backups/listed` holds the same lab, and `mirror/list.txt` is a bundle list naming both bundles with creation tokens.

  Clone `srv.git` over `file://` into a directory called `site`, using the list as the bundle URI, and then report what the clone recorded for next time. Write three files in the lab directory:

  - `token.txt`: the creation token the clone stored;
  - `uri.txt`: the bundle URI the clone stored, with everything before `mirror/` cut off;
  - `bundletip.txt`: the one-line log of the commit the hidden bundle ref points at.
hints:
  - 'Pass the list exactly as you would a bundle: `--bundle-uri="file://$PWD/mirror/list.txt"`.'
  - '`git -C site config get fetch.bundleCreationToken` and `git -C site config get fetch.bundleURI` read the two keys the clone writes.'
  - 'A `sed` expression like `s|.*/mirror/|mirror/|` trims the leading part of the url.'
  - 'With mode `all`, both bundles are applied, so the hidden ref is not where a single complete bundle would have left it.'
checks:
  - name: The token of the newest bundle it took
    run: "cd /home/learner/lab/bundles-and-backups/listed && cat token.txt"
    expect: "2"
  - name: And the list it will come back to
    run: "cd /home/learner/lab/bundles-and-backups/listed && cat uri.txt"
    expect: "mirror/list.txt"
  - name: Both bundles were applied
    run: "cd /home/learner/lab/bundles-and-backups/listed && cat bundletip.txt"
    expect: "9bb9d29 yard: entry 6"
  - name: The hidden ref matches what the server has
    run: "cd /home/learner/lab/bundles-and-backups/listed && test \"$(git -C site rev-parse refs/bundles/heads/main)\" = \"$(git -C srv.git rev-parse main)\" && echo same"
    expect: "same"
setup: |
  URI_DIR=/home/learner/lab/bundles-and-backups/listed
  @include shared/uri-start.sh
solution: |
  cd ~/lab/bundles-and-backups/listed
  git clone -q --bundle-uri="file://$PWD/mirror/list.txt" "file://$PWD/srv.git" site
  git -C site config get fetch.bundleCreationToken > token.txt
  git -C site config get fetch.bundleURI | sed "s|.*/mirror/|mirror/|" > uri.txt
  git -C site log --oneline -1 refs/bundles/heads/main > bundletip.txt
  cat token.txt uri.txt bundletip.txt
```

```task
id: bub-advertise-from-the-server
title: Advertise a bundle, and opt in to it
goal: |
  `~/lab/bundles-and-backups/advert` holds the same lab. Make `srv.git` offer `mirror/old.bundle` to anyone who clones it: a bundle list in the server repository's own config, with the format version, the mode that says a client needs every bundle, one bundle section whose id is `old`, and the upload-pack setting that turns the advertisement on.

  Then show that the client half is opt-in. Clone the same url twice over `file://`, into `plain` with no client setting and into `opted` with the setting turned on for that one command, and write two files in the lab directory:

  - `plain.txt`: how many refs under `refs/bundles` the first clone has;
  - `opted.txt`: the one-line log of the bundle ref in the second clone.
hints:
  - 'The server keys are `uploadpack.advertiseBundleURIs`, `bundle.version`, `bundle.mode` and `bundle.old.uri`, and the uri must be a `file://` URI.'
  - 'The client key is `transfer.bundleURI`, and `git -c transfer.bundleURI=true clone …` sets it for one command without writing it anywhere.'
  - '`git -C plain for-each-ref refs/bundles | wc -l` counts refs that are not there as readily as refs that are.'
checks:
  - name: The server advertises bundle uris
    run: "cd /home/learner/lab/bundles-and-backups/advert && git -C srv.git config get uploadpack.advertiseBundleURIs"
    expect: "true"
  - name: And names the bundle under the id old
    run: "cd /home/learner/lab/bundles-and-backups/advert && git -C srv.git config get bundle.old.uri | sed \"s|.*/mirror/|mirror/|\""
    expect: "mirror/old.bundle"
  - name: A client that does not ask gets nothing
    run: "cd /home/learner/lab/bundles-and-backups/advert && cat plain.txt"
    expect: "0"
  - name: A client that asks gets the bundle
    run: "cd /home/learner/lab/bundles-and-backups/advert && cat opted.txt"
    expect: "d903c96 yard: entry 3"
setup: |
  URI_DIR=/home/learner/lab/bundles-and-backups/advert
  @include shared/uri-start.sh
solution: |
  cd ~/lab/bundles-and-backups/advert
  git -C srv.git config set uploadpack.advertiseBundleURIs true
  git -C srv.git config set bundle.version 1
  git -C srv.git config set bundle.mode all
  git -C srv.git config set bundle.old.uri "file://$PWD/mirror/old.bundle"
  git clone -q "file://$PWD/srv.git" plain
  git -C plain for-each-ref refs/bundles | wc -l > plain.txt
  git -c transfer.bundleURI=true clone -q "file://$PWD/srv.git" opted
  git -C opted log --oneline -1 refs/bundles/heads/main > opted.txt
  cat plain.txt opted.txt
```

```task
id: bub-shallow-refuses
title: Find the combination Git refuses
goal: |
  `~/lab/bundles-and-backups/shallow` holds the same lab. Try to clone `srv.git` over `file://` into `deep` with both a depth of 1 and `mirror/old.bundle` as the bundle URI, which Git will not do, and record the refusal rather than working around it.

  Then clone the way that does work: a single-branch clone into `one`, with the same bundle URI. Write three files in the lab directory:

  - `fatal.txt`: everything the refused clone printed;
  - `status.txt`: its exit status;
  - `onetip.txt`: the one-line log of the bundle ref in `one`.
hints:
  - 'Redirect both streams and read the status straight after: `… > fatal.txt 2>&1; printf "%s\n" "$?" > status.txt`.'
  - 'The refusal names three options at once, which is worth reading: it is about shallow history in general, not about `--depth` in particular.'
  - '`--single-branch` is not a restriction on history, so it combines with a bundle URI without complaint.'
checks:
  - name: Git refused the combination
    run: "cd /home/learner/lab/bundles-and-backups/shallow && grep -c \"cannot be used together\" fatal.txt"
    expect: "1"
  - name: With a fatal status, before doing any work
    run: "cd /home/learner/lab/bundles-and-backups/shallow && cat status.txt"
    expect: "128"
  - name: The single-branch clone kept the bundle ref
    run: "cd /home/learner/lab/bundles-and-backups/shallow && cat onetip.txt"
    expect: "d903c96 yard: entry 3"
  - name: And it is not a shallow repository
    run: "cd /home/learner/lab/bundles-and-backups/shallow && git -C one rev-parse --is-shallow-repository"
    expect: "false"
setup: |
  URI_DIR=/home/learner/lab/bundles-and-backups/shallow
  @include shared/uri-start.sh
solution: |
  cd ~/lab/bundles-and-backups/shallow
  git clone --depth=1 --bundle-uri="file://$PWD/mirror/old.bundle" "file://$PWD/srv.git" deep > fatal.txt 2>&1; printf '%s\n' "$?" > status.txt
  git clone -q --single-branch --bundle-uri="file://$PWD/mirror/old.bundle" "file://$PWD/srv.git" one
  git -C one log --oneline -1 refs/bundles/heads/main > onetip.txt
  cat fatal.txt status.txt onetip.txt
```

```quiz
id: bub-hidden-refs
question: "After a clone with `--bundle-uri`, `git for-each-ref` shows `refs/bundles/heads/main` at an older commit than `refs/heads/main`. What is that ref for?"
options:
  - id: a
    text: "It records what arrived in the bundle, in a namespace `git branch -a` does not show — the clone then asked the server only for what was missing above it"
    correct: true
  - id: b
    text: "It is a leftover that should be deleted: the bundle's refs are only needed during the clone"
  - id: c
    text: "It is the tip of a shallow boundary created by the bundle"
  - id: d
    text: "It means the bundle was applied but the server fetch failed, so the clone is incomplete"
explanation: |
  The hidden hierarchy is how the clone keeps track of which history came from a file rather than from the protocol, and the object counts show the division of labour: in this lesson nine objects came out of the bundle and nine out of the server, for a repository identical to a plain clone's. Keeping the refs also makes the next bundle download cheap, since the client can say what it already has.
```

```quiz
id: bub-creation-token
question: "A clone made from a bundle list stores `fetch.bundleURI` and `fetch.bundleCreationToken = 2`. The provider then publishes a bundle with token 3 and adds it to the list. What does a plain `git fetch` do?"
options:
  - id: a
    text: "It reads the recorded list, downloads only bundles with a token strictly greater than 2, applies them, and raises the stored token to 3 — as well as doing the ordinary fetch from the server"
    correct: true
  - id: b
    text: "Nothing to do with bundles: only `git clone --bundle-uri` ever downloads them"
  - id: c
    text: "It downloads every bundle in the list again, because a fetch has no memory of what it took last time"
  - id: d
    text: "It replaces the remote with the bundle list, so later fetches never contact the server"
explanation: |
  The token is a watermark, which is what makes repeat fetches cheap for both ends: the provider adds files and bumps numbers, and each client downloads exactly the ones it has not seen. If a download fails, the token stays at the last value that actually landed, so the next fetch tries that file again instead of skipping past it. Changing `fetch.bundleURI` by hand means clearing `fetch.bundleCreationToken` as well, since the new provider's numbering has nothing to do with the old one's.
```

```quiz
id: bub-opt-in
question: "A server sets `uploadpack.advertiseBundleURIs` and a `bundle.*` list in its config. Which clients use it?"
options:
  - id: a
    text: "Only clients that set `transfer.bundleURI` to true — it defaults to false, so a plain clone ignores the advertisement entirely"
    correct: true
  - id: b
    text: "Every client, since the advertisement is part of the protocol"
  - id: c
    text: "Every client except those passing `--no-bundle-uri`"
  - id: d
    text: "Only clients on the same host as the server, because the uris are file paths"
explanation: |
  Downloading from a third party is a decision about where your objects come from, so Git makes it opt-in at the client. In this lesson `--no-bundle-uri` did *not* suppress the advertised bundle — the option governs a uri you pass yourself — while `-c transfer.bundleURI=false`, the default, declined it. Check with `git for-each-ref refs/bundles` rather than assuming either way.
```

```quiz
id: bub-failures-are-warnings
question: "A clone's bundle URI points at a file that does not exist. What happens?"
options:
  - id: a
    text: "Two warnings and a complete clone: everything comes from the Git server instead, and the exit status is 0"
    correct: true
  - id: b
    text: "The clone aborts with a fatal error and leaves no directory behind"
  - id: c
    text: "The clone succeeds but is missing the objects the bundle would have carried"
  - id: d
    text: "Git retries the uri until it times out, then aborts"
explanation: |
  A bundle URI is an optimisation, so a failure must not take the clone with it. The same is true of a file that is not a bundle — it gets tried as a bundle list, fails to parse as config, and warns — and of one missing file in an otherwise good list, where the bundles that were there are applied and the recorded token stays at the last one that landed. The failure mode to watch for is not a broken clone; it is a mirror that quietly stopped being used, which is why `refs/bundles` is worth looking at when a clone that should have been cheap was not.
```
