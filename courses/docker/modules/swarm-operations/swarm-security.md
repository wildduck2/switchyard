---
id: swarm-security
title: Swarm security
summary: A swarm authenticates and encrypts its own traffic from the first `docker swarm init`, with certificates whose role field decides what each node may do. Read the management port's TLS from outside, watch a promotion replace a certificate and gossip travel encrypted, see what a leaked join token gives away and how a removed node is shut out, rotate the root CA while a node is down, and hand the swarm a CA of your own.
minutes: 40
objectives:
  - Say what a swarm protects by default, and what it leaves to you
  - Read the management port's TLS from outside, and explain why a node with no certificate may connect
  - Explain how a certificate's role and swarm ID decide what a node may do, and watch promote and demote replace it
  - Tell what a leaked worker or manager token gives away, and remove an intruder so that its certificate is refused
  - Rotate the root CA, read the cross-signed certificate it uses, and find the node that keeps a rotation from finishing
  - Rotate to a root CA of your own, and read each refusal along the way
sources:
  - title: "Manage swarm security with public key infrastructure (PKI)"
    url: https://docs.docker.com/engine/swarm/how-swarm-mode-works/pki/
  - title: "docker swarm ca"
    url: https://docs.docker.com/reference/cli/docker/swarm/ca/
  - title: "docker swarm join-token"
    url: https://docs.docker.com/reference/cli/docker/swarm/join-token/
  - title: "Overlay network driver: encrypt traffic on an overlay network"
    url: https://docs.docker.com/engine/network/drivers/overlay/#encrypt-traffic-on-an-overlay-network
resources:
  - title: "Swarm tutorial: open protocols and ports between the hosts"
    url: https://docs.docker.com/engine/swarm/swarm-tutorial/#open-protocols-and-ports-between-the-hosts
    kind: docs
    note: "The ports and protocols nodes need between them, and nothing else."
  - title: "Protect the Docker daemon socket"
    url: https://docs.docker.com/engine/security/protect-access/
    kind: docs
    note: "Access to a manager's socket is control over the whole swarm; this is how to limit it."
  - title: "docker swarm update"
    url: https://docs.docker.com/reference/cli/docker/swarm/update/
    kind: reference
    note: "`--cert-expiry` and `--external-ca` on a running swarm."
  - title: "swarmkit: the certificate authority"
    url: https://github.com/moby/swarmkit/tree/master/ca
    kind: tool
    note: "The CA server, the TLS settings, the join token format and the root rotation reconciler."
  - title: "memberlist: security.go"
    url: https://github.com/hashicorp/memberlist/blob/master/security.go
    kind: tool
    note: "How each gossip packet is encrypted: a version byte, a 12-byte nonce, then AES-GCM."
---

## What the swarm protects

From the first `docker swarm init`, with no option:

| What | How it is protected | Where it is shown |
|:--|:--|:--|
| Management traffic, TCP 2377 | Mutual TLS, with certificates from the swarm's own CA | This lesson |
| Gossip between nodes, TCP and UDP 7946 | AES-128-GCM, with keys the managers make | This lesson |
| The Raft log on each manager's disk | Encrypted; autolock can lock its key | The autolock and backups lesson |
| Secrets | Kept in the Raft log, and sent only to nodes that run a task using them | [[swarm-fundamentals]] |
| Overlay traffic between containers, UDP 4789 | Nothing, unless the network is created with `--opt encrypted` | [[swarm-fundamentals]] |
| A manager's Docker socket | Nothing: whoever can use it runs the whole swarm | The end of this lesson |

The swarm cluster lesson in [[swarm-fundamentals]] read a node's certificate from its file and rotated a worker token. This lesson looks at the same machinery from the outside, and from the side of someone who should not be in the swarm.

## The management port, from outside

A fresh swarm: node1 is the manager, node2 and node3 are workers. `openssl s_client` connects to node1's port 2377 the way a new node does, with no certificate of its own:

```console runnable
$ openssl s_client -connect node1:2377 -alpn h2 </dev/null 2>/dev/null | grep -E '^ [0-9] s:|^   [iav]:|^Acceptable|^CN=|^New,|^ALPN|^Verify return'
 0 s:O=cq2qkmg8gbkqybnsxw4ai6koh, OU=swarm-manager, CN=yt5znk4mksorl61vf65ph78zs
   i:CN=swarm-ca
   a:PKEY: EC, (prime256v1); sigalg: ecdsa-with-SHA256
   v:NotBefore: Oct  5 21:26:00 2026 GMT; NotAfter: Jan  3 22:26:00 2027 GMT
Acceptable client certificate CA names
CN=swarm-ca
New, TLSv1.3, Cipher is TLS_AES_128_GCM_SHA256
ALPN protocol: h2
Verify return code: 21 (unable to verify the first certificate)
```

- **`openssl s_client -connect node1:2377 -alpn h2`**: a TLS client; `-alpn h2` offers HTTP/2, which gRPC runs on. `</dev/null` closes the connection once the handshake is done, and `grep` keeps the lines read below.
- **`0 s:O=cq2qkmg8…, OU=swarm-manager, CN=yt5znk4m…`**: the certificate node1 presents, with the swarm's ID as the organization, the role as the organizational unit and node1's ID as the common name.
- **`i:CN=swarm-ca`**: issued by the swarm's root CA.
- **`a:PKEY: EC, (prime256v1); sigalg: ecdsa-with-SHA256`**: an ECDSA key on the P-256 curve, signed with ECDSA and SHA-256.
- **`v:NotBefore: Oct  5 21:26:00 2026 GMT; NotAfter: Jan  3 22:26:00 2027 GMT`**: back-dated an hour, valid 90 days.
- **`Acceptable client certificate CA names`**, **`CN=swarm-ca`**: node1 asks the client for a certificate from that CA. It asks without insisting: the handshake went on with none.
- **`New, TLSv1.3, Cipher is TLS_AES_128_GCM_SHA256`**: TLS 1.3.
- **`ALPN protocol: h2`**: HTTP/2 agreed.
- **`Verify return code: 21 (unable to verify the first certificate)`**: openssl does not know `swarm-ca`, so it cannot check node1's certificate. A joining node has the same problem, and the join token solves it (below).

With the swarm's root certificate as the trust anchor, then with TLS 1.2 forced:

```console runnable
$ sudo openssl s_client -connect node1:2377 -alpn h2 -CAfile /var/lib/docker/swarm/certificates/swarm-root-ca.crt </dev/null 2>/dev/null | grep '^Verify return'; sudo openssl s_client -connect node1:2377 -tls1_2 -CAfile /var/lib/docker/swarm/certificates/swarm-root-ca.crt </dev/null 2>/dev/null | grep -E '^New,|^Verify return'
Verify return code: 0 (ok)
New, TLSv1.2, Cipher is ECDHE-ECDSA-AES128-GCM-SHA256
```

