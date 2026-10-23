---
id: bundle-format-and-chain-validation
title: "Bundle format and prerequisite chains"
summary: "A bundle is a text header followed by a pack, and everything this module has relied on is visible in that header. This lesson reads `gitformat-bundle(5)` next to the bytes of real bundles, follows a prerequisite chain through a repository that walks forward one incremental at a time, watches a reader abort on a capability it does not know, and compares what `git ls-remote` advertises from a bundle against the repository restored from it."
minutes: 100
objectives:
  - "Read `git help format-bundle` and map each ABNF production onto bytes in a real bundle"
  - "Tell a v2 bundle from a v3 bundle by its signature line, and measure what the difference costs"
  - "Read a prerequisite line, including the comment a reader is required to ignore"
  - "Explain why a bundle's prerequisites are not a shallow boundary"
  - "Verify an incremental chain in order with `git bundle verify`, and read the two shapes of its output"
  - "Use `git bundle verify -q` and the command's exit status in a script"
  - "Watch `git bundle` abort on an unknown capability, and say why the format has no negotiation"
  - "Compare `git ls-remote` on a bundle with `git ls-remote` on the repository restored from it, peeled tags included"
sources:
  - title: "gitformat-bundle(5)"
    url: https://git-scm.com/docs/gitformat-bundle
  - title: "git-bundle(1), verify"
    url: https://git-scm.com/docs/git-bundle#Documentation/git-bundle.txt-verifyltfilegt
  - title: "git-ls-remote(1)"
    url: https://git-scm.com/docs/git-ls-remote
resources:
  - title: "gitformat-pack(5)"
    url: https://git-scm.com/docs/gitformat-pack
    kind: reference
    note: "The other half of every bundle: the header ends and a pack file begins."
  - title: "gitprotocol-common(5)"
    url: https://git-scm.com/docs/gitprotocol-common
    kind: reference
    note: "The ABNF conventions the bundle format description is written in."
---

## The depot

```console runnable
$ ls
depot
yard

$ git -C yard log --oneline --all
9bb9d29 yard: entry 6
7addc8f yard: entry 5
b7fc59c yard: entry 4
d903c96 yard: entry 3
c144726 yard: entry 2
ba1f4ae yard: entry 1

$ for f in depot/*.bundle; do printf "%6d  %s\n" "$(wc -c < $f)" "$f"; done
  1610  depot/allv2.bundle
  1630  depot/allv3.bundle
   765  depot/full.bundle
   644  depot/inc1.bundle
   619  depot/inc2.bundle
  1626  depot/odd.bundle

$ git -C yard bundle list-heads ../depot/full.bundle
c1447262cc27562b29ea63035c2eda5757a55d9e refs/heads/main
650cfb0be741958955f7e9b3a696fb3e4149f1f2 refs/tags/v1
c1447262cc27562b29ea63035c2eda5757a55d9e HEAD

$ git -C yard bundle list-heads ../depot/inc1.bundle
b7fc59c37f6d209a50d4435290d2b8b374628c19 refs/heads/main
```

Six bundles cut from one six-entry history, and they are the whole lesson:

- `full.bundle` is a complete bundle taken when `main` was at entry 2, with the tag `v1` and `HEAD` in it;
- `inc1.bundle` carries entries 3 and 4, `inc2.bundle` entries 5 and 6. Together with the full bundle they are a chain;
- `allv2.bundle` and `allv3.bundle` are the same complete history — all six entries — written in the two bundle versions;
- `odd.bundle` is a copy of `allv3.bundle` with one line of its header edited by hand, which is the only way to get the thing it demonstrates.

`git bundle list-heads` on the first two shows the difference between a complete bundle and an incremental one from the outside: three refs against one. The rest of the lesson is about what the file says on the inside.

## What the format says

