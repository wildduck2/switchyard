# the call-stack lesson's program, a package in /home/learner/lab/functions
@include mk.sh
mk /home/learner/lab/functions/tea <<'RS'
fn main() {
    println!("main: I want tea");
    make_tea();
    println!("main: tea is ready");
}

fn make_tea() {
    println!("  make_tea: start");
    println!("  make_tea: done");
}

fn boil_water() {
    println!("    boil_water: the kettle is on");
}

fn brew(minutes: u32) {
    println!("    brew: steep for {minutes} minutes");
}
RS
