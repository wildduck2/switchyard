# the text exam's libraries in /home/learner/lab/text/exam
@include lib.sh
if [ ! -e /home/learner/lab/text/exam/initials/Cargo.toml ]; then
  lib /home/learner/lab/text/exam/initials
  cat > /home/learner/lab/text/exam/initials/src/lib.rs <<'RS'
// The initials of a name, each one a capital letter followed by a dot:
// "ada lovelace" gives "A.L.".
pub fn initials(name: &str) -> String {
    todo!()
}
RS
fi
if [ ! -e /home/learner/lab/text/exam/scores/Cargo.toml ]; then
  lib /home/learner/lab/text/exam/scores
  cat > /home/learner/lab/text/exam/scores/src/lib.rs <<'RS'
// The best line of a score sheet such as "Ana: 17\nBen: 20", as "Ben (20)".
pub fn best(sheet: &str) -> String {
    todo!()
}
RS
fi
if [ ! -e /home/learner/lab/text/exam/slugs/Cargo.toml ]; then
  lib /home/learner/lab/text/exam/slugs
  cat > /home/learner/lab/text/exam/slugs/src/lib.rs <<'RS'
// The part of a web address made from a title: "War and Peace!" gives
// "war-and-peace".
pub fn slug(title: &str) -> String {
    todo!()
}
RS
fi
