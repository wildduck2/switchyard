---
id: public-key-cryptography
title: "Public-key cryptography"
summary: "Key pairs: a public key anyone may have and a private key that never leaves its owner. Make Ed25519, RSA and P-256 keys with openssl genpkey, sign and verify with them, encrypt to an RSA key and see why that only carries a small secret, agree on a key with X25519, and make, read and sign with SSH keys in ssh-keygen."
minutes: 45
objectives:
  - Say what a public and a private key each do in encryption, signatures and key exchange
  - Make Ed25519, RSA and P-256 key pairs with `openssl genpkey`, and read them with `openssl pkey`
  - Sign and verify a file with `openssl pkeyutl` and `openssl dgst`, and encrypt a small secret to an RSA key
  - Make SSH keys with `ssh-keygen`, print their fingerprints, rebuild a public key from the private one, and sign a file with `ssh-keygen -Y`
sources:
  - title: "openssl-genpkey(1ssl)"
    url: https://manpages.debian.org/unstable/openssl/openssl-genpkey.1ssl.en.html
  - title: "openssl-pkey(1ssl)"
    url: https://manpages.debian.org/unstable/openssl/openssl-pkey.1ssl.en.html
  - title: "openssl-pkeyutl(1ssl)"
    url: https://manpages.debian.org/unstable/openssl/openssl-pkeyutl.1ssl.en.html
  - title: "openssl-dgst(1ssl)"
    url: https://manpages.debian.org/unstable/openssl/openssl-dgst.1ssl.en.html
  - title: "ssh-keygen(1)"
    url: https://man7.org/linux/man-pages/man1/ssh-keygen.1.html
resources:
  - title: "NIST SP 800-57 Part 1 Rev. 5: Recommendation for Key Management"
    url: https://csrc.nist.gov/pubs/sp/800/57/pt1/r5/final
    kind: reference
    note: "Table 2 compares key sizes: 3072-bit RSA and 256-bit elliptic curves give the same 128 bits of security."
  - title: "RFC 8032: Edwards-Curve Digital Signature Algorithm (EdDSA)"
    url: https://www.rfc-editor.org/rfc/rfc8032
    kind: reference
    note: "Ed25519, and why it needs no random number to sign."
---

## Two keys

Symmetric encryption leaves one problem it cannot solve: both ends need the same key, and the key has to travel from one to the other without anyone else reading it. **Public-key** cryptography, also called **asymmetric**, solves it with a **key pair**: two keys made together, related by mathematics, so that what one does only the other can check or undo. The **public key** is given to anyone. The **private key** never leaves its owner. It does three things:

- **Encryption.** Anyone encrypts with your public key, and only your private key decrypts.
- **Signatures.** You sign a file with your private key, and anyone with your public key checks that this file, unchanged, was signed by that key. Nobody without the private key can make a signature that checks.
- **Key exchange.** Two people each combine their own private key with the other's public key, and both get the same secret, which nobody who saw only the public keys can compute.

```figure symmetric-public-key
Two halves. On the left, symmetric encryption, with one shared key: Amira encrypts with the key, sends order.txt.gpg, and Ben decrypts it with the same key. Both hold the key, and it has to reach Ben some other way first; anyone who copies it on the way reads everything. Nor can it sign: either of them could have made the file. On the right, public-key cryptography, with Ben's key pair. Encryption: Amira encrypts letter.gpg with Ben's public key, and only Ben decrypts it, with Ben's private key. Signatures: Ben signs release.txt with Ben's private key into release.sig, and anyone verifies the two with Ben's public key, good or bad. Under them, the two keys: Ben's public key is given to anyone, and encrypts and verifies; the private key never leaves Ben, and decrypts and signs. Along the bottom, in practice: a random key encrypts the file, fast, and Ben's public key encrypts that 32-byte key, which is how gpg -e works. TLS and SSH agree on the random key with a key exchange instead.
```

The algorithms:

- **RSA**, from 1977. Its keys are the product of two large primes, and its safety is that nobody can find the primes from the product. It encrypts and signs. Its keys are large: 3072 bits for today's usual level.
- **Elliptic curves** reach the same level with 256-bit keys. **ECDSA** signs, usually on the curve NIST calls **P-256**. **Ed25519** signs on Curve25519, and **X25519** exchanges keys on the same curve. None of them encrypts a file.

