# the if-let-and-let-else lesson's programs, one package each in /home/learner/lab/variants
@include mk.sh
mk /home/learner/lab/variants/flags <<'RS'
fn main() {
    let args = ["--verbose", "--port=8080", "input.txt"];
    for arg in args {
        match arg.strip_prefix("--port=") {
            Some(port) => println!("port {port}"),
            _ => (),
        }
    }
}
RS
mk /home/learner/lab/variants/entries <<'RS'
fn parse_entry(line: &str) -> Result<(String, u32), String> {
    if let Some((name, score)) = line.split_once('=') {
        if let Ok(score) = score.trim().parse::<u32>() {
            Ok((name.trim().to_string(), score))
        } else {
            Err(format!("bad score in {line:?}"))
        }
    } else {
        Err(format!("no = in {line:?}"))
    }
}

fn main() {
    for line in ["ada = 92", "grace=87", "linus", "bob = x"] {
        println!("{:?}", parse_entry(line));
    }
}
RS
mk /home/learner/lab/variants/undo <<'RS'
fn main() {
    let mut undo = vec!["type a", "type b", "delete b", "type c"];
    loop {
        match undo.pop() {
            Some(action) => println!("undo {action}"),
            None => break,
        }
    }
    println!("{} left", undo.len());
}
RS