- **`-CAfile …/swarm-root-ca.crt`**: trust the swarm's root, read from node1's own disk.
- **`Verify return code: 0 (ok)`**: node1's certificate checks out against it.
- **`-tls1_2`**: offer TLS 1.2 only. **`New, TLSv1.2, Cipher is ECDHE-ECDSA-AES128-GCM-SHA256`**: accepted, with an ECDHE key exchange and AES-128-GCM. (Its verify line is indented in TLS 1.2's output, so this `grep` misses it.)

Anything older is refused:

```console runnable
$ openssl s_client -connect node1:2377 -max_protocol TLSv1.1 -cipher 'DEFAULT@SECLEVEL=0' </dev/null 2>&1 | grep -E 'error|^New,'
283DD3B9FFFF0000:error:0A00042E:SSL routines:ssl3_read_bytes:tlsv1 alert protocol version:ssl/record/rec_layer_s3.c:918:SSL alert number 70
New, (NONE), Cipher is (NONE)
```

- **`-max_protocol TLSv1.1 -cipher 'DEFAULT@SECLEVEL=0'`**: offer nothing newer than TLS 1.1. The security level 0 only lets OpenSSL itself send a TLS 1.1 hello; the refusal comes from node1.
- **`tlsv1 alert protocol version`**, **`SSL alert number 70`**: node1 answers with the `protocol_version` alert.
- **`New, (NONE), Cipher is (NONE)`**: no session.

The server's settings (from the source, swarmkit `ca/config.go`):

```go
// NewServerTLSConfig returns a tls.Config configured for a TLS Server, given a tls.Certificate
// and the PEM-encoded root CA Certificate
func NewServerTLSConfig(certs []tls.Certificate, rootCAPool *x509.CertPool) (*tls.Config, error) {
	if rootCAPool == nil {
		return nil, errors.New("valid root CA pool required")
	}

	return &tls.Config{
		Certificates: certs,
		// Since we're using the same CA server to issue Certificates to new nodes, we can't
		// use tls.RequireAndVerifyClientCert
		ClientAuth:               tls.VerifyClientCertIfGiven,
		RootCAs:                  rootCAPool,
		ClientCAs:                rootCAPool,
		PreferServerCipherSuites: true,
		CipherSuites:             slices.Clone(strongTLSCiphers),
		MinVersion:               tls.VersionTLS12,
		NextProtos:               alpnProtoStr,
	}, nil
}
```

- **`ClientAuth: tls.VerifyClientCertIfGiven`**: a client certificate is checked when one is sent, and not required. The comment says why: the same port hands certificates to nodes that have none yet.
- **`ClientCAs: rootCAPool`**: the CA it asks for, the `Acceptable client certificate CA names` above.
- **`MinVersion: tls.VersionTLS12`**: the TLS 1.1 refusal. The docs: "manager nodes and worker nodes encrypt communications using a minimum of TLS 1.2."
- **`NextProtos: alpnProtoStr`**: the `h2` agreed.

What a client with no certificate may call is written on each call (from the source, swarmkit `api/ca.proto`):

```go
service CA {
	rpc GetRootCACertificate(GetRootCACertificateRequest) returns (GetRootCACertificateResponse) {
		option (docker.protobuf.plugin.tls_authorization) = { insecure: true };
	};
	// GetUnlockKey returns the current unlock key for the cluster for the role of the client
	// asking.
	rpc GetUnlockKey(GetUnlockKeyRequest) returns (GetUnlockKeyResponse) {
		option (docker.protobuf.plugin.tls_authorization) = { roles: ["swarm-manager"] };
	};
}

service NodeCA {
	rpc IssueNodeCertificate(IssueNodeCertificateRequest) returns (IssueNodeCertificateResponse) {
		option (docker.protobuf.plugin.tls_authorization) = { insecure: true };
	};
	rpc NodeCertificateStatus(NodeCertificateStatusRequest) returns (NodeCertificateStatusResponse) {
		option (docker.protobuf.plugin.tls_authorization) = { insecure: true };
	};
}
```

- **`insecure: true`**: no certificate needed. Three calls: fetch the root certificate, ask for a node certificate, and ask how that request is going.
- **`roles: ["swarm-manager"]`**: `GetUnlockKey` is for managers only. The swarm's other services declare their roles the same way: all 43 calls of the control API (`api/control.proto`) want `swarm-manager`, and the dispatcher's 6 calls (`api/dispatcher.proto`), which agents use to report and get their tasks, take either role.

The role check itself (from the source, swarmkit `ca/auth.go`):

```go
// AuthorizeOrgAndRole takes in a context and a list of roles, and returns
// the Node ID of the node.
func AuthorizeOrgAndRole(ctx context.Context, org string, blacklistedCerts map[string]*api.BlacklistedCertificate, ou ...string) (string, error) {
	certSubj, err := certSubjectFromContext(ctx)
	if err != nil {
		return "", err
	}
	// Check if the current certificate has an OU that authorizes
	// access to this method
	if intersectArrays(certSubj.OrganizationalUnit, ou) {
		return authorizeOrg(certSubj, org, blacklistedCerts)
	}

	return "", status.Errorf(codes.PermissionDenied, "Permission denied: remote certificate not part of OUs: %v", ou)
}

// authorizeOrg takes in a certificate subject and an organization, and returns
// the Node ID of the node.
func authorizeOrg(certSubj pkix.Name, org string, blacklistedCerts map[string]*api.BlacklistedCertificate) (string, error) {
	if _, ok := blacklistedCerts[certSubj.CommonName]; ok {
		return "", status.Errorf(codes.PermissionDenied, "Permission denied: node %s was removed from swarm", certSubj.CommonName)
	}

	if len(certSubj.Organization) > 0 && certSubj.Organization[0] == org {
		return certSubj.CommonName, nil
	}

	return "", status.Errorf(codes.PermissionDenied, "Permission denied: remote certificate not part of organization: %s", org)
}
```

- **`intersectArrays(certSubj.OrganizationalUnit, ou)`**: the certificate's `OU` must be one of the roles the call allows. A worker's certificate says `swarm-worker`, so it is refused by every call that wants `swarm-manager`, however the request is made.
- **`blacklistedCerts[certSubj.CommonName]`**: a node ID removed from the swarm is refused, whatever its certificate says (below).
- **`certSubj.Organization[0] == org`**: the `O` must be this swarm's ID.

## Who listens, and what a role is

Which node listens on 2377, and the role in each node's certificate:

```console runnable
$ for n in node1 node2 node3; do echo "$n $(ssh -n $n "ss -ltn | grep -c ':2377 '") $(ssh -n $n sudo openssl x509 -in /var/lib/docker/swarm/certificates/swarm-node.crt -noout -subject)"; done
node1 1 subject=O=cq2qkmg8gbkqybnsxw4ai6koh, OU=swarm-manager, CN=yt5znk4mksorl61vf65ph78zs
node2 0 subject=O=cq2qkmg8gbkqybnsxw4ai6koh, OU=swarm-worker, CN=5rxle7ildc6ij85c0bfr25lrg
node3 0 subject=O=cq2qkmg8gbkqybnsxw4ai6koh, OU=swarm-worker, CN=xyzw9ye9pcbh9ppfr2fl7fbxa
```

- **`node1 1`**: one listening socket on 2377, on the manager. **`node2 0`**, **`node3 0`**: workers do not listen on it; they connect out to a manager.
- **`OU=swarm-manager`** on node1, **`OU=swarm-worker`** on node2 and node3, all with the same **`O=cq2qkmg8…`**.

A worker's own engine will not act on the swarm:

```console runnable
$ ssh -n node2 docker node ls; ssh -n node2 docker service create -d --name x nginx:alpine; ssh -n node2 docker swarm join-token worker
Error response from daemon: This node is not a swarm manager. Worker nodes can't be used to view or modify cluster state. Please run this command on a manager node or promote the current node to a manager.
Error response from daemon: This node is not a swarm manager. Worker nodes can't be used to view or modify cluster state. Please run this command on a manager node or promote the current node to a manager.
Error response from daemon: This node is not a swarm manager. Worker nodes can't be used to view or modify cluster state. Please run this command on a manager node or promote the current node to a manager.
```

- **`This node is not a swarm manager. Worker nodes can't be used to view or modify cluster state.`**: the same answer to `docker node ls`, `docker service create` and `docker swarm join-token`. Whoever controls a worker's socket controls that node's containers, and nothing else of the swarm.

The role lives in the certificate, so changing a role means a new certificate. Promote node2, and wait until its certificate file says `manager`:

```console runnable
$ docker node promote node2; for i in $(seq 60); do ssh -n node2 sudo openssl x509 -in /var/lib/docker/swarm/certificates/swarm-node.crt -noout -subject | grep -q manager && break; sleep 1; done; echo "after $i s"; ssh -n node2 "sudo openssl x509 -in /var/lib/docker/swarm/certificates/swarm-node.crt -noout -subject -ext subjectAltName; ss -ltn | grep ':2377 '; ls /var/lib/docker/swarm/certificates"
Node node2 promoted to a manager in the swarm.
after 2 s
subject=O=cq2qkmg8gbkqybnsxw4ai6koh, OU=swarm-manager, CN=5rxle7ildc6ij85c0bfr25lrg
X509v3 Subject Alternative Name:
    DNS:swarm-manager, DNS:5rxle7ildc6ij85c0bfr25lrg, DNS:swarm-ca
LISTEN 0      4096               *:2377             *:*
swarm-node.crt
swarm-node.key
swarm-root-ca.crt
```

- **`after 2 s`**: the loop's count; within two seconds node2 had a new certificate.
- **`OU=swarm-manager, CN=5rxle7il…`**: the same node ID, the new role.
- **`DNS:swarm-manager, DNS:5rxle7il…, DNS:swarm-ca`**: a manager's certificate also names `swarm-ca`, since a manager answers the CA's calls too.
- **`LISTEN … *:2377`**: node2 now listens on the management port.
- **`swarm-node.crt`**, **`swarm-node.key`**, **`swarm-root-ca.crt`**: the same three files, replaced in place.

And back:

```console runnable
$ docker node demote node2; for i in $(seq 60); do ssh -n node2 sudo openssl x509 -in /var/lib/docker/swarm/certificates/swarm-node.crt -noout -subject | grep -q worker && break; sleep 1; done; echo "after $i s"; ssh -n node2 "sudo openssl x509 -in /var/lib/docker/swarm/certificates/swarm-node.crt -noout -subject -ext subjectAltName; ss -ltn | grep -c ':2377 '; ls /var/lib/docker/swarm/certificates"
Manager node2 demoted in the swarm.
after 2 s
subject=O=cq2qkmg8gbkqybnsxw4ai6koh, OU=swarm-worker, CN=5rxle7ildc6ij85c0bfr25lrg
X509v3 Subject Alternative Name:
    DNS:swarm-worker, DNS:5rxle7ildc6ij85c0bfr25lrg
0
swarm-node.crt
swarm-node.key
swarm-root-ca.crt
```

- **`OU=swarm-worker`**, and **`DNS:swarm-worker, DNS:5rxle7il…`** without `swarm-ca`.
- **`0`**: nothing on 2377 any more.

## Gossip is encrypted too

Port 7946 carries the nodes' gossip: who is alive, and the table of every endpoint on each overlay network, with service names and addresses. Capture it on node1 while a global service called `gossipmarker` starts on a new overlay, `markernet`, on all three nodes (the capture runs `sudo tcpdump -i eth0 -U -w /home/learner/g.pcap 'port 7946'` in the background, from just before this command to just after it):

```console runnable
$ docker service create -d -q --name gossipmarker --network markernet --mode global busybox sleep 1d >/dev/null; sleep 12; docker network inspect --verbose -f '{{range $k, $v := .Services}}{{$k}} {{len $v.Tasks}} tasks{{end}}' markernet
gossipmarker 3 tasks
```

- **`docker network inspect --verbose`**: `--verbose` adds the network's `Services`, which the engine builds by walking the gossiped endpoint table (`GetTableByNetwork(libnetworkEPTable, nwID)` in libnetwork's `agent.go`). **`gossipmarker 3 tasks`**: the service and its three tasks, one per node, were in that table, so their entries crossed the wire.

What crossed the wire in those 14 or so seconds:

```console runnable
$ tcpdump -r /home/learner/g.pcap -nn 2>/dev/null | wc -l; tcpdump -r /home/learner/g.pcap -nn -A 2>/dev/null | grep -c gossipmarker; tcpdump -r /home/learner/g.pcap -nn 2>/dev/null | awk '{print $4, $5, $6, $7}' | sort | uniq -c | sort -rn | head -6
94
0
     47 > 172.19.0.3.7946: UDP, length
     24 > 172.19.0.4.7946: UDP, length
     23 > 172.19.0.5.7946: UDP, length
```

- **`94`**: packets on port 7946.
- **`0`**: `-A` prints each packet's bytes as text, and `gossipmarker` appears in none of them.
- **`47 > 172.19.0.3.7946: UDP`**, **`24 > 172.19.0.4.7946`**, **`23 > 172.19.0.5.7946`**: to node1, node2 and node3, all UDP. node1 only sees its own exchanges: 47 packets to it, 47 from it.

One packet in full:

```console runnable
$ tcpdump -r /home/learner/g.pcap -nn -X -c 1 udp 2>/dev/null | head -5
22:25:43.733878 IP 172.19.0.3.7946 > 172.19.0.4.7946: UDP, length 110
	0x0000:  4500 008a 23e6 4000 4011 be4f ac13 0003  E...#.@.@..O....
	0x0010:  ac13 0004 1f0a 1f0a 0076 58b5 01c2 aa96  .........vX.....
	0x0020:  fd23 f550 79fe 791d 93ea 66ae 9b2e d9e1  .#.Py.y...f.....
	0x0030:  d236 da6e aaeb f8c5 7c9b 9200 2c92 624c  .6.n....|...,.bL
```

- **`4500 008a … ac13 0003 ac13 0004`**: the IP header, 20 bytes, from 172.19.0.3 to 172.19.0.4.
- **`1f0a 1f0a 0076 58b5`**: the UDP header: ports `0x1f0a`, 7946, on both sides, length `0x76`, 118 (8 of header and the 110 of payload), checksum.
- **`01`**, at offset `0x1c`: the first byte of the payload, the encryption version.
- **`c2 aa96 fd23 f550 79fe 791d 93`**: the next 12 bytes, a random nonce.
- The remaining 97 bytes: AES-GCM ciphertext with its 16-byte tag at the end.

The layout is memberlist's, the gossip library Docker uses (from the source, memberlist `security.go`):

```go
	// Write the encryption version
	dst.WriteByte(byte(vsn))

	// Add a random nonce
	_, err = io.CopyN(dst, rand.Reader, nonceSize)
	if err != nil {
		return err
	}
```

- **`dst.WriteByte(byte(vsn))`**: the `01`. Version 1 is AES-GCM with no padding; version 0, which pads, is only used with memberlist's protocol version 1.
- **`io.CopyN(dst, rand.Reader, nonceSize)`**: the 12 random bytes.

The keys come from the managers' key manager (from the source, swarmkit `manager/keymanager/keymanager.go`):

