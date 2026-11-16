# the base-case-and-recursive-case lesson's libraries in /home/learner/lab/recursion, whose functions
# the checks' tests call
@include lib.sh
lib /home/learner/lab/recursion/egg_boxes
[ -e /home/learner/lab/recursion/egg_boxes/src/lib.rs ] || cat > /home/learner/lab/recursion/egg_boxes/src/lib.rs <<'RS'
/// How many egg boxes this many eggs need. A box holds 6 eggs, and a box that is only partly full
/// still counts as a box.
pub fn boxes_needed(eggs: u32) -> u32 {
    if eggs == 0 {
        0
    } else {
        1 + boxes_needed(eggs - 6)
    }
}
RS
lib /home/learner/lab/recursion/tiles
[ -e /home/learner/lab/recursion/tiles/src/lib.rs ] || cat > /home/learner/lab/recursion/tiles/src/lib.rs <<'RS'
/// The side of the largest square tile that covers a floor of `width` by `length` exactly, with no
/// tile cut. Both sides are whole numbers of centimetres, at least 1.
pub fn largest_tile(width: u32, length: u32) -> u32 {
    todo!()
}
RS
