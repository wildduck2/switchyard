---
id: powershell-and-posh-git
title: "Git in PowerShell"
summary: "PowerShell is not installed in this sandbox and the lesson says so in its first command, because the honest version of this subject separates two things: what posh-git does, which is parse `git status --porcelain=v2` and draw a prompt from it, and what PowerShell does, which is hold a native command's exit status in `$LASTEXITCODE` rather than in `$?`. Both halves are reproducible here. The third part — line endings, path shapes and the Windows credential manager — is reproducible only as far as Git's own options go, and this lesson is precise about where that line falls."
minutes: 100
objectives:
  - "Read the supplied PowerShell fixtures and identify the Git commands inside them"
  - "Read every line of `git status --porcelain=v2 --branch` field by field"
  - "Use `-z` and understand what it does to a rename entry"
  - "Map `$LASTEXITCODE` onto the Git commands whose answer is an exit status"
  - "Recognise unmerged entries in version 2 and match them to `git ls-files -u`"
  - "Reproduce Windows line-ending behaviour with `core.autocrlf` and `.gitattributes`"
  - "Name the configuration that differs on Windows and check it here"
sources:
  - title: "git-status(1): Porcelain Format Version 2"
    url: https://git-scm.com/docs/git-status
  - title: "gitattributes(5): eol and text"
    url: https://git-scm.com/docs/gitattributes
  - title: "git-check-ignore(1)"
    url: https://git-scm.com/docs/git-check-ignore
resources:
  - title: "posh-git"
    url: https://github.com/dahlbyk/posh-git
    kind: reference
    note: "The real module the supplied fixtures are a trimmed stand-in for."
  - title: "Git Credential Manager"
    url: https://github.com/git-ecosystem/git-credential-manager
    kind: reference
    note: "The helper Git for Windows installs, and the reason the helper list here is shorter."
---

## What is not here

```console runnable
$ command -v pwsh powershell dotnet; print "exit $?"
exit 1

$ ls /usr/lib/git-core | grep credential
git-credential
git-credential-cache
git-credential-cache--daemon
git-credential-store

$ ls tools
Get-GitStatus.ps1
Test-Clean.ps1
Write-GitPrompt.ps1
```

The first command is the lesson's premise. There is no PowerShell in this sandbox, no `pwsh`, no `powershell`, and no .NET runtime to build one on. The empty output and the status of 1 are the whole answer.

That rules out one thing and leaves two. It rules out running the module: anything this lesson claimed about what posh-git prints would be a story. It leaves the Git half, which is identical on every platform and runs here, and it leaves reading the fixtures, which are three PowerShell files committed into the repository for exactly that purpose.

The credential helper listing is the other half of the same point. Git for Windows installs `git-credential-manager`, which talks to the Windows credential store; this machine has `cache` and `store` and nothing else. The difference is not a Git difference, it is which helpers were built and shipped — [[configuration-and-credentials]] is where helpers themselves are covered.

## The supplied parser

```console runnable
$ cat tools/Get-GitStatus.ps1
# A trimmed stand-in for the parser inside posh-git. It is here to be read.
# Nothing in this sandbox can run it; the Git half of it runs everywhere.
function Get-GitStatus {
    $lines = (& git status --porcelain=v2 --branch -z) -split "`0"
    $status = [ordered]@{
        Branch = ''; Upstream = ''; Ahead = 0; Behind = 0
        Staged = 0; Modified = 0; Untracked = 0; Unmerged = 0
    }
    for ($i = 0; $i -lt $lines.Count; $i++) {
        switch -regex ($lines[$i]) {
            '^# branch\.head (.+)$'         { $status.Branch   = $Matches[1] }
            '^# branch\.upstream (.+)$'     { $status.Upstream = $Matches[1] }
            '^# branch\.ab \+(\d+) -(\d+)$' { $status.Ahead  = [int]$Matches[1]
                                              $status.Behind = [int]$Matches[2] }
            '^1 (.)(.) '                    { if ($Matches[1] -ne '.') { $status.Staged++ }
                                              if ($Matches[2] -ne '.') { $status.Modified++ } }
            '^2 '                           { $status.Staged++; $i++ }
            '^u '                           { $status.Unmerged++ }
            '^\? '                          { $status.Untracked++ }
        }
    }
    [pscustomobject]$status
}
```

This is what posh-git is, with the colour and the configuration taken out. Read it as two languages: the PowerShell is scaffolding, and the Git is one command.

The one command is `git status --porcelain=v2 --branch -z`. Everything else in the file is a loop over its output. The backtick-zero in the split is PowerShell's escape for a NUL byte, the records are matched with regular expressions, and the counters are the four numbers a prompt needs.

Two details in there are the point of the next two sections. The branch line patterns match the strings `# branch.head` and `# branch.ab`, which are the version 2 headers and not something posh-git invented. And the clause for a rename entry does something odd — it increments the counter and then advances the loop index by one extra step — which is not a bug.