```console runnable
$ MANWIDTH=78 git help format-bundle 2>/dev/null | col -bx | sed -n "/^DESCRIPTION/,/^FORMAT/p"
DESCRIPTION
       The Git bundle format is a format that represents both refs and Git
       objects. A bundle is a header in a format similar to git-show-ref(1)
       followed by a pack in *.pack format.

       The format is created and read by the git-bundle(1) command, and
       supported by e.g. git-fetch(1) and git-clone(1).

FORMAT

$ MANWIDTH=78 git help format-bundle 2>/dev/null | col -bx | sed -n "/^       A v2 bundle looks like this/,/^       A v3 bundle looks like this/p"
       A v2 bundle looks like this:

           bundle    = signature *prerequisite *reference LF pack
           signature = "# v2 git bundle" LF

           prerequisite = "-" obj-id SP comment LF
           comment      = *CHAR
           reference    = obj-id SP refname LF

           pack         = ... ; packfile

       A v3 bundle looks like this:

$ MANWIDTH=78 git help format-bundle 2>/dev/null | col -bx | sed -n "/^       A v3 bundle looks like this/,/^SEMANTICS/p"
       A v3 bundle looks like this:

           bundle    = signature *capability *prerequisite *reference LF pack
           signature = "# v3 git bundle" LF

           capability   = "@" key ["=" value] LF
           prerequisite = "-" obj-id SP comment LF
           comment      = *CHAR
           reference    = obj-id SP refname LF
           key          = 1*(ALPHA / DIGIT / "-")
           value        = *(%01-09 / %0b-FF)

           pack         = ... ; packfile

SEMANTICS

$ MANWIDTH=78 git help format-bundle 2>/dev/null | col -bx | sed -n "/^       o   \"Prerequisites\"/,/^       o   \"Pack\"/p"
       o   "Prerequisites" list the objects that are NOT included in the
           bundle and the reader of the bundle MUST already have, in order to
           use the data in the bundle. The objects stored in the bundle may
           refer to prerequisite objects and anything reachable from them
           (e.g. a tree object in the bundle can reference a blob that is
           reachable from a prerequisite) and/or expressed as a delta against
           prerequisite objects.

       o   "References" record the tips of the history graph, iow, what the
           reader of the bundle CAN "git fetch" from it.

       o   "Pack" is the pack data stream "git fetch" would send, if you
```

Four passages, and the first sentence is the whole design: *a header in a format similar to git-show-ref(1) followed by a pack in \*.pack format*. A bundle is not a new container. It is a few lines of ASCII glued to the front of exactly the pack stream a fetch would have sent, which is why `git fetch` and `git clone` can read one with no special code paths, and why [[packs-and-performance]] is the module that explains the second half of the file.

The two grammars differ by one production. A v2 bundle is a signature, prerequisites, references, a blank line and a pack; a v3 bundle is the same with capabilities allowed after the signature. Note the ordering rule hiding in the ABNF: capabilities come before prerequisites, which come before references, and the LF on its own is what separates the header from the pack.

The semantics are worth saying in plain words:

- a **prerequisite** is an object the bundle does *not* contain and the reader must already have. The pack inside may delta against it, which is exactly why an incremental bundle is small;
- a **reference** is a tip the reader can fetch from the file;
- the **pack** is "what a fetch would have sent" to a reader who already had the prerequisites.

The manual also disposes of a tempting confusion: *the prerequisites do not represent a shallow-clone boundary*. A repository restored from an incremental bundle has complete history below the prerequisite because it already had it; a shallow clone has a boundary it knows is a boundary. The two look alike in a diagram and behave nothing alike. [[sparse-and-partial]] is the module for the real thing.

## The header, byte for byte

```console runnable
$ sed -n "1,5p" depot/full.bundle
# v2 git bundle
c1447262cc27562b29ea63035c2eda5757a55d9e refs/heads/main
650cfb0be741958955f7e9b3a696fb3e4149f1f2 refs/tags/v1
c1447262cc27562b29ea63035c2eda5757a55d9e HEAD


$ sed -n "1,3p" depot/inc1.bundle
# v2 git bundle
-c1447262cc27562b29ea63035c2eda5757a55d9e yard: entry 2
b7fc59c37f6d209a50d4435290d2b8b374628c19 refs/heads/main

$ sed -n "1,3p" depot/inc2.bundle
# v2 git bundle
-b7fc59c37f6d209a50d4435290d2b8b374628c19 yard: entry 4
9bb9d2935ab5278f900b83e50fa41c5a11c4856f refs/heads/main

$ git -C yard log --oneline -1 b7fc59c
b7fc59c yard: entry 4

$ wc -c depot/allv2.bundle depot/allv3.bundle
1610 depot/allv2.bundle
1630 depot/allv3.bundle
3240 total

$ sed -n "1,2p" depot/allv2.bundle; sed -n "1,2p" depot/allv3.bundle
# v2 git bundle
9bb9d2935ab5278f900b83e50fa41c5a11c4856f refs/heads/main
# v3 git bundle
@object-format=sha1

$ head -c 56 depot/allv3.bundle | od -c -A d
0000000   #       v   3       g   i   t       b   u   n   d   l   e  \n
0000016   @   o   b   j   e   c   t   -   f   o   r   m   a   t   =   s
0000032   h   a   1  \n   9   b   b   9   d   2   9   3   5   a   b   5
0000048   2   7   8   f   9   0   0   b
0000056
```

