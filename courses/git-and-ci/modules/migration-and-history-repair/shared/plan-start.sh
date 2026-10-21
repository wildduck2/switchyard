# A handover pack from five other version control systems, and the Git imports somebody
# has already made from them. The foreign directories hold text inventories the departing
# teams exported; nothing here drives Subversion, CVS, Perforce, Mercurial or Bazaar.
# PLAN_DIR is the working folder; foreign/ is the handover, imports/ the bare Git results.
set -eu
: "${PLAN_DIR:=/home/learner/lab/migration-and-history-repair/survey}"
if [ -d "$PLAN_DIR" ]; then
  exit 0
fi
mkdir -p "$PLAN_DIR/foreign/svn" "$PLAN_DIR/foreign/cvs" "$PLAN_DIR/foreign/p4" \
  "$PLAN_DIR/foreign/hg" "$PLAN_DIR/foreign/bzr" "$PLAN_DIR/imports" "$PLAN_DIR/work"
cd "$PLAN_DIR"

cat > foreign/svn/inventory.txt <<'TXT'
# subversion repository: yard, layout trunk/ branches/ tags/
# rev  date        author  paths
r1     2026-08-03  jl      A /trunk  A /trunk/entry1.md  A /trunk/logs
r3     2026-08-05  jl      M /trunk/entry1.md  A /trunk/entry2.md
r5     2026-08-07  pm      A /trunk/entry3.md
r6     2026-08-08  pm      A /branches/rota (copy of /trunk@5)  A /branches/rota/rota.md
r7     2026-08-09  jl      A /tags/v1 (copy of /trunk@5)
# /trunk/logs has been an empty directory since r1
TXT
cat > foreign/svn/authors.txt <<'TXT'
jl = J Lerner <jl@example.invalid>
pm = P Mehra <pm@example.invalid>
TXT

cat > foreign/cvs/inventory.txt <<'TXT'
# cvs module: yard, one file at a time, no changesets
# file          rev   date                 author  state
entry1.md       1.1   2026-08-04 10:00:02  jl      Exp
entry2.md       1.1   2026-08-04 10:00:05  jl      Exp
old.md          1.1   2026-08-04 10:00:07  jl      Exp
entry1.md       1.2   2026-08-06 11:30:00  pm      Exp
old.md          1.2   2026-08-06 11:30:04  pm      dead   (moved to Attic)
# symbolic name: REL_1_0 -> entry1.md:1.2, entry2.md:1.1
TXT

cat > foreign/p4/inventory.txt <<'TXT'
# perforce depot path //depot/yard/...
# change  date        user  description
41        2026-08-05  jl    first two entries
42        2026-08-06  pm    a script, +x filetype
43        2026-08-07  pm    third entry
# p4 user records carried no address; the import synthesised one per user
TXT

cat > foreign/hg/inventory.txt <<'TXT'
# mercurial repository: yard
# rev  node      branch    bookmark  author                      summary
0      4b1c9ad1  default             J Lerner <jl@example.invalid>  first entry
1      7f2d0c84  default             J Lerner <jl@example.invalid>  second entry
2      b3a71e55  release             P Mehra <pm@example.invalid>   the release line
3      c90de412  default   topic     P Mehra <pm@example.invalid>   a bookmarked head
# a named branch and a bookmark are different things in mercurial
# rev 2 sits on a branch started at rev 1; rev 3 carries default on from rev 1
TXT

cat > foreign/bzr/inventory.txt <<'TXT'
# bazaar branch: yard
# revno  date        committer                      change
1        2026-08-02  J Lerner <jl@example.invalid>  add entry1.md, add logs/
2        2026-08-04  J Lerner <jl@example.invalid>  rename entry1.md => notes/entry1.md
3        2026-08-06  P Mehra <pm@example.invalid>   add notes/entry2.md
# bazaar versions directories and tracks file ids, so the rename is recorded, not guessed
TXT

commit() { # commit <repo> <name> <email> <date> <message>
  GIT_AUTHOR_NAME="$2" GIT_AUTHOR_EMAIL="$3" GIT_AUTHOR_DATE="$4" \
  GIT_COMMITTER_NAME=Import GIT_COMMITTER_EMAIL=import@example.invalid GIT_COMMITTER_DATE="$4" \
    git -C "$1" commit -q -m "$5"
}
start() { # start <repo>
  git init -q -b main "$1"
  git -C "$1" config set user.name Import
  git -C "$1" config set user.email import@example.invalid
}

# --- subversion: mapped authors, a branch and a tag that were directory copies,
# --- and an empty directory that needs a placeholder to exist in Git at all
start work/svn
cd work/svn
printf 'entry 1\n' > entry1.md
mkdir -p logs
: > logs/.gitkeep
git add entry1.md logs/.gitkeep
cd ../..
commit work/svn "J Lerner" jl@example.invalid "2026-08-03T09:00:00+00:00" "trunk: the first entry