## Version 2, line by line

```console runnable
$ git mv oldname.txt newname.txt

$ printf "alpha\nbeta changed\ngamma\ndelta\n" > core.txt; git add core.txt

$ printf "alpha\nbeta changed twice\ngamma\ndelta\n" > core.txt

$ printf "scratch\n" > scratch.txt; printf "noise\n" > build.log

$ git status --porcelain=v2 --branch
# branch.oid e27cc71ca30db4272fd650c5b533b041deb1a90c
# branch.head main
# branch.upstream origin/main
# branch.ab +0 -0
1 MM N... 100644 100644 100644 7a28df3c975fa62270a452251c4e0b24d685c4ba 3021541b87d014d651cc122f4a1901315b6404d3 core.txt
2 R. N... 100644 100644 100644 efbf4027da96dfad6ae2829ecdab68cbeebd975f efbf4027da96dfad6ae2829ecdab68cbeebd975f R100 newname.txt	oldname.txt
? scratch.txt

$ git status --porcelain=v2 --branch --ignored | tail -2
? scratch.txt
! build.log
```

Four header lines and one line per changed path.

`# branch.oid` is the commit HEAD points at, in full. `# branch.head` is the branch name, or the word detached. `# branch.upstream` appears only when there is an upstream, and `# branch.ab` carries the two counts as a signed pair — plus ahead, minus behind — which is the same pair `git status --short --branch` prints in brackets and far easier to parse.

Then the entries. The first field is the line type: `1` for an ordinary change, `2` for a rename or copy, `u` for an unmerged path, `?` for untracked and `!` for ignored. After it comes the two-character staged-and-unstaged code, the same `XY` pair the short format uses — `MM` here, modified in the index and modified again since.

`N...` is the submodule field, four characters, and `N` in the first position means this is not a submodule. Then three file modes: as recorded in HEAD, as recorded in the index, and as found in the working tree. Then two object ids, HEAD's and the index's — there is deliberately no working-tree id, because computing one would mean hashing the file. A rename entry adds a similarity score, `R100` for an exact rename, and carries two paths.

Ignored paths appear only when you ask with `--ignored`, which is why the first listing has no `build.log` line and the second does.

## What -z changes

```console runnable
$ git status --short --branch
## main...origin/main
MM core.txt
R  oldname.txt -> newname.txt
?? scratch.txt

$ git status --porcelain=v2 -z | tr "\0" "\n"
1 MM N... 100644 100644 100644 7a28df3c975fa62270a452251c4e0b24d685c4ba 3021541b87d014d651cc122f4a1901315b6404d3 core.txt
2 R. N... 100644 100644 100644 efbf4027da96dfad6ae2829ecdab68cbeebd975f efbf4027da96dfad6ae2829ecdab68cbeebd975f R100 newname.txt
oldname.txt
? scratch.txt
```

The short format and version 2 describe the same four facts, and the difference is who they are for. A person reads `R  oldname.txt -> newname.txt`; a program reading that has to know that the arrow is a separator and not part of a filename.

Version 2 with `-z` removes every such ambiguity: records are separated by NUL bytes, nothing is quoted, and a filename may contain spaces, quotes, newlines or an arrow without changing how it parses. Pushing the output through `tr` to make it visible shows the one consequence that catches people out — a rename entry's two paths are separated by a NUL as well, so a rename is two records, not one. That is the extra step the supplied parser takes after matching a `2` line, and now it is not odd.

Without `-z`, the same two paths are separated by a tab, and unusual characters are quoted in the style the configuration variable for path quoting controls, which [[configuration-and-credentials]] covers.

## The answer is the exit status