RSA at 3072 bits, P-256 and Ed25519 each give about 128 bits of security: breaking them is as much work as guessing a 128-bit AES key.

## A key pair with openssl

**`openssl genpkey`** generates a private key; **`-algorithm`** names the kind:

```console runnable
$ mkdir -p ~/lab/cryptography/public-key-cryptography; cd ~/lab/cryptography/public-key-cryptography
$ openssl genpkey -algorithm ed25519 -out ed.key; ls -l ed.key; cat ed.key
-rw------- 1 learner learner 119 Oct 29 20:00 ed.key
-----BEGIN PRIVATE KEY-----
MC4CAQAwBQYDK2VwBCIEID/VoqyfSZL982zvVY9DwVzqH9ubcCFJIEaRpOO130DU
-----END PRIVATE KEY-----
```

The file is **PEM**: base64 between a `BEGIN` and an `END` line, here `PRIVATE KEY`. openssl gave it mode 600 itself: only its owner reads it. The public key is computed from the private one, and **`openssl pkey`**, which reads and converts keys, writes it with **`-pubout`**:

```console runnable
$ openssl pkey -in ed.key -pubout -out ed.pub; cat ed.pub
-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEA7NzglAzuMfRvg/ICZYzTgkBeq0ghCFTE80uSPwVpFdU=
-----END PUBLIC KEY-----
$ openssl pkey -in ed.key -text -noout
ED25519 Private-Key:
priv:
    3f:d5:a2:ac:9f:49:92:fd:f3:6c:ef:55:8f:43:c1:
    5c:ea:1f:db:9b:70:21:49:20:46:91:a4:e3:b5:df:
    40:d4
pub:
    ec:dc:e0:94:0c:ee:31:f4:6f:83:f2:02:65:8c:d3:
    82:40:5e:ab:48:21:08:54:c4:f3:4b:92:3f:05:69:
    15:d5
```

**`-text`** prints the key's parts, and **`-noout`** leaves out the PEM. An Ed25519 key is 32 random bytes, `priv`, and the public key, `pub`, is 32 bytes computed from them. Computing back from `pub` to `priv` is what nobody can do.

## RSA and elliptic curves

RSA takes its size as an option, **`-pkeyopt rsa_keygen_bits:3072`**; without it, 2048. Finding two primes takes a moment, and openssl prints dots and pluses while it searches; **`-quiet`** leaves them out:

```console runnable
$ openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -quiet -out rsa.key; openssl pkey -in rsa.key -pubout -out rsa.pub
$ openssl pkey -in rsa.key -text -noout | grep -E '^[A-Za-z]'
Private-Key: (3072 bit, 2 primes)
modulus:
publicExponent: 65537 (0x10001)
privateExponent:
prime1:
prime2:
exponent1:
exponent2:
coefficient:
```

`grep -E '^[A-Za-z]'` kept the names of the parts, without their hex. The **modulus** is the product of the two primes, `prime1` and `prime2`, and the **public exponent** is almost always 65537. The public key is just those two numbers. The private key holds the primes, and the numbers computed from them that make decryption and signing fast.

An elliptic-curve key names its curve with **`-pkeyopt ec_paramgen_curve:P-256`**:

```console runnable
$ openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ec.key; openssl pkey -in ec.key -pubout -out ec.pub
$ openssl pkey -in ec.key -text -noout | grep -E 'Private-Key|NIST'
Private-Key: (256 bit)
NIST CURVE: P-256
$ wc -c ed.key ed.pub ec.key ec.pub rsa.key rsa.pub
 119 ed.key
 113 ed.pub
 241 ec.key
 178 ec.pub
2484 rsa.key
 625 rsa.pub
3760 total
```

At the same strength, the RSA private key, 2484 bytes, is ten to twenty times the size of the others, and its public key, 625 bytes, three to six times. An Ed25519 key in PEM is 119 bytes, most of it the `BEGIN` and `END` lines.

A private key can be stored encrypted with a passphrase, as gpg does with files. Name a cipher, and **`-pass`**, with the `file:` of *Symmetric encryption*:

```console runnable
$ printf 'stone-river-41\n' > key.pass; chmod 600 key.pass
$ openssl genpkey -algorithm ed25519 -aes-256-cbc -pass file:key.pass -out locked.key; head -n 1 locked.key
-----BEGIN ENCRYPTED PRIVATE KEY-----
$ openssl pkey -in locked.key -passin file:key.pass -pubout
-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEA0GDNGgcVwRRsOerB1cL7VYNoFmHM+BbIfp4GedTWKbI=
-----END PUBLIC KEY-----
```

