# test and apply; a setup never fails on the learner's half-finished files
sudo nginx -t > /dev/null 2>&1 && sudo nginx -s reload > /dev/null 2>&1
true
