---
id: web-frontends-and-hosted-options
title: GitWeb, GitLab and hosted options
summary: "A hosting service is five separate things stacked on one repository: a transport, a browser, an issue tracker, a review tool and an access list. Only the first is Git. This lesson takes the stack apart on one machine — it reads GitWeb's own page table and the files it reads, runs the command behind each of its pages, invents the review refs a service invents, presses the merge button by hand, and shows what a mirror of the repository does and does not carry."
minutes: 50
objectives:
  - "Separate the five layers a hosting service offers and say which of them Git provides"
  - "Explain what GitWeb is, what it needs to run, and what it adds to a repository"
  - "Name the files and config keys a front end reads beside the objects"
  - "Match a front end's pages to the Git commands that produce them"
  - "Explain what refs/pull/<n>/head is, who writes it, and how to fetch one"
  - "Say what a mirror clone carries from a hosted repository and what it leaves behind"
  - "Produce a merge commit the way a merge button does, and read its two parents"
sources:
  - title: "Pro Git, GitWeb"
    url: https://git-scm.com/book/en/v2/Git-on-the-Server-GitWeb
  - title: "Pro Git, GitLab"
    url: https://git-scm.com/book/en/v2/Git-on-the-Server-GitLab
  - title: "gitweb(1)"
    url: https://git-scm.com/docs/gitweb
resources:
  - title: "gitweb.conf(5)"
    url: https://git-scm.com/docs/gitweb.conf
    kind: reference
    note: "Every setting a GitWeb installation has, including the project root and the snapshot formats."
  - title: "git-instaweb(1)"
    url: https://git-scm.com/docs/git-instaweb
    kind: reference
    note: "The one command that starts GitWeb over a repository, when a supported web server is installed."
---

## What a hosting service actually is

Paste a repository URL into a browser and you get a page with the commits on it, an issue tracker, a review tool, a list of people who may push, and a button that merges. It is easy to read all of that as *Git*, and then to be surprised when a migration loses half of it.

It is five separate things, and they come apart cleanly:

- the **transport**, which moves objects and refs — SSH, HTTP, the Git protocol, a filesystem path;
- **browsing**, a program that reads the repository and renders pages;
- **issues**, which are rows in the service's database and have nothing to do with the repository;
- **review**, which is a comparison of two refs, plus comments that again live in the database;
- **access management**, which is the server deciding who may read and who may write.

Git gives you the first one, and everything a reader needs for the second and the fourth. The rest is the service's own software, and the Git part of it is usually two or three extra refs. This lesson takes the stack apart on one machine, so that the next time you read a project page you know which layer each thing you are looking at belongs to.

## The repository, and all of it

```console runnable
$ pwd
/home/learner/lab/hosting-and-transports/web

$ ls -A
work

$ ls /srv/git/web
yard.git

$ git ls-remote /srv/git/web/yard.git
de89a7547f7265cea3ddbcb0de8d3681aa58dfa2	HEAD
de89a7547f7265cea3ddbcb0de8d3681aa58dfa2	refs/heads/main
abc6ed1471a60f0385bdff66812618dc69a89ffd	refs/heads/specials
a0c45970f636d8fe1969a04fb71baaf41a3fabc1	refs/tags/v1
4169e743a09ad64089a9dd069be5fad0e65eef23	refs/tags/v1^{}

$ ls -A /srv/git/web/yard.git
HEAD
config
description
hooks
info
objects
refs
```

One bare repository, and `git ls-remote` is the whole of what the transport exposes: a `HEAD`, two branches, a tag and the commit the tag points at. No issues, no reviews, no users, no description of what the project is — none of that is a ref, so none of it can come down a transport.

Inside, the seven entries every bare repository has. Everything a front end knows comes from these, which is why any front end can read any repository.

## A front end is a program that reads it

Git ships one: GitWeb, a Perl CGI program, which is what `git.kernel.org` ran for years and what `git instaweb` starts.

