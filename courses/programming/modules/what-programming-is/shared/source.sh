# the source-code lesson's timetable in /home/learner/lab/what-programming-is: built once, then a time
# changed in its source, so target/debug/timetable is out of date until it is built again; a project
# that is already there is kept as it is
@include mk.sh
d=/home/learner/lab/what-programming-is/timetable
if [ ! -e "$d/Cargo.toml" ]; then
  mk "$d" <<'RS'
fn main() {
    println!("Trains from platform 2");
    println!("08:15 to York");
    println!("09:40 to Leeds");
    println!("11:05 to Hull");
}
RS
  (cd "$d" && cargo build --offline -q) && sed -i 's/09:40 to Leeds/09:55 to Leeds/' "$d/src/main.rs"
fi