Now the same productions in the files themselves.

`full.bundle` opens with `# v2 git bundle`, three reference lines, and an empty line — the LF from the grammar, where the pack begins. `sed` is enough to read it because the header really is text.

The incremental bundles each open with a prerequisite line, and it has all three parts the grammar promised: the `-` marker, the object id, and a comment. The comment here is the subject of the prerequisite commit, which `git bundle create` fills in as a courtesy — `yard: entry 2` for the first incremental, `yard: entry 4` for the second — and `git log` confirms it names the commit the id points at. A reader **must ignore** that text. It is a note for the human running `sed` on the file, and nothing in Git parses it; a bundle whose comment says something untrue is still a valid bundle.

Then the version comparison, which is as small as it looks: `allv2.bundle` is 1610 bytes and `allv3.bundle` is 1630. Twenty bytes, which is `@object-format=sha1` and its newline. Same history, same refs, same pack, one extra header line declaring the hash algorithm the ids are written in. `od -c` on the first fifty-six bytes shows the signature, the capability and the beginning of the first reference line exactly as the grammar lays them out.

That is the whole reason v3 exists: a sha-256 repository's bundle has to say so, and a v2 bundle has nowhere to say it.

## Capabilities, and no negotiation

```console runnable
$ MANWIDTH=78 git help format-bundle 2>/dev/null | col -bx | sed -n "/^CAPABILITIES/,/^GIT$/p"
CAPABILITIES
       Because there is no opportunity for negotiation, unknown capabilities
       cause git bundle to abort.

       o   object-format specifies the hash algorithm in use, and can take
           the same values as the extensions.objectFormat configuration
           value.

       o   filter specifies an object filter as in the --filter option in
           git-rev-list(1). The resulting pack-file must be marked as a
           .promisor pack-file after it is unbundled.

GIT

$ git bundle -h; print "status $?"
usage: git bundle create [-q | --quiet | --progress]
                         [--version=<version>] <file> <git-rev-list-args>
   or: git bundle verify [-q | --quiet] <file>
   or: git bundle list-heads <file> [<refname>...]
   or: git bundle unbundle [--progress] <file> [<refname>...]

status 129

$ sed -n "1,2p" depot/odd.bundle
# v3 git bundle
@frobnicate=yes

$ git -C yard bundle verify ../depot/odd.bundle; print "status $?"
error: unknown capability 'frobnicate=yes'
status 1

$ git -C yard bundle list-heads ../depot/odd.bundle; print "status $?"
error: unknown capability 'frobnicate=yes'
status 1

$ git clone depot/odd.bundle odd; print "status $?"
Cloning into 'odd'...
error: unknown capability 'frobnicate=yes'
error: unknown capability 'frobnicate=yes'
fatal: invalid gitfile format: /home/learner/lab/bundles-and-backups/chain/depot/odd.bundle
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.
status 128

$ ls -A odd 2>/dev/null; print "status $?"
status 2

$ rm -rf odd
```

Two capabilities are defined, and one sentence governs both: *because there is no opportunity for negotiation, unknown capabilities cause git bundle to abort*. Every other Git exchange has a round trip in which both ends say what they support, as [[protocols-and-negotiation]] describes at length. A file has nobody to talk to. So the rule is the only safe one available: if the header asks for something this Git does not understand, refuse the file rather than read half of it.

`object-format` is the one you will meet. `filter` is in the format for a partial-clone-style bundle, and note what `git bundle -h` says the porcelain accepts: `-q`, `--progress`, `--version`, and a file name. There is no `--filter` here. You cannot write a filtered bundle with this command, which makes the capability something a reader must cope with and a writer — this one, at least — cannot produce.

`odd.bundle` is how the abort looks. The file is a byte-for-byte copy of `allv3.bundle` with `@object-format=sha1` replaced by `@frobnicate=yes`, so the pack and every reference line are intact and only the header lies. All three readers refuse it the same way, at the same point, before touching the pack:

- `git bundle verify` prints `error: unknown capability 'frobnicate=yes'` and exits 1;
- `git bundle list-heads`, which only ever reads the header, the same;
- `git clone` prints the error twice — once per attempt to read the file — then `fatal: invalid gitfile format`, exits 128, and leaves no directory behind, which is why the `ls` that follows it fails with status 2.

