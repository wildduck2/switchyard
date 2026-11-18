cat > /home/learner/lab/n7/server.properties <<'EOF'
process.roles=broker,controller
node.id=7
listeners=PLAINTEXT://localhost:9492,CONTROLLER://localhost:9493
advertised.listeners=PLAINTEXT://localhost:9492,CONTROLLER://localhost:9493
listener.security.protocol.map=PLAINTEXT:PLAINTEXT,CONTROLLER:PLAINTEXT
controller.listener.names=CONTROLLER
inter.broker.listener.name=PLAINTEXT
controller.quorum.bootstrap.servers=localhost:9493
log.dirs=/var/lib/klab/n7/data
offsets.topic.replication.factor=1
transaction.state.log.replication.factor=1
transaction.state.log.min.isr=1
share.coordinator.state.topic.replication.factor=1
share.coordinator.state.topic.min.isr=1
EOF
