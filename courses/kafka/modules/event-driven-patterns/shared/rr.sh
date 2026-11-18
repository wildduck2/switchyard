# Writes the request-reply lesson's two programs into ~/lab/rr.
mkdir -p /home/learner/lab/rr
cat > /home/learner/lab/rr/responder.mts <<'END'
@include responder.mts
END
cat > /home/learner/lab/rr/requester.mts <<'END'
@include requester.mts
END