Refusing a file you cannot fully understand is the right behaviour for a transport with no handshake, and it is worth remembering when a backup made by a newer Git refuses to open on an older one.

## Verifying a chain in order

```console runnable
$ git clone -q depot/full.bundle site; git -C site log --oneline -1
c144726 yard: entry 2

$ git -C site bundle verify ../depot/full.bundle; print "status $?"
../depot/full.bundle is okay
The bundle contains these 3 refs:
c1447262cc27562b29ea63035c2eda5757a55d9e refs/heads/main
650cfb0be741958955f7e9b3a696fb3e4149f1f2 refs/tags/v1
c1447262cc27562b29ea63035c2eda5757a55d9e HEAD
The bundle records a complete history.
The bundle uses this hash algorithm: sha1
status 0

$ git -C site bundle verify ../depot/inc1.bundle; print "status $?"
../depot/inc1.bundle is okay
The bundle contains this ref:
b7fc59c37f6d209a50d4435290d2b8b374628c19 refs/heads/main
The bundle requires this ref:
c1447262cc27562b29ea63035c2eda5757a55d9e
The bundle uses this hash algorithm: sha1
status 0

$ git -C site bundle verify ../depot/inc2.bundle; print "status $?"
error: Repository lacks these prerequisite commits:
error: b7fc59c37f6d209a50d4435290d2b8b374628c19
status 1

$ git -C site fetch -q ../depot/inc1.bundle main && git -C site merge -q --ff-only FETCH_HEAD; git -C site log --oneline -1
b7fc59c yard: entry 4

$ git -C site bundle verify ../depot/inc2.bundle; print "status $?"
../depot/inc2.bundle is okay
The bundle contains this ref:
9bb9d2935ab5278f900b83e50fa41c5a11c4856f refs/heads/main
The bundle requires this ref:
b7fc59c37f6d209a50d4435290d2b8b374628c19
The bundle uses this hash algorithm: sha1
status 0

$ git -C site bundle verify -q ../depot/inc2.bundle; print "status $?"
../depot/inc2.bundle is okay
status 0

$ git -C site fetch -q ../depot/inc2.bundle main && git -C site merge -q --ff-only FETCH_HEAD; git -C site log --oneline -1
9bb9d29 yard: entry 6

$ cd /home/learner && git bundle verify lab/bundles-and-backups/chain/depot/allv3.bundle; print "status $?"
error: need a repository to verify a bundle
status 1

$ cd /home/learner/lab/bundles-and-backups/chain; pwd
/home/learner/lab/bundles-and-backups/chain
```

`git bundle verify` is the command this module has leaned on, and here it is against a repository that moves. `site` is a clone of the full bundle, so it starts at entry 2.

Read the two shapes of the output:

- for a complete bundle it lists the refs and adds `The bundle records a complete history.` — no prerequisites, usable by anybody, including an empty repository;
- for an incremental it lists the ref it carries and then `The bundle requires this ref:` with the prerequisite id. That is a statement about *this* repository: the check passed because `site` has `c1447262`.

`inc2.bundle` against the same repository fails, and the wording is the clearest error message in the whole module: `error: Repository lacks these prerequisite commits:` followed by the id, exit status 1. Nothing is missing from the file; the reader is simply not ready for it.

Then `site` applies `inc1`, moves to entry 4, and the same `verify` on `inc2` now passes. Nothing about the bundle changed. **A bundle verifies against a repository, not in the abstract** — which is why a restore procedure verifies each link of a chain at the moment it is about to apply it, and not all of them up front.

Two practical details:

- `-q` prints the `is okay` line and nothing else, which is what you want in a script that is about to branch on the result. The exit status is the real interface: zero for usable, non-zero for not;
- run `git bundle verify` outside a repository and it says `error: need a repository to verify a bundle` and exits 1. There is no such thing as verifying a bundle on its own. `git bundle list-heads` is the command for reading a file you have no repository for.

## What a bundle advertises

