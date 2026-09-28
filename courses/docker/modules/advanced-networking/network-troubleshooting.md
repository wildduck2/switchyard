---
id: network-troubleshooting
title: Troubleshooting container networks
summary: "When a connection to a container fails, guessing wastes hours. Work through five questions from the inside out: is the process listening, does the name resolve, is there a route, does a rule drop or rewrite it, do packets arrive. Bring tools to images that have none, find a container's interface on the host, read a packet capture, and fix a classic fault."
minutes: 20
objectives:
  - Diagnose a failing connection layer by layer with a fixed order of questions
  - Bring network tools to a container that has none, with nsenter or a container sharing its namespace
  - Find the host-side veth interface of a container
  - Capture a container's traffic with tcpdump and read the TCP handshake
sources:
  - title: Networking overview
    url: https://docs.docker.com/engine/network/
  - title: "docker container run: --network container:"
    url: https://docs.docker.com/reference/cli/docker/container/run/#network
  - title: nicolaka/netshoot
    url: https://github.com/nicolaka/netshoot
resources:
  - title: "tcpdump(1)"
    url: https://www.tcpdump.org/manpages/tcpdump.1.html
    kind: reference
    note: "Capture options, filter expressions and the output format, including TCP flags."
  - title: "A tcpdump tutorial with examples (Daniel Miessler)"
    url: https://danielmiessler.com/p/tcpdump/
    kind: article
    note: "The filters and flags you will use most, with worked examples."
  - title: "ss(8)"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
    kind: reference
    note: "Listing listening sockets with the addresses they are bound to and their owning process."
---

## Five questions, in order

"The container can't be reached" has a dozen possible causes. Asking the same questions in the same order finds the right one quickly, and each has its tool:

```diagram net-debug-ladder
Start with the process and work outwards; each step rules a layer in or out.
```

1. **Is the process listening, and on which address?** A server bound to `127.0.0.1` inside a container is unreachable from outside it, published port or not.
2. **Does the name resolve**, to the address you expect?
3. **Is there a route** from the client to that address, and back?
4. **Does a rule drop or rewrite the packets?** Firewall counters and the conntrack table tell.
5. **Do packets arrive, and do replies leave?** A capture settles any argument.

## Tools for images that have none

Production images rarely contain `ss`, `dig` or `tcpdump`, and installing tools into a running container changes the thing you are debugging. Bring the tools to the container's network namespace instead:

- **From the node, with `nsenter`:** `nsenter -t <pid> -n <command>` runs the node's tools inside the container's network, as the [[under-the-hood]] module showed.
- **From another container sharing the namespace:** `--network container:<name>` starts a container with no network of its own, inside the target's. Any image with tools will do:

```sh
docker run -d --name web -p 8080:80 nginx:alpine
docker run --rm --network container:web alpine netstat -ltn
```

```console
Active Internet connections (only servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State
tcp        0      0 0.0.0.0:80              0.0.0.0:*               LISTEN
tcp        0      0 :::80                   :::*                    LISTEN
```

The ready-made toolbox for this is `nicolaka/netshoot`, which bundles tcpdump, dig, curl, iperf3, mtr, nmap and dozens more: `docker run --rm -it --network container:web nicolaka/netshoot`. It is close to 900 MB, so this lesson uses the node's tools instead. Docker Desktop's `docker debug` does the same job with its own toolbox.

## A container's interface on the host

On a bridge network, each container's `eth0` is one end of a veth pair; the other end is on the host, plugged into the bridge. Capturing on that end shows the container's traffic from outside it. The container's `eth0` knows the index of its peer:

```sh
idx=$(docker exec web cat /sys/class/net/eth0/iflink)
ip -o link | awk -F': ' -v i=$idx '$1 == i {print $2}' | cut -d@ -f1
bridge link | grep docker0
```

```console
veth153ad79
126: veth153ad79@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master docker0 state forwarding priority 32 cost 2
```

