# the string-apis lesson's packages, one each in /home/learner/lab/crates
@include mk.sh
@include lib.sh
if [ ! -e /home/learner/lab/crates/titles/src/lib.rs ]; then
  lib /home/learner/lab/crates/titles
  cat > /home/learner/lab/crates/titles/src/lib.rs <<'RS'
/// Each word of `text` with its first letter in upper case and the rest in lower case, the words
/// separated by single spaces: "hello WORLD" gives "Hello World".
pub fn title_case(text: &str) -> String {
    todo!("title case {text:?}")
}
RS
fi
if [ ! -e /home/learner/lab/crates/marks/src/lib.rs ]; then
  lib /home/learner/lab/crates/marks
  cat > /home/learner/lab/crates/marks/src/lib.rs <<'RS'
/// The marks in `line`, whole numbers separated by commas, as in "70, 85,90": Ok with the
/// numbers, or Err with the first piece, trimmed, that isn't one. A blank line has no marks.
pub fn parse_marks(line: &str) -> Result<Vec<u32>, String> {
    todo!("parse {line:?}")
}
RS
fi
mk /home/learner/lab/crates/tags <<'RS'
fn main() {
    let lines = ["rust, cargo", "clippy,rustfmt"];
    let mut buffer = String::new();
    let mut tags: Vec<&str> = Vec::new();
    for line in lines {
        buffer.clear();
        buffer.push_str(line);
        for tag in buffer.split(',') {
            tags.push(tag.trim());
        }
    }
    println!("{tags:?}");
}
RS