```console runnable
$ git clone -q --mirror depot/full.bundle srv.git

$ git ls-remote depot/full.bundle
c1447262cc27562b29ea63035c2eda5757a55d9e	HEAD
650cfb0be741958955f7e9b3a696fb3e4149f1f2	refs/tags/v1
c1447262cc27562b29ea63035c2eda5757a55d9e	refs/heads/main

$ git ls-remote srv.git
c1447262cc27562b29ea63035c2eda5757a55d9e	HEAD
c1447262cc27562b29ea63035c2eda5757a55d9e	refs/heads/main
650cfb0be741958955f7e9b3a696fb3e4149f1f2	refs/tags/v1
c1447262cc27562b29ea63035c2eda5757a55d9e	refs/tags/v1^{}

$ git ls-remote depot/inc1.bundle
b7fc59c37f6d209a50d4435290d2b8b374628c19	refs/heads/main

$ git ls-remote --heads srv.git; git ls-remote --tags srv.git
c1447262cc27562b29ea63035c2eda5757a55d9e	refs/heads/main
650cfb0be741958955f7e9b3a696fb3e4149f1f2	refs/tags/v1
c1447262cc27562b29ea63035c2eda5757a55d9e	refs/tags/v1^{}

$ git ls-remote ./site
9bb9d2935ab5278f900b83e50fa41c5a11c4856f	HEAD
9bb9d2935ab5278f900b83e50fa41c5a11c4856f	refs/heads/main
c1447262cc27562b29ea63035c2eda5757a55d9e	refs/remotes/origin/HEAD
c1447262cc27562b29ea63035c2eda5757a55d9e	refs/remotes/origin/main
650cfb0be741958955f7e9b3a696fb3e4149f1f2	refs/tags/v1
c1447262cc27562b29ea63035c2eda5757a55d9e	refs/tags/v1^{}

$ git ls-remote depot/full.bundle | cut -f2 | sort > a.txt; git -C yard bundle list-heads ../depot/full.bundle | cut -d" " -f2 | sort > b.txt; diff a.txt b.txt && print identical
identical
```

The last comparison. A bundle is a transport, so `git ls-remote` works on one, and that makes it easy to put the file and the repository restored from it side by side.

`git ls-remote depot/full.bundle` lists three things: `HEAD`, the tag and the branch. `git ls-remote srv.git`, the mirror restored from exactly that file, lists four — the same three, and `refs/tags/v1^{}`. The extra line is the *peeled* tag: the annotated tag object is `650cfb0`, and the commit it points at is `c1447262`, and a real repository advertises both so a client can decide what it wants without fetching the tag object first. A bundle's header has no production for a peeled tag, so the bundle does not offer one. The objects are all in the pack either way; the advertisement is thinner.

The rest lines up:

- `git ls-remote` on an incremental lists the one ref it carries, and says nothing at all about the prerequisite. An incremental bundle looks, from the outside, exactly like a tiny repository;
- `--heads` and `--tags` filter a bundle's advertisement the same way they filter a server's;
- `git ls-remote` on `site` — an ordinary non-bare clone — lists its remote-tracking refs too, because they are refs in that repository like any other;
- and the last command proves the obvious thing worth proving: the names `ls-remote` advertises from a bundle and the names `git bundle list-heads` reads out of its header are the same set. The orders differ, so both lists are sorted before `diff` compares them. The two commands read the same header through different code: one over the transport machinery, one directly.

[[hosting-and-transports]] is the module for `ls-remote` against a real server, where the same output comes from a process on the other side of a network instead of a file on a disk.

## Where the module lands

Six lessons back, a bundle was a file you could copy onto a memory stick. It is still that, and now it is also a format you can read: a header that names what it carries and what it needs, and a pack that is the same bytes a fetch would have sent.

The four habits worth keeping from the module are small:

1. cut incrementals with ranges whose right-hand side is a ref, and keep the chain in order;
2. verify each link against the repository that is about to apply it, and branch on the exit status;
3. restore a backup bundle with `--mirror`, so no ref hierarchy is quietly dropped;
4. write down what a bundle does not carry — hooks, config, reflogs, LFS objects, submodule repositories, anybody's uncommitted work — and back those up separately.