```console runnable
$ git status > /dev/null; print "status $?"
status 0

$ git diff --quiet; print "diff --quiet $?"
diff --quiet 1

$ git diff --cached --quiet; print "diff --cached --quiet $?"
diff --cached --quiet 1

$ git check-ignore -q build.log; print "check-ignore log $?"
check-ignore log 0

$ git check-ignore -q core.txt; print "check-ignore core $?"
check-ignore core 1

$ git merge-base --is-ancestor HEAD~1 HEAD; print "is-ancestor $?"
is-ancestor 0

$ git merge-base --is-ancestor HEAD HEAD~1; print "the other way $?"
the other way 1

$ git rev-parse --verify --quiet nosuchref; print "rev-parse $?"
rev-parse 1

$ cat tools/Test-Clean.ps1
# Why a PowerShell script asks $LASTEXITCODE and not $? : the answer Git
# gives is a number in the exit status, and only $LASTEXITCODE carries the
# number. $? is a boolean, true or false, with the detail thrown away.
& git diff --quiet
switch ($LASTEXITCODE) {
    0       { 'clean' }
    1       { 'dirty' }
    default { throw "git diff failed with $LASTEXITCODE" }
}
```

PowerShell has two variables where a POSIX shell has one. `$?` is a boolean — true if the last thing succeeded — and `$LASTEXITCODE` is the number that an external program exited with. A script that tests `$?` after a Git command has thrown away everything except success or failure, and for several Git commands the number is the answer.

`git status` is the warning. It exits zero whether the tree is clean or filthy, because its job is to report, not to judge. Testing it tells you nothing.

The commands whose exit status is the answer are a short list worth memorising. `git diff --quiet` exits 1 when there is a difference and 0 when there is not; add `--cached` for the staged side. `git check-ignore -q` exits 0 when a path is ignored and 1 when it is not. `git merge-base --is-ancestor A B` exits 0 when A is an ancestor of B and 1 when it is not, which is the cheapest branch-contains test there is. And `git rev-parse --verify --quiet` exits 1 for a name that does not resolve, printing nothing, which is how a script asks whether a ref exists.

The third fixture is four lines of PowerShell around one of them, and its `default` branch is the part people forget: a Git command can also fail outright, and a number that is neither 0 nor 1 means the question was never answered. [[debugging-and-automation]] has the rest of the scripting story.

## Unmerged entries

```console runnable
$ git reset -q --hard; rm -f scratch.txt; git status --short

$ git switch -q -c side; printf "alpha\nbeta on the side\ngamma\ndelta\n" > core.txt; git commit -qam "the side version"

$ git switch -q main; printf "alpha\nbeta on main\ngamma\ndelta\n" > core.txt; git commit -qam "the main version"

$ git merge side
Auto-merging core.txt
CONFLICT (content): Merge conflict in core.txt
Automatic merge failed; fix conflicts and then commit the result.

$ git status --porcelain=v2 --branch
# branch.oid b06fd7297a374926f67b432c71b04959cdbcc98b
# branch.head main
# branch.upstream origin/main
# branch.ab +1 -0
u UU N... 100644 100644 100644 100644 7a28df3c975fa62270a452251c4e0b24d685c4ba 69ffb98c4d5879252df79188df4ee8091cfb8529 245a0905e9e5d55863649067756cfb544a380b0c core.txt

$ git ls-files -u core.txt
100644 7a28df3c975fa62270a452251c4e0b24d685c4ba 1	core.txt
100644 69ffb98c4d5879252df79188df4ee8091cfb8529 2	core.txt
100644 245a0905e9e5d55863649067756cfb544a380b0c 3	core.txt

$ git merge --abort; git reset -q --hard HEAD~1; git branch -q -D side; git status --porcelain=v2 --branch
# branch.oid e27cc71ca30db4272fd650c5b533b041deb1a90c
# branch.head main
# branch.upstream origin/main
# branch.ab +0 -0
```

A conflict produces the fourth line type. `u` entries carry more than the others because a conflicted path has more than one version: the two-character code is `UU` for both sides modified, then the submodule field, then three modes — the common ancestor's, ours and theirs — then the working-tree mode, then three object ids in the same order.

Those three ids are the three stages of the index, and `git ls-files -u` prints exactly the same thing in its own format, numbered 1, 2 and 3. A tool that wants to offer a three-way merge view reads either of them; the stages themselves are [[merge-engine]].

Note the header lines during the conflict: the branch is still `main` and `# branch.ab` still reports against the upstream. Version 2 has no header that says a merge is in progress — a parser that wants to know looks for a `u` line, or asks the filesystem.

## The prompt

