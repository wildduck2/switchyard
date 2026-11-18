# the exam's starting folders in /home/learner/lab/what-programming-is/exam: a library folder to
# tidy and a bus timetable to fix; one that is already there is kept as it is
@include mk.sh
mkdir -p /home/learner/lab/what-programming-is/exam
d=/home/learner/lab/what-programming-is/exam/library
if [ ! -d "$d" ]; then
  mkdir "$d"
  cat > "$d/borrowed.txt" <<'EOF2'
Treasure Island
Little Women
EOF2
  cat > "$d/returned.txt" <<'EOF2'
Emma
EOF2
  cat > "$d/overdue-old.txt" <<'EOF2'
Black Beauty
EOF2
fi
mk /home/learner/lab/what-programming-is/exam/bus_times <<'RS'
fn main() {
    println!("Buses from stop B");
    println("07:50 to the station");
    printn!("08:10 to the hospital");
    println!("08:30 to the beach");
}
RS