```task
id: bfc-read-the-header
title: Read a bundle header with sed
goal: |
  `~/lab/bundles-and-backups/header` holds `yard` and a `depot` of bundles. A bundle's header is text, so no Git command is needed for any of this.

  Write four files in the lab directory, each one line:

  - `pre.txt`: the prerequisite object id in `depot/inc2.bundle`, the forty hexadecimal characters alone;
  - `comment.txt`: the comment that follows it on the same line;
  - `caps.txt`: the capability line of `depot/allv3.bundle`, including its `@`;
  - `delta.txt`: how many bytes larger `depot/allv3.bundle` is than `depot/allv2.bundle`.
hints:
  - 'The prerequisite is the second line of the file, and the grammar is `"-" obj-id SP comment`.'
  - '`cut -c2-41` takes the id out of that line; `cut -c43-` takes everything after the space.'
  - 'A v3 bundle has its capabilities on the lines after the signature.'
  - 'Shell arithmetic does the subtraction: `$(( $(wc -c < a) - $(wc -c < b) ))`.'
checks:
  - name: The prerequisite id, on its own
    run: "cd /home/learner/lab/bundles-and-backups/header && cat pre.txt"
    expect: "b7fc59c37f6d209a50d4435290d2b8b374628c19"
  - name: The comment a reader must ignore
    run: "cd /home/learner/lab/bundles-and-backups/header && cat comment.txt"
    expect: "yard: entry 4"
  - name: The capability the v3 format carries
    run: "cd /home/learner/lab/bundles-and-backups/header && cat caps.txt"
    expect: "@object-format=sha1"
  - name: Which costs exactly its own line
    run: "cd /home/learner/lab/bundles-and-backups/header && cat delta.txt"
    expect: "20"
setup: |
  CHAIN_DIR=/home/learner/lab/bundles-and-backups/header
  @include shared/chain-start.sh
solution: |
  cd ~/lab/bundles-and-backups/header
  sed -n 2p depot/inc2.bundle | cut -c2-41 > pre.txt
  sed -n 2p depot/inc2.bundle | cut -c43- > comment.txt
  sed -n 2p depot/allv3.bundle > caps.txt
  printf '%s\n' "$(( $(wc -c < depot/allv3.bundle) - $(wc -c < depot/allv2.bundle) ))" > delta.txt
```

```task
id: bfc-verify-in-order
title: Verify a chain one link at a time
goal: |
  `~/lab/bundles-and-backups/ordered` holds `yard` and a `depot` with a complete bundle taken at entry 2 and two incrementals that carry it to entry 6.

  Clone `depot/full.bundle` into `site`, then walk the chain, recording what `git bundle verify` says *at each stage* rather than all at once. Write three files in the lab directory, each holding the single word `okay` if the verification succeeded or `missing` if it did not:

  - `v1.txt`: `depot/inc1.bundle` checked against the fresh clone;
  - `v2.txt`: `depot/inc2.bundle` checked against that same fresh clone, before anything is applied;
  - `v3.txt`: `depot/inc2.bundle` checked again after `inc1.bundle` has been applied.

  Then apply the second incremental too, so that `site` ends at entry 6.
hints:
  - 'The exit status is the interface: `if git -C site bundle verify ../depot/inc1.bundle > /dev/null 2>&1; then ... else ... fi`.'
  - 'Paths inside `git -C site` are relative to `site`, so a bundle in the lab directory is `../depot/...`.'
  - 'Applying an incremental is a fetch and a fast-forward merge, as in the air-gapped lesson.'
  - 'Do the three verifications in the order the file names suggest; the second one is supposed to fail.'
checks:
  - name: The first incremental fits the fresh clone
    run: "cd /home/learner/lab/bundles-and-backups/ordered && cat v1.txt"
    expect: "okay"
  - name: The second one does not, yet
    run: "cd /home/learner/lab/bundles-and-backups/ordered && cat v2.txt"
    expect: "missing"
  - name: And does once the first is applied
    run: "cd /home/learner/lab/bundles-and-backups/ordered && cat v3.txt"
    expect: "okay"
  - name: The repository ends at the last entry
    run: "cd /home/learner/lab/bundles-and-backups/ordered && git -C site log --oneline -1"
    expect: "9bb9d29 yard: entry 6"
setup: |
  CHAIN_DIR=/home/learner/lab/bundles-and-backups/ordered
  @include shared/chain-start.sh
solution: |
  cd ~/lab/bundles-and-backups/ordered
  git clone -q depot/full.bundle site
  if git -C site bundle verify ../depot/inc1.bundle > /dev/null 2>&1; then
    printf 'okay\n' > v1.txt
  else
    printf 'missing\n' > v1.txt
  fi
  if git -C site bundle verify ../depot/inc2.bundle > /dev/null 2>&1; then
    printf 'okay\n' > v2.txt
  else
    printf 'missing\n' > v2.txt
  fi
  git -C site fetch -q ../depot/inc1.bundle main
  git -C site merge -q --ff-only FETCH_HEAD
  if git -C site bundle verify ../depot/inc2.bundle > /dev/null 2>&1; then
    printf 'okay\n' > v3.txt
  else
    printf 'missing\n' > v3.txt
  fi
  git -C site fetch -q ../depot/inc2.bundle main
  git -C site merge -q --ff-only FETCH_HEAD
```