`ENCRYPTED PRIVATE KEY`: whoever copies the file still needs the passphrase. Reading the key needs it too, with **`-passin`**; without it, openssl asks for it in the terminal.

## Signatures

**`openssl pkeyutl`** runs one public-key operation. **`-sign`** with **`-inkey`**, the private key, signs; **`-rawin`** says the input is the message itself, which Ed25519 hashes in its own way. OpenSSL 3.5 implies `-rawin` for Ed25519, but earlier versions need it:

```console runnable
$ printf 'release 2.4.1\n' > release.txt
$ openssl pkeyutl -sign -inkey ed.key -rawin -in release.txt -out release.sig; wc -c release.sig
64 release.sig
```

An Ed25519 signature is 64 bytes, whatever the size of the file. **`-verify`** checks one, with the public key, **`-pubin`** to say that `-inkey` is a public key, and **`-sigfile`**:

```console runnable
$ openssl pkeyutl -verify -pubin -inkey ed.pub -rawin -in release.txt -sigfile release.sig; echo "status $?"
Signature Verified Successfully
status 0
$ sed 's/2.4.1/2.4.2/' release.txt > forged.txt; openssl pkeyutl -verify -pubin -inkey ed.pub -rawin -in forged.txt -sigfile release.sig; echo "status $?"
Signature Verification Failure
E0CC40A2FFFF0000:error:030000EA:digital envelope routines:EVP_DigestVerify:provider signature failure:../crypto/evp/m_sigver.c:779:ED25519 digest_verify:
status 1
```

One character changed, and the signature fails, with status 1. The signer cannot deny the file either: only their private key makes a signature that checks against their public key.

RSA and ECDSA sign a hash of the file, not the file. **`openssl dgst`**, the hashing command, signs the hash it computes with **`-sign`**, and checks with **`-verify`** and **`-signature`**:

```console runnable
$ openssl dgst -sha256 -sign rsa.key -out release.rsig release.txt; wc -c release.rsig
384 release.rsig
$ openssl dgst -sha256 -verify rsa.pub -signature release.rsig release.txt; echo "status $?"
Verified OK
status 0
$ openssl dgst -sha256 -verify rsa.pub -signature release.rsig forged.txt; echo "status $?"
Verification failure
E0CCBA82FFFF0000:error:02000068:rsa routines:ossl_rsa_verify:bad signature:../crypto/rsa/rsa_sign.c:441:
E0CCBA82FFFF0000:error:1C880004:Provider routines:rsa_verify_directly:RSA lib:../providers/implementations/signature/rsa_sig.c:1035:
status 1
```

An RSA signature is as long as the modulus, 3072 bits or 384 bytes. Sign the same file twice with each key, and compare:

```console runnable
$ openssl dgst -sha256 -sign rsa.key -out again.rsig release.txt; cmp release.rsig again.rsig && echo "RSA: the same"
RSA: the same
$ openssl pkeyutl -sign -inkey ed.key -rawin -in release.txt -out again.sig; cmp release.sig again.sig && echo "Ed25519: the same"
Ed25519: the same
$ openssl dgst -sha256 -sign ec.key -out one.esig release.txt; openssl dgst -sha256 -sign ec.key -out two.esig release.txt; cmp one.esig two.esig
one.esig two.esig differ: byte 2, line 1
```

ECDSA's two signatures differ, and both are good: each ECDSA signature uses a new random number. That number must never repeat or be guessable, because two signatures with the same one give away the private key. Ed25519 computes its number from the key and the message, so it needs no randomness, and the same message always gets the same signature. That is one reason to choose it.

## Encrypting to a public key

**`-encrypt`** encrypts with a public key, and **`-decrypt`** with the private one. RSA's padding, the bytes it adds around a message, should be **OAEP**, `-pkeyopt rsa_padding_mode:oaep`, given both times:

```console runnable
$ printf 'the vault code is 4417\n' > secret.txt
$ openssl pkeyutl -encrypt -pubin -inkey rsa.pub -pkeyopt rsa_padding_mode:oaep -in secret.txt -out secret.enc; wc -c secret.enc
384 secret.enc
$ openssl pkeyutl -decrypt -inkey rsa.key -pkeyopt rsa_padding_mode:oaep -in secret.enc
the vault code is 4417
```

