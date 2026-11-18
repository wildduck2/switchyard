# the version task's project: shopping_list as cargo new makes it, for a learner who skipped the task
# before it; a project that is already there is kept as it is
@include mk.sh
mk /home/learner/lab/what-programming-is/shopping_list <<'RS'
fn main() {
    println!("Hello, world!");
}
RS