```console runnable
$ cat tools/Write-GitPrompt.ps1
# The posh-git idea in a dozen lines: a prompt function that calls the
# parser and writes a summary. Read it; the sandbox cannot run it.
. $PSScriptRoot/Get-GitStatus.ps1

function prompt {
    $here = (Get-Location).Path
    $s = Get-GitStatus
    if (-not $s.Branch) { return "$here> " }
    Write-Host "$here " -NoNewline
    Write-Host "[$($s.Branch)" -NoNewline -ForegroundColor Cyan
    if ($s.Ahead)    { Write-Host " +$($s.Ahead)"  -NoNewline -ForegroundColor Green }
    if ($s.Behind)   { Write-Host " -$($s.Behind)" -NoNewline -ForegroundColor Red }
    if ($s.Staged)   { Write-Host ' +' -NoNewline -ForegroundColor Green }
    if ($s.Modified) { Write-Host ' *' -NoNewline -ForegroundColor Yellow }
    if ($s.Untracked){ Write-Host ' ?' -NoNewline -ForegroundColor DarkGray }
    Write-Host ']' -NoNewline -ForegroundColor Cyan
    return '> '
}
```

The second fixture is the prompt function, and in PowerShell a prompt really is a function called `prompt` that the host calls before each line.

What it does is the same arrangement the last two lessons built in Bash and Zsh: call the status parser, then write a branch name and a handful of markers. The colours come from a parameter on each write rather than from escape sequences in a string, which is the one genuine convenience PowerShell has here — there is no equivalent of the escaping problems that make a coloured Bash prompt miscount its own width.

Everything it needs is in the four counters: ahead, behind, staged, modified, untracked. Every one of those came out of a single `git status --porcelain=v2 --branch -z`, which is the design worth taking away from this lesson — one Git process per prompt, not six.

## Line endings, which really are different

```console runnable
$ printf "one\r\ntwo\r\n" > crlf.txt; od -c crlf.txt | head -2
0000000   o   n   e  \r  \n   t   w   o  \r  \n
0000012

$ git -c core.autocrlf=input add crlf.txt
warning: in the working copy of 'crlf.txt', CRLF will be replaced by LF the next time Git touches it

$ git ls-files --eol crlf.txt
i/lf    w/crlf  attr/                 	crlf.txt

$ git cat-file -p :crlf.txt | od -c | head -2
0000000   o   n   e  \n   t   w   o  \n
0000010

$ git commit -q -m "a file with carriage returns"; rm crlf.txt; git -c core.autocrlf=true checkout -- crlf.txt; od -c crlf.txt | head -2
0000000   o   n   e  \r  \n   t   w   o  \r  \n
0000012

$ printf "*.txt text eol=crlf\n" > .gitattributes; git check-attr text eol -- crlf.txt
crlf.txt: text: set
crlf.txt: eol: crlf

$ rm -f .gitattributes
```

This is the part of Windows behaviour that does reproduce here, because it is Git's behaviour and not the platform's.

Write a file with carriage returns and stage it with `core.autocrlf=input`, and Git warns that it is about to normalise: the blob it writes contains line feeds only. `git ls-files --eol` reports the two sides separately — `i/lf` is what is in the index, `w/crlf` is what is in the working tree — and `git cat-file -p` on the index entry proves it, byte by byte.

Check the file out again with `core.autocrlf=true` and the carriage returns come back, because that is what the setting means: normalise on the way in, convert on the way out. On Git for Windows that setting is the installer's default, which is why a Windows clone of a Unix project has carriage returns on disk and none in the history.

The configuration variable is per-machine and therefore per-person. The attribute is not: `*.txt text eol=crlf` in a committed `.gitattributes` says what the file is, for everybody, and `git check-attr` shows what a path resolves to. Prefer the attribute; [[attributes-and-portability]] is the whole argument.

## What the configuration says here

```console runnable
$ git rev-parse --show-toplevel; git rev-parse --git-dir
/home/learner/lab/environments-and-editors/pwsh/work
.git

$ git ls-files
.gitignore
core.txt
crlf.txt
oldname.txt
tools/Get-GitStatus.ps1
tools/Test-Clean.ps1
tools/Write-GitPrompt.ps1

$ git config get core.ignorecase; print "ignorecase $?"
ignorecase 1

$ git config get core.autocrlf; print "autocrlf $?"
autocrlf 1

$ git config get core.longpaths; print "longpaths $?"
longpaths 1

$ git config get credential.helper; print "credential.helper $?"
credential.helper 1

$ git config list --show-origin | grep -c "file:"
10
```

