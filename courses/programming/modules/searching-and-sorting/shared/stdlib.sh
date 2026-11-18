# the standard library lesson's packages in /home/learner/lab/searching-and-sorting: two programs and a library
@include mk.sh
@include lib.sh
mk /home/learner/lab/searching-and-sorting/bookshelf <<'RS'
struct Book {
    title: String,
    year: u32,
}

fn main() {
    // the books handed back today, in the order they came in
    let mut returned = vec![
        Book { title: String::from("Solaris"), year: 1961 },
        Book { title: String::from("Persuasion"), year: 1817 },
        Book { title: String::from("Dune"), year: 1965 },
        Book { title: String::from("Rob Roy"), year: 1817 },
        Book { title: String::from("Emma"), year: 1815 },
        Book { title: String::from("Frankenstein"), year: 1818 },
        Book { title: String::from("Ivanhoe"), year: 1819 },
        Book { title: String::from("Lolly Willowes"), year: 1926 },
        Book { title: String::from("Mrs Dalloway"), year: 1925 },
        Book { title: String::from("Orlando"), year: 1928 },
        Book { title: String::from("Northanger Abbey"), year: 1817 },
    ];

    // put the books in order here: by year, and books of the same year by title

    for b in &returned {
        println!("{} {}", b.year, b.title);
    }
}
RS
if [ ! -e /home/learner/lab/searching-and-sorting/scores/src/lib.rs ]; then
  lib /home/learner/lab/searching-and-sorting/scores
  cat > /home/learner/lab/searching-and-sorting/scores/src/lib.rs <<'RS'
// Adds a new score to `board`, a list of scores kept from the lowest to the
// highest, at a place that keeps it in order.
pub fn add_score(board: &mut Vec<u32>, score: u32) {
    board.push(score);
}
RS
fi
mk /home/learner/lab/searching-and-sorting/fridge_log <<'RS'
fn main() {
    // the fridge's temperature in degrees, every hour of the night
    let mut temps: Vec<f64> = vec![4.5, 3.75, 5.0, 4.25, 6.5, 3.5, 4.0];
    temps.sort();
    println!("sorted: {:?}", temps);
    println!("coldest {}, warmest {}, middle {}", temps[0], temps[temps.len() - 1], temps[temps.len() / 2]);
}
RS