23 bytes became 384, the size of the modulus. And RSA encrypts no more than that:

```console runnable
$ head -c 400 /dev/zero > big.bin; openssl pkeyutl -encrypt -pubin -inkey rsa.pub -pkeyopt rsa_padding_mode:oaep -in big.bin -out big.enc; echo "status $?"
Public Key operation error
E05C30AFFFFF0000:error:0200006E:rsa routines:ossl_rsa_padding_add_PKCS1_OAEP_mgf1_ex:data too large for key size:../crypto/rsa/rsa_oaep.c:99:
status 1
```

`data too large for key size`. A 3072-bit key with OAEP takes at most 342 bytes, and RSA is slow besides. So nothing encrypts a file with RSA. Programs use **hybrid encryption**: a random key encrypts the file with AES, and the public key encrypts that 32-byte key. That is what `gpg -e` does, in *Signing and encrypting with GPG*.

An Ed25519 key cannot encrypt at all:

```console runnable
$ openssl pkeyutl -encrypt -pubin -inkey ed.pub -in secret.txt -out secret.ed; echo "status $?"
pkeyutl: Error initializing context
E04C00BFFFFF0000:error:03000096:digital envelope routines:evp_pkey_asym_cipher_init:operation not supported for this keytype:../crypto/evp/asymcipher.c:202:
status 1
```

## Agreeing on a key

**X25519** is key exchange: Amira and Ben each make a key pair and swap public keys. **`-derive`** combines one's private key with the other's public key, **`-peerkey`**:

```console runnable
$ openssl genpkey -algorithm X25519 -out amira.key; openssl pkey -in amira.key -pubout -out amira.pub
$ openssl genpkey -algorithm X25519 -out ben.key; openssl pkey -in ben.key -pubout -out ben.pub
$ openssl pkeyutl -derive -inkey amira.key -peerkey ben.pub -out amira.secret
$ openssl pkeyutl -derive -inkey ben.key -peerkey amira.pub -out ben.secret; cmp amira.secret ben.secret && echo same; wc -c amira.secret
same
32 amira.secret
```

Both have the same 32 bytes, and only the public keys crossed between them. Every TLS and SSH connection starts this way, with key pairs made for that connection alone and thrown away after it: the two ends hash the secret into the keys of a symmetric cipher, which encrypts the rest. Since the key pairs are gone, a recording of the connection cannot be decrypted later, even by someone who steals the server's own keys afterwards.

## ssh-keygen

SSH keys are key pairs too, in OpenSSH's own format. **`ssh-keygen`** makes them: **`-t`** is the type, **`-f`** the file, **`-N`** the passphrase, empty here, and **`-C`** a comment, which by default is `user@host`. Without `-f`, the key goes to `~/.ssh/id_ed25519`; [[ssh]] logs in with it.

```console runnable
$ ssh-keygen -t ed25519 -f id_ed25519 -N '' -C 'learner@lab'
Generating public/private ed25519 key pair.
Your identification has been saved in id_ed25519
Your public key has been saved in id_ed25519.pub
The key fingerprint is:
SHA256:R5wKr8mxyOvDSsXUeCqN/qSmvrk3Vty/3K/Vf7WEKCA learner@lab
The key's randomart image is:
+--[ED25519 256]--+
|                 |
|     o   . .     |
|    o +   +      |
|   = E + o       |
|  o * + S . . .  |
| . + = * o . ....|
|  o.= = . .  ...o|
| .oBo.  ... .  .o|
|oBBo=.   o.oo.  o|
+----[SHA256]-----+
```

ssh-keygen wrote two files, and printed the public key's **fingerprint**, its SHA-256 hash, which is how people compare keys over the phone or on a web page. The **randomart** is the same fingerprint as a picture, easier for an eye to tell apart.

```console runnable
$ ls -l id_ed25519 id_ed25519.pub; cat id_ed25519.pub
-rw------- 1 learner learner 399 Oct 29 20:00 id_ed25519
-rw-r--r-- 1 learner learner  93 Oct 29 20:00 id_ed25519.pub
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFReeNqzK4S+l6G4EFq9XGZFAtBA5jEvdRfxbbymwRDD learner@lab
```