`bridge link` lists every interface plugged into a bridge, `master docker0` being the one it belongs to.

```task
id: find-veth
title: Which veth is web's?
goal: "Container **web** runs on the default bridge next to other containers. Write the name of web's host-side veth interface, and nothing else, to `/root/lab/veth.txt`."
hints:
  - "`/sys/class/net/eth0/iflink` inside the container is the index of its peer on the host."
  - "`ip -o link` starts each line with the interface index."
setup: |
  docker rm -f web decoy1 decoy2 >/dev/null 2>&1
  docker run -d --name decoy1 alpine sleep 1d >/dev/null
  docker run -d --name web nginx:alpine >/dev/null
  docker run -d --name decoy2 alpine sleep 1d >/dev/null
checks:
  - name: /root/lab/veth.txt names web's veth
    run: |-
      idx=$(docker exec web cat /sys/class/net/eth0/iflink); want=$(ip -o link | awk -F': ' -v i=$idx '$1 == i {print $2}' | cut -d@ -f1); [ -n "$want" ] && [ "$(cat /root/lab/veth.txt)" = "$want" ] && echo matches
    expect: matches
solution: |
  ip -o link | awk -F': ' -v i=$(docker exec web cat /sys/class/net/eth0/iflink) '$1 == i {print $2}' | cut -d@ -f1 > /root/lab/veth.txt
```

## Reading a capture

`tcpdump` prints one line per packet. `-n` keeps addresses numeric, `-i` picks the interface, `-c` stops after a number of packets, `-w` saves them for Wireshark, and a filter such as `port 80` keeps the rest out. Run it in web's namespace while a request comes in:

```sh
pid=$(docker inspect -f '{{.State.Pid}}' web)
nsenter -t $pid -n tcpdump -ni eth0 -c 3 port 80 &
sleep 1; curl -s -o /dev/null localhost:8080; wait
```

```console
IP 172.17.0.1.48224 > 172.17.0.2.80: Flags [S], seq 2890311214, win 64240, length 0
IP 172.17.0.2.80 > 172.17.0.1.48224: Flags [S.], seq 1022365114, ack 2890311215, win 65160, length 0
IP 172.17.0.1.48224 > 172.17.0.2.80: Flags [.], ack 1, win 502, length 0
```

That is a TCP handshake: `[S]` is a SYN, the client asking to connect; `[S.]` is SYN-ACK, the server agreeing; `[.]` is the client's ACK. After it come data (`[P.]`) and the closing `[F.]`. The client here is `172.17.0.1`, the bridge's gateway, because `localhost` goes through docker-proxy.

What the handshake does tells you where to look:

| You see | It means |
| --- | --- |
| `[S]`, then `[S.]` | The server accepts connections; look higher up, at the application |
| `[S]`, then `[R.]` | The packet arrived, but nothing listens on that address and port |
| `[S]` repeated, no reply | Something drops it, or the reply goes another way |
| Nothing at all | The packet never gets here: a route, a rule, or a name that points elsewhere |

```quiz
id: syn-rst
question: "A capture in a container's namespace shows `[S]` to `172.17.0.2.80` answered immediately by `[R.]`. What is the most likely cause?"
options:
  - text: "No socket listens on 172.17.0.2 port 80: the server is down, on another port, or bound to 127.0.0.1"
    correct: true
  - text: "A firewall rule on the host drops the SYN"
    why: A dropped SYN gets no answer at all. The reset came from the container's own kernel.
  - text: "DNS resolved the wrong name"
    why: The packet reached the right address; DNS was fine.
explain: A reset is the kernel saying "nobody here on that port and address".
```

