# Writes the CQRS lesson's three scripts into ~/lab/cqrs.
mkdir -p /home/learner/lab/cqrs
cat > /home/learner/lab/cqrs/handler.sh <<'END'
@include handler.sh
END
cat > /home/learner/lab/cqrs/project.sh <<'END'
@include project.sh
END
cat > /home/learner/lab/cqrs/balance.sh <<'END'
@include balance.sh
END
