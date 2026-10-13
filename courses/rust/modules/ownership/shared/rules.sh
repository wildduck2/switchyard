# the ownership-rules lesson's programs, one package each in /home/learner/lab/own
@include mk.sh
mk /home/learner/lab/own/report <<'RS'
struct Lock(char);

impl Drop for Lock {
    fn drop(&mut self) {
        println!("unlock {}", self.0);
    }
}

fn lock(name: char) -> Lock {
    println!("lock {name}");
    Lock(name)
}

fn main() {
    let guard = lock('a');
    println!("writing");
    println!("reading");
    println!("done");
}
RS
mk /home/learner/lab/own/shout <<'RS'
fn main() {
    let names = String::from("Ada, Grace");
    let loud = upper(names);
    println!("{names} -> {loud}");
}

fn upper(s: String) -> String {
    s.to_uppercase()
}
RS
mk /home/learner/lab/own/point <<'RS'
#[derive(Debug)]
struct Point(i32, i32);

fn shift(p: Point, dx: i32) -> Point {
    Point(p.0 + dx, p.1)
}

fn main() {
    let start = Point(1, 2);
    let end = shift(start, 3);
    println!("{start:?} -> {end:?}");
}
RS