Svn-revision: trunk@1"
printf 'entry 1, revised\n' > work/svn/entry1.md
printf 'entry 2\n' > work/svn/entry2.md
git -C work/svn add entry1.md entry2.md
commit work/svn "J Lerner" jl@example.invalid "2026-08-05T09:00:00+00:00" "trunk: revise the first entry and add a second

Svn-revision: trunk@3"
printf 'entry 3\n' > work/svn/entry3.md
git -C work/svn add entry3.md
commit work/svn "P Mehra" pm@example.invalid "2026-08-07T09:00:00+00:00" "trunk: a third entry

Svn-revision: trunk@5"
git -C work/svn switch -q -c rota
printf 'the rota\n' > work/svn/rota.md
git -C work/svn add rota.md
commit work/svn "P Mehra" pm@example.invalid "2026-08-08T09:00:00+00:00" "rota: start the branch

Svn-revision: branches/rota@6"
git -C work/svn switch -q main
GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid \
  GIT_COMMITTER_DATE="2026-08-09T09:00:00+00:00" \
  git -C work/svn tag -a v1 -m "v1, copied from trunk@5 in r7"

# --- cvs: five file revisions become two changesets, and a dead file becomes a deletion
start work/cvs
printf 'entry 1\n' > work/cvs/entry1.md
printf 'entry 2\n' > work/cvs/entry2.md
printf 'the old notes\n' > work/cvs/old.md
git -C work/cvs add entry1.md entry2.md old.md
commit work/cvs "J Lerner" jl@example.invalid "2026-08-04T10:00:02+00:00" "the first three files"
printf 'entry 1, revised\n' > work/cvs/entry1.md
rm work/cvs/old.md
git -C work/cvs add -A entry1.md old.md
commit work/cvs "P Mehra" pm@example.invalid "2026-08-06T11:30:00+00:00" "revise entry1 and retire old.md"
git -C work/cvs tag REL_1_0

# --- perforce: changelist numbers in a trailer, synthesised addresses, a +x file
start work/p4
printf 'entry 1\n' > work/p4/entry1.md
printf 'entry 2\n' > work/p4/entry2.md
git -C work/p4 add entry1.md entry2.md
commit work/p4 jl jl@depot.invalid "2026-08-05T12:00:00+00:00" "first two entries

Change: 41"
printf '#!/bin/sh\nprintf "the yard\\n"\n' > work/p4/run.sh
chmod +x work/p4/run.sh
git -C work/p4 add run.sh
commit work/p4 pm pm@depot.invalid "2026-08-06T12:00:00+00:00" "a script, +x filetype

Change: 42"
printf 'entry 3\n' > work/p4/entry3.md
git -C work/p4 add entry3.md
commit work/p4 pm pm@depot.invalid "2026-08-07T12:00:00+00:00" "third entry

Change: 43"

# --- mercurial: a named branch and a bookmark both arrive as branches
start work/hg
printf 'entry 1\n' > work/hg/entry1.md
git -C work/hg add entry1.md
commit work/hg "J Lerner" jl@example.invalid "2026-08-01T08:00:00+00:00" "first entry"
printf 'entry 2\n' > work/hg/entry2.md
git -C work/hg add entry2.md
commit work/hg "J Lerner" jl@example.invalid "2026-08-02T08:00:00+00:00" "second entry"
git -C work/hg switch -q -c release
printf 'the release line\n' > work/hg/release.md
git -C work/hg add release.md
commit work/hg "P Mehra" pm@example.invalid "2026-08-03T08:00:00+00:00" "the release line"
git -C work/hg switch -q main
printf 'a bookmarked head\n' > work/hg/topic.md
git -C work/hg add topic.md
commit work/hg "P Mehra" pm@example.invalid "2026-08-04T08:00:00+00:00" "a bookmarked head"
git -C work/hg branch topic

# --- bazaar: a recorded rename and a versioned empty directory
start work/bzr
printf 'entry 1\n' > work/bzr/entry1.md
mkdir -p work/bzr/logs
: > work/bzr/logs/.gitkeep
git -C work/bzr add entry1.md logs/.gitkeep
commit work/bzr "J Lerner" jl@example.invalid "2026-08-02T07:00:00+00:00" "add entry1.md and logs/"
mkdir -p work/bzr/notes
git -C work/bzr mv entry1.md notes/entry1.md
commit work/bzr "J Lerner" jl@example.invalid "2026-08-04T07:00:00+00:00" "rename entry1.md to notes/entry1.md"
printf 'entry 2\n' > work/bzr/notes/entry2.md
git -C work/bzr add notes/entry2.md
commit work/bzr "P Mehra" pm@example.invalid "2026-08-06T07:00:00+00:00" "add notes/entry2.md"

for n in svn cvs p4 hg bzr; do
  git clone -q --bare "work/$n" "imports/$n.git"
done
rm -rf work