```go
const (
	// DefaultKeyLen is the default length (in bytes) of the key allocated
	DefaultKeyLen = 16

	// DefaultKeyRotationInterval used by key manager
	DefaultKeyRotationInterval = 12 * time.Hour

	// SubsystemGossip handles gossip protocol between the agents
	SubsystemGossip = "networking:gossip"

	// SubsystemIPSec is overlay network data encryption subsystem
	SubsystemIPSec = "networking:ipsec"

	// DefaultSubsystem is gossip
	DefaultSubsystem = SubsystemGossip
	// number of keys to mainrain in the key ring.
	keyringSize = 3
)

// map of subsystems and corresponding encryption algorithm. Initially only
// AES_128 in GCM mode is supported.
var subsysToAlgo = map[string]api.EncryptionKey_Algorithm{
	SubsystemGossip: api.AES_128_GCM,
	SubsystemIPSec:  api.AES_128_GCM,
}
```

- **`DefaultKeyLen = 16`**: 16-byte keys, so AES-128.
- **`DefaultKeyRotationInterval = 12 * time.Hour`**: a new key every 12 hours.
- **`SubsystemGossip`**, **`SubsystemIPSec`**: two sets of keys, one for gossip and one for encrypted overlay networks.
- **`keyringSize = 3`**: three keys per subsystem, all made when the swarm starts; each rotation replaces the oldest (`rotateKey`, further down the same file).
- **`api.AES_128_GCM`**: the algorithm for both.

The managers send the keys to every node over its session with the dispatcher, and the engine gives the gossip ones to its network database (from the source, moby `daemon/libnetwork/agent.go`):

```go
	keys, _ := c.getKeys(subsysGossip)

	netDBConf := networkdb.DefaultConfig()
	netDBConf.BindAddr = listenAddr
	netDBConf.AdvertiseAddr = advertiseAddr
	netDBConf.Keys = keys
```

- **`c.getKeys(subsysGossip)`**: only the `networking:gossip` keys.
- **`netDBConf.Keys = keys`**: the network database encrypts with them.

The IPsec keys, the other subsystem, are only used by networks created with `--opt encrypted`: the overlay traffic on UDP 4789 is not encrypted otherwise ([[swarm-fundamentals]], *The routing mesh and overlays*, captures both).

## A join token works both ways

A token is `SWMTKN-1-<digest>-<secret>`. The docs: "When a node joins the swarm, the joining node uses the digest to validate the root CA certificate from the remote manager. The remote manager uses the secret to ensure the joining node is an approved node."

The first check is the joining node's. On a new swarm, take the worker token, change the last character of its digest part, and join node3 with it:

```console runnable
$ t=$(docker swarm join-token -q worker); d=$(echo $t | cut -d- -f3); case $d in *0) b=${d%?}1;; *) b=${d%?}0;; esac; bad=$(echo $t | sed "s/$d/$b/"); ssh -n node3 docker swarm leave; ssh -n node3 docker swarm join --token $bad node1:2377
Node left the swarm.
Error response from daemon: remote CA does not match fingerprint. Expected: 940cb5101b7cc8d2a63d2c40c350f18a1028a9dbeda9a63f6bfdbeee0b2f3f08
```

- **`d=$(echo $t | cut -d- -f3)`**: the third `-`-separated field, the digest. **`${d%?}`** drops its last character, and the `case` puts back a different one; `sed` swaps the altered digest into the token.
- **`Node left the swarm.`**: node3 leaves first, to be free to join.
- **`remote CA does not match fingerprint. Expected: 940cb510…`**: node3 fetched node1's root certificate, hashed it, and the hash is not the one in the token. It stops there, before sending its secret anywhere. **`Expected`** is the token's digest, in hex.

The check (from the source, swarmkit `ca/certificates.go`):

```go
	response, err := client.GetRootCACertificate(ctx, &api.GetRootCACertificateRequest{})
	if err != nil {
		return RootCA{}, err
	}

	// If a bundle of certificates are provided, the digest covers the entire bundle and not just
	// one of the certificates in the bundle.  Otherwise, a node can be MITMed while joining if
	// the MITM CA provides a single certificate which matches the digest, and providing arbitrary
	// other non-verified root certs that the manager certificate actually chains up to.
	if d != "" {
		verifier := d.Verifier()
		if err != nil {
			return RootCA{}, errors.Wrap(err, "unexpected error getting digest verifier")
		}

		io.Copy(verifier, bytes.NewReader(response.Certificate))

		if !verifier.Verified() {
			return RootCA{}, errors.Errorf("remote CA does not match fingerprint. Expected: %s", d.Encoded())
		}
	}
```

- **`client.GetRootCACertificate`**: the call with `insecure: true` above; anyone may fetch the root certificate.
- **`io.Copy(verifier, bytes.NewReader(response.Certificate))`**: the digest covers the certificate as the manager sent it, PEM text and all.
- The comment: a digest of the whole bundle, so a man in the middle cannot slip in a certificate of their own next to one that matches.

This is what makes a token safe to use over an untrusted network: a fake manager cannot pass the digest check, so it never sees the secret.

The second check is the manager's (from the source, swarmkit `ca/server.go`, in `IssueNodeCertificate`, after the checks for a node that already has a certificate):

```go
	role := api.NodeRole(-1)

	s.mu.Lock()
	if subtle.ConstantTimeCompare([]byte(s.joinTokens.Manager), []byte(request.Token)) == 1 {
		role = api.NodeRoleManager
	} else if subtle.ConstantTimeCompare([]byte(s.joinTokens.Worker), []byte(request.Token)) == 1 {
		role = api.NodeRoleWorker
	}
	s.mu.Unlock()

	if role < 0 {
		return nil, status.Errorf(codes.InvalidArgument, "A valid join token is necessary to join this cluster")
	}
```

- **`subtle.ConstantTimeCompare`**: the token is compared in constant time, so the time an answer takes says nothing about how much of a guess was right.
- **`api.NodeRoleManager`**, **`api.NodeRoleWorker`**: the token decides the role. Whoever has the manager token becomes a manager.
- **`A valid join token is necessary to join this cluster`**: the error for anything else, as in the swarm cluster lesson.

### What a leaked manager token gives away

