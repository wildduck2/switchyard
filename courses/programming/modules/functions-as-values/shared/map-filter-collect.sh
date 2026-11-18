# the map, filter and collect lesson's packages in /home/learner/lab/functions-as-values: a library
# whose functions the checks' tests call, and a program to fix
@include mk.sh
@include lib.sh
lib /home/learner/lab/functions-as-values/tax
[ -e /home/learner/lab/functions-as-values/tax/src/lib.rs ] || cat > /home/learner/lab/functions-as-values/tax/src/lib.rs <<'RS'
// Every price with 20% tax added, in cents, rounded down.
pub fn with_tax(prices: &[u32]) -> Vec<u32> {
    todo!()
}

// The prices below the limit, in the order they came.
pub fn under(prices: &[u32], limit: u32) -> Vec<u32> {
    todo!()
}
RS
mk /home/learner/lab/functions-as-values/long_books <<'RS'
#[derive(Debug)]
struct Book {
    title: String,
    pages: u32,
}

fn main() {
    let shelf = vec![
        Book { title: String::from("Dune"), pages: 412 },
        Book { title: String::from("Matilda"), pages: 240 },
        Book { title: String::from("Middlemarch"), pages: 880 },
        Book { title: String::from("Coraline"), pages: 162 },
    ];
    let long = shelf
        .iter()
        .filter(|book| book.pages > 300)
        .map(|book| book.title.clone());
    println!("long books: {:?}", long);
}
RS
