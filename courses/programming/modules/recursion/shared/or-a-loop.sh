# the recursion-or-a-loop lesson's libraries in /home/learner/lab/recursion, whose functions the
# checks' tests call
@include lib.sh
lib /home/learner/lab/recursion/stairs
[ -e /home/learner/lab/recursion/stairs/src/lib.rs ] || cat > /home/learner/lab/recursion/stairs/src/lib.rs <<'RS'
/// How many different ways there are to climb a staircase of `steps` stairs, going up one or two
/// stairs at a time.
pub fn ways(steps: u32) -> u64 {
    if steps <= 1 {
        1
    } else {
        ways(steps - 1) + ways(steps - 2)
    }
}
RS
lib /home/learner/lab/recursion/folders
[ -e /home/learner/lab/recursion/folders/src/lib.rs ] || cat > /home/learner/lab/recursion/folders/src/lib.rs <<'RS'
/// A folder on a disk: its name, the sizes of the files in it in KB, and the folders inside it.
pub struct Folder {
    pub name: String,
    pub file_sizes: Vec<u64>,
    pub folders: Vec<Folder>,
}

/// How many files there are in this folder and in every folder inside it, however deep.
pub fn count_files(folder: &Folder) -> usize {
    todo!()
}

/// How many levels of folders there are, counting this one: a folder with no folders inside it is
/// 1 level, and a folder whose deepest inside folder has none inside it is 2.
pub fn levels(folder: &Folder) -> u32 {
    todo!()
}
RS
