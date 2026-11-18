import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ObjectNode;
import org.apache.kafka.common.serialization.Serdes;
import org.apache.kafka.streams.KafkaStreams;
import org.apache.kafka.streams.StreamsBuilder;
import org.apache.kafka.streams.StreamsConfig;
import org.apache.kafka.streams.kstream.GlobalKTable;
import org.apache.kafka.streams.kstream.KStream;
import org.apache.kafka.streams.kstream.Materialized;
import org.apache.kafka.streams.state.Stores;

import java.util.Properties;

public class Enrich {
    static final ObjectMapper JSON = new ObjectMapper();

    // a Debezium event as a tree, or null for a tombstone or anything unreadable
    static JsonNode parse(String text) {
        if (text == null) return null;
        try {
            return JSON.readTree(text);
        } catch (Exception e) {
            return null;
        }
    }

    // only creates (c) and snapshot reads (r) are new orders
    static boolean isNewOrder(String event) {
        JsonNode e = parse(event);
        if (e == null) return false;
        String op = e.path("op").asText();
        return op.equals("c") || op.equals("r");
    }

    // the customer's tier from their latest event, or "unknown"
    static String tierOf(String customerEvent) {
        JsonNode c = parse(customerEvent);
        if (c == null) return "unknown";
        JsonNode after = c.path("after");
        return after.isObject() ? after.path("tier").asText() : "unknown";
    }

    static String enrich(String orderEvent, String customerEvent) {
        JsonNode order = parse(orderEvent).path("after");
        String tier = tierOf(customerEvent);
        long total = order.path("qty").asLong() * order.path("price_cents").asLong();
        if (tier.equals("gold")) total = total * 90 / 100;
        ObjectNode out = JSON.createObjectNode();
        out.put("order_id", order.path("id").asLong());
        out.put("customer_id", order.path("customer_id").asLong());
        out.put("tier", tier);
        out.put("item", order.path("item").asText());
        out.put("qty", order.path("qty").asInt());
        out.put("total_cents", total);
        return out.toString();
    }

    public static void main(String[] args) {
        Properties props = new Properties();
        props.put(StreamsConfig.APPLICATION_ID_CONFIG, "capstone-enrich");
        props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/capstone/state");
        props.put(StreamsConfig.PROCESSING_GUARANTEE_CONFIG, StreamsConfig.EXACTLY_ONCE_V2);

        StreamsBuilder builder = new StreamsBuilder();
        GlobalKTable<String, String> customers = builder.globalTable("shop.public.customers",
            Materialized.<String, String>as(Stores.inMemoryKeyValueStore("customers")));
        KStream<String, String> orders = builder.stream("shop.public.orders");
        orders.filter((key, event) -> isNewOrder(event))
              .leftJoin(customers,
                        (key, event) -> "{\"id\":" + parse(event).path("after").path("customer_id").asText() + "}",
                        (event, customer) -> enrich(event, customer))
              .selectKey((key, order) -> parse(order).path("order_id").asText())
              .to("orders.enriched");

        KafkaStreams streams = new KafkaStreams(builder.build(), props);
        streams.setStateListener((now, before) -> System.out.println("state " + now));
        Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
        streams.start();
    }
}