`id_ed25519`, the private key, has mode 600; `id_ed25519.pub` is one line: the type, the key in base64, and the comment. **`-l`** prints the fingerprint of a key, and **`-y`** computes the public key from the private one, which rebuilds a lost `.pub`:

```console runnable
$ ssh-keygen -l -f id_ed25519.pub
256 SHA256:R5wKr8mxyOvDSsXUeCqN/qSmvrk3Vty/3K/Vf7WEKCA learner@lab (ED25519)
$ rm id_ed25519.pub; ssh-keygen -y -f id_ed25519 > id_ed25519.pub; cat id_ed25519.pub
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFReeNqzK4S+l6G4EFq9XGZFAtBA5jEvdRfxbbymwRDD learner@lab
```

`256` is the key's size in bits. The other types take theirs with **`-b`**; **`-q`** leaves out the randomart:

```console runnable
$ ssh-keygen -t rsa -b 3072 -f id_rsa -N '' -C 'learner@lab' -q; ssh-keygen -l -f id_rsa.pub
3072 SHA256:FFsz8SnerHuZ7iJ0iDuCScG62a+DCfdy/TGeqg/rjX4 learner@lab (RSA)
$ ssh-keygen -t ecdsa -b 256 -f id_ecdsa -N '' -C 'learner@lab' -q; ssh-keygen -l -f id_ecdsa.pub
256 SHA256:DWvosxRv2q135DZFPBwDcl1gXVbkESB7vILJpgyBCs4 learner@lab (ECDSA)
```

The key inside is the same mathematics openssl uses, only written differently. **`-e -m PKCS8`** writes an SSH public key in openssl's PEM, and **`-i -m PKCS8`** reads one back:

```console runnable
$ ssh-keygen -e -m PKCS8 -f id_rsa.pub > id_rsa.pem; openssl pkey -pubin -in id_rsa.pem -text -noout | head -n 1
Public-Key: (3072 bit)
$ ssh-keygen -i -m PKCS8 -f ec.pub
ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBIHQ2hUgtPYq4YluilqxpDHVOp4EtGS4zniRnyqFaxNNaQ/IqC6UJjMgK5h0em4FSydyOF7O/DinGlvV5CBXOoQ=
```

The second line is openssl's `ec.pub` as an SSH key, ready for an `authorized_keys` file.

ssh refuses a private key that others can read, and ssh-keygen does too:

```console runnable
$ chmod 644 id_rsa; ssh-keygen -y -f id_rsa; echo "status $?"; chmod 600 id_rsa
@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
@         WARNING: UNPROTECTED PRIVATE KEY FILE!          @
@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
Permissions 0644 for 'id_rsa' are too open.
It is required that your private key files are NOT accessible by others.
This private key will be ignored.
Load key "id_rsa": bad permissions
status 255
```

## Signing with an SSH key

**`ssh-keygen -Y sign`** signs a file with an SSH key, into `FILE.sig`. **`-n`** is a **namespace**, a word saying what the signature is for, `file` here; a signature made for one namespace does not verify in another, so a signature on a file cannot be passed off as one on an email. Git signs commits this way when it is set to use SSH keys.

```console runnable
$ ssh-keygen -Y sign -f id_ed25519 -n file release.txt
Signing file release.txt
Write signature to release.txt.sig
```

To verify, ssh-keygen wants an **allowed signers** file: a line for each identity, then its key's type and base64. `cut -d' ' -f1,2` takes the first two fields of the `.pub` line:

```console runnable
$ printf 'learner@lab %s\n' "$(cut -d' ' -f1,2 id_ed25519.pub)" > allowed_signers
$ ssh-keygen -Y verify -f allowed_signers -I learner@lab -n file -s release.txt.sig < release.txt; echo "status $?"
Good "file" signature for learner@lab with ED25519 key SHA256:R5wKr8mxyOvDSsXUeCqN/qSmvrk3Vty/3K/Vf7WEKCA
status 0
$ ssh-keygen -Y verify -f allowed_signers -I learner@lab -n file -s release.txt.sig < forged.txt; echo "status $?"
Signature verification failed: incorrect signature
Could not verify signature.
status 255
```

**`-I`** is the identity that should have signed, **`-s`** the signature, and the file comes on standard input. The changed file fails, with status 255.

