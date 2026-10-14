# the a-program-with-structs lesson's programs, one package each in /home/learner/lab/records
@include mk.sh
mk /home/learner/lab/records/frame <<'RS'
fn main() {
    let frame = (30, 50);

    println!("The perimeter is {} pixels.", perimeter(frame));
    println!("The frame is {} by {}.", frame.0, frame.1);
}

fn perimeter(sides: (u32, u32)) -> u32 {
    2 * (sides.0 + sides.1)
}
RS
mk /home/learner/lab/records/panel <<'RS'
struct Panel {
    title: String,
    size: (u32, u32),
    visible: bool,
}

fn main() {
    let panel = Panel {
        title: String::from("logs"),
        size: (80, 24),
        visible: true,
    };

    println!("{panel}");
}
RS
mk /home/learner/lab/records/probe <<'RS'
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

fn main() {
    let scale = 3;
    let rect = Rectangle {
        width: 10 * scale,
        height: 50,
    };

    dbg!(rect);
    println!("area {}", rect.width * rect.height);
}
RS
