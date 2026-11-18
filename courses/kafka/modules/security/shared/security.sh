# Helpers for this module's task setups. Every one is safe to run twice and leaves the same files.
#   lab_tls             a lab CA and the broker's PKCS12 keystore and truststore in ~/lab/security,
#                       unless they are there and the broker's certificate chains to ca.crt for
#                       localhost (lab password changeit, broker certificate CN=localhost); a broken
#                       set made halfway through a lesson is replaced, client keystores with it
#   lab_client NAME     a client keystore NAME.p12 for CN=NAME,OU=apps,O=Lab, signed by the lab CA
#   lab_node FEATURE... write the node's config from the reset's copy with these features, restart
#                       the node and wait until it answers on 9092. Features:
#                         ssl     an SSL listener on localhost:9094 (needs lab_tls)
#                         mtls    that listener requires client certificates
#                         sasl    a SASL_PLAINTEXT listener on localhost:9095 with SCRAM-SHA-512
#                         acl     the StandardAuthorizer, User:ANONYMOUS a super user
#                         tokens  delegation tokens on
#   lab_user NAME       a SCRAM-SHA-512 user NAME with password NAME-secret, and its client config
#                       ~/lab/security/NAME.properties for the SASL_PLAINTEXT listener
#   ctopic NAME OPTS... delete NAME, wait until it is gone, create it again with these options
D=/home/learner/lab/security
P=/etc/kafka/server.properties
mkdir -p $D
lab_tls() {
  if [ -s $D/truststore.p12 ] && keytool -exportcert -rfc -alias broker -keystore $D/broker.p12 -storepass changeit 2>/dev/null |
    openssl verify -CAfile $D/ca.crt -verify_hostname localhost >/dev/null 2>&1; then
    return 0
  fi
  rm -f $D/ca.key $D/ca.crt $D/ca.srl $D/*.p12 $D/*.csr $D/*.crt
  openssl req -x509 -newkey rsa:2048 -nodes -keyout $D/ca.key -out $D/ca.crt -days 30 -subj '/CN=Lab CA' 2>/dev/null
  keytool -genkeypair -alias broker -keyalg RSA -keysize 2048 -validity 30 -dname CN=localhost \
    -ext SAN=DNS:localhost -keystore $D/broker.p12 -storetype PKCS12 -storepass changeit >/dev/null 2>&1
  keytool -certreq -alias broker -keystore $D/broker.p12 -storepass changeit -ext SAN=DNS:localhost -file $D/broker.csr >/dev/null 2>&1
  openssl x509 -req -in $D/broker.csr -CA $D/ca.crt -CAkey $D/ca.key -CAcreateserial -days 30 \
    -copy_extensions copy -out $D/broker.crt 2>/dev/null
  keytool -importcert -alias ca -file $D/ca.crt -keystore $D/broker.p12 -storepass changeit -noprompt >/dev/null 2>&1
  keytool -importcert -alias broker -file $D/broker.crt -keystore $D/broker.p12 -storepass changeit >/dev/null 2>&1
  keytool -importcert -alias ca -file $D/ca.crt -keystore $D/truststore.p12 -storetype PKCS12 \
    -storepass changeit -noprompt >/dev/null 2>&1
}
lab_client() {
  [ -s $D/$1.p12 ] && return 0
  keytool -genkeypair -alias "$1" -keyalg RSA -keysize 2048 -validity 30 -dname "CN=$1,OU=apps,O=Lab" \
    -keystore $D/$1.p12 -storetype PKCS12 -storepass changeit >/dev/null 2>&1
  keytool -certreq -alias "$1" -keystore $D/$1.p12 -storepass changeit -file $D/$1.csr >/dev/null 2>&1
  openssl x509 -req -in $D/$1.csr -CA $D/ca.crt -CAkey $D/ca.key -CAcreateserial -days 30 -out $D/$1.crt 2>/dev/null
  keytool -importcert -alias ca -file $D/ca.crt -keystore $D/$1.p12 -storepass changeit -noprompt >/dev/null 2>&1
  keytool -importcert -alias "$1" -file $D/$1.crt -keystore $D/$1.p12 -storepass changeit >/dev/null 2>&1
}
lab_node() {
  cp /usr/local/share/sandbox/kafka/etc/server.properties $P
  l=PLAINTEXT://localhost:9092,CONTROLLER://localhost:9093
  a=PLAINTEXT://localhost:9092
  m=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT
  for f in "$@"; do
    case $f in
      ssl) l=$l,SSL://localhost:9094; a=$a,SSL://localhost:9094; m=$m,SSL:SSL ;;
      sasl) l=$l,SASL_PLAINTEXT://localhost:9095; a=$a,SASL_PLAINTEXT://localhost:9095; m=$m,SASL_PLAINTEXT:SASL_PLAINTEXT ;;
    esac
  done
  sed -i -e "s|^listeners=.*|listeners=$l|" -e "s|^advertised\.listeners=.*|advertised.listeners=$a|" \
    -e "s|^listener\.security\.protocol\.map=.*|listener.security.protocol.map=$m|" $P
  for f in "$@"; do
    case $f in
      ssl) printf '%s\n' ssl.keystore.type=PKCS12 "ssl.keystore.location=$D/broker.p12" ssl.keystore.password=changeit \
             ssl.key.password=changeit ssl.truststore.type=PKCS12 "ssl.truststore.location=$D/truststore.p12" \
             ssl.truststore.password=changeit >>$P ;;
      mtls) echo 'listener.name.ssl.ssl.client.auth=required' >>$P ;;
      sasl) printf '%s\n' sasl.enabled.mechanisms=SCRAM-SHA-512 \
              'listener.name.sasl_plaintext.scram-sha-512.sasl.jaas.config=org.apache.kafka.common.security.scram.ScramLoginModule required;' >>$P ;;
      acl) printf '%s\n' authorizer.class.name=org.apache.kafka.metadata.authorizer.StandardAuthorizer \
             super.users=User:ANONYMOUS >>$P ;;
      tokens) echo 'delegation.token.secret.key=lab-delegation-token-secret' >>$P ;;
    esac
  done
  pkill -f 'kafka\.Kafka /etc/kafka/server.properties' 2>/dev/null || true
  i=0
  while pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i + 1)); sleep 1; done
  /usr/local/lib/sandbox/start.d/kafka
}
lab_user() {
  kafka-configs.sh --bootstrap-server localhost:9092 --alter --add-config "SCRAM-SHA-512=[password=$1-secret]" \
    --entity-type users --entity-name "$1" >/dev/null 2>&1
  printf '%s\n' security.protocol=SASL_PLAINTEXT sasl.mechanism=SCRAM-SHA-512 \
    "sasl.jaas.config=org.apache.kafka.common.security.scram.ScramLoginModule required username=\"$1\" password=\"$1-secret\";" \
    >$D/$1.properties
}
ctopic() {
  t=$1; shift
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$t" >/dev/null 2>&1 || true
  i=0
  while [ $i -lt 30 ] && kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx "$t"; do
    i=$((i + 1)); sleep 1
  done
  kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic "$t" "$@" >/dev/null 2>&1 || true
}
