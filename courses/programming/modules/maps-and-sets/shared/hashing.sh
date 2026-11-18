# the how-a-hash-map-works lesson's packages, in /home/learner/lab/maps-and-sets
@include mk.sh
@include lib.sh
mk /home/learner/lab/maps-and-sets/toy_buckets <<'RS'
// a toy hash function: add up the numbers of the key's bytes
fn toy_hash(key: &str) -> usize {
    let mut sum = 0;
    for b in key.bytes() {
        sum += b as usize;
    }
    sum
}

fn main() {
    let stock = [("pens", 12), ("ink", 3), ("glue", 7), ("tape", 5), ("card", 40)];

    // six buckets, each a list of (key, value) pairs
    let mut table = vec![Vec::new(); 6];
    for (key, value) in stock {
        let b = toy_hash(key);
        table[b].push((key, value));
    }
    for (i, bucket) in table.iter().enumerate() {
        println!("bucket {i}: {bucket:?}");
    }
}
RS
if [ ! -e /home/learner/lab/maps-and-sets/toy_table/src/lib.rs ]; then
  lib /home/learner/lab/maps-and-sets/toy_table
  cat > /home/learner/lab/maps-and-sets/toy_table/src/lib.rs <<'RS'
// A toy hash table: a Vec of buckets, each bucket a Vec of (key, value) pairs.

// Which bucket `key` belongs in: add up the numbers of its bytes, divide by the number of
// buckets, and take the remainder.
pub fn bucket_for(key: &str, buckets: usize) -> usize {
    todo!("pick one of {buckets} buckets for {key}")
}

// The value for `key`, looking only in the bucket that bucket_for picks, or None.
pub fn find(table: &Vec<Vec<(String, u32)>>, key: &str) -> Option<u32> {
    todo!("find {key} in {table:?}")
}

// Puts the pair into the key's bucket. A key that is already there gets the new value, so
// a key is never in the table twice.
pub fn put(table: &mut Vec<Vec<(String, u32)>>, key: &str, value: u32) {
    todo!("put {key}: {value} into {table:?}")
}
RS
fi