Four settings that differ on Windows, and all four are unset here, which is itself the finding — each `git config get` prints nothing and exits 1.

`core.ignorecase` is true on a Windows or macOS checkout, because the filesystem is case-insensitive and Git has to be told not to treat a rename of case as a rename of file. `core.autocrlf` is true after the standard Windows install. `core.longpaths` is a Windows-only workaround for the operating system's path length limit, meaningless here. And `credential.helper` would name the manager.

The paths themselves do not differ in the way people expect. Git stores and prints forward slashes everywhere, on every platform: `git ls-files` here and on Windows produce the same text, and `git rev-parse --show-toplevel` prints a forward-slashed path even when the drive letter is at the front of it. What differs is what the shell around Git does with backslashes, which is why a PowerShell script passes paths to Git rather than building them.

## What the manual says

```console runnable
$ MANWIDTH=78 git help status 2>/dev/null | col -bx | sed -n "/^   Porcelain Format Version 2$/,+7p"
   Porcelain Format Version 2
       Version 2 format adds more detailed information about the state of the
       worktree and changed items. Version 2 also defines an extensible set
       of easy to parse optional headers.

       Header lines start with # and are added in response to specific
       command line arguments. Parsers should ignore headers they don't
       recognize.

$ MANWIDTH=78 git help status 2>/dev/null | col -bx | sed -n "/^       Changed Tracked Entries$/,+12p"
       Changed Tracked Entries

           Following the headers, a series of lines are printed for tracked
           entries. One of three different line formats may be used to
           describe an entry depending on the type of change. Tracked entries
           are printed in an undefined order; parsers should allow for a
           mixture of the 3 line types in any order.

           Ordinary changed entries have the following format:

               1 <XY> <sub> <mH> <mI> <mW> <hH> <hI> <path>

           Renamed or copied entries have the following format:

$ MANWIDTH=78 git help status 2>/dev/null | col -bx | sed -n "/^           Unmerged entries have the following format; the first character is$/,+3p"
           Unmerged entries have the following format; the first character is
           a "u" to distinguish from ordinary changed entries.

               u <XY> <sub> <m1> <m2> <m3> <mW> <h1> <h2> <h3> <path>

$ MANWIDTH=78 git help status 2>/dev/null | col -bx | sed -n "/^       Pathname Format Notes and -z$/,+4p"
       Pathname Format Notes and -z

           When the -z option is given, pathnames are printed as is and
           without any quoting and lines are terminated with a NUL (ASCII
           0x00) byte.
```

Four passages, and the first is the design statement: version 2 adds more detailed information and defines an extensible set of easy to parse optional headers — with the instruction that parsers should ignore headers they do not recognise, which is what makes the format safe to extend.

The changed-entries passage is the one to keep open while writing a parser. Three line formats, printed in an undefined order, and the warning that a parser must allow a mixture of the three in any order — so reading the first character and dispatching is not a shortcut, it is the specified way.

The unmerged format is given with its ten fields, and the sentence before it explains the leading `u` as the thing that distinguishes it from an ordinary entry.

And the note on `-z` is two sentences that decide the question for any script: with it, pathnames are printed as is, without quoting, terminated by a NUL byte; without it, unusual characters are quoted.

The last lesson of this module goes back to the editor, and to the one place where Git and an editor have to agree on something: who waits for whom.

