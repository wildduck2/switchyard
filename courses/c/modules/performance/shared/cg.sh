cgrun() { valgrind --tool=cachegrind --cache-sim=yes --branch-sim=yes --D1=32768,8,64 --LL=8388608,16,64 --cachegrind-out-file=/dev/null "$@" 2>&1 >/dev/null; }
d1mr() { cgrun "$@" | sed -n 's/.*D1  misses: *[0-9,]* *( *\([0-9,]*\) rd.*/\1/p' | tr -d ,; }
bcm() { cgrun "$@" | sed -n 's/.*Mispredicts: *\([0-9,]*\) .*/\1/p' | tr -d ,; }
irs() { cgrun "$@" | sed -n 's/.*I refs: *\([0-9,]*\).*/\1/p' | tr -d ,; }