```console runnable
$ ls -A /usr/share/gitweb
gitweb.cgi
index.cgi
static

$ sed -n '/^our %actions = (/,/^);/p' /usr/share/gitweb/gitweb.cgi
our %actions = (
	"blame" => \&git_blame,
	"blame_incremental" => \&git_blame_incremental,
	"blame_data" => \&git_blame_data,
	"blobdiff" => \&git_blobdiff,
	"blobdiff_plain" => \&git_blobdiff_plain,
	"blob" => \&git_blob,
	"blob_plain" => \&git_blob_plain,
	"commitdiff" => \&git_commitdiff,
	"commitdiff_plain" => \&git_commitdiff_plain,
	"commit" => \&git_commit,
	"forks" => \&git_forks,
	"heads" => \&git_heads,
	"history" => \&git_history,
	"log" => \&git_log,
	"patch" => \&git_patch,
	"patches" => \&git_patches,
	"remotes" => \&git_remotes,
	"rss" => \&git_rss,
	"atom" => \&git_atom,
	"search" => \&git_search,
	"search_help" => \&git_search_help,
	"shortlog" => \&git_shortlog,
	"summary" => \&git_summary,
	"tag" => \&git_tag,
	"tags" => \&git_tags,
	"tree" => \&git_tree,
	"snapshot" => \&git_snapshot,
	"object" => \&git_object,
	# those below don't need $project
	"opml" => \&git_opml,
	"project_list" => \&git_project_list,
	"project_index" => \&git_project_index,
);

$ git instaweb -h 2>&1 | head -8
usage: git instaweb [options] (--start | --stop | --restart)

    -l, --[no-]local      only bind on 127.0.0.1
    -p, --[no-]port ...   the port to bind to
    -d, --[no-]httpd ...  the command to launch
    -b, --[no-]browser ...
                          the browser to launch
    -m, --[no-]module-path ...

$ perl -MCGI -e 1
Can't locate CGI.pm in @INC (you may need to install the CGI module) (@INC entries checked: /etc/perl /usr/local/lib/aarch64-linux-gnu/perl/5.40.1 /usr/local/share/perl/5.40.1 /usr/lib/aarch64-linux-gnu/perl5/5.40 /usr/share/perl5 /usr/lib/aarch64-linux-gnu/perl-base /usr/lib/aarch64-linux-gnu/perl/5.40 /usr/share/perl/5.40 /usr/local/lib/site_perl).
BEGIN failed--compilation aborted.
```

The table is the front end. Every page GitWeb can produce is a key in `%actions`, and the key is the `a=` parameter in the URL: `?p=yard.git;a=summary` is the summary page, `a=shortlog` the commit list, `a=blob_plain` a file as it is, `a=snapshot` a tarball, `a=atom` a feed. Thirty-two pages, and not one of them writes anything.

`git instaweb` is the command that puts it in front of a repository — it writes a configuration for lighttpd, Apache or one of the others, points it at `gitweb.cgi`, and opens a browser. It needs one of those web servers installed, and GitWeb itself needs Perl's `CGI` module, which this machine does not have; that is what the last command says. On a host you would install the distribution's `gitweb` package, which brings the module with it, and serve `gitweb.cgi` as a CGI program the same way the previous two lessons served `git-http-backend`.

So instead of running it, read it. Everything below is a page of GitWeb's, and the command underneath it — which you can run on any repository, with no web server at all.

## What the project list reads

A front end needs a few things a repository does not care about: what the project is called, who owns it, and what URL to clone from. Git has conventions for all three.

