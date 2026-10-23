# A machine running a Git service the way a small team's host runs one: a service account called
# git that owns the repositories, one SSH server of this lesson's own on port 2222 of the loopback
# address, and a key of the learner's authorized for that account. Everybody who may push shares
# the one Unix account and is told apart by their key, which is what every hosted service does.
# SERVICE_DIR is the learner's working folder. It holds the server's configuration, its host key,
# its log and its pid file, so a reset takes the server with it. The repositories are
# /srv/git/<the last part of SERVICE_DIR>, owned by the git account, and yard.git in there carries
# main, specials and the tag v1.
# SERVICE_SHAPE decides how far the restriction has got:
#   open        the git account has an ordinary shell, /bin/sh, and the learner's key is authorized
#               for it with no options: anybody with that key gets a login on the machine
#   noaccess    the account's shell is git-shell, and no key is authorized for it yet
#   restricted  the account's shell is git-shell and the learner's key is authorized with no
#               options, so Git works and a shell does not
# The client side is set up in every shape: a key at ~/.ssh/lab, the server's host key pinned in
# ~/.ssh/known_hosts, and a Host block called yard in ~/.ssh/config that names the git account, so
# yard:/path is a complete Git URL. The dates and the identities of the commits are fixed, so every
# commit has the same hash for everybody. The keys are generated here rather than shipped, so no
# private key is ever in the course: their fingerprints are this machine's own and differ from the
# ones the lesson shows. An existing working folder is left alone, so pressing the setup button
# twice cannot rebuild a server under a solution.
set -eu
: "${SERVICE_DIR:=/home/learner/lab/hosting-and-transports/service}"
: "${SERVICE_SHAPE:=open}"
SRV="/srv/git/$(basename "$SERVICE_DIR")"
if [ -d "$SERVICE_DIR" ]; then
  exit 0
fi

# a server another lesson left running holds the port this one listens on
sudo pkill -x sshd || true
rm -rf /home/learner/.ssh
sudo mkdir -p /run/sshd

# the service account. Its home is where its authorized_keys lives; it has no password, and it
# never needs one, because it is reached by key and by nothing else
if ! id git >/dev/null 2>&1; then
  sudo useradd -m -d /home/git -s /bin/sh git
fi
if [ "$SERVICE_SHAPE" = open ]; then
  sudo usermod -s /bin/sh git
else
  sudo usermod -s /usr/bin/git-shell git
fi
sudo rm -rf /home/git/.ssh /home/git/git-shell-commands
sudo -H -u git mkdir -p /home/git/.ssh
sudo -H -u git chmod 700 /home/git/.ssh

# the repository the service serves, seeded through root and then handed to the service account
sudo mkdir -p /srv/git
sudo rm -rf "$SRV"
sudo mkdir -p "$SRV"
sudo git init -q --bare -b main "$SRV/yard.git"

mkdir -p "$SERVICE_DIR"
cd "$SERVICE_DIR"
git init -q -b main work
git -C work config set --local user.name 'Day Baker'
git -C work config set --local user.email day@example.com
cd "$SERVICE_DIR/work"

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
sudo git -C "$SERVICE_DIR/work" push -q origin main specials v1
# the pushes ran as root and left root-owned files in the learner's repository
sudo chown -R learner:learner "$SERVICE_DIR/work"
# and now the repositories belong to the service account, which is the only account that writes to
# them: every push arrives as git, whoever sent it
sudo chown -R git:git "$SRV"

# the client side: a key, the server, the pinned host key and a name for the server
mkdir -p /home/learner/.ssh
chmod 700 /home/learner/.ssh
ssh-keygen -q -t ed25519 -f /home/learner/.ssh/lab -N '' -C 'learner@node1'

cd "$SERVICE_DIR"
ssh-keygen -q -t ed25519 -f "$SERVICE_DIR/hostkey" -N '' -C 'yard server'
cat > "$SERVICE_DIR/sshd_config" <<CFG
# A Git service for one machine. AuthorizedKeysFile names the account's own file with %u, so the
# git account's list of keys is the one that decides who may reach the repositories.
Port 2222
ListenAddress 127.0.0.1
HostKey $SERVICE_DIR/hostkey
AuthorizedKeysFile /home/%u/.ssh/authorized_keys
PidFile $SERVICE_DIR/sshd.pid
PasswordAuthentication no
PermitRootLogin no
AllowUsers learner git
UsePAM yes
CFG
sudo /usr/sbin/sshd -f "$SERVICE_DIR/sshd_config" -E "$SERVICE_DIR/sshd.log"
# the port, not a wait of so many seconds: a loaded machine takes longer to listen
until ss -ltn | grep -q '127.0.0.1:2222'; do :; done

ssh-keyscan -t ed25519 -p 2222 127.0.0.1 2>/dev/null > /home/learner/.ssh/known_hosts
cat > /home/learner/.ssh/config <<'CFG'
Host yard
  HostName 127.0.0.1
  Port 2222
  User git
  IdentityFile ~/.ssh/lab
  IdentitiesOnly yes
CFG
chmod 600 /home/learner/.ssh/config

if [ "$SERVICE_SHAPE" = noaccess ]; then
  exit 0
fi

sudo sh -c "cat /home/learner/.ssh/lab.pub > /home/git/.ssh/authorized_keys"
sudo chown git:git /home/git/.ssh/authorized_keys
sudo chmod 600 /home/git/.ssh/authorized_keys
