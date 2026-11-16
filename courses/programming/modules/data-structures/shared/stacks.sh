# the stacks lesson's packages, in /home/learner/lab/data-structures
@include mk.sh
@include lib.sh
mk /home/learner/lab/data-structures/undo <<'RS'
fn main() {
    let mut list: Vec<String> = Vec::new();
    // each change saves the list as it was before it, so the change can be undone
    let mut history: Vec<Vec<String>> = Vec::new();

    for item in ["milk", "eggs", "bread", "jam"] {
        history.push(list.clone());
        list.push(item.to_string());
        println!("add {item}: {list:?}");
    }

    for _ in 0..5 {
        if history.is_empty() {
            println!("nothing to undo");
        } else {
            list = history.remove(0);
            println!("undo: {list:?}");
        }
    }
}
RS
if [ ! -e /home/learner/lab/data-structures/postfix/src/lib.rs ]; then
  lib /home/learner/lab/data-structures/postfix
  cat > /home/learner/lab/data-structures/postfix/src/lib.rs <<'RS'
// Works out a sum written in postfix, such as "3 4 + 2 *", which is 14. Numbers and the
// operators + - * / are separated by spaces. Gives None when the sum cannot be worked out.
pub fn evaluate(expression: &str) -> Option<i64> {
    todo!("work out {expression}")
}
RS
fi
