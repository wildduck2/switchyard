# A machine with OpenSSH installed and no SSH of its own set up yet: no key for the learner, no
# known hosts, and the system's own service stopped. The lessons here run a server of their own on
# port 2222 of the loopback address instead, with its own host key and its own configuration file,
# so nothing outside the node can reach it and the machine's service is left alone.
# SSH_DIR is the learner's working folder. It holds work, an ordinary repository with some history,
# the server's configuration file sshd_config, and the server's host key. The repository being
# served is /srv/git/<the last part of SSH_DIR>/yard.git, which belongs to the learner: the
# permissions of a shared server are the previous lesson's subject, and this one is about identity.
# SSH_SHAPE decides how far the setup has got:
#   fresh    nothing of SSH is set up: no key for the learner, nobody authorized, the server not
#            running, and its configuration still carrying UsePAM no, which refuses an account
#            whose password is locked even when its key is right
#   running  the learner has a key at ~/.ssh/lab, it is authorized, and the server is running and
#            working. Nothing is in ~/.ssh/known_hosts, so the client does not know the host yet
#   pinned   as running, with the server's host key pinned in ~/.ssh/known_hosts
#   moved    as pinned, and then the server's host key was replaced and the server restarted, so
#            the entry in ~/.ssh/known_hosts is the old key and the client refuses to connect
# The dates and the identities of the commits are fixed, so every commit has the same hash for
# everybody; the identities in work are --local, so a learner who has configured none still gets
# commits and their --global settings are untouched. The keys are generated here rather than
# shipped, so no private key is ever in the course: their fingerprints are this machine's own and
# differ from the ones the lesson shows. An existing working folder is left alone, so pressing the
# setup button twice cannot rebuild a server under a solution.
set -eu
: "${SSH_DIR:=/home/learner/lab/hosting-and-transports/keys}"
: "${SSH_SHAPE:=fresh}"
SRV="/srv/git/$(basename "$SSH_DIR")"
if [ -d "$SSH_DIR" ]; then
  exit 0
fi

# a server another lesson left running holds the port this one listens on
sudo pkill -x sshd || true
rm -rf /home/learner/.ssh
# the directory sshd keeps its privilege separation in, which its own service would make
sudo mkdir -p /run/sshd

sudo mkdir -p /srv/git
sudo rm -rf "$SRV"
sudo mkdir -p "$SRV"
sudo chown learner:learner "$SRV"
git init -q --bare -b main "$SRV/yard.git"

mkdir -p "$SSH_DIR"
cd "$SSH_DIR"
git init -q -b main work
git -C work config set --local user.name 'Day Baker'
git -C work config set --local user.email day@example.com
cd "$SSH_DIR/work"

printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the oven list'
GIT_COMMITTER_DATE='2026-09-21T07:05:00+00:00' git tag -a v1 -m 'First full week'

printf 'The yard opens at five.\nThe gate is locked at nine.\n' > yard.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Note the gate hour'

git switch -q -c specials
printf 'Monday: rye\n' > specials.md
git add specials.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Start the specials board'
git switch -q main

git remote add origin "$SRV/yard.git"
git push -q origin main specials v1
git branch -q --set-upstream-to=origin/main main

# the server's own host key and configuration, both inside the working folder, so a reset takes
# them with it. The key has no passphrase: a server has to start without anybody typing one
cd "$SSH_DIR"
ssh-keygen -q -t ed25519 -f "$SSH_DIR/hostkey" -N '' -C 'yard server'
if [ "$SSH_SHAPE" = fresh ]; then
  pam=no
else
  pam=yes
fi
cat > "$SSH_DIR/sshd_config" <<CFG
# A Git server for one machine: it listens on the loopback address only, on a port above 1024, and
# it takes keys and nothing else. The host key, the pid file and the log are this folder's, so the
# machine's own SSH configuration in /etc/ssh is untouched.
Port 2222
ListenAddress 127.0.0.1
HostKey $SSH_DIR/hostkey
AuthorizedKeysFile /home/learner/.ssh/authorized_keys
PidFile $SSH_DIR/sshd.pid
PasswordAuthentication no
PermitRootLogin no
AllowUsers learner
UsePAM $pam
CFG

if [ "$SSH_SHAPE" = fresh ]; then
  exit 0
fi

# a key for the learner and an entry authorizing it, the pair of files every later shape needs
mkdir -p /home/learner/.ssh
chmod 700 /home/learner/.ssh
ssh-keygen -q -t ed25519 -f /home/learner/.ssh/lab -N '' -C 'learner@node1'
cat /home/learner/.ssh/lab.pub > /home/learner/.ssh/authorized_keys
chmod 600 /home/learner/.ssh/authorized_keys

start_server() {
  sudo /usr/sbin/sshd -f "$SSH_DIR/sshd_config" -E "$SSH_DIR/sshd.log"
  # the port, not a wait of so many seconds: a loaded machine takes longer to listen
  until ss -ltn | grep -q '127.0.0.1:2222'; do :; done
}
start_server

if [ "$SSH_SHAPE" = running ]; then
  exit 0
fi

ssh-keyscan -t ed25519 -p 2222 127.0.0.1 2>/dev/null > /home/learner/.ssh/known_hosts

if [ "$SSH_SHAPE" = pinned ]; then
  exit 0
fi

# the host key is replaced and the server restarted, which is what a rebuilt machine looks like
# from the client's side: the address answers, and it answers with a key nobody has seen before
sudo kill "$(cat "$SSH_DIR/sshd.pid")"
rm -f "$SSH_DIR/hostkey" "$SSH_DIR/hostkey.pub"
ssh-keygen -q -t ed25519 -f "$SSH_DIR/hostkey" -N '' -C 'yard server, rebuilt'
start_server