Join node3 again, this time with the manager token, and look around from it (the capture removed node3's old, down entry first):

```console runnable
$ ssh -n node3 docker swarm join --token $(docker swarm join-token -q manager) node1:2377; ssh -n node3 "docker node ls --format '{{.Hostname}} {{.ManagerStatus}}'; docker secret ls --format '{{.Name}}'; sudo ls /var/lib/docker/swarm/raft"
This node joined a swarm as a manager.
node1 Leader
node2
node3 Reachable
db-pass
snap-v3-encrypted
wal-v3-encrypted
```

- **`This node joined a swarm as a manager.`**
- **`node1 Leader`**, **`node3 Reachable`**: node3 sees the whole swarm, and votes in it.
- **`db-pass`**: the secret created on node1 before node3 joined, visible from node3.
- **`snap-v3-encrypted`**, **`wal-v3-encrypted`**: node3 now holds its own copy of the Raft log, secrets included. It is encrypted, with a key in the headers of node3's own `swarm-node.key` (the autolock and backups lesson); whoever runs node3 can read it. Autolock would not help either: a manager may call `GetUnlockKey`, the `swarm-manager` call above.

A leaked worker token is less, but not nothing: the new worker gets tasks, and with them the secrets and configs of those tasks.

### Remove an intruder

The response: find the manager you did not add, demote it, remove it, and change the token it used:

```console runnable
$ docker node ls -f role=manager --format '{{.ID}} {{.Hostname}} {{.ManagerStatus}}'; docker node demote node3; for i in $(seq 30); do [ "$(docker node inspect -f '{{.ManagerStatus}}' node3)" = '<nil>' ] && break; sleep 1; done; docker node rm --force node3; docker swarm join-token --rotate manager | head -1; docker node ls --format '{{.Hostname}} {{.Status}}'
nvgzkihmzvw2hom1th2q4j4vc node1 Leader
7p9b4wkao0h8gi40961sjgg6y node3 Reachable
Manager node3 demoted in the swarm.
node3
Successfully rotated manager join token.
node1 Ready
node2 Ready
```

- **`docker node ls -f role=manager`**: two managers, **`node1 Leader`** and **`node3 Reachable`**.
- **`Manager node3 demoted in the swarm.`**: the role changes at once, but node3 leaves the Raft member list a moment later; the loop waits until its **`ManagerStatus`** is `<nil>`, since `docker node rm` refuses a Raft member even with `--force` (the node maintenance lesson).
- **`node3`**: removed, while still up, by `--force`.
- **`Successfully rotated manager join token.`**: `| head -1` keeps the first line of `docker swarm join-token --rotate manager`; the rest is the new join command.
- **`node1 Ready`**, **`node2 Ready`**: node3 is gone from the list.

What node3 thinks of it, 25 seconds later:

```console runnable
$ ssh -n node3 "docker info -f '{{.Swarm.LocalNodeState}} {{.Swarm.NodeID}}'; sudo ls /var/lib/docker/swarm; sudo find /var/lib/docker/swarm/raft -type f"
active 7p9b4wkao0h8gi40961sjgg6y
certificates
docker-state.json
raft
state.json
worker
```

- **`active 7p9b4wka…`**: node3's engine still says it is in the swarm, with the node ID that was removed.
- **`raft`** is there, and `find … -type f` prints nothing: no Raft log, no snapshot. node3 deleted them itself when it was demoted.

The deletion (from the source, swarmkit `node/node.go`, then `manager/state/raft/raft.go`):

```go
	select {
	case <-done:
		return false, runErr
	case <-workerRole:
		log.G(ctx).Info("role changed to worker, stopping manager")
		clearData = true
	case <-m.RemovedFromRaft():
		log.G(ctx).Info("manager removed from raft cluster, stopping manager")
		clearData = true
	case <-ctx.Done():
		return false, ctx.Err()
```

```go
	defer func() {
		cancel()
		n.stop(ctx)
		if n.clearData {
			// Delete WAL and snapshots, since they are no longer
			// usable.
			if err := n.raftLogger.Clear(ctx); err != nil {
				log.G(ctx).WithError(err).Error("failed to move wal after node removal")
			}
			// clear out the DEKs
			if err := n.keyRotator.UpdateKeys(EncryptionKeys{}); err != nil {
				log.G(ctx).WithError(err).Error("could not remove DEKs")
			}
		}
		n.done()
	}()
```

- **`case <-workerRole:`** with **`clearData = true`**: a demotion stops the manager and asks for its data to be cleared.
- **`n.raftLogger.Clear(ctx)`**: the log and snapshots go. **`n.keyRotator.UpdateKeys(EncryptionKeys{})`**: so do the keys that encrypted them.

An honest node cleans up after itself. An intruder's machine does what its owner wants, and could have kept a copy: after a manager token leaks, replace the secrets too (rotation is in [[swarm-fundamentals]]).

And its log (6794 is the length of node3's log just before the removal, taken by the capture; `sed` keeps the time and the error):

```console runnable
$ ssh -n node3 "tail -n +6794 /var/log/dockerd.log | grep 'session failed' | tail -2" | sed 's/.*time="\([^.]*\).*error="\(.*\)" module.*/\1 \2/'
2026-10-05T22:31:49 rpc error: code = PermissionDenied desc = Permission denied: unauthorized peer role: rpc error: code = PermissionDenied desc = Permission denied: node 7p9b4wkao0h8gi40961sjgg6y was removed from swarm
2026-10-05T22:31:51 rpc error: code = PermissionDenied desc = Permission denied: unauthorized peer role: rpc error: code = PermissionDenied desc = Permission denied: node 7p9b4wkao0h8gi40961sjgg6y was removed from swarm
```

- **`Permission denied: node 7p9b4wka… was removed from swarm`**: the blacklist check in `authorizeOrg`, above. node3's certificate is still valid and signed by the swarm's CA, and it is refused anyway: `docker node rm` put its node ID on the cluster's list of blacklisted certificates.
- **`unauthorized peer role`**: the outer message, from `AuthorizeForwardedRoleAndOrg` further down `ca/auth.go`, which wraps the error of `AuthorizeOrgAndRole`.
- **`22:31:49`**, **`22:31:51`**: it keeps trying, every few seconds, for as long as its engine runs. To use the machine again: `docker swarm leave --force` on it, then join with a current token.

```quiz
id: token-leak
question: The worker join token was pasted in a public chat. You rotate it. What happens to the workers that already joined with it?
options:
  - text: Nothing. They stay in the swarm, and only new joins need the new token
    correct: true
  - text: They are disconnected until they join again with the new token
    why: A token is only checked when a node asks for its first certificate. After that, the node proves who it is with the certificate.
  - text: They become managers
    why: Only the manager token gives the manager role, and only at joining.
  - text: They are removed from the swarm
    why: Removing a node is `docker node rm`; a token rotation does not touch the node list.
explain: A join token is only checked when a node joins. After that, a node proves who it is with its certificate.
```

```quiz
id: removed-node
question: A manager removes a worker with `docker node rm --force` while the worker is still running. What does the worker's own engine do?
options:
  - text: It keeps reporting that it is in the swarm, and keeps getting `was removed from swarm` from the managers
    correct: true
  - text: It leaves the swarm by itself and reports `inactive`
    why: It still reported `active` 25 seconds later, with the removed node ID.
  - text: It joins again with its certificate, under a new node ID
    why: Joining takes a token; its certificate's node ID is on the blacklist.
  - text: Its certificate is revoked, so TLS to port 2377 fails
    why: The TLS handshake still works; the refusal comes after it, from the node ID's place on the blacklist.
explain: The removal puts the node ID on the cluster's blacklist. The node is refused at every call, but nothing tells its engine to leave.
```

## Certificate lifetimes

Node certificates last 90 days unless the swarm says otherwise. On a new swarm, try half an hour, then 30 days:

```console runnable
$ docker swarm update --cert-expiry 30m; docker swarm update --cert-expiry 720h; docker info -f '{{.Swarm.Cluster.Spec.CAConfig.NodeCertExpiry}}'; date -u; sudo openssl x509 -in /var/lib/docker/swarm/certificates/swarm-node.crt -noout -enddate
Error response from daemon: rpc error: code = InvalidArgument desc = minimum certificate expiry time is: 1h0m0s
Swarm updated.
720h0m0s
Mon Oct  5 22:41:48 UTC 2026
notAfter=Jan  3 22:42:00 2027 GMT
```

- **`minimum certificate expiry time is: 1h0m0s`**: the managers refuse anything under an hour (`MinNodeCertExpiration`, from the swarm cluster lesson).
- **`Swarm updated.`** and **`720h0m0s`**: 30 days, now in the swarm's spec.
- **`date -u`** says **`Oct  5 22:41:48`**, and node1's certificate still ends **`Jan  3 22:42:00 2027`**: 90 days. The setting shapes the **next** certificate each node gets; nothing is reissued now.

`docker swarm ca` has a `--cert-expiry` flag too, and prints the current root:

```console runnable
$ docker swarm ca --cert-expiry 720h; docker swarm ca | head -2; docker swarm ca > old-root.pem; openssl x509 -in old-root.pem -noout -subject -enddate -ext subjectKeyIdentifier
`--cert-expiry` flag requires the `--rotate` flag to update the CA
-----BEGIN CERTIFICATE-----
MIIBajCCARCgAwIBAgIUHmO3WYwpr8ULXTy60g1oXu++8nwwCgYIKoZIzj0EAwIw
subject=CN=swarm-ca
notAfter=Sep 30 22:37:00 2046 GMT
X509v3 Subject Key Identifier:
    F0:55:E2:D3:DA:A9:CA:E9:D8:AF:1F:BB:9B:C4:26:80:BE:94:5D:D6
```

- **`` `--cert-expiry` flag requires the `--rotate` flag to update the CA ``**: on `docker swarm ca`, the flag only goes with a rotation; to change the lifetime alone, use `docker swarm update`.
- **`docker swarm ca`**, with no option, prints the root certificate in PEM; **`head -2`** shows its start.
- **`docker swarm ca > old-root.pem`**: kept for later. **`subject=CN=swarm-ca`**, **`notAfter=Sep 30 22:37:00 2046`**, and its **Subject Key Identifier**, **`F0:55:E2:D3:…`**, a hash of its public key.

The CLI's check (from the source, docker/cli `cli/command/swarm/ca.go`):

```go
	if !opts.rotate {
		for _, f := range []string{flagCACert, flagCAKey, flagCertExpiry, flagExternalCA} {
			if flags.Changed(f) {
				return fmt.Errorf("`--%s` flag requires the `--rotate` flag to update the CA", f)
			}
		}
		return displayTrustRoot(dockerCLI.Out(), res)
	}
```

- **`flagCACert, flagCAKey, flagCertExpiry, flagExternalCA`**: four flags that need `--rotate`. Without any of them, **`displayTrustRoot`** prints the root.

## Rotate the root CA

If a manager or the CA key may have leaked, replace the root. The docs list what happens:

> 1. Docker generates a cross-signed certificate. This means that a version of the new root CA certificate is signed with the old root CA certificate. This cross-signed certificate is used as an intermediate certificate for all new node certificates. This ensures that nodes that still trust the old root CA can still validate a certificate signed by the new CA.
> 2. Docker also tells all nodes to immediately renew their TLS certificates. This process may take several minutes, depending on the number of nodes in the swarm.
> 3. After every node in the swarm has a new TLS certificate signed by the new CA, Docker forgets about the old CA certificate and key material, and tells all the nodes to trust the new CA certificate only.

To watch the middle of it, keep one node from finishing: save both join tokens, and stop node3's engine (`sudo sandbox-dockerd stop` is this lab's way; on a host it would be `systemctl stop docker`):

```console runnable
$ docker swarm join-token -q worker > old-worker; docker swarm join-token -q manager > old-manager; ssh -n node3 sudo sandbox-dockerd stop; for i in $(seq 60); do [ "$(docker node inspect -f '{{.Status.State}}' node3)" = down ] && break; sleep 1; done; docker node ls --format '{{.Hostname}} {{.Status}} {{.TLSStatus}}'
node1 Ready Ready
node2 Ready Ready
node3 Down Ready
```

- **`node3 Down Ready`**: node3 is down. **`TLS STATUS`** is still `Ready`: its certificate is fine for the current root.

Start the rotation in the background, and look 10 seconds in:

```console runnable
$ docker swarm ca --rotate > rot.txt 2>&1 & echo $! > rot.pid; sleep 10; docker node ls --format '{{.Hostname}} {{.Status}} {{.TLSStatus}}'; docker info -f '{{.Swarm.Cluster.RootRotationInProgress}}'; tail -n 3 rot.txt
node1 Ready Ready
node2 Ready Ready
node3 Down Needs Rotation
true
desired root digest: sha256:bd15f996404d8e0c98cb6be448db69e6235436679f42afb30cb8624cfaea0fcc
desired root digest: sha256:bd15f996404d8e0c98cb6be448db69e6235436679f42afb30cb8624cfaea0fcc
desired root digest: sha256:bd15f996404d8e0c98cb6be448db69e6235436679f42afb30cb8624cfaea0fcc
```

- **`docker swarm ca --rotate > rot.txt 2>&1 &`**: rotate, with its output in a file; **`echo $! > rot.pid`** keeps the process ID.
- **`node1 Ready Ready`**, **`node2 Ready Ready`**: both already renewed.
- **`node3 Down Needs Rotation`**: node3 still has a certificate from the old root.
- **`true`**: `RootRotationInProgress`.
- **`desired root digest: sha256:bd15f996…`**: what `docker swarm ca --rotate` prints, again and again (below).

`TLS STATUS` is the CLI comparing each node's TLS information with the swarm's (from the source, docker/cli `cli/command/node/formatter.go`):

```go
func (c *nodeContext) TLSStatus() string {
	if c.info.Cluster == nil || isEmptyTLSInfo(c.info.Cluster.TLSInfo) || isEmptyTLSInfo(c.n.Description.TLSInfo) {
		return "Unknown"
	}
	if equalTLSInfo(c.n.Description.TLSInfo, c.info.Cluster.TLSInfo) {
		return "Ready"
	}
	return "Needs Rotation"
}
```

The swarm's side (from the source, moby `daemon/cluster/convert/swarm.go`, then swarmkit `ca/reconciler.go`):

```go
			TLSInfo: types.TLSInfo{
				TrustRoot: string(c.RootCA.CACert),
			},
			RootRotationInProgress: c.RootCA.RootRotation != nil,
```

```go
	issuerInfo, err := ca.IssuerFromAPIRootCA(&c.RootCA)
	if err == nil && issuerInfo != nil {
		swarm.TLSInfo.CertIssuerSubject = issuerInfo.Subject
		swarm.TLSInfo.CertIssuerPublicKey = issuerInfo.PublicKey
	}
```

```go
// IssuerFromAPIRootCA returns the desired issuer given an API root CA object
func IssuerFromAPIRootCA(rootCA *api.RootCA) (*IssuerInfo, error) {
	wantedIssuer := rootCA.CACert
	if rootCA.RootRotation != nil {
		wantedIssuer = rootCA.RootRotation.CACert
	}
```

- **`TrustRoot: string(c.RootCA.CACert)`**: the current root, the **old** one until the rotation ends.
- **`RootRotationInProgress: c.RootCA.RootRotation != nil`**: the `true` above.
- **`wantedIssuer = rootCA.RootRotation.CACert`**: during a rotation, the issuer every node should have is the **new** root. node1 and node2 trust the old root and have a certificate from the new one, which matches both; node3 does not.

### The certificate a node gets during the rotation

node2's certificate file, split into its certificates:

```console runnable
$ ssh -n node2 sudo cat /var/lib/docker/swarm/certificates/swarm-node.crt > n2.crt; grep -c 'BEGIN CERT' n2.crt; awk '/BEGIN/{n++} {print > ("c" n ".pem")}' n2.crt; for f in c1.pem c2.pem; do echo "$f:"; openssl x509 -in $f -noout -subject -issuer -enddate -ext subjectKeyIdentifier,authorityKeyIdentifier; done
2
c1.pem:
subject=O=3qr12a46qwpedrr8ux4msh8ok, OU=swarm-worker, CN=w267c46ks4pbj55gdjjgq13mq
issuer=CN=swarm-ca
notAfter=Nov  4 22:42:00 2026 GMT
X509v3 Subject Key Identifier:
    0B:A6:94:75:6D:30:37:FB:E4:E6:33:0A:CC:15:AB:E3:1A:BA:F7:EF
X509v3 Authority Key Identifier:
    8F:05:6C:45:A5:7C:0C:99:63:18:86:D9:32:15:F3:38:13:92:84:DD
c2.pem:
subject=CN=swarm-ca
issuer=CN=swarm-ca
notAfter=Sep 30 22:37:00 2046 GMT
X509v3 Subject Key Identifier:
    8F:05:6C:45:A5:7C:0C:99:63:18:86:D9:32:15:F3:38:13:92:84:DD
```

- **`2`**: the file holds two certificates now.
- **`awk '/BEGIN/{n++} {print > ("c" n ".pem")}'`**: writes each one to its own file, `c1.pem` and `c2.pem`.
- **`c1.pem`**: node2's own certificate, **`OU=swarm-worker`**, ending **`Nov  4 22:42:00 2026`**: 30 days, since it was issued after `--cert-expiry 720h`. Its **Authority Key Identifier**, **`8F:05:6C:45:…`**, names the key that signed it.
- **`c2.pem`**: **`subject=CN=swarm-ca`**, **`issuer=CN=swarm-ca`**, and Subject Key Identifier **`8F:05:6C:45:…`**: the new root's key, in a certificate that is not the new root (the old root's key was `F0:55:E2:D3:…`). It has no Authority Key Identifier.

