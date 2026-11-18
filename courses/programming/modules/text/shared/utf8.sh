# the bytes and characters lesson's packages in /home/learner/lab/text: a library and a program
@include mk.sh
@include lib.sh
if [ ! -e /home/learner/lab/text/badge/Cargo.toml ]; then
  lib /home/learner/lab/text/badge
  cat > /home/learner/lab/text/badge/src/lib.rs <<'RS'
// A name badge has room for 8 characters.
pub fn fits_on_badge(name: &str) -> bool {
    name.len() <= 8
}
RS
fi
mk /home/learner/lab/text/city_codes <<'RS'
// prints a three-character code for a city
fn print_code(city: &str) {
    println!("{}", &city[0..3]);
}

fn main() {
    print_code("Oslo");
    print_code("Zürich");
    print_code("Москва");
    print_code("東京都");
}
RS
