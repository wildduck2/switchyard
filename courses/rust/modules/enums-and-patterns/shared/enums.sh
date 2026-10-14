# the defining-enums lesson's programs, one package each in /home/learner/lab/variants
@include mk.sh
mk /home/learner/lab/variants/commands <<'RS'
// define the Command enum here

impl Command {
    fn describe(&self) -> String {
        match self {
            Command::Push(n) => format!("push {n}"),
            Command::Add => String::from("add"),
            Command::Print => String::from("print"),
            Command::Jump { to } => format!("jump to {to}"),
        }
    }
}

fn main() {
    let program = [
        Command::Push(3),
        Command::Push(4),
        Command::Add,
        Command::Jump { to: 0 },
        Command::Print,
    ];
    for c in &program {
        println!("{}", c.describe());
    }
}
RS
mk /home/learner/lab/variants/status <<'RS'
#[derive(Debug, Clone, Copy)]
enum Status {
    Ok,
    Created,
    NotFound,
    Teapot,
}

fn main() {
    for s in [
        Status::Ok,
        Status::Created,
        Status::NotFound,
        Status::Teapot,
    ] {
        println!("{s:?} {}", s as u16);
    }
}
RS
mk /home/learner/lab/variants/light <<'RS'
#[derive(Debug)]
enum Light {
    Red,
    Yellow,
    Green,
}

fn next(light: &Light) -> Light {
    match light {
        Light::Red => Light::Green,
        Light::Green => Light::Yellow,
        Light::Yellow => Light::Red,
    }
}

fn seconds(light: &Light) -> u32 {
    match light {
        Light::Red => 30,
        Light::Yellow => 3,
        Light::Green => 25,
    }
}

fn main() {
    let mut light = Light::start();
    for _ in 0..4 {
        println!("{light:?} for {}s", light.seconds());
        light = light.next();
    }
}
RS