Subject and issuer are both `CN=swarm-ca`, so `openssl verify` takes `c2.pem` for a self-signed certificate and stops. A short Python script with the `cryptography` package checks each signature directly instead:

```console runnable
$ cat issued.py; python3 issued.py c1.pem old-root.pem c2.pem; python3 issued.py c2.pem old-root.pem c2.pem
import sys
from cryptography import x509
cert = x509.load_pem_x509_certificate(open(sys.argv[1], 'rb').read())
for path in sys.argv[2:]:
    issuer = x509.load_pem_x509_certificate(open(path, 'rb').read())
    try:
        cert.verify_directly_issued_by(issuer)
        print(sys.argv[1], 'is signed by', path)
    except Exception as e:
        print(sys.argv[1], 'is not signed by', path, '-', type(e).__name__)
c1.pem is not signed by old-root.pem - InvalidSignature
c1.pem is signed by c2.pem
c2.pem is signed by old-root.pem
c2.pem is not signed by c2.pem - InvalidSignature
```

- **`verify_directly_issued_by(issuer)`**: checks that the issuer's subject matches and that its public key verifies the certificate's signature; it raises **`InvalidSignature`** when the key does not.
- **`c1.pem is not signed by old-root.pem`**, **`c1.pem is signed by c2.pem`**: node2's certificate is signed with the new key.
- **`c2.pem is signed by old-root.pem`**: the new key's certificate is signed by the old root. This is the docs' cross-signed certificate.
- **`c2.pem is not signed by c2.pem`**: so it is not self-signed, whatever its names say.

A node that still trusts only the old root can follow node2's chain: `c1` → `c2` → old root.

### Let it finish

Start node3's engine again, and wait for the `docker swarm ca --rotate` process to end:

```console runnable
$ ssh -n node3 sudo sandbox-dockerd start; while kill -0 $(cat rot.pid) 2>/dev/null; do sleep 1; done; wc -l < rot.txt; uniq -c rot.txt | head -20
88
      1 desired root digest:
      1   rotated TLS certificates:
      1   rotated CA certificates:
     74 desired root digest: sha256:bd15f996404d8e0c98cb6be448db69e6235436679f42afb30cb8624cfaea0fcc
      1 desired root digest: sha256:af3c7abe285e7591baf34916752fcb451cf7e8b4c7b7b8cc751b5ddef5cedd8b
      1 -----BEGIN CERTIFICATE-----
      1 MIIBaTCCARCgAwIBAgIUH4RwSijgE42yd7Pwgq70Ihwr5aEwCgYIKoZIzj0EAwIw
      1 EzERMA8GA1UEAxMIc3dhcm0tY2EwHhcNMjYxMDA1MjIzNzAwWhcNNDYwOTMwMjIz
      1 NzAwWjATMREwDwYDVQQDEwhzd2FybS1jYTBZMBMGByqGSM49AgEGCCqGSM49AwEH
      1 A0IABHL4REj+xR1LfWt20o/60qEE9/tKy3PloYpHw4p1g7s8O57l/3QZsfQj9X4y
      1 srjiFC41RUftugkgBZiqJ/2OLXyjQjBAMA4GA1UdDwEB/wQEAwIBBjAPBgNVHRMB
      1 Af8EBTADAQH/MB0GA1UdDgQWBBSPBWxFpXwMmWMYhtkyFfM4E5KE3TAKBggqhkjO
      1 PQQDAgNHADBEAiBlOESCIhYnpaWJ46ZNhrhNi9ue7Dhqgyhoi8OcVwnRWAIgWh3c
      1 yb+AAqLI4PCVK84XRJ4XmNLEY0x4N4TwyAV4iIE=
      1 -----END CERTIFICATE-----
```