```console runnable
$ cat /srv/git/web/yard.git/description
Unnamed repository; edit this file 'description' to name the repository.

$ printf 'The yard book, the oven list and the specials board.\n' > /srv/git/web/yard.git/description

$ git -C /srv/git/web/yard.git config set gitweb.owner 'Day Baker'

$ printf '/srv/git/web/yard.git\n' > /srv/git/web/yard.git/cloneurl

$ sed -n '/^sub git_get_file_or_project_config/,/^}/p' /usr/share/gitweb/gitweb.cgi
sub git_get_file_or_project_config {
	my ($path, $name) = @_;

	$git_dir = "$projectroot/$path";
	open my $fd, '<', "$git_dir/$name"
		or return git_get_project_config($name);
	my $conf = <$fd>;
	close $fd;
	if (defined $conf) {
		chomp $conf;
	}
	return $conf;
}

$ grep -n 'gitweb.$key' /usr/share/gitweb/gitweb.cgi
2866:	return unless exists $config{"gitweb.$key"};
2870:		return $config{"gitweb.$key"};
2873:		return config_to_bool($config{"gitweb.$key"}) ? 'true' : 'false';
2875:		return config_to_int($config{"gitweb.$key"});
2877:	return $config{"gitweb.$key"};

$ grep -n 'cloneurl' /usr/share/gitweb/gitweb.cgi
3089:	open my $fd, '<', "$git_dir/cloneurl"
6629:	# use per project git URL list in $projectroot/$project/cloneurl
```

The `description` file is the one every repository starts with, holding the sentence that asks you to replace it. That sentence is on thousands of public project pages, and this is why: nobody edited the file.

GitWeb's own code says where each field comes from. `git_get_file_or_project_config` opens a file named after the field inside the repository, and if there is no such file it falls back to the configuration — and `git_get_project_config` strips a `gitweb.` prefix, so the key for `owner` is `gitweb.owner`. `cloneurl` is a file too, one URL per line, which is what fills the *clone this* box. None of it affects a single object: a front end that shows the wrong description still serves the right history.

## The pages, and the commands behind them

```console runnable
$ git -C /srv/git/web/yard.git log -3 --format="%h  %ad  %an  %s" --date=short
de89a75  2026-09-22  Day Baker  Note the gate hour
4169e74  2026-09-21  Night Baker  Add the oven list
2f5f3fb  2026-09-20  Day Baker  Start the yard book

$ git -C /srv/git/web/yard.git for-each-ref --format="%(refname:short)  %(objectname:short)  %(contents:subject)" refs/heads
main  de89a75  Note the gate hour
specials  abc6ed1  Add Tuesday to the board

$ git -C /srv/git/web/yard.git for-each-ref --format="%(refname:short)  %(objectname:short)  %(contents:subject)" refs/tags
v1  a0c4597  First full week

$ git -C /srv/git/web/yard.git shortlog -sne main specials
     3	Day Baker <day@example.com>
     2	Night Baker <night@example.com>
```

Four pages, four commands. The summary page is `git log` with a format; the heads page and the tags page are `git for-each-ref` over one namespace each; the contributors list is `git shortlog -sne`, which groups by author and counts.

That is the whole trick of a browsing front end. It does not have an index of your project, and it does not keep a copy — it runs the same commands you would run, on the same repository, and turns the output into HTML. A page that is slow is a command that is slow, which is why hosted services keep caches in front of exactly these.

## The tree and the file

```console runnable
$ git -C /srv/git/web/yard.git ls-tree -r --name-only main
oven.md
yard.md

$ git -C /srv/git/web/yard.git show main:yard.md
The yard opens at five.
The gate is locked at nine.

$ git -C /srv/git/web/yard.git cat-file -s main:yard.md
52
```

`a=tree` is `git ls-tree`, and `a=blob_plain` is `git show <rev>:<path>` — the raw file at a revision, which is what *raw* links give you and what a build script downloads. The size is `git cat-file -s`, read from the object header rather than by measuring the file, because nothing was ever written to disk.

Note what the revision is: a commit, not a branch tip that might move while you read it. A link to a file on a branch means something different tomorrow; a link to a file at a commit never changes. Every front end offers both, and the second is the one to paste into an issue.

## The download button

```console runnable
$ git -C /srv/git/web/yard.git archive --format=tar.gz --prefix=yard-v1/ v1 > yard-v1.tar.gz

$ tar tzf yard-v1.tar.gz
yard-v1/
yard-v1/oven.md
yard-v1/yard.md

$ tar xzOf yard-v1.tar.gz yard-v1/oven.md
Deck oven: 40 minutes
Rack oven: 25 minutes
```