```task
id: bfc-unknown-capability
title: Watch a reader refuse a capability it does not know
goal: |
  `~/lab/bundles-and-backups/broken` holds `yard` and a `depot` in which `odd.bundle` is a copy of `allv3.bundle` with one header line edited by hand. Everything else in the file — every reference line and the whole pack — is untouched.

  Find out how the readers react, and write four files in the lab directory:

  - `status.txt`: the exit status of `git bundle verify` on `depot/odd.bundle`;
  - `error.txt`: the error message that verification printed, exactly as it printed it;
  - `good.txt`: the exit status of the same verification on `depot/allv3.bundle`;
  - `clone.txt`: the single word `refused` if a clone of `depot/odd.bundle` fails, or `cloned` if it succeeds.
hints:
  - 'Verification needs a repository to verify against, and the lab has `yard`.'
  - 'The message goes to the error stream, so redirect it there: `2> error.txt`, and keep the normal output out of the file.'
  - 'Record the status immediately after the command, while `$?` still belongs to it.'
  - 'Clone into a directory of your own choosing; the point is only whether the command succeeds.'
checks:
  - name: Verification refuses the file
    run: "cd /home/learner/lab/bundles-and-backups/broken && cat status.txt"
    expect: "1"
  - name: And says exactly why
    run: "cd /home/learner/lab/bundles-and-backups/broken && cat error.txt"
    expect: "error: unknown capability 'frobnicate=yes'"
  - name: The untouched bundle is fine
    run: "cd /home/learner/lab/bundles-and-backups/broken && cat good.txt"
    expect: "0"
  - name: And a clone will not read it either
    run: "cd /home/learner/lab/bundles-and-backups/broken && cat clone.txt"
    expect: "refused"
setup: |
  CHAIN_DIR=/home/learner/lab/bundles-and-backups/broken
  @include shared/chain-start.sh
solution: |
  cd ~/lab/bundles-and-backups/broken
  git -C yard bundle verify ../depot/odd.bundle > /dev/null 2> error.txt
  printf '%s\n' "$?" > status.txt
  git -C yard bundle verify ../depot/allv3.bundle > /dev/null 2>&1
  printf '%s\n' "$?" > good.txt
  if git clone -q depot/odd.bundle fromodd > /dev/null 2>&1; then
    printf 'cloned\n' > clone.txt
  else
    printf 'refused\n' > clone.txt
  fi
```

```task
id: bfc-advertised-heads
title: Compare the advertisement with the restore
goal: |
  `~/lab/bundles-and-backups/peeled` holds `yard` and a `depot`. `depot/full.bundle` is a complete bundle with an annotated tag in it.

  Restore that bundle into a bare `srv.git` in the lab directory, keeping every ref hierarchy, then compare what the two things advertise. Write two files, each a single number:

  - `peeled.txt`: how many lines of the restored repository's advertisement name a peeled tag;
  - `bpeeled.txt`: how many lines of the bundle's own advertisement do.

  Leave `srv.git` in place for the remaining checks.
hints:
  - '`git ls-remote` works on a bundle file and on a repository, which is what makes them comparable.'
  - 'A peeled line ends in `^{}`, so `grep "\^{}" | wc -l` counts them and prints a number whether or not there are any.'
  - 'The restore wants the clone option whose refspec is every ref, as in the backup lessons.'
  - 'Do not fetch or push anything: both numbers come from the advertisement alone.'
checks:
  - name: The repository advertises its peeled tag
    run: "cd /home/learner/lab/bundles-and-backups/peeled && cat peeled.txt"
    expect: "1"
  - name: The bundle has no line for one
    run: "cd /home/learner/lab/bundles-and-backups/peeled && cat bpeeled.txt"
    expect: "0"
  - name: Both tag lines come from the repository
    run: "cd /home/learner/lab/bundles-and-backups/peeled && git ls-remote --tags srv.git | cut -f2 | xargs"
    expect: "refs/tags/v1 refs/tags/v1^{}"
  - name: And the restore sits where the bundle was cut
    run: "cd /home/learner/lab/bundles-and-backups/peeled && git -C srv.git rev-parse main"
    expect: "c1447262cc27562b29ea63035c2eda5757a55d9e"
setup: |
  CHAIN_DIR=/home/learner/lab/bundles-and-backups/peeled
  @include shared/chain-start.sh
solution: |
  cd ~/lab/bundles-and-backups/peeled
  git clone -q --mirror depot/full.bundle srv.git
  git ls-remote srv.git | grep "\^{}" | wc -l > peeled.txt
  git ls-remote depot/full.bundle | grep "\^{}" | wc -l > bpeeled.txt
```

