# Writes the saga lesson's five scripts into ~/lab/saga.
mkdir -p /home/learner/lab/saga
cat > /home/learner/lab/saga/place.sh <<'END'
@include place.sh
END
cat > /home/learner/lab/saga/payment.sh <<'END'
@include payment.sh
END
cat > /home/learner/lab/saga/shipping.sh <<'END'
@include shipping.sh
END
cat > /home/learner/lab/saga/orders.sh <<'END'
@include orders.sh
END
cat > /home/learner/lab/saga/trace.sh <<'END'
@include trace.sh
END