`a=snapshot` is `git archive`, and so is every *Download ZIP* and *Download tar.gz* on every hosting service. `--prefix` is the directory the files unpack into, which is why a downloaded tarball of a project expands into one folder rather than over your working directory. The content is the tree at that revision, with no `.git` — an export, not a clone, and not something you can push back from.

That makes a snapshot the right thing for a build input and the wrong thing for development: no history, no refs, no way to make a commit.

## The compare view

```console runnable
$ git -C /srv/git/web/yard.git log --format="%an  %s" main..specials
Day Baker  Add Tuesday to the board
Night Baker  Start the specials board

$ git -C /srv/git/web/yard.git diff --stat main...specials
 specials.md | 2 ++
 1 file changed, 2 insertions(+)

$ git -C /srv/git/web/yard.git merge-base main specials
de89a7547f7265cea3ddbcb0de8d3681aa58dfa2

$ git -C /srv/git/web/yard.git rev-parse main
de89a7547f7265cea3ddbcb0de8d3681aa58dfa2
```

A review page is two of these. The commit list is `main..specials` — *commits on specials that are not on main* — and the diff is `main...specials` with three dots, which diffs the branch against the point the two histories last agreed on rather than against the current tip of `main`. The last two commands show why those are different ideas: the merge base is where `specials` left `main`, and here it happens to be `main`'s tip, because nothing has landed on `main` since.

Once `main` moves on, three dots keeps showing the branch's own work and two dots starts showing other people's as well. The three-dot diff is what a hosted service shows you, and it is the one you want when you are reviewing — *what does this branch change?*, not *what is different between these two tips?*

## The refs a service invents

Review itself needs somewhere to put the proposed commits. The service's answer is a ref outside the normal namespaces:

```console runnable
$ git -C /srv/git/web/yard.git update-ref refs/pull/7/head "$(git -C /srv/git/web/yard.git rev-parse specials)"

$ git -C /srv/git/web/yard.git update-ref refs/merge-requests/3/head "$(git -C /srv/git/web/yard.git rev-parse specials)"

$ git ls-remote /srv/git/web/yard.git
de89a7547f7265cea3ddbcb0de8d3681aa58dfa2	HEAD
de89a7547f7265cea3ddbcb0de8d3681aa58dfa2	refs/heads/main
abc6ed1471a60f0385bdff66812618dc69a89ffd	refs/heads/specials
abc6ed1471a60f0385bdff66812618dc69a89ffd	refs/merge-requests/3/head
abc6ed1471a60f0385bdff66812618dc69a89ffd	refs/pull/7/head
a0c45970f636d8fe1969a04fb71baaf41a3fabc1	refs/tags/v1
4169e743a09ad64089a9dd069be5fad0e65eef23	refs/tags/v1^{}

$ git ls-remote /srv/git/web/yard.git "refs/pull/*"
abc6ed1471a60f0385bdff66812618dc69a89ffd	refs/pull/7/head

$ git clone -q /srv/git/web/yard.git plain

$ git -C plain for-each-ref --format="%(refname)"
refs/heads/main
refs/remotes/origin/HEAD
refs/remotes/origin/main
refs/remotes/origin/specials
refs/tags/v1

$ git -C plain fetch origin refs/pull/7/head
From /srv/git/web/yard
 * branch            refs/pull/7/head -> FETCH_HEAD

$ git -C plain log --format="%s" -1 FETCH_HEAD
Add Tuesday to the board

$ git clone -q --mirror /srv/git/web/yard.git mirror

$ git -C mirror for-each-ref --format="%(refname)"
refs/heads/main
refs/heads/specials
refs/merge-requests/3/head
refs/pull/7/head
refs/tags/v1
```

