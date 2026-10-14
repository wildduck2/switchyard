# the strings-and-utf8 lesson's packages, one each in /home/learner/lab/crates
@include mk.sh
@include lib.sh
mk /home/learner/lab/crates/greeting <<'RS'
fn main() {
    let name = String::from("Ana");
    let city = String::from("Lyon");
    let greeting = "Hello, " + name + " from " + city + "!";
    println!("{greeting}");
    println!("{name} lives in {city}");
}
RS
if [ ! -e /home/learner/lab/crates/initials/src/lib.rs ]; then
  lib /home/learner/lab/crates/initials
  cat > /home/learner/lab/crates/initials/src/lib.rs <<'RS'
/// The first letter of each word of `name`: "Ana Maria" gives "AM".
pub fn initials(name: &str) -> String {
    let mut found = String::new();
    for word in name.split_whitespace() {
        found.push_str(&word[..1]);
    }
    found
}
RS
fi
if [ ! -e /home/learner/lab/crates/decode/src/lib.rs ]; then
  lib /home/learner/lab/crates/decode
  cat > /home/learner/lab/crates/decode/src/lib.rs <<'RS'
/// "text: " and the text, when `bytes` are valid UTF-8; otherwise "not UTF-8 after N bytes", where
/// N is how many bytes at the start are valid.
pub fn describe(bytes: Vec<u8>) -> String {
    todo!("describe {bytes:?}")
}
RS
fi
