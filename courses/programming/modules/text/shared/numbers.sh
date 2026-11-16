# the text to numbers lesson's packages in /home/learner/lab/text: a library and a program
@include mk.sh
@include lib.sh
if [ ! -e /home/learner/lab/text/readings/Cargo.toml ]; then
  lib /home/learner/lab/text/readings
  cat > /home/learner/lab/text/readings/src/lib.rs <<'RS'
// The sum of the whole numbers in a list such as "3, 4, 5". Pieces that
// are not whole numbers are skipped.
pub fn total(list: &str) -> i32 {
    todo!()
}
RS
fi
mk /home/learner/lab/text/weather <<'RS'
fn main() {
    // one line per day; ?? means the thermometer failed that day
    let log = "Mon 12
Tue 15
Wed ??
Thu 9
Fri 16";

    let mut total = 0;
    let mut days = 0;

    for line in log.lines() {
        let mut column = 0;
        for field in line.split_whitespace() {
            column += 1;
            if column == 2 {
                let reading = field.parse();
                total += reading;
                days += 1;
            }
        }
    }

    println!("{days} days, total {total}, average {}", total / days);
}
RS