Those two commands are what a hosting service does when somebody opens a request. GitHub writes `refs/pull/<n>/head` — and `refs/pull/<n>/merge`, a test merge it makes for you; GitLab writes `refs/merge-requests/<n>/head`. There is nothing clever in them: they are refs, written with the same `git update-ref` you just used, and `git ls-remote` lists them beside the branches.

What makes them special is where they are not. A clone's default refspec is `refs/heads/*`, plus tags, so a plain clone brings main, specials and `v1` — and nothing from `refs/pull`. That is deliberate: a repository with four thousand closed requests would otherwise hand every clone four thousand refs. You can still ask for one by name, and `FETCH_HEAD` is where it lands — which is exactly how you check out somebody's proposed change without adding their repository as a remote.

A mirror is the other case. `--mirror` maps every ref to the same name locally, so it takes the review refs too. That is the difference between a backup of a hosted project and a clone of it, and [[bundles-and-backups]] is where that matters. The namespaces themselves — who may write what under `refs/` — are [[refs-and-storage]].

## The merge button

```console runnable
$ git -C work log --format="%s" -1 main
Note the gate hour

$ git -C work merge --no-ff -m "Merge branch specials into main" specials
Merge made by the 'ort' strategy.
 specials.md | 2 ++
 1 file changed, 2 insertions(+)
 create mode 100644 specials.md

$ git -C work log --format="%h %p %s" -1
b6e3e11 de89a75 abc6ed1 Merge branch specials into main

$ git -C work push origin main
To /srv/git/web/yard.git
   de89a75..b6e3e11  main -> main

$ git -C /srv/git/web/yard.git log --format="%h %p %s" -1 main
b6e3e11 de89a75 abc6ed1 Merge branch specials into main

$ git ls-remote /srv/git/web/yard.git refs/heads/main
b6e3e1171d3a90b13c1b92c2104aa13ca96d47ac	refs/heads/main
```

That is the button. `--no-ff` is the part that matters: `main` could have been fast-forwarded to `specials`, since nothing had landed on it, and a fast-forward would have left no record that these two commits arrived together. The merge commit has two parents, which is what the `%p` format shows, and a hosted service's *Create a merge commit* option is this command with a generated message — `Merge pull request #7 from …` instead of this one.

The push is a push. Nothing about the merge needed the service: a merge button is a `git merge` run on the server's copy, by a program that was allowed to write to it.

## What is left when you move host

```console runnable
$ ls -A
mirror
plain
work
yard-v1.tar.gz

$ ls -A /srv/git/web/yard.git
HEAD
cloneurl
config
description
hooks
info
objects
refs
```

Everything this lesson did is in the repository, and that is also the limit of it. Count what a `--mirror` of a hosted project carries with it: every branch, every tag, every review ref, every object. Then count what it does not: issues and their comments, review comments and approvals, labels and milestones, who is a member and what they may do, the pipeline configuration's history of runs, release notes and uploaded release files, forks and stars, and the mapping from an account to a person.

None of that is a defect in Git. It is the answer to *what is a repository?*, which is a complete history of a tree and nothing else. It is also the thing to plan for before you move: the Git part of a migration is one `git push --mirror`, and the rest is an export from one service's database and an import into another's, usually over an API, usually with the authorship of every comment flattened. [[hosted-project-workflows]] is the next module, and it works through those collaboration habits one at a time, on this machine, without an account anywhere.

```quiz
id: web-which-layer
question: "Which of these does Git itself provide?"
options:
  - text: "Moving objects and refs between repositories, and everything a program needs to render a history"
    correct: true
  - "Issues, pull requests and project membership, which are refs under refs/meta"
  - "Browsing, because gitweb.cgi is part of the repository format"
  - "Access management, because a repository records who may push to each branch"
explain: "Git is the transport and the data. Browsing is a program that reads the data, and the other three are the service's own."
```

