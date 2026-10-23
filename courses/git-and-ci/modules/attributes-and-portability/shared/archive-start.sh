# A small book repository and an empty output folder, for practising git archive.
# ARCHIVE_DIR is the learner's working folder. It holds book, a repository with one commit and one
# annotated tag, and out, where the archives go. The repository has three kinds of file: yard.md,
# which belongs in a release; tests and notes, which do not; and release.txt, which carries
# $Format:...$ placeholders that are still literal text because nothing has asked for them to be
# filled in yet. There is no .gitattributes: writing it is the lesson.
# The commit and the tag have fixed dates, identities and content, so every hash is the same for
# everybody, and so is every archive built from them.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${ARCHIVE_DIR:=/home/learner/lab/attributes-and-portability/archives}"
if [ -d "$ARCHIVE_DIR" ]; then
  exit 0
fi

mkdir -p "$ARCHIVE_DIR/out"
cd "$ARCHIVE_DIR"

git init -q -b main book
cd "$ARCHIVE_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  'The compost goes out on Thursday.' \
  > yard.md

mkdir -p tests notes

printf '%s\n' \
  '# Is the gate shut when the yard is closed?' \
  'test -f /var/run/yard.lock' \
  > tests/gate.sh

printf '%s\n' \
  '# Is the oven at temperature by five?' \
  'test "$(cat /var/run/oven.degrees)" -ge 230' \
  > tests/oven.sh

printf '%s\n' \
  'The compost contract runs out in March.' \
  'The cheesemonger pays late, every time.' \
  > notes/internal.md

# the four placeholders this lesson fills in. They are ordinary characters until a file is marked
# export-subst, which is why they survive a commit and a checkout unchanged
printf '%s\n' \
  'This file is stamped when the release is built.' \
  '' \
  'commit: $Format:%H$' \
  'short:  $Format:%h$' \
  'built:  $Format:%cI$' \
  'tag:    $Format:%(describe:tags)$' \
  > release.txt

git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'
GIT_COMMITTER_DATE='2026-09-20T07:05:00+00:00' \
  git tag -a v1.0 -m 'The first release'
