# the searching and changing text lesson's packages in /home/learner/lab/text: a library and a program
@include mk.sh
@include lib.sh
if [ ! -e /home/learner/lab/text/catalog_search/Cargo.toml ]; then
  lib /home/learner/lab/text/catalog_search
  cat > /home/learner/lab/text/catalog_search/src/lib.rs <<'RS'
// Whether a title matches what someone typed in the search box: the query
// is in the title, ignoring upper and lower case and the spaces around the
// query. A query with nothing but spaces matches no title.
pub fn matches_search(title: &str, query: &str) -> bool {
    title.contains(query)
}
RS
fi
mk /home/learner/lab/text/spelling <<'RS'
fn main() {
    let note = String::from("The colour of the harbour at dusk is my favourite colour.");

    note.replace("colour", "color");
    note.replace("harbour", "harbor");
    note.replace("favourite", "favorite");

    println!("{note}");
}
RS