```quiz
id: web-front-end-pages
question: "What is a GitWeb page, in terms of the repository?"
options:
  - text: "The output of a Git command, rendered as HTML; the `a=` parameter names which one"
    correct: true
  - "A file GitWeb keeps in the repository and refreshes when it changes"
  - "A view of GitWeb's own index of the repository, built when the project is added"
  - "A pack sent by git-upload-pack and formatted by the browser"
explain: "It runs git log, git for-each-ref, git ls-tree and friends per request. There is no index and nothing stored."
```

```quiz
id: web-pull-refs
question: "A hosted project's open request can be fetched with `git fetch origin refs/pull/7/head`, but a plain clone does not have it. Why?"
options:
  - text: "It is a ref outside refs/heads and refs/tags, and a clone's default refspec asks for those only"
    correct: true
  - "The service hides it until a request is merged"
  - "It lives in the service's database rather than the repository, and the fetch creates it"
  - "A clone skips it because its commits are not reachable from any branch"
explain: "It is an ordinary ref in the repository, in a namespace a clone does not ask for. A mirror clone takes it."
```

```quiz
id: web-migration
question: "A project moves from one hosting service to another with `git push --mirror`. What arrives?"
options:
  - text: "Every branch, tag, review ref and object; no issues, comments, approvals, labels or members"
    correct: true
  - "Everything, since a mirror is a complete copy of the project"
  - "The branches and tags only; review refs are per-service and cannot be pushed"
  - "The objects only, because refs are rewritten by the receiving service"
explain: "A mirror is a complete copy of the repository, which is a history of a tree. The service's own data is not in it."
```

```task
id: web-name-the-project
title: Fill in what a front end shows
goal: |
  `/srv/git/web-name/yard.git` is a bare repository with the description every repository starts with and nothing else said about it.

  Give it what a front end puts at the top of a project page: the description `The yard book and the specials board.`, the owner `Night Baker`, and `/srv/git/web-name/yard.git` as the URL to clone from.
hints:
  - 'GitWeb reads a file named after the field first, and falls back to a gitweb.<field> config key.'
  - 'The description is a file in the repository, one line long.'
  - 'The clone URL is a file too, one URL per line, named for what it holds.'
setup: |
  WEB_DIR=/home/learner/lab/hosting-and-transports/web-name
  WEB_SHAPE=bare
  @include shared/web-start.sh
checks:
  - name: The description is the project's own
    run: cat /srv/git/web-name/yard.git/description
    expect: |
      The yard book and the specials board.
  - name: The owner is set where a front end looks for it
    run: git -C /srv/git/web-name/yard.git config get gitweb.owner
    expect: |
      Night Baker
  - name: The clone URL is there
    run: cat /srv/git/web-name/yard.git/cloneurl
    expect: |
      /srv/git/web-name/yard.git
solution: |
  cd /srv/git/web-name/yard.git
  printf 'The yard book and the specials board.\n' > description
  git config set gitweb.owner 'Night Baker'
  printf '/srv/git/web-name/yard.git\n' > cloneurl
  cat description cloneurl
```

```task
id: web-open-the-request
title: Open a request the way a service does
goal: |
  `/srv/git/web-request/yard.git` has `main` and `specials`, and `specials` is two commits ahead.

  Do what a hosting service does when somebody proposes that branch: point `refs/pull/4/head` at the tip of `specials`, without moving or deleting any other ref.
hints:
  - 'git update-ref takes the full ref name and an object name.'
  - 'git rev-parse specials gives you the object name to use.'
  - 'Nothing else changes: the branches and the tag stay exactly where they are.'
setup: |
  WEB_DIR=/home/learner/lab/hosting-and-transports/web-request
  WEB_SHAPE=bare
  @include shared/web-start.sh
checks:
  - name: The request ref points at the branch tip, and nothing else moved
    run: 'test "$(git -C /srv/git/web-request/yard.git rev-parse refs/pull/4/head)" = "$(git -C /srv/git/web-request/yard.git rev-parse refs/heads/specials)" && echo same && git ls-remote /srv/git/web-request/yard.git refs/heads/main refs/heads/specials refs/tags/v1 | cut -f2'
    expect: |
      same
      refs/heads/main
      refs/heads/specials
      refs/tags/v1
  - name: A plain clone does not take it, and a fetch by name does
    run: 'cd /home/learner/lab/hosting-and-transports/web-request && rm -rf probe && git clone -q /srv/git/web-request/yard.git probe && git -C probe for-each-ref --format="%(refname)" "refs/pull/*" | wc -l && git -C probe fetch -q origin refs/pull/4/head && git -C probe log --format=%s -1 FETCH_HEAD'
    expect: |
      0
      Add Tuesday to the board
solution: |
  cd /srv/git/web-request/yard.git
  git update-ref refs/pull/4/head "$(git rev-parse specials)"
  git ls-remote .
```

