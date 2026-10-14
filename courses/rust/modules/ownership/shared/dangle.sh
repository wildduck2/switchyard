# the dangling-references lesson's programs, one package each in /home/learner/lab/own
@include mk.sh
mk /home/learner/lab/own/greet <<'RS'
fn greeting(name: &str) -> &String {
    let text = format!("Hello, {name}!");
    &text
}

fn main() {
    let g = greeting("Ada");
    println!("{g}");
}
RS
mk /home/learner/lab/own/roster <<'RS'
fn main() {
    let mut roster: Vec<&String> = Vec::new();
    for name in ["Ada", "Grace", "Barbara"] {
        let entry = name.to_uppercase();
        roster.push(&entry);
    }
    println!("{roster:?}");
}
RS
mk /home/learner/lab/own/label <<'RS'
fn main() {
    let id = 42;
    let label = format!("item-{id}").as_str();
    println!("label {label}, {} bytes", label.len());
}
RS
