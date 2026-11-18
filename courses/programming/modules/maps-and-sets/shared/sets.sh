# the sets lesson's packages, in /home/learner/lab/maps-and-sets
@include mk.sh
@include lib.sh
mk /home/learner/lab/maps-and-sets/visitors <<'RS'
fn main() {
    // the museum's sign-in sheet for one day, in order
    let sign_ins = ["Ana", "Bo", "Ana", "Cy", "Dee", "Bo", "Ana", "Eli", "Cy"];

    let mut seen = Vec::new();
    for name in sign_ins {
        seen.push(name);
    }

    println!("visits: {}", sign_ins.len());
    println!("different visitors: {}", seen.len());
}
RS
if [ ! -e /home/learner/lab/maps-and-sets/recipes/src/lib.rs ]; then
  lib /home/learner/lab/maps-and-sets/recipes
  cat > /home/learner/lab/maps-and-sets/recipes/src/lib.rs <<'RS'
use std::collections::HashSet;

// The ingredients `recipe` needs that are not in `pantry`, in the recipe's order, each one
// once even when the recipe lists it twice.
pub fn missing(recipe: &[&str], pantry: &[&str]) -> Vec<String> {
    todo!("compare {recipe:?} with {pantry:?}")
}

// How many different ingredients two recipes have in common.
pub fn in_common(first: &[&str], second: &[&str]) -> usize {
    todo!("compare {first:?} with {second:?}")
}
RS
fi