```task
id: web-snapshot-the-tag
title: Produce what the download button produces
goal: |
  `/srv/git/web-snap/yard.git` has the annotated tag `v1`.

  Write the snapshot a *Download tar.gz* link would give you into the lab folder as `yard-1.0.tar.gz`: the tree at `v1`, with every path inside a single `yard-1.0/` directory.
hints:
  - 'git archive takes a format, a prefix and a revision, and writes to its standard output.'
  - 'The prefix ends with a slash, or the directory name is glued to the file names.'
  - 'tar tzf lists what you made without unpacking it.'
setup: |
  WEB_DIR=/home/learner/lab/hosting-and-transports/web-snap
  WEB_SHAPE=bare
  @include shared/web-start.sh
checks:
  - name: The archive holds the tag's tree under one directory
    run: tar tzf /home/learner/lab/hosting-and-transports/web-snap/yard-1.0.tar.gz
    expect: |
      yard-1.0/
      yard-1.0/oven.md
      yard-1.0/yard.md
  - name: A file in it is the file at that tag
    run: 'test "$(tar xzOf /home/learner/lab/hosting-and-transports/web-snap/yard-1.0.tar.gz yard-1.0/yard.md)" = "$(git -C /srv/git/web-snap/yard.git show v1:yard.md)" && echo identical'
    expect: |
      identical
solution: |
  cd ~/lab/hosting-and-transports/web-snap
  git -C /srv/git/web-snap/yard.git archive --format=tar.gz --prefix=yard-1.0/ v1 > yard-1.0.tar.gz
  tar tzf yard-1.0.tar.gz
```

```task
id: web-press-the-merge-button
title: Press the merge button by hand
goal: |
  The lab folder holds `work`, a clone of `/srv/git/web-merge/yard.git` with a local branch for each of the two on the server. `specials` is two commits ahead of `main`.

  Land `specials` on `main` the way a *Create a merge commit* button does — a merge commit even though a fast-forward is possible, with the message `Merge request 4 from specials` — and push `main` to the server.
hints:
  - 'A fast-forward is what you do not want here; git merge has a flag that refuses it.'
  - 'git merge takes the message with -m, like a commit.'
  - 'The result has two parents, which git log --format="%p" prints.'
setup: |
  WEB_DIR=/home/learner/lab/hosting-and-transports/web-merge
  WEB_SHAPE=cloned
  @include shared/web-start.sh
checks:
  - name: The server's main is a merge, and specials is still where it was
    run: git -C /srv/git/web-merge/yard.git log --format='%s' -1 main && git -C /srv/git/web-merge/yard.git rev-list --parents -1 main | awk '{print NF-1}' && git -C /srv/git/web-merge/yard.git log --format='%s' -1 specials
    expect: |
      Merge request 4 from specials
      2
      Add Tuesday to the board
  - name: Its two parents are the old main and the branch
    run: cd /srv/git/web-merge/yard.git && git log --format='%s' -1 main^1 && git log --format='%s' -1 main^2
    expect: |
      Note the gate hour
      Add Tuesday to the board
solution: |
  cd ~/lab/hosting-and-transports/web-merge/work
  git merge --no-ff -m "Merge request 4 from specials" specials
  git log --format="%h %p %s" -1
  git push origin main
```
