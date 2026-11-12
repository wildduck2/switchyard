import { expect, it } from "bun:test"

import { settleAfter } from "../typing"

it("waits for the shell after a line that runs sudo, and types plain lines a beat apart", () => {
  expect(settleAfter(["lab", "ls -l", "sudo systemctl enable --now firewalld", "sudo firewall-cmd --reload", "echo done"])).toEqual([
    false,
    false,
    true,
    true,
    false,
  ])
})

it("knows sudo wherever a line runs it: in the background, after a ; and in a command substitution", () => {
  const trace =
    "(sudo timeout 3 stdbuf -oL nft monitor trace < /dev/null > trace.txt 2>&1 &); sleep 0.5; sudo ip netns exec pc2 curl -s -m 1 http://192.168.10.1/; sleep 3"
  expect(settleAfter([trace, "x=$(sudo cat /etc/shadow | wc -l)", "true && sudo true", "ls | sudo tee f"])).toEqual([true, true, true, true])
})

it("does not take a word that only contains sudo for sudo", () => {
  expect(settleAfter(["ls /etc/sudoers.d", "echo pseudo terminal", "getent group sudo", "visudo -c"])).toEqual([false, false, false, false])
})

it("waits after a heredoc's last line when sudo opened it, as that is where the command runs", () => {
  expect(settleAfter(["sudo tee /etc/x >/dev/null <<'EOF'", "sudo is a word in here", "EOF", "cat /etc/x"])).toEqual([false, false, true, false])
  // the content of a heredoc a plain command opened is content too, sudo or not
  expect(settleAfter(['cat > run.sh <<"END"', "sudo systemctl restart ssh", "END", "sh run.sh"])).toEqual([false, false, false, false])
  // <<- strips the tabs before its delimiter
  expect(settleAfter(["sudo tee f <<-END", "a", "\tEND", "ls"])).toEqual([false, false, true, false])
  // two heredocs on one line are read one after the other
  expect(settleAfter(["sudo sh -s 3<<A <<B", "a", "A", "b", "B"])).toEqual([false, false, false, false, true])
})

it("does not take a here-string for a heredoc", () => {
  expect(settleAfter(["sudo tee f <<< hi", "ls"])).toEqual([true, false])
})

it("waits after lab run, boot and stop, which run again through sudo, but not after a bare lab, whose shell reads the lines", () => {
  expect(
    settleAfter([
      "lab run 'systemctl start cron'",
      `lab run "echo x | crontab -u learner -"`,
      "cd ~/lab && lab run 'ls'",
      "lab boot",
      "lab stop",
      "lab",
      "ls -l lab",
      "slab run x",
    ]),
  ).toEqual([true, true, true, true, true, false, false, false])
  // a heredoc lab run opens runs at its delimiter, as sudo's does
  expect(settleAfter(["lab run 'cat > /etc/x' <<'EOF'", "a", "EOF", "ls"])).toEqual([false, false, true, false])
})

it("waits after vm's commands, which run again through sudo, but not after a bare vm, whose shell reads the lines", () => {
  expect(
    settleAfter([
      "vm run 'systemctl get-default > /home/learner/default-target.txt'",
      "vm boot --uefi",
      "vm boot --disk data:1G:virtio",
      "vm reboot",
      "vm stop",
      "vm shutdown",
      "vm log | tail -n 5",
      "vm type 'root'",
      "vm disk extra 1G",
      "vm unplug extra",
      "vm monitor 'info block'",
      "cd ~/lab && vm run 'ls'",
      "vm",
      "ls -l vm.img",
      "lvm run x",
    ]),
  ).toEqual([true, true, true, true, true, true, true, true, true, true, true, true, false, false, false])
})
