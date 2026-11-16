# the loops or iterators lesson's packages in /home/learner/lab/functions-as-values: two libraries
# that already work, one written with loops and one with chains, for the learner to rewrite
@include lib.sh
lib /home/learner/lab/functions-as-values/stock
[ -e /home/learner/lab/functions-as-values/stock/src/lib.rs ] || cat > /home/learner/lab/functions-as-values/stock/src/lib.rs <<'RS'
pub struct Item {
    pub name: String,
    pub price: u32,
    pub in_stock: bool,
}

// The prices of the items in stock, added up.
pub fn total_in_stock(basket: &[Item]) -> u32 {
    let mut total = 0;
    for item in basket {
        if item.in_stock {
            total += item.price;
        }
    }
    total
}

// The names of the items that are out of stock, in the order they came.
pub fn out_of_stock(basket: &[Item]) -> Vec<String> {
    let mut names = Vec::new();
    for item in basket {
        if !item.in_stock {
            names.push(item.name.clone());
        }
    }
    names
}
RS
lib /home/learner/lab/functions-as-values/words
[ -e /home/learner/lab/functions-as-values/words/src/lib.rs ] || cat > /home/learner/lab/functions-as-values/words/src/lib.rs <<'RS'
// The words of the note that are longer than four letters, in capitals.
pub fn shout_long_words(note: &str) -> Vec<String> {
    note.split_whitespace()
        .filter(|word| word.len() > 4)
        .map(|word| word.to_uppercase())
        .collect()
}

// How many of the characters of the note are the vowels a, e, i, o or u.
pub fn count_vowels(note: &str) -> usize {
    note.chars().filter(|c| "aeiou".contains(*c)).count()
}
RS