A passphrase on an SSH key encrypts the private key file, as `-aes-256-cbc` did for openssl's. **`-p`** sets or changes it; **`-P`** is the old one and `-N` the new, given here on the command line only so the lesson can run them. Typed in a terminal, `ssh-keygen -p -f id_rsa` asks for both instead:

```console runnable
$ ssh-keygen -p -P '' -N 'stone-river-41' -f id_rsa
Key has comment 'learner@lab'
Your identification has been saved with the new passphrase.
$ ssh-keygen -y -P 'wrong' -f id_rsa; echo "status $?"
Load key "id_rsa": incorrect passphrase supplied to decrypt private key
status 255
```

## Which to choose

- **Ed25519** for a new key: small, fast, no size or curve to get wrong, and no random number to get wrong when signing.
- **RSA**, 3072 bits or more, where a system takes nothing else. 2048 bits is the least anyone accepts today.
- **ECDSA on P-256** where a standard asks for NIST's curves.

A large enough quantum computer would break all three, and the new algorithms built against it are arriving. OpenSSH already puts one first for key exchange, **ML-KEM** combined with X25519. **`ssh -G HOST`** prints the settings ssh would use for a host, without connecting:

```console runnable
$ ssh -G example.org | grep '^kexalgorithms' | tr ',' '\n' | head -n 3
kexalgorithms mlkem768x25519-sha256
sntrup761x25519-sha512
sntrup761x25519-sha512@openssh.com
```

The first, `mlkem768x25519-sha256`, is ML-KEM with X25519; the next two combine X25519 with another such algorithm, sntrup761. Combined, the connection stays safe as long as either half holds. OpenSSL 3.5 makes **ML-DSA** signing keys. Their price is size: compare these with `ed.pub`'s 113 bytes and `release.sig`'s 64:

```console runnable
$ openssl genpkey -algorithm ML-DSA-65 -out ml.key; openssl pkey -in ml.key -pubout -out ml.pub
$ openssl pkeyutl -sign -inkey ml.key -in release.txt -out release.mlsig; wc -c ml.pub release.mlsig
2726 ml.pub
3309 release.mlsig
6035 total
```

A public key 24 times as large, and a signature 50 times. For now, Ed25519 is still the key to make, and the switch will come with the programs that use keys.

## Mistakes

- **Handing out the private key.** The file without `.pub` is the private key. A private key that has been copied anywhere you do not control is replaced, not kept.
- **A private key others can read.** ssh ignores it: `UNPROTECTED PRIVATE KEY FILE!`. `chmod 600` it.
- **`openssl dgst -sha256 -sign` with an Ed25519 key.** It fails with `Explicit digest not allowed with EdDSA operations`. Ed25519 signs with `openssl pkeyutl -sign -rawin`.
- **Encrypting a file with RSA.** `data too large for key size`: encrypt the file with a random key, and that key with RSA, or let gpg do both.
- **Decrypting with other padding than the encryption.** OAEP's ciphertext decrypted with the default PKCS#1 v1.5 padding gives noise, with status 0: for v1.5, OpenSSL returns random bytes instead of an error, on purpose, so an attacker learns nothing from the failure. Give the same `-pkeyopt` both times.
- **Checking a signature with a key that came with the file.** Whoever changed the file changes the key beside it, and signs again. The public key has to come from somewhere you trust: *GPG keys* is about that.

## Check yourself

```quiz
id: pk-which-key
question: "Ben wants to send Amira a file that only Amira can read. Which key does Ben encrypt with?"
options:
  - text: "Amira's public key"
    correct: true
  - "Amira's private key"
  - "Ben's private key"
  - "Ben's public key"
explain: "Only Amira's private key undoes what Amira's public key did, and only Amira has it. Ben never has Amira's private key."
```

```quiz
id: pk-sign-key
question: "Amira signs `release.tar`. What does Amira sign with, and what does someone checking it need?"
options:
  - text: "Amira's private key; the checker needs Amira's public key, the file and the signature"
    correct: true
  - "Amira's public key; the checker needs Amira's private key"
  - "The checker's public key; the checker needs their own private key"
  - "Amira's private key; the checker needs the same private key"
explain: "Only the private key makes a signature, and the public key checks it, so anyone can check and only Amira can sign."
```

