# the stack-and-heap lesson's programs, one package each in /home/learner/lab/own
@include mk.sh
mk /home/learner/lab/own/grid <<'RS'
fn main() {
    // a grid of 16 MiB cells, each holding 1
    let grid = [1u8; 16 * 1024 * 1024];
    let mut total: u64 = 0;
    for cell in grid {
        total += cell as u64;
    }
    println!("{total}");
}
RS
mk /home/learner/lab/own/banner <<'RS'
fn main() {
    let mut line = String::new();
    let mut grew = 0;
    let mut last = line.capacity();
    for _ in 0..1000 {
        line.push('#');
        if line.capacity() != last {
            grew += 1;
            last = line.capacity();
        }
    }
    println!("len {}, capacity {}, grew {} times", line.len(), line.capacity(), grew);
}
RS
