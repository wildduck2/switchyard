# the modelling-state lesson's program, in /home/learner/lab/enums-and-options
@include mk.sh
mk /home/learner/lab/enums-and-options/door <<'RS'
#[derive(Debug)]
enum Door {
    Open,
    Closed,
    Locked,
}

#[derive(Debug)]
enum Action {
    Open,
    Close,
    Lock,
    Unlock,
}

// the door after someone tries an action; an action that cannot happen leaves the door as it was
fn next(door: Door, action: Action) -> Door {
    todo!()
}

fn main() {
    let actions = [
        Action::Lock,
        Action::Close,
        Action::Lock,
        Action::Open,
        Action::Unlock,
        Action::Open,
    ];
    let mut door = Door::Open;
    println!("the door is {:?}", door);
    for action in actions {
        println!("{:?}", action);
        door = next(door, action);
        println!("  the door is {:?}", door);
    }
}
RS