```quiz
id: pk-hybrid
question: "Why does no program encrypt a 2 GB backup with RSA directly?"
options:
  - text: "RSA encrypts at most a few hundred bytes, and slowly: a random AES key encrypts the file, and RSA encrypts that key"
    correct: true
  - "RSA cannot encrypt, only sign"
  - "RSA ciphertext is smaller than the plaintext, so it loses data"
  - "RSA needs the private key to encrypt"
explain: "A 3072-bit key with OAEP takes 342 bytes at most. Hybrid encryption uses each for what it is good at."
```

```quiz
id: pk-x25519
question: "Amira and Ben ran X25519: each derived a secret from their own private key and the other's public key. Someone recorded both public keys as they crossed. What can they compute?"
options:
  - text: "Nothing that gives the secret: it needs one of the private keys"
    correct: true
  - "The secret, by combining the two public keys"
  - "Both private keys"
  - "The secret, once they know which curve was used"
explain: "That is the point of key exchange: the secret never travels, and the public keys alone do not give it."
```

```quiz
id: pk-ecdsa
question: "Signing the same file twice with the same P-256 key gives two different signatures. What does that mean?"
options:
  - text: "Nothing is wrong: each ECDSA signature uses a new random number, and both verify"
    correct: true
  - "The key is broken"
  - "One of the two signatures is bad"
  - "The file changed between the two"
explain: "The random number must be new and secret each time; Ed25519 computes it instead, so it gives the same signature twice."
```

```command
id: pk-fingerprint-cmd
question: "Print the fingerprint of the SSH public key `~/.ssh/id_ed25519.pub`."
accept:
  - "ssh-keygen -l -f ~/.ssh/id_ed25519.pub"
pattern: '^ssh-keygen( -l| -f ?(~|/home/learner|\$HOME)/\.ssh/id_ed25519(\.pub)?| -E ?sha256)+$'
explain: "`-l` prints the fingerprint, with the size and the comment; given the private key, it reads the `.pub` beside it."
```

## Practice

```task
id: pk-sign
title: Sign a release
goal: |
  In `~/lab/cryptography/public-key-cryptography/ship`, make an Ed25519 key pair with openssl, the private key in `release.key` and the public key in `release.pub`, and sign `app-3.0.tar` with it into `app-3.0.tar.sig`, so that

  `openssl pkeyutl -verify -pubin -inkey release.pub -rawin -in app-3.0.tar -sigfile app-3.0.tar.sig`

  run in `ship` says `Signature Verified Successfully`.
setup: |
  d=/home/learner/lab/cryptography/public-key-cryptography
  mkdir -p $d && cd $d && rm -rf ship && mkdir ship && cd ship
  seq -f 'block %g' 1 500 > app-3.0.tar
hints:
  - '`openssl genpkey -algorithm ed25519 -out release.key` makes the private key, and `openssl pkey -in release.key -pubout -out release.pub` its public key.'
  - '`openssl pkeyutl -sign -inkey release.key -rawin -in app-3.0.tar -out app-3.0.tar.sig` signs.'
checks:
  - name: release.key is an Ed25519 private key, and release.pub is its public key
    run: |
      cd /home/learner/lab/cryptography/public-key-cryptography/ship && t=$(openssl pkey -in release.key -text -noout 2>/dev/null | head -n 1); if [ "$t" != "ED25519 Private-Key:" ]; then echo "release.key is not an Ed25519 private key"; elif openssl pkey -in release.key -pubout 2>/dev/null | cmp -s - release.pub; then echo "a key pair"; else echo "release.pub is not release.key's public key"; fi
    expect: a key pair
  - name: the signature verifies
    run: |
      cd /home/learner/lab/cryptography/public-key-cryptography/ship && if [ ! -f app-3.0.tar.sig ]; then echo "no app-3.0.tar.sig"; elif openssl pkeyutl -verify -pubin -inkey release.pub -rawin -in app-3.0.tar -sigfile app-3.0.tar.sig >/dev/null 2>&1; then echo "verified"; else echo "it does not verify"; fi
    expect: verified
solution: |
  cd ~/lab/cryptography/public-key-cryptography/ship && openssl genpkey -algorithm ed25519 -out release.key && openssl pkey -in release.key -pubout -out release.pub && openssl pkeyutl -sign -inkey release.key -rawin -in app-3.0.tar -out app-3.0.tar.sig
```

