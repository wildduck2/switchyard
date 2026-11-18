# write_wordcount writes ~/lab/streams/WordCount.java exactly as the lesson "Topology and
# operations" builds it (application.id streams-wc, lines -> word-counts, store counts-store,
# an optional properties file as the first argument) and compiles it into ~/lab/streams/out.
# Safe to run twice.
write_wordcount() {
  mkdir -p /home/learner/lab/streams
  cat > /home/learner/lab/streams/WordCount.java <<'EOF'
import org.apache.kafka.common.serialization.Serdes;
import org.apache.kafka.streams.KafkaStreams;
import org.apache.kafka.streams.StreamsBuilder;
import org.apache.kafka.streams.StreamsConfig;
import org.apache.kafka.streams.Topology;
import org.apache.kafka.streams.kstream.KStream;
import org.apache.kafka.streams.kstream.Materialized;
import org.apache.kafka.streams.kstream.Produced;

import java.io.FileInputStream;
import java.util.Arrays;
import java.util.Locale;
import java.util.Properties;

public class WordCount {
    public static void main(String[] args) throws Exception {
        Properties props = new Properties();
        props.put(StreamsConfig.APPLICATION_ID_CONFIG, "streams-wc");
        props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
        props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);
        props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);
        if (args.length > 0) {
            try (FileInputStream in = new FileInputStream(args[0])) {
                props.load(in);
            }
        }

        StreamsBuilder builder = new StreamsBuilder();
        KStream<String, String> lines = builder.stream("lines");
        lines.flatMapValues(line -> Arrays.asList(line.toLowerCase(Locale.ROOT).split("\\W+")))
            .groupBy((key, word) -> word)
            .count(Materialized.as("counts-store"))
            .toStream()
            .to("word-counts", Produced.with(Serdes.String(), Serdes.Long()));

        Topology topology = builder.build(props);
        System.out.println(topology.describe());

        KafkaStreams streams = new KafkaStreams(topology, props);
        Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
        streams.start();
    }
}
EOF
  javac -cp '/opt/kafka/libs/*' -d /home/learner/lab/streams/out /home/learner/lab/streams/WordCount.java
}
