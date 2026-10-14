# the modeling-with-enums lesson's programs, one package each in /home/learner/lab/variants
@include mk.sh
mk /home/learner/lab/variants/door <<'RS'
struct Door {
    open: bool,
    locked: bool,
}

impl Door {
    fn describe(&self) -> &'static str {
        if self.open && self.locked {
            "open and locked?"
        } else if self.open {
            "open"
        } else if self.locked {
            "locked"
        } else {
            "closed"
        }
    }
}

fn main() {
    let doors = [
        Door {
            open: true,
            locked: false,
        },
        Door {
            open: false,
            locked: false,
        },
        Door {
            open: false,
            locked: true,
        },
    ];
    for door in &doors {
        println!("{}", door.describe());
    }
}
RS
mk /home/learner/lab/variants/vending <<'RS'
enum Machine {
    Idle,
    Paid { cents: u32 },
    Vending { item: String },
}

enum Input {
    Coin(u32),
    Choose(String),
    Take,
}

impl Machine {
    fn on(self, input: Input) -> Machine {
        match (self, input) {
            (Machine::Idle, Input::Coin(cents)) => Machine::Paid { cents },
            (Machine::Paid { cents }, Input::Coin(more)) => Machine::Paid {
                cents: cents + more,
            },
        }
    }

    fn show(&self) -> String {
        match self {
            Machine::Idle => String::from("idle"),
            Machine::Paid { cents } => format!("paid {cents}"),
            Machine::Vending { item } => format!("vending {item}"),
        }
    }
}

fn main() {
    let inputs = [
        Input::Coin(50),
        Input::Choose(String::from("tea")),
        Input::Coin(50),
        Input::Choose(String::from("tea")),
        Input::Coin(20),
        Input::Take,
    ];
    let mut machine = Machine::Idle;
    for input in inputs {
        machine = machine.on(input);
        println!("{}", machine.show());
    }
}
RS
mk /home/learner/lab/variants/stack <<'RS'
enum Command {
    Push(i64),
    Pop,
    Add,
    Print,
}

fn parse(line: &str) -> Result<Command, String> {
    todo!("turn {line:?} into a Command")
}

fn apply(stack: &mut Vec<i64>, command: Command) {
    match command {
        Command::Push(n) => stack.push(n),
        Command::Pop => {
            stack.pop();
        }
        Command::Add => {
            if let (Some(a), Some(b)) = (stack.pop(), stack.pop()) {
                stack.push(a + b);
            }
        }
        Command::Print => println!("{stack:?}"),
    }
}

fn main() {
    let mut stack = Vec::new();
    let lines = [
        "push 2", "push 40", "add", "print", "push x", "jump 3", "pop", "print",
    ];
    for line in lines {
        match parse(line) {
            Ok(command) => apply(&mut stack, command),
            Err(message) => println!("error: {message}"),
        }
    }
}
RS