```task
id: pk-ssh
title: A deploy key, and a lost public key
goal: |
  In `~/lab/cryptography/public-key-cryptography/deploy`:

  - make an Ed25519 SSH key pair, `deploy_key` and `deploy_key.pub`, with no passphrase and the comment `deploy@build`;
  - `old_key` is a private key whose public key was lost: write it, in SSH's one-line format, to `old_key.pub`.
setup: |
  d=/home/learner/lab/cryptography/public-key-cryptography
  mkdir -p $d && cd $d && rm -rf deploy && mkdir deploy && cd deploy
  ssh-keygen -t rsa -b 3072 -f old_key -N '' -C 'old@build' -q && rm old_key.pub
hints:
  - '`ssh-keygen -t ed25519 -f deploy_key -N "" -C deploy@build` makes the pair without asking anything.'
  - '`ssh-keygen -y -f old_key` prints the public key of a private key.'
checks:
  - name: deploy_key is an Ed25519 key with no passphrase and the comment deploy@build
    run: |
      cd /home/learner/lab/cryptography/public-key-cryptography/deploy && if [ ! -f deploy_key ] || [ ! -f deploy_key.pub ]; then echo "no deploy_key and deploy_key.pub"; elif ! p=$(ssh-keygen -y -P '' -f deploy_key 2>/dev/null); then echo "deploy_key has a passphrase, or is not a key"; else set -- $(cat deploy_key.pub); q=$(printf '%s %s' "$1" "$2"); set -- $p; if [ "$q" != "$1 $2" ]; then echo "deploy_key.pub is not deploy_key's public key"; else set -- $(cat deploy_key.pub); echo "type $1 comment $3"; fi; fi
    expect: type ssh-ed25519 comment deploy@build
  - name: old_key.pub is old_key's public key
    run: |
      cd /home/learner/lab/cryptography/public-key-cryptography/deploy && if [ ! -f old_key.pub ]; then echo "no old_key.pub"; else set -- $(ssh-keygen -y -f old_key); a="$1 $2"; set -- $(cat old_key.pub); if [ "$a" = "$1 $2" ]; then echo "old_key's public key"; else echo "not old_key's public key"; fi; fi
    expect: old_key's public key
solution: |
  cd ~/lab/cryptography/public-key-cryptography/deploy && ssh-keygen -t ed25519 -f deploy_key -N '' -C 'deploy@build' -q && ssh-keygen -y -f old_key > old_key.pub
```

```task
id: pk-which
title: Who signed the contract
goal: |
  `~/lab/cryptography/public-key-cryptography/contract` holds `contract.txt`, its signature `contract.sig`, made with Ed25519, and three public keys in `keys`: `amira.pub`, `ben.pub` and `chen.pub`. Find out whose key signed the contract, and write that name alone, `amira`, `ben` or `chen`, in `signer.txt`.
setup: |
  d=/home/learner/lab/cryptography/public-key-cryptography
  mkdir -p $d && cd $d && rm -rf contract && mkdir -p contract/keys && cd contract
  printf 'The tenant pays 900 a month, from 1 November.\n' > contract.txt
  for n in amira ben chen; do openssl genpkey -algorithm ed25519 -out $n.key && openssl pkey -in $n.key -pubout -out keys/$n.pub; done
  s=$(shuf -n 1 -e amira ben chen); openssl pkeyutl -sign -inkey $s.key -rawin -in contract.txt -out contract.sig; rm -f amira.key ben.key chen.key
hints:
  - '`openssl pkeyutl -verify -pubin -inkey keys/amira.pub -rawin -in contract.txt -sigfile contract.sig` checks it against one key.'
  - 'Only one key says `Signature Verified Successfully`; the others say `Signature Verification Failure`.'
checks:
  - name: signer.txt names the key that signed
    run: |
      cd /home/learner/lab/cryptography/public-key-cryptography/contract && n=$(cat signer.txt 2>/dev/null); case "$n" in amira|ben|chen) if openssl pkeyutl -verify -pubin -inkey keys/$n.pub -rawin -in contract.txt -sigfile contract.sig >/dev/null 2>&1; then echo "the signer"; else echo "$n did not sign it"; fi;; *) echo "signer.txt does not hold amira, ben or chen";; esac
    expect: the signer
solution: |
  cd ~/lab/cryptography/public-key-cryptography/contract && for n in amira ben chen; do openssl pkeyutl -verify -pubin -inkey keys/$n.pub -rawin -in contract.txt -sigfile contract.sig >/dev/null 2>&1 && echo $n > signer.txt; done
```