```task
id: capture
title: Capture a handshake
goal: "Container **web** publishes port 8080. Capture web's traffic on port 80 from inside its network namespace into `/root/lab/web.pcap`, while making at least one request to it, so the file holds the TCP handshake."
hints:
  - "`nsenter -t <pid> -n tcpdump -ni eth0 -c 5 -w /root/lab/web.pcap port 80 &` captures in the background."
  - "Then make a request with curl and `wait` for tcpdump to finish."
setup: |
  docker rm -f web >/dev/null 2>&1
  docker run -d --name web -p 8080:80 nginx:alpine >/dev/null
checks:
  - name: /root/lab/web.pcap holds a SYN to web on port 80
    run: tcpdump -r /root/lab/web.pcap -nn "dst host $(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' web) and dst port 80 and tcp[tcpflags] & tcp-syn != 0" 2>/dev/null | wc -l
    match: '[1-9][0-9]*'
  - name: and web's SYN-ACK back
    run: tcpdump -r /root/lab/web.pcap -nn "src port 80 and tcp[tcpflags] & (tcp-syn|tcp-ack) == (tcp-syn|tcp-ack)" 2>/dev/null | wc -l
    match: '[1-9][0-9]*'
solution: |
  nsenter -t $(docker inspect -f '{{.State.Pid}}' web) -n tcpdump -ni eth0 -c 5 -w /root/lab/web.pcap port 80 &
  sleep 1; curl -s -o /dev/null localhost:8080; wait
```

## A classic fault

A server that listens only on `127.0.0.1` works in development, where the client runs next to it, and breaks in a container, where every client comes in through `eth0`. Publishing the port does not help: DNAT and docker-proxy both deliver to the container's `eth0` address.

```console
$ curl localhost:8088
curl: (56) Recv failure: Connection reset by peer
$ nsenter -t $pid -n ss -ltn
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      9          127.0.0.1:80        0.0.0.0:*
```

The reset is the `[S]`, `[R.]` from the table above, and `ss` shows why. The fix is in the application's configuration: listen on `0.0.0.0` (or `::`), and let publishing decide who may reach it.

```task
id: fix-listen
title: The shop that will not open
goal: "Container **shop** serves `/root/lab/shop` with BusyBox httpd and publishes port 8088, yet `curl localhost:8088` fails. Find out why and fix it, so that node1 and node2 both get the page at port 8088 of node1. Keep the name shop, the image and the directory."
hints:
  - "Work through the questions: start with what shop listens on."
  - "`docker inspect -f '{{.Config.Cmd}}' shop` shows how it was started."
setup: |
  mkdir -p /root/lab/shop && echo 'shop is open' > /root/lab/shop/index.html
  docker rm -f shop >/dev/null 2>&1
  docker run -d --name shop -p 8088:80 -v /root/lab/shop:/www:ro busybox:1.37 httpd -f -p 127.0.0.1:80 -h /www >/dev/null
checks:
  - name: node1 gets the page
    run: curl -s --max-time 3 localhost:8088
    expect: shop is open
    within: 10
  - name: node2 gets the page
    node: 2
    run: curl -s --max-time 3 node1:8088
    expect: shop is open
    within: 10
  - name: shop still serves /root/lab/shop with busybox
    run: docker inspect -f '{{.Config.Image}} {{range .Mounts}}{{.Source}}{{end}}' shop
    match: 'busybox(:[0-9.]+)? /root/lab/shop'
solution: |
  docker rm -f shop
  docker run -d --name shop -p 8088:80 -v /root/lab/shop:/www:ro busybox:1.37 httpd -f -p 80 -h /www
```

```mistakes Common mistakes
- **Starting at the firewall.** Most failures are lower: a process on the wrong address or port, or a name that resolves elsewhere. Check those first; they take seconds.
- **Installing tools into the container you are debugging.** Use nsenter or `--network container:` and leave it as it was.
- **Capturing on the wrong interface.** `tcpdump -i any` on the node sees every packet twice, on the veth and on the bridge; a container's namespace sees only its own.
- **Reading curl's error without the handshake.** "Connection reset" and "timed out" point to different layers: a reset means something answered.
```
