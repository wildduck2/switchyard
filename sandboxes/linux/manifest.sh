#!/bin/sh
# The add-ons' clean test (the add-ons spec, section 3): every file in this node outside the
# folders that change on their own, one line each, with its type, mode, owner and group, and the
# SHA-256 of its content or where a link points. A list taken before an add-on goes on and one
# taken after it comes off again must be the same. Not part of the image: copy it into a node and
# run it there as root. Without -e: a file that vanishes as find walks says so on stderr, and the
# list goes on.
set -uf
# the folders that change on their own: the kernel's, /run and /tmp; logs and caches, the
# add-ons' downloads among them; apt's package lists; dpkg's and the account files' backups; what
# VS Code writes as it runs; the learner's folder; and the node's volume
prune='( -path /proc -o -path /sys -o -path /dev -o -path /run -o -path /tmp -o -path /var/log
  -o -path /var/cache -o -path /var/lib/apt/lists -o -name *-old -o -regex /etc/[^/]*-
  -o -path /home/learner/.openvscode-server -o -path /home/learner/lab -o -path /var/lib/docker ) -prune -o'
{
  # shellcheck disable=SC2086 # the words of the expression, which set -f keeps from globbing
  find / $prune -printf 'm\t%p\t%y %m %u:%g %l\n'
  # shellcheck disable=SC2086
  find / $prune -type f -exec sha256sum {} + | sed 's/^\([0-9a-f]*\)  /h\t\1\t/'
} | awk -F '\t' '$1 == "m" { m[$2] = $3; next } { h[$3] = $2 } END { for (p in m) print p, m[p] h[p] }' | LC_ALL=C sort