```task
id: psh-read-version-two
title: Take version 2 apart
goal: |
  `~/lab/environments-and-editors/porcelain` holds `work`, a clone whose `.gitignore` ignores every `.log` file.

  Put the working tree into a state with one of each kind of entry — rename `oldname.txt` to `newname.txt`, change `core.txt`, stage that change and then change it again, create an untracked `scratch.txt` and an ignored `build.log` — then pull five things out of the version 2 report. Write five files in the lab directory, not in the clone:

  - `head.txt`: the whole header line that names the branch;
  - `ab.txt`: the whole header line that carries the two counts;
  - `kinds.txt`: the first character of every entry line, each once, sorted, one per line, with ignored entries included;
  - `code.txt`: the two-character state field of the ordinary entry for `core.txt`;
  - `score.txt`: the similarity field of the rename entry, which is the one the short format has no room for.
hints:
  - 'The headers only appear when you ask for them, and ignored entries only when you ask for those.'
  - 'Every entry line begins with one character that says which of the five kinds it is.'
  - 'Sort in the C collation so that the punctuation sorts where you expect.'
  - 'On a rename line the fields are positional: count them from the left and the similarity is the ninth.'
checks:
  - name: The branch header
    run: "cd /home/learner/lab/environments-and-editors/porcelain && cat head.txt"
    expect: "# branch.head main"
  - name: The counts header
    run: "cd /home/learner/lab/environments-and-editors/porcelain && cat ab.txt"
    expect: "# branch.ab +0 -0"
  - name: One of each kind
    run: "cd /home/learner/lab/environments-and-editors/porcelain && cat kinds.txt"
    expect: |
      !
      1
      2
      ?
  - name: Modified twice over
    run: "cd /home/learner/lab/environments-and-editors/porcelain && cat code.txt"
    expect: "MM"
  - name: An exact rename
    run: "cd /home/learner/lab/environments-and-editors/porcelain && cat score.txt"
    expect: "R100"
setup: |
  PWSH_DIR=/home/learner/lab/environments-and-editors/porcelain
  @include shared/pwsh-start.sh
solution: |
  P=/home/learner/lab/environments-and-editors/porcelain
  cd $P/work
  git mv oldname.txt newname.txt
  printf 'alpha\nbeta changed\ngamma\ndelta\n' > core.txt
  git add core.txt
  printf 'alpha\nbeta changed twice\ngamma\ndelta\n' > core.txt
  printf 'scratch\n' > scratch.txt
  printf 'noise\n' > build.log
  git status --porcelain=v2 --branch | sed -n '/^# branch.head /p' > $P/head.txt
  git status --porcelain=v2 --branch | sed -n '/^# branch.ab /p' > $P/ab.txt
  git status --porcelain=v2 --ignored | cut -c1 | LC_ALL=C sort -u > $P/kinds.txt
  git status --porcelain=v2 | awk '$1=="1" {print $2}' > $P/code.txt
  git status --porcelain=v2 | awk '$1=="2" {print $9}' > $P/score.txt
```

```task
id: psh-exit-statuses
title: Ask the four questions that answer in a number
goal: |
  `~/lab/environments-and-editors/statuses` holds the same lab.

  Record the exit status of four Git commands whose answer is the status rather than the output. Write four files in the lab directory, each holding one number:

  - `clean.txt`: the status of the quiet form of `git diff` on the clone as you find it;
  - `dirty.txt`: the status of the same command once `core.txt` has been changed;
  - `ignored.txt`: the status of the quiet form of `git check-ignore` asked about a newly created `build.log`;
  - `ancestor.txt`: the status of `git merge-base --is-ancestor` asked whether HEAD is an ancestor of its own parent.
hints:
  - 'A shell holds the previous command exit status in a one-character variable; PowerShell holds the same number in `$LASTEXITCODE`.'
  - 'The quiet form of `git diff` prints nothing and reports a difference as a failure.'
  - 'The quiet form of `git check-ignore` prints nothing either, and succeeds when the path is ignored.'
  - 'A commit is an ancestor of itself but not of its parent, and `HEAD~1` names that parent.'
checks:
  - name: No difference
    run: "cd /home/learner/lab/environments-and-editors/statuses && cat clean.txt"
    expect: "0"
  - name: A difference
    run: "cd /home/learner/lab/environments-and-editors/statuses && cat dirty.txt"
    expect: "1"
  - name: That path is ignored
    run: "cd /home/learner/lab/environments-and-editors/statuses && cat ignored.txt"
    expect: "0"
  - name: But that one is not an ancestor
    run: "cd /home/learner/lab/environments-and-editors/statuses && cat ancestor.txt"
    expect: "1"
setup: |
  PWSH_DIR=/home/learner/lab/environments-and-editors/statuses
  @include shared/pwsh-start.sh
solution: |
  T=/home/learner/lab/environments-and-editors/statuses
  cd $T/work
  git diff --quiet
  echo $? > $T/clean.txt
  printf 'alpha\nbeta changed\ngamma\ndelta\n' > core.txt
  git diff --quiet
  echo $? > $T/dirty.txt
  printf 'noise\n' > build.log
  git check-ignore -q build.log
  echo $? > $T/ignored.txt
  git merge-base --is-ancestor HEAD HEAD~1
  echo $? > $T/ancestor.txt
```

