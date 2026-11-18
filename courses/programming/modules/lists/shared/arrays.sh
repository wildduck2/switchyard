# the arrays lesson's programs, one package each in /home/learner/lab/lists
@include mk.sh
mk /home/learner/lab/lists/basket <<'RS'
fn main() {
    let items: [&str; 3] = ["milk", "eggs", "bread", "apples"];

    println!("{} things in the basket", items.len());
    println!("first: {}", items[0]);
    println!("last: {}", items[3]);
}
RS
mk /home/learner/lab/lists/noughts <<'RS'
fn main() {
    let mut board = [
        ['O', 'X', 'X'],
        ['O', 'X', ' '],
        [' ', ' ', ' '],
    ];

    // O plays in the bottom-left corner
    board[0][2] = 'O';

    println!("{:?}", board[0]);
    println!("{:?}", board[1]);
    println!("{:?}", board[2]);
    println!("left column: {}{}{}", board[0][0], board[1][0], board[2][0]);
}
RS