```quiz
id: bfc-twenty-bytes
question: "Two bundles of the same six-entry history differ by twenty bytes: 1610 for the v2 file and 1630 for the v3 one. What are the twenty bytes, and what are they for?"
options:
  - id: a
    text: "The line `@object-format=sha1` and its newline — a v3 capability that names the hash algorithm the object ids are written in, which a v2 header has no way to express"
    correct: true
  - id: b
    text: "A checksum trailer that lets `git bundle verify` detect truncation without reading the pack"
  - id: c
    text: "A second copy of the signature line, kept for readers that only understand v2"
  - id: d
    text: "The prerequisite list, which v2 bundles store inside the pack instead of in the header"
explanation: |
  Same refs, same pack, one extra header line. That line is the whole reason the v3 format exists: a repository using sha-256 has to say so in its bundles, and the v2 grammar is a signature, prerequisites and references with nowhere to put a declaration. Everything else about reading the two files is identical, which is why `sed` and `od` are enough to tell them apart.
```

```quiz
id: bfc-verify-is-relative
question: "`git bundle verify inc2.bundle` in a repository prints `error: Repository lacks these prerequisite commits:` and exits 1. You apply `inc1.bundle` and run the identical command again: it prints `is okay` and exits 0. What changed?"
options:
  - id: a
    text: "The repository. A bundle is verified against the repository in front of it, so the same file is unusable before its prerequisite is present and usable afterwards"
    correct: true
  - id: b
    text: "The bundle was repaired by the fetch, which rewrote its header to drop the prerequisite"
  - id: c
    text: "The first run was a false negative caused by the missing object being packed rather than loose"
  - id: d
    text: "Nothing changed; `verify` is non-deterministic and should be run with `--strict`"
explanation: |
  The file is a constant: a pack plus a header that names what the reader must already have. Verification is a question about the reader, which is why a restore procedure checks each link of a chain at the moment it is about to apply it rather than checking the whole chain up front, and why the exit status — not the text — is the thing a script should branch on. `-q` exists for exactly that script.
```

```quiz
id: bfc-no-negotiation
question: "A v3 bundle whose header says `@frobnicate=yes` is refused by `git bundle verify`, by `git bundle list-heads` and by `git clone`, all with `error: unknown capability 'frobnicate=yes'`, even though its pack is intact. Why is refusing the right behaviour?"
options:
  - id: a
    text: "A file has no round trip in which the two ends agree on what they support, so a reader that met an unknown capability could not know what it was being asked to do — the format says unknown capabilities abort"
    correct: true
  - id: b
    text: "The capability line is part of the pack checksum, so an edited header makes the pack unreadable"
  - id: c
    text: "Only `git clone` truly needs to refuse; `verify` and `list-heads` are being over-cautious"
  - id: d
    text: "Git refuses any bundle it did not write itself, which is what the capability list records"
explanation: |
  Every other Git exchange begins with both sides advertising what they can do. A bundle is read long after its writer has gone, so there is nobody to ask, and the manual states the consequence plainly: because there is no opportunity for negotiation, unknown capabilities cause `git bundle` to abort. Note where the refusal happens — before the pack is touched, which is why the clone leaves no directory behind. A capability is a requirement, not a hint.
```

```quiz
id: bfc-peeled-advertisement
question: "`git ls-remote` on a complete bundle lists `HEAD`, `refs/heads/main` and `refs/tags/v1`. On the mirror restored from that same bundle it lists those three and `refs/tags/v1^{}`. Where did the fourth line come from?"
options:
  - id: a
    text: "It is the peeled tag: a repository advertises the commit an annotated tag points at as well as the tag object, and the bundle header has no production for that line"
    correct: true
  - id: b
    text: "The restore created a lightweight tag beside the annotated one"
  - id: c
    text: "The mirror clone fetched the tag's target from somewhere else, so it has an object the bundle did not"
  - id: d
    text: "`^{}` marks a ref that failed to restore and is advertised as a placeholder"
explanation: |
  The objects are identical on both sides — the annotated tag object and the commit it names are in the pack either way. What differs is the advertisement: a server peels its tags so a client can see what a tag resolves to without fetching the tag object first, and the bundle format has no line for it. Checking the names rather than the lines shows the two sources agree: `git ls-remote` on the bundle and `git bundle list-heads` on the same file, both sorted, are the same set.
```