```task
id: psh-line-endings
title: Reproduce the Windows line endings
goal: |
  `~/lab/environments-and-editors/endings` holds the same lab.

  Create `crlf.txt` in the clone with the two lines `one` and `two`, each ending in a carriage return and a line feed, then stage it with the setting that normalises on the way in. Write four files in the lab directory:

  - `warned.txt`: the first line Git prints while staging it;
  - `eol.txt`: the `git ls-files --eol` line for that file, with runs of spaces and tabs collapsed to one space;
  - `bytes.txt`: the first line of an octal dump of the staged blob, with runs of spaces collapsed to one space;
  - `attr.txt`: what `git check-attr` reports for the end-of-line attribute after a `.gitattributes` has declared every `.txt` file to be text with carriage-return line endings.
hints:
  - 'The setting that normalises on the way in and leaves the working tree alone has a value of its own; pass it for one command with `-c`.'
  - 'The warning goes to standard error, so redirect before filtering.'
  - '`tr -s` squeezes repeats of the characters you name.'
  - 'An index entry is named with a leading colon, and `git cat-file -p` will print it.'
checks:
  - name: Git says what it is about to do
    run: "cd /home/learner/lab/environments-and-editors/endings && cat warned.txt"
    expect: "warning: in the working copy of 'crlf.txt', CRLF will be replaced by LF the next time Git touches it"
  - name: Index and working tree disagree
    run: "cd /home/learner/lab/environments-and-editors/endings && cat eol.txt"
    expect: "i/lf w/crlf attr/ crlf.txt"
  - name: And the blob has no carriage returns
    run: "cd /home/learner/lab/environments-and-editors/endings && cat bytes.txt"
    expect: "0000000 o n e \\n t w o \\n"
  - name: The attribute decides for everybody
    run: "cd /home/learner/lab/environments-and-editors/endings && cat attr.txt"
    expect: "crlf.txt: eol: crlf"
setup: |
  PWSH_DIR=/home/learner/lab/environments-and-editors/endings
  @include shared/pwsh-start.sh
solution: |
  E=/home/learner/lab/environments-and-editors/endings
  cd $E/work
  printf 'one\r\ntwo\r\n' > crlf.txt
  git -c core.autocrlf=input add crlf.txt 2>&1 | sed -n 1p > $E/warned.txt
  git ls-files --eol crlf.txt | tr -s ' \t' ' ' > $E/eol.txt
  git cat-file -p :crlf.txt | od -c | sed -n 1p | tr -s ' ' ' ' > $E/bytes.txt
  printf '*.txt text eol=crlf\n' > .gitattributes
  git check-attr eol -- crlf.txt > $E/attr.txt
```

```task
id: psh-what-windows-changes
title: Check the settings that would differ on Windows
goal: |
  `~/lab/environments-and-editors/windows` holds the same lab.

  Four of the differences between this machine and a Windows one are visible from here. Write four files in the lab directory:

  - `ignorecase.txt`: the word `exit` and the status `git config get core.ignorecase` returns, separated by a space;
  - `manager.txt`: how many files in `/usr/lib/git-core` are named exactly after the Windows credential manager helper;
  - `slashes.txt`: the first path `git ls-files` prints for the `tools` directory;
  - `toplevel.txt`: what `git rev-parse --show-toplevel` prints.
hints:
  - 'A configuration variable that is not set makes `git config get` print nothing and fail.'
  - 'The Windows helper is named after the thing it manages, with the usual helper prefix.'
  - '`grep -c` prints a count even when the count is zero.'
  - 'Git prints the same separator in paths on every platform; the question is which one.'
checks:
  - name: Not set here
    run: "cd /home/learner/lab/environments-and-editors/windows && cat ignorecase.txt"
    expect: "exit 1"
  - name: Not installed here
    run: "cd /home/learner/lab/environments-and-editors/windows && cat manager.txt"
    expect: "0"
  - name: Forward slashes, everywhere
    run: "cd /home/learner/lab/environments-and-editors/windows && cat slashes.txt"
    expect: "tools/Get-GitStatus.ps1"
  - name: Including the root
    run: "cd /home/learner/lab/environments-and-editors/windows && cat toplevel.txt"
    expect: "/home/learner/lab/environments-and-editors/windows/work"
setup: |
  PWSH_DIR=/home/learner/lab/environments-and-editors/windows
  @include shared/pwsh-start.sh
solution: |
  W=/home/learner/lab/environments-and-editors/windows
  cd $W/work
  git config get core.ignorecase
  echo "exit $?" > $W/ignorecase.txt
  ls /usr/lib/git-core | grep -c '^git-credential-manager$' > $W/manager.txt
  git ls-files tools | head -1 > $W/slashes.txt
  git rev-parse --show-toplevel > $W/toplevel.txt
```

