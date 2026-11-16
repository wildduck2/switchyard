import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.apache.kafka.clients.consumer.AcknowledgeType;
import org.apache.kafka.clients.consumer.ConsumerRecord;
import org.apache.kafka.clients.consumer.KafkaShareConsumer;
import org.apache.kafka.common.serialization.StringDeserializer;

import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.SQLException;
import java.time.Duration;
import java.util.List;
import java.util.Properties;

public class Worker {
    static final ObjectMapper JSON = new ObjectMapper();
    static volatile boolean running = true;

    static JsonNode parse(String text) {
        if (text == null) return null;
        try {
            return JSON.readTree(text);
        } catch (Exception e) {
            return null;
        }
    }

    public static void main(String[] args) throws Exception {
        Properties props = new Properties();
        props.put("bootstrap.servers", "localhost:9092");
        props.put("group.id", "fulfil");
        props.put("share.acknowledgement.mode", "explicit");

        Connection db = DriverManager.getConnection("jdbc:postgresql://localhost:5432/shop", "learner", "learner");
        PreparedStatement fulfil = db.prepareStatement(
            "insert into fulfilments (order_id, customer_id, tier, total_cents, attempt) values (?, ?, ?, ?, ?)"
            + " on conflict (order_id) do nothing");

        KafkaShareConsumer<String, String> consumer =
            new KafkaShareConsumer<>(props, new StringDeserializer(), new StringDeserializer());
        Thread main = Thread.currentThread();
        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            running = false;
            try {
                main.join(10000);
            } catch (InterruptedException e) {
            }
        }));

        consumer.subscribe(List.of("orders.enriched"));
        System.out.println("worker started");
        while (running) {
            for (ConsumerRecord<String, String> r : consumer.poll(Duration.ofMillis(500))) {
                int delivery = r.deliveryCount().orElse((short) 1);
                String id = r.key();
                JsonNode o = parse(r.value());
                if (o == null || o.path("qty").asInt() <= 0) {
                    // a permanent error: no retry will fix it
                    consumer.acknowledge(r, AcknowledgeType.REJECT);
                    System.out.println("order " + id + " rejected: bad order (delivery " + delivery + ")");
                } else if (o.path("item").asText().equals("flaky-gadget") && delivery == 1) {
                    // a transient error, made up: this item fails on its first delivery
                    consumer.acknowledge(r, AcknowledgeType.RELEASE);
                    System.out.println("order " + id + " released for a retry (delivery " + delivery + ")");
                } else {
                    try {
                        fulfil.setLong(1, o.path("order_id").asLong());
                        fulfil.setLong(2, o.path("customer_id").asLong());
                        fulfil.setString(3, o.path("tier").asText());
                        fulfil.setLong(4, o.path("total_cents").asLong());
                        fulfil.setInt(5, delivery);
                        int inserted = fulfil.executeUpdate();
                        consumer.acknowledge(r, AcknowledgeType.ACCEPT);
                        System.out.println("order " + id + (inserted == 1 ? " fulfilled" : " already fulfilled")
                            + " (delivery " + delivery + ")");
                    } catch (SQLException e) {
                        // the database may be back next time: retry
                        consumer.acknowledge(r, AcknowledgeType.RELEASE);
                        System.out.println("order " + id + " released: " + e.getMessage());
                    }
                }
            }
            consumer.commitSync();
        }
        consumer.close();
        db.close();
        System.out.println("worker stopped");
    }
}