- **`88`**: lines in its output.
- **`uniq -c`** folds repeats: the three lines the progress starts with, still without values, then **`74 desired root digest: sha256:bd15f996…`**, one per check while it waited (the CLI checks every 200 ms: `time.After(200 * time.Millisecond)` in docker/cli's `progress/root_rotation.go`), then **`1 desired root digest: sha256:af3c7abe…`**, then the new root in PEM.
- No progress bars: the output is a file, not a terminal. The docs' example, on a terminal, shows `rotated TLS certificates: [====>] 1/2 nodes`.

Why (from the source, moby `client/pkg/jsonmessage/jsonmessage.go`):

```go
	if isTerminal && jm.Stream == "" && jm.Progress != nil {
		clearLine(out)
		endl = "\r"
		_, _ = fmt.Fprint(out, endl)
	} else if jm.Progress != nil && (jm.Progress.Current > 0 || jm.Progress.Total > 0) { // disable progressbar in non-terminal
		return nil
	}
```

- **`// disable progressbar in non-terminal`**: a message with a count (`Current` or `Total` above 0) is dropped when the output is not a terminal. The digest line has no count, so it is printed every time.

The progress, and what it compares (from the source, docker/cli `cli/command/swarm/progress/root_rotation.go`):

```go

func updateProgress(progressOut progress.Output, desiredTLSInfo swarm.TLSInfo, nodes []swarm.Node, rootRotationInProgress bool) bool {
	// write the current desired root cert's digest, because the desired root certs might be too long
	_ = progressOut.WriteProgress(progress.Progress{
		ID:     "desired root digest",
		Action: digest.FromBytes([]byte(desiredTLSInfo.TrustRoot)).String(),
	})

	// If we had reached a converged state, check if we are still converged.
	var certsRight, trustRootsRight int64
	for _, n := range nodes {
		if bytes.Equal(n.Description.TLSInfo.CertIssuerPublicKey, desiredTLSInfo.CertIssuerPublicKey) &&
			bytes.Equal(n.Description.TLSInfo.CertIssuerSubject, desiredTLSInfo.CertIssuerSubject) {
			certsRight++
		}

		if n.Description.TLSInfo.TrustRoot == desiredTLSInfo.TrustRoot {
			trustRootsRight++
		}
	}
```

- **`digest.FromBytes([]byte(desiredTLSInfo.TrustRoot))`**: the SHA-256 of the swarm's `TrustRoot`, which stays the **old** root until the end. So `bd15f996…` is the old root's digest and `af3c7abe…` the new one's. The docs' example prints the same digest during and after; here they differ.
- **`certsRight`**: nodes whose certificate issuer matches. **`trustRootsRight`**: nodes that trust the swarm's root.

The end of the output, the root, and the nodes:

```console runnable
$ tail -n 4 rot.txt; docker swarm ca | openssl x509 -noout -subject -enddate -ext subjectKeyIdentifier; docker node ls --format '{{.Hostname}} {{.Status}} {{.TLSStatus}}'
Af8EBTADAQH/MB0GA1UdDgQWBBSPBWxFpXwMmWMYhtkyFfM4E5KE3TAKBggqhkjO
PQQDAgNHADBEAiBlOESCIhYnpaWJ46ZNhrhNi9ue7Dhqgyhoi8OcVwnRWAIgWh3c
yb+AAqLI4PCVK84XRJ4XmNLEY0x4N4TwyAV4iIE=
-----END CERTIFICATE-----
subject=CN=swarm-ca
notAfter=Sep 30 22:37:00 2046 GMT
X509v3 Subject Key Identifier:
    8F:05:6C:45:A5:7C:0C:99:63:18:86:D9:32:15:F3:38:13:92:84:DD
node1 Ready Ready
node2 Ready Ready
node3 Ready Ready
```

- **`-----END CERTIFICATE-----`**: the last line the command printed, the new root.
- **`subject=CN=swarm-ca`**, Subject Key Identifier **`8F:05:6C:45:…`**: the new root has the key of `c2.pem`, under the same name.
- **`notAfter=Sep 30 22:37:00 2046`**: 20 years, like any root the swarm makes.
- **`Ready Ready`** on all three nodes.

node2's certificate now:

```console runnable
$ ssh -n node2 sudo cat /var/lib/docker/swarm/certificates/swarm-node.crt > n2.crt; grep -c 'BEGIN CERT' n2.crt; openssl x509 -in n2.crt -noout -subject -issuer -startdate -enddate -ext authorityKeyIdentifier
2
subject=O=3qr12a46qwpedrr8ux4msh8ok, OU=swarm-worker, CN=w267c46ks4pbj55gdjjgq13mq
issuer=CN=swarm-ca
notBefore=Oct  5 21:42:00 2026 GMT
notAfter=Nov  4 22:42:00 2026 GMT
X509v3 Authority Key Identifier:
    8F:05:6C:45:A5:7C:0C:99:63:18:86:D9:32:15:F3:38:13:92:84:DD
```

- **`2`**: still two certificates. node2 keeps the certificate it got during the rotation, cross-signed one included, until it next renews. The docs: "From this point on, all new node certificates issued are signed with the new root CA, and do not contain any intermediates."
- **`notBefore=Oct  5 21:42:00`**: an hour back-dated; **`notAfter=Nov  4 22:42:00`**: 30 days.
- **`Authority Key Identifier: 8F:05:6C:45:…`**: the new root's key.

The new root against the old:

```console runnable
$ docker swarm ca > new-root.pem; python3 issued.py new-root.pem new-root.pem old-root.pem; python3 issued.py c2.pem new-root.pem; openssl x509 -in new-root.pem -noout -pubkey | sha256sum; openssl x509 -in c2.pem -noout -pubkey | sha256sum
new-root.pem is signed by new-root.pem
new-root.pem is not signed by old-root.pem - InvalidSignature
c2.pem is not signed by new-root.pem - InvalidSignature
b6f128740e86167447ef6fa1e55c4935aa0f0709e3daa1e5e9ba9197156aed05  -
b6f128740e86167447ef6fa1e55c4935aa0f0709e3daa1e5e9ba9197156aed05  -
```

- **`new-root.pem is signed by new-root.pem`**: self-signed, as a root is. **`not signed by old-root.pem`**: the old root has no part in it.
- **`c2.pem is not signed by new-root.pem`**: the cross-signed certificate is the old root's signature on the new key.
- The two **`b6f12874…`** hashes: the same public key in `new-root.pem` and `c2.pem`.

The join tokens:

```console runnable
$ for r in worker manager; do o=$(cat old-$r); n=$(docker swarm join-token -q $r); [ $(echo $o | cut -d- -f3) = $(echo $n | cut -d- -f3) ] && d=same || d=changed; [ $(echo $o | cut -d- -f4) = $(echo $n | cut -d- -f4) ] && s=same || s=changed; echo "$r: digest $d, secret $s"; done
worker: digest changed, secret changed
manager: digest changed, secret changed
```

- **`digest changed, secret changed`**, for both: the digest follows the new root, and both secrets are new.

From the source (swarmkit `ca/reconciler.go`, `finishRootRotation`):

```go
	cluster.RootCA = api.RootCA{
		CACert:     cluster.RootCA.RootRotation.CACert,
		CAKey:      cluster.RootCA.RootRotation.CAKey,
		CACertHash: updatedRootCA.Digest.String(),
		JoinTokens: api.JoinTokens{
			Worker:  GenerateJoinToken(&updatedRootCA, cluster.FIPS),
			Manager: GenerateJoinToken(&updatedRootCA, cluster.FIPS),
		},
		LastForcedRotation: cluster.RootCA.LastForcedRotation,
	}
```

- **`CACert: cluster.RootCA.RootRotation.CACert`**: the new root becomes the root, and the old one is forgotten.
- **`GenerateJoinToken(&updatedRootCA, cluster.FIPS)`**, once per role: new tokens, digest and secret both.

And a node trying an old token:

```console runnable
$ ssh -n node3 docker swarm leave; ssh -n node3 docker swarm join --token $(cat old-worker) node1:2377; ssh -n node3 docker swarm join --token $(docker swarm join-token -q worker) node1:2377
Node left the swarm.
Error response from daemon: remote CA does not match fingerprint. Expected: bd15f996404d8e0c98cb6be448db69e6235436679f42afb30cb8624cfaea0fcc
This node joined a swarm as a worker.
```

- **`remote CA does not match fingerprint. Expected: bd15f996…`**: the old token's digest, the same `bd15f996…` the progress printed: both are the SHA-256 of the old root's PEM. The joining node refuses the manager, which now serves a different root.
- **`This node joined a swarm as a worker.`**: with the current token.

What `--rotate` with no certificate does (from the source, docker/cli `cli/command/swarm/ca.go`, then swarmkit `manager/controlapi/ca_rotation.go`):

```go
func updateSwarmSpec(spec *swarm.Spec, flags *pflag.FlagSet, opts caOptions) {
	caCert := opts.rootCACert.Contents()
	caKey := opts.rootCAKey.Contents()
	opts.mergeSwarmSpecCAFlags(spec, flags, &caCert)

	spec.CAConfig.SigningCACert = caCert
	spec.CAConfig.SigningCAKey = caKey

	if caKey == "" && caCert == "" {
		spec.CAConfig.ForceRotate++
	}
}
```

```go
	// if the desired CA cert and key are not set, then we are happy with the current root CA configuration, unless
	// the ForceRotate version has changed
	if len(newConfig.SigningCACert) == 0 {
		if cluster.RootCA.LastForcedRotation != newConfig.ForceRotate {
			newRootCA, err := ca.CreateRootCA(ca.DefaultRootCN)
			if err != nil {
				return nil, status.Error(codes.Internal, err.Error())
			}
			return newRootRotationObject(ctx, securityConfig, &cluster.RootCA, newRootCA, oldCertExtCAs, newConfig.ForceRotate)
```

- **`spec.CAConfig.ForceRotate++`**: with no certificate and no key, the CLI only bumps a counter in the swarm's spec.
- **`cluster.RootCA.LastForcedRotation != newConfig.ForceRotate`**: the managers see the counter change, **`ca.CreateRootCA(ca.DefaultRootCN)`** makes a new root named `swarm-ca`, and **`newRootRotationObject`** cross-signs it and starts the rotation.

## A root CA of your own

`--ca-cert` and `--ca-key` rotate to a root you made, for instance one kept offline with your other CAs. Make a key and a 30-day root with OpenSSL:

```console runnable
$ openssl ecparam -name prime256v1 -genkey -noout -out ca.key; openssl req -x509 -new -key ca.key -subj /CN=lab-root-ca -days 30 -out short.crt; openssl x509 -in short.crt -noout -subject -enddate -ext basicConstraints,keyUsage
subject=CN=lab-root-ca
notAfter=Nov  4 22:42:30 2026 GMT
X509v3 Basic Constraints: critical
    CA:TRUE
```

- **`openssl ecparam -name prime256v1 -genkey -noout -out ca.key`**: a P-256 key, like the swarm's own.
- **`openssl req -x509 -new -key ca.key -subj /CN=lab-root-ca -days 30`**: a self-signed certificate for it, valid 30 days.
- **`CA:TRUE`**, **`critical`**: OpenSSL marks a self-signed certificate as a CA by default.

Four tries, each wrong in a different way:

```console runnable
$ docker swarm ca --rotate --ca-cert short.crt; docker swarm ca --ca-cert short.crt --ca-key ca.key; docker swarm ca --rotate --ca-key ca.key; docker swarm ca --rotate --ca-cert short.crt --ca-key ca.key
the --ca-cert flag requires that a --ca-key flag and/or --external-ca flag be provided as well
`--ca-cert` flag requires the `--rotate` flag to update the CA
Error response from daemon: rpc error: code = InvalidArgument desc = if a signing CA key is provided, the signing CA cert must also be provided
Error response from daemon: rpc error: code = InvalidArgument desc = CA certificate expires too soon
```

- **`the --ca-cert flag requires that a --ca-key flag and/or --external-ca flag be provided as well`**: a certificate with nothing to sign with. The CLI refuses before calling the engine.
- **`` `--ca-cert` flag requires the `--rotate` flag to update the CA ``**: the same check as `--cert-expiry` above.
- **`if a signing CA key is provided, the signing CA cert must also be provided`**: a key with no certificate. The CLI let this through; the managers refuse it (`rpc error: code = InvalidArgument`).
- **`CA certificate expires too soon`**: both are given, and 30 days is too short.

The CLI's checks (from the source, docker/cli `cli/command/swarm/ca.go`):

```go
	if flags.Changed(flagExternalCA) && len(opts.externalCA.Value()) > 0 && !flags.Changed(flagCACert) {
		return fmt.Errorf(
			"rotating to an external CA requires the `--%s` flag to specify the external CA's cert - "+
				"to add an external CA with the current root CA certificate, use the `update` command instead", flagCACert)
	}

	if flags.Changed(flagCACert) && len(opts.externalCA.Value()) == 0 && !flags.Changed(flagCAKey) {
		return fmt.Errorf("the --%s flag requires that a --%s flag and/or --%s flag be provided as well",
			flagCACert, flagCAKey, flagExternalCA)
	}
```

The managers' (from the source, swarmkit `manager/controlapi/ca_rotation.go`, `validateCAConfig`):

```go
	if len(newConfig.SigningCAKey) > 0 && len(newConfig.SigningCACert) == 0 {
		return nil, status.Errorf(codes.InvalidArgument, "if a signing CA key is provided, the signing CA cert must also be provided")
	}
```

```go
	// The new certificate's expiry must be at least one year away
	if parsedCert.NotAfter.Before(time.Now().Add(minRootExpiration)) {
		return nil, status.Errorf(codes.InvalidArgument, "CA certificate expires too soon")
	}
```

- **`minRootExpiration`**: `1 * helpers.OneYear`, set at the top of the same file. A root must last at least a year from now.

A certificate and a key that do not belong together:

```console runnable
$ openssl ecparam -name prime256v1 -genkey -noout -out other.key; openssl req -x509 -new -key other.key -subj /CN=other-ca -days 3650 -out other.crt; docker swarm ca --rotate --ca-cert other.crt --ca-key ca.key
Error response from daemon: rpc error: code = InvalidArgument desc = certificate key mismatch
```

- **`other.crt`**: a certificate for `other.key`, offered with `ca.key`.
- **`certificate key mismatch`**: from `ensureCertKeyMatch` in swarmkit's `ca/certificates.go`, which `NewRootCA` calls to compare the certificate's public key with the key's.

Now a 10-year root with the same key, and a rotation that does not wait (`-d`). node3 had left and joined again at the end of the last section, so the swarm still lists its old entry:

```console runnable
$ openssl req -x509 -new -key ca.key -subj /CN=lab-root-ca -days 3650 -out ca.crt; docker swarm ca --rotate -d --ca-cert ca.crt --ca-key ca.key; sleep 20; docker node ls --format '{{.ID}} {{.Hostname}} {{.Status}} {{.TLSStatus}}'; docker info -f '{{.Swarm.Cluster.RootRotationInProgress}}'
3zze0db9wt195cy5p55zrt1t8 node1 Ready Ready
w267c46ks4pbj55gdjjgq13mq node2 Ready Ready
mqk8vc5zdn5pggrpxbk9al9sl node3 Down Needs Rotation
r65uvuid46wxcvv7jtiqshq26 node3 Ready Ready
true
```

- **`-d`**, `--detach`: "Exit immediately instead of waiting for the root rotation to converge" (the flag's help).
- **`mqk8vc5z… node3 Down Needs Rotation`**: node3's old entry, down since it left. **`r65uvuid… node3 Ready Ready`**: node3 as it is now.
- **`true`**: 20 seconds later, the rotation is still going, and it will go on: a node that is down never renews.

The docs: "The root CA rotation will not be completed until all registered nodes have rotated their TLS certificates. If the rotation is not completing within a reasonable amount of time, try running `docker node ls --format '{{.ID}} {{.Hostname}} {{.Status}} {{.TLSStatus}}'` to see if any nodes are down or otherwise unable to rotate TLS certificates."

The managers track the nodes still to renew (from the source, swarmkit `ca/reconciler.go`):

```go
func (r *rootRotationReconciler) UpdateNode(node *api.Node) {
	r.mu.Lock()
	defer r.mu.Unlock()
	// if we're not in the middle of a root rotation ignore the update
	if r.currentRootCA == nil || r.currentRootCA.RootRotation == nil {
		return
	}
	if hasIssuer(node, &r.currentIssuer) {
		delete(r.unconvergedNodes, node.ID)
	} else {
		r.unconvergedNodes[node.ID] = node
	}
}

// assumption:  DeleteNode will never be called with a `nil` node because the caller will be acting in response to
// a store update event
func (r *rootRotationReconciler) DeleteNode(node *api.Node) {
	r.mu.Lock()
	delete(r.unconvergedNodes, node.ID)
	r.mu.Unlock()
}
```

- **`r.unconvergedNodes[node.ID] = node`**: a node whose certificate has the wrong issuer is waited for.
- **`DeleteNode`** takes it off the list. A node that is gone for good has to be removed.

```quiz
id: stuck-rotation
question: "`docker swarm ca --rotate` has printed the same `desired root digest` line for ten minutes. What do you look at first?"
options:
  - text: "`docker node ls` with `{{.Status}}` and `{{.TLSStatus}}`, for a node that is `Down` and `Needs Rotation`"
    correct: true
  - text: The new root's expiry date
    why: A root that expires too soon is refused before the rotation starts, with `CA certificate expires too soon`.
  - text: The worker join token
    why: Tokens change only when the rotation finishes; they do not hold it up.
  - text: The managers' Raft log size
    why: The rotation waits on nodes, not on the log. The managers keep a list of nodes whose certificate has the wrong issuer.
explain: The rotation finishes only when every registered node has a certificate from the new root. A node that is down never renews; bring it back, or remove its entry with `docker node rm`.
```

Remove the down entry, and run the same rotation again, this time waiting:

```console runnable
$ docker node rm $(docker node ls --format '{{.ID}} {{.Status}}' | awk '$2 == "Down" {print $1}'); docker swarm ca --rotate -q --ca-cert ca.crt --ca-key ca.key; echo "exit $?"; docker swarm ca | diff - ca.crt && echo 'the root is ca.crt'
mqk8vc5zdn5pggrpxbk9al9sl
exit 0
the root is ca.crt
```

- **`$(docker node ls … | awk '$2 == "Down" {print $1}')`**: the IDs of the down nodes; **`mqk8vc5z…`** is the one `docker node rm` removed (no `--force` needed: it is down).
- **`docker swarm ca --rotate -q --ca-cert ca.crt --ca-key ca.key`**: the same certificate as the rotation in progress, which the managers take as that rotation, not a new one (below). `-q` hides the progress, and the command still waits.
- **`exit 0`**: done.
- **`the root is ca.crt`**: `diff` found no difference between the swarm's root and `ca.crt`.

Every node's certificate now:

```console runnable
$ for n in node1 node2 node3; do echo "$n $(ssh -n $n sudo openssl x509 -in /var/lib/docker/swarm/certificates/swarm-node.crt -noout -issuer -enddate | tr '\n' ' ')"; done; docker info -f '{{json .Swarm.Cluster.Spec.CAConfig}}'
node1 issuer=CN=lab-root-ca notAfter=Nov  4 22:43:00 2026 GMT
node2 issuer=CN=lab-root-ca notAfter=Nov  4 22:43:00 2026 GMT
node3 issuer=CN=lab-root-ca notAfter=Nov  4 22:43:00 2026 GMT
{"NodeCertExpiry":2592000000000000,"ForceRotate":1}
```

- **`issuer=CN=lab-root-ca`** on all three, valid until **`Nov  4 22:43:00 2026`**, the 30 days set earlier.
- **`{"NodeCertExpiry":2592000000000000,"ForceRotate":1}`**: the CA settings in the swarm's spec. **`2592000000000000`** is 30 days in nanoseconds. **`ForceRotate`** is `1` from the first rotation. The certificate and key just given are not there.

The managers strip them before answering (from the source, swarmkit `manager/controlapi/cluster.go`):

```go
		redactedSpec := cluster.Spec.Copy()
		redactedSpec.CAConfig.SigningCAKey = nil
		// the cert is not a secret, but if API users get the cluster spec and then update,
		// then because the cert is included but not the key, the user can get update errors
		// or unintended consequences (such as telling swarm to forget about the key so long
		// as there is a corresponding external CA)
		redactedSpec.CAConfig.SigningCACert = nil

		redactedRootCA := cluster.RootCA.Copy()
		redactedRootCA.CAKey = nil
		if r := redactedRootCA.RootRotation; r != nil {
			r.CAKey = nil
		}
```

- **`SigningCAKey`** and **`SigningCACert`** are cleared in the spec of every cluster an API call returns, and **`CAKey`** in its root CA, rotation included: no API call gives the key back. The managers keep it in the Raft log, so whoever has a manager's Raft data and its key has it.

A new certificate on the same key is refused:

```console runnable
$ openssl req -x509 -new -key ca.key -subj /CN=lab-root-ca-2 -days 3650 -out same-key.crt; docker swarm ca --rotate --ca-cert same-key.crt --ca-key ca.key
Error response from daemon: rpc error: code = InvalidArgument desc = Cannot update to a cert with an identical key
```

- **`Cannot update to a cert with an identical key`**: `same-key.crt` has a different name, `lab-root-ca-2`, and the key the swarm already uses.

The managers' order of checks, once a certificate is given (from the source, the end of `validateCAConfig`):

```go
	// check if we can abort any existing root rotations
	if bytes.Equal(normalizedRootCA, newConfig.SigningCACert) {
		copied := cluster.RootCA.Copy()
		copied.CAKey = newConfig.SigningCAKey
		copied.RootRotation = nil
		copied.LastForcedRotation = newConfig.ForceRotate
		return copied, nil
	}

	// See step 3 in the doc comment. We cannot upgrade a cert with the same
	// key.
	if len(newConfig.SigningCAKey) > 0 && bytes.Equal(newConfig.SigningCAKey, cluster.RootCA.CAKey) {
		return nil, status.Errorf(codes.InvalidArgument, "Cannot update to a cert with an identical key")
	}

	// check if this is the same desired cert as an existing root rotation
	if r := cluster.RootCA.RootRotation; r != nil && bytes.Equal(ca.NormalizePEMs(r.CACert), newConfig.SigningCACert) {
		copied := cluster.RootCA.Copy()
		copied.RootRotation.CAKey = newConfig.SigningCAKey
		copied.LastForcedRotation = newConfig.ForceRotate
		return copied, nil
	}

	// ok, everything's different; we have to begin a new root rotation which means generating a new cross-signed cert
	return newRootRotationObject(ctx, securityConfig, &cluster.RootCA, newRootCA, oldCertExtCAs, newConfig.ForceRotate)
```

- **`bytes.Equal(normalizedRootCA, newConfig.SigningCACert)`**: the certificate offered is the current root: any rotation in progress is called off (`RootRotation = nil`).
- **`bytes.Equal(newConfig.SigningCAKey, cluster.RootCA.CAKey)`**: the same key as the current root, the refusal above.
- **`r.CACert`** equal to the certificate offered: the rotation in progress, kept, as with `docker swarm ca --rotate -q` above.
- Anything else starts a new rotation, with a new cross-signed certificate.

An external CA, a CFSSL server that signs node certificates so the key never sits in the swarm:

```console runnable
$ docker swarm ca --rotate --external-ca protocol=cfssl,url=https://127.0.0.1:8888; docker swarm ca --rotate --ca-cert other.crt --external-ca protocol=cfssl,url=https://127.0.0.1:8888
rotating to an external CA requires the `--ca-cert` flag to specify the external CA's cert - to add an external CA with the current root CA certificate, use the `update` command instead
Error response from daemon: rpc error: code = InvalidArgument desc = there must be at least one valid, reachable external CA corresponding to the desired CA certificate
```

- **`rotating to an external CA requires the `--ca-cert` flag…`**: the CLI wants the external CA's own root certificate. To add an external CA that signs for the **current** root, `docker swarm update --external-ca` instead.
- **`there must be at least one valid, reachable external CA corresponding to the desired CA certificate`**: with `--ca-cert`, the managers dial each listed CA and check its TLS certificate against that root, with a 5-second timeout (`validateHasAtLeastOneExternalCA`, earlier in `ca_rotation.go`). Nothing listens on `127.0.0.1:8888`, so the rotation never starts.

Back to a root the swarm makes:

```console runnable
$ docker swarm ca --rotate -q; docker swarm ca | openssl x509 -noout -subject; docker info -f '{{json .Swarm.Cluster.Spec.CAConfig}}'
subject=CN=swarm-ca
{"NodeCertExpiry":2592000000000000,"ForceRotate":2}
```

- **`docker swarm ca --rotate -q`**: no certificate, no key: `ForceRotate` goes up by one and the managers make a new `swarm-ca` root.
- **`subject=CN=swarm-ca`**, **`"ForceRotate":2`**.

## Encrypted overlay networks

`--opt encrypted` on an overlay network puts that network's traffic between nodes in IPsec ESP, with the `networking:ipsec` keys above. The routing mesh and overlays lesson in [[swarm-fundamentals]] creates one, finds the security associations in `ip xfrm state` (three to receive, one per key in the ring), and captures `ESP(spi=…)` packets on the wire in place of VXLAN.

What that means for the network between your nodes:

- ESP is its own IP protocol, number 50, with no ports. A firewall between the nodes that only opens the ports below drops it, and containers on an encrypted network cannot reach each other across nodes.
- The docs: "This encryption imposes a non-negligible performance penalty, so you should test this option before using it in production."
- The ingress network, which carries published ports through the routing mesh, is not encrypted. The docs: "You must customize the automatically created ingress to enable encryption. By default, all ingress traffic is unencrypted, as encryption is a network-level option."
- The docs: "Overlay network encryption isn't supported on Windows. Swarm doesn't report an error when a Windows host attempts to connect to an encrypted overlay network", and its traffic is then not encrypted.

## The socket is the swarm

The certificates protect the swarm from machines that should not be in it. They do nothing about a user on a manager: the engine on node1 holds node1's manager certificate, and anyone who can use node1's Docker socket uses it. That user can read the CA's settings, rotate the root, demote the other managers, create a service that mounts `/` from every node, and fetch the unlock key. Treat access to a manager's socket like root on every node of the swarm; [[engine-hardening]] covers protecting the socket, and TLS for a socket reached over the network.

## Ports

From the docs, the ports that must be open between the nodes, with what this lesson found on each:

| Port | Docs | Protected by |
|:--|:--|:--|
| `2377/tcp` | "The default Swarm control plane port", reached on managers only | TLS 1.2 or newer, client certificates from the swarm's CA |
| `7946/tcp`, `7946/udp` | "Used for communication among nodes, not configurable" | AES-128-GCM with the gossip keys |
| `4789/udp` | "The default overlay traffic port" | Nothing, unless the network has `--opt encrypted` |
| IP protocol 50, ESP | Not in the docs' list | IPsec, for encrypted networks |

Only the swarm's own nodes need these. Port 2377 answers the three `insecure` calls to anyone who reaches it, and 4789 carries container traffic in the clear: keep both off any network you do not trust.

```mistakes
- **Adding workers with the manager token.** It works, and every node added that way is a manager that holds the Raft log and its secrets. Give out the worker token; keep the manager one for the rare promotion by join.
- **Rotating the token and stopping there.** A rotation stops new joins. A node that already joined with a leaked token stays, with its role: find it with `docker node ls`, demote it, remove it, and replace the secrets it could read.
- **Expecting a removed node to leave.** `docker node rm --force` takes it out of the list and blacklists its ID, but its engine still says `active` and retries every few seconds. Run `docker swarm leave --force` on it before using it again.
- **Expecting `--cert-expiry` to act at once.** It shapes the next certificate each node gets. Rotate the root, or wait for renewals.
- **Rotating the root with a down node in the list.** The rotation waits for every registered node, so an entry left by a node that is gone (or joined again under a new ID) holds it forever. Remove such entries first.
- **Bringing a root of your own that the managers refuse.** It must last at least a year, come with its key (or a reachable external CA), match that key, and use a key the swarm does not already have.
- **Checking the cross-signed chain with `openssl verify`.** The intermediate is named `CN=swarm-ca` and issued by `CN=swarm-ca`, so OpenSSL takes it for a self-signed root and stops. Check each signature on its own.
- **Opening the swarm ports to the world.** 2377 answers anyone, and hands out certificates to anyone with a token; 4789 carries container traffic in the clear. Firewall 2377, 7946 and 4789 to the nodes' own addresses.
- **Assuming overlays are encrypted.** Management and gossip are; container traffic is not, until the network has `--opt encrypted`, and then ESP must pass the firewall.
- **Giving someone a manager's socket "just to look".** The engine uses the manager's certificate on their behalf: they can read and change everything, the CA included.
```

## Practice

```task
id: rotate-join-token
title: A leaked join token
goal: |
  The worker join token was pasted in a public chat. Rotate it, so that it no longer lets anyone join. The nodes already in the swarm must stay.
hints: ["`docker swarm join-token --rotate …`"]
setup: |
  @include shared/cluster.sh
  docker swarm join-token -q worker >/home/learner/lab/swarm/leaked-token
checks:
  - name: The worker token is not the leaked one
    run: '[ "$(docker swarm join-token -q worker)" != "$(cat /home/learner/lab/swarm/leaked-token)" ] && echo rotated'
    expect: rotated
  - name: All three nodes are still in the swarm
    run: docker node ls --format '{{.Hostname}} {{.Status}}' | sort | tr '\n' ' '
    expect: node1 Ready node2 Ready node3 Ready
solution: docker swarm join-token --rotate worker
```

```task
id: intruder
title: A manager you did not add
goal: |
  The manager join token leaked (a copy is in `~/lab/swarm/leaked-manager-token`), and **node3** joined with it: it is now a manager. Get it out: node1 must be the only manager, node3 must not be in the node list, and the leaked token must no longer let anyone join as a manager. Leave node2 alone.
hints:
  - "`docker node rm` refuses a manager. Demote it first, and wait until its `{{.ManagerStatus}}` is `<nil>`."
  - node3 is still running, so the removal needs `--force`.
  - "`docker swarm join-token --rotate manager`"
setup: |
  @include shared/cluster.sh
  docker node demote node2 node3 >/dev/null 2>&1
  for i in $(seq 30); do [ "$(docker node inspect -f '{{.ManagerStatus}}' node2 node3 | sort -u)" = '<nil>' ] && break; sleep 1; done
  docker swarm join-token -q manager >/home/learner/lab/swarm/leaked-manager-token
  old=$(ssh -n node3 docker info -f '{{.Swarm.NodeID}}')
  ssh -n node3 docker swarm leave --force >/dev/null
  ssh -n node3 docker swarm join --token "$(cat /home/learner/lab/swarm/leaked-manager-token)" node1:2377 >/dev/null
  docker node rm --force $old >/dev/null
  for i in $(seq 30); do [ "$(docker node inspect -f '{{.ManagerStatus.Reachability}}' node3 2>/dev/null)" = reachable ] && break; sleep 1; done
checks:
  - name: node1 is the only manager
    run: docker node ls -f role=manager --format '{{.Hostname}}' | tr '\n' ' '
    expect: node1
  - name: node3 is not in the node list
    run: docker node ls --format '{{.Hostname}}' | sort | tr '\n' ' '
    expect: node1 node2
  - name: The manager token is not the leaked one
    run: '[ "$(docker swarm join-token -q manager)" != "$(cat /home/learner/lab/swarm/leaked-manager-token)" ] && echo rotated'
    expect: rotated
solution: |
  docker node demote node3
  until [ "$(docker node inspect -f '{{.ManagerStatus}}' node3)" = '<nil>' ]; do sleep 1; done
  docker node rm --force node3
  docker swarm join-token --rotate manager
```

```task
id: rotate-ca
title: Shorter certificates from a new CA
goal: |
  Make node certificates last **30 days** (720 hours). Then rotate the root CA, so that every node gets a new certificate, from a new CA, that expires within 30 days.
hints:
  - "`docker swarm update --cert-expiry …`"
  - The lifetime applies to new certificates only, so set it before you rotate.
setup: |
  @include shared/cluster.sh
  docker info -f '{{.Swarm.Cluster.TLSInfo.TrustRoot}}' >/home/learner/lab/swarm/old-root.pem
checks:
  - name: Certificates last 720 hours
    run: docker info -f '{{.Swarm.Cluster.Spec.CAConfig.NodeCertExpiry}}'
    expect: 720h0m0s
  - name: The root CA is new
    run: '[ "$(docker info -f "{{.Swarm.Cluster.TLSInfo.TrustRoot}}")" != "$(cat /home/learner/lab/swarm/old-root.pem)" ] && echo rotated'
    expect: rotated
  - name: Every node trusts the new root
    run: root=$(docker info -f '{{.Swarm.Cluster.TLSInfo.TrustRoot}}'); for n in node1 node2 node3; do [ "$(docker node inspect -f '{{.Description.TLSInfo.TrustRoot}}' $n)" = "$root" ] && echo new || echo old; done | tr '\n' ' '
    expect: new new new
    within: 30
  - name: node1's certificate expires within 30 days
    run: sudo openssl x509 -in /var/lib/docker/swarm/certificates/swarm-node.crt -noout -checkend 2678400 >/dev/null && echo later || echo soon
    expect: soon
    within: 30
solution: |
  docker swarm update --cert-expiry 720h
  docker swarm ca --rotate
```

```task
id: own-ca
title: Your own root CA
goal: |
  Your company keeps its own CA. `~/lab/ca/ca.crt` is a root certificate it made for this swarm, and `~/lab/ca/ca.key` its key. Rotate the swarm to that root, so that its root certificate is exactly `ca.crt` and every node's certificate is issued by `CN=lab-root-ca`.
hints:
  - "`docker swarm ca --rotate` takes a certificate and a key."
  - Without `-d`, the command waits until every node has a new certificate.
setup: |
  @include shared/cluster.sh
  mkdir -p /home/learner/lab/ca
  openssl ecparam -name prime256v1 -genkey -noout -out /home/learner/lab/ca/ca.key
  openssl req -x509 -new -key /home/learner/lab/ca/ca.key -subj /CN=lab-root-ca -days 3650 -out /home/learner/lab/ca/ca.crt
checks:
  - name: The swarm's root is ca.crt
    run: docker swarm ca | diff -q - /home/learner/lab/ca/ca.crt >/dev/null && echo same
    expect: same
  - name: Every node's certificate comes from lab-root-ca
    run: for n in node1 node2 node3; do ssh -n $n sudo openssl x509 -in /var/lib/docker/swarm/certificates/swarm-node.crt -noout -issuer; done | sort | uniq -c | tr -s ' ' | tr '\n' ' '
    expect: 3 issuer=CN=lab-root-ca
    within: 30
solution: docker swarm ca --rotate --ca-cert /home/learner/lab/ca/ca.crt --ca-key /home/learner/lab/ca/ca.key
```

```task
id: encrypted-net
title: An encrypted network
goal: |
  Create an **encrypted**, **attachable** overlay network **secure-net**. Run a service **internal** on it: 2 replicas of `nginx:alpine`, one on node2 and one on node3, never on node1. A container on node1 attached to secure-net must reach it at `http://internal`.
hints:
  - "`--opt encrypted --attachable`"
  - "`--constraint node.hostname!=node1` and `--replicas-max-per-node 1`"
setup: |
  @include shared/cluster.sh
  for n in node2 node3; do docker node update --availability active $n >/dev/null; done
checks:
  - name: secure-net is an encrypted, attachable overlay
    run: docker network inspect -f '{{.Driver}} {{.Attachable}}{{range $k, $v := .Options}}{{if eq $k "encrypted"}} encrypted{{end}}{{end}}' secure-net
    expect: overlay true encrypted
  - name: internal is attached to secure-net
    run: '[ "$(docker service inspect -f "{{range .Spec.TaskTemplate.Networks}}{{.Target}}{{end}}" internal)" = "$(docker network inspect -f "{{.ID}}" secure-net)" ] && echo attached'
    expect: attached
  - name: Its tasks run on node2 and node3
    run: docker service ps internal -f desired-state=running --format '{{.Node}} {{.CurrentState}}' | grep Running | cut -d' ' -f1 | sort | tr '\n' ' '
    expect: node2 node3
    within: 30
  - name: node1 reaches internal over secure-net
    # Run 5 reported a bare `0` here, which is all `grep -c` can ever say: the pipe throws away
    # whatever `docker run` wrote to stderr, so a failed ATTACH and a served-but-wrong page look
    # identical. The three checks above passed, so secure-net is encrypted and attachable and
    # internal's two tasks are running on node2 and node3 - only joining an ad-hoc container to
    # the overlay from node1 failed. routing-mesh-and-overlays > overlay failed the same way in
    # the same run ("attaching to network failed ... context deadline exceeded"), so the two may
    # share a cause: an attach is allocated by the manager, and node1 is the manager.
    run: |
      out=$(docker run --rm --network secure-net nginx:alpine wget -qO- -T 3 http://internal 2>&1)
      printf '%s\n' "$out" | grep -c '<h1>Welcome to nginx'
      case "$out" in
        *"Welcome to nginx"*) : ;;
        *)
          echo "--- what the run actually said:"
          printf '%s\n' "$out" | head -3
          echo "--- the network, which the checks above already found correct:"
          docker network inspect secure-net -f 'driver={{.Driver}} attachable={{.Attachable}} containers={{len .Containers}}' 2>&1
          echo "--- internal's tasks:"
          docker service ps internal --no-trunc --format '{{.Node}} {{.CurrentState}} {{.Error}}' 2>&1 | head -3
          echo "--- the nodes:"
          docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}' 2>&1
          ;;
      esac
    expect: "1"
    within: 30
solution: |
  docker network create -d overlay --opt encrypted --attachable secure-net
  docker service create -d --name internal --replicas 2 --replicas-max-per-node 1 --constraint node.hostname!=node1 --network secure-net nginx:alpine
```