```quiz
id: psh-lastexitcode
question: "A PowerShell script runs `git diff --quiet` and then tests `$?`. What has it lost?"
options:
  - id: a
    text: "The number: `$?` is a boolean, and the distinction between a difference found and the command failing outright is in the exit status"
    correct: true
  - id: b
    text: "Nothing, because `$?` is false exactly when `$LASTEXITCODE` is nonzero"
  - id: c
    text: "Nothing for `git diff`, but `$?` is unreliable after a command that writes to standard error"
  - id: d
    text: "The output, because `--quiet` suppresses it and only `$LASTEXITCODE` can recover it"
explanation: |
  `git diff --quiet` answers in three values, not two: 0 for no difference, 1 for a difference, and something else when the command could not run at all — a bad revision, a missing repository. `$?` collapses the last two into false, so a script that tests it treats a broken invocation as a dirty tree. `$LASTEXITCODE` keeps the number, which is why the supplied fixture switches on it and throws in its default branch. The same reasoning applies to `git check-ignore -q`, `git merge-base --is-ancestor` and `git rev-parse --verify --quiet`.
```

```quiz
id: psh-rename-records
question: "Parsing `git status --porcelain=v2 -z`, you read a record starting with `2` and then read the next record as a new entry. What goes wrong?"
options:
  - id: a
    text: "The next record is the rename's original path, not a new entry, because `-z` separates the two paths with a NUL as well"
    correct: true
  - id: b
    text: "Nothing: with `-z` a rename entry is a single record and the paths are tab-separated inside it"
  - id: c
    text: "The parser will see a record starting with `1`, because renames are reported twice in version 2"
  - id: d
    text: "The original path is omitted entirely under `-z`, so the parser silently loses it"
explanation: |
  Without `-z` a rename entry carries both paths on one line with a tab between them. With `-z` there is no quoting and no in-band separator left, so Git emits the two paths as two NUL-terminated records — which is exactly what makes the format safe for filenames containing tabs. A parser has to consume the extra record, which is the one extra step in the supplied fixture after it matches a line beginning with `2`. Reading the output through `tr` to turn NULs into newlines makes it visible: the rename occupies two lines.
```

```quiz
id: psh-no-merge-header
question: "A tool wants to know from `git status --porcelain=v2 --branch` whether a merge is in progress. What should it look for?"
options:
  - id: a
    text: "An entry line beginning with `u`; there is no header that reports an operation in progress"
    correct: true
  - id: b
    text: "The `# branch.head` header, which reads `merging` during a merge"
  - id: c
    text: "A `# branch.ab` header with both counts nonzero"
  - id: d
    text: "An extra header line, `# merge.head`, added when MERGE_HEAD exists"
explanation: |
  Version 2's headers describe the branch and nothing else: the commit, the branch name, the upstream and the ahead-behind pair, all unchanged by a conflict. The evidence of a conflict is in the entries, where unmerged paths get their own line type with a leading `u`, ten fields and three object ids for the three index stages. A conflict that has been fully resolved leaves no `u` lines at all even though the merge is still in progress — at which point a tool that needs certainty checks for the MERGE_HEAD file rather than asking status.
```

```quiz
id: psh-autocrlf-vs-attribute
question: "A Windows colleague's commits keep arriving with carriage returns. Which fix survives the next person joining the project?"
options:
  - id: a
    text: "A committed `.gitattributes` marking the files as text, because it travels with the repository while `core.autocrlf` is per-machine"
    correct: true
  - id: b
    text: "Asking them to set `core.autocrlf=input`, which is the setting the attribute is a shortcut for"
  - id: c
    text: "Setting `core.autocrlf=false` in the repository's own configuration, which overrides their global setting for this clone"
  - id: d
    text: "Running `git add --renormalize` once, which records the normalisation in the history so later clones inherit it"
explanation: |
  `core.autocrlf` is configuration, and configuration belongs to a person and a machine: it is not cloned, so every new contributor arrives with whatever their installer chose. An attribute is content — committed, cloned, and in force for everyone — which is why `*.txt text` is the durable answer and `eol=crlf` the way to insist on a particular ending for files that need one. `git add --renormalize` is a useful one-off to fix what is already committed, but it records bytes, not policy, and the next machine with the wrong setting undoes it.
```
