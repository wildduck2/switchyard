// KeyedTxnProducer ID TOPIC ACTION SECONDS KEY:VALUE...
// One transaction: send the keyed records, wait SECONDS, then commit, abort, or hang
// (exit without ending the transaction, as a crash would).
import java.util.Properties;
import org.apache.kafka.clients.producer.KafkaProducer;
import org.apache.kafka.clients.producer.ProducerRecord;
import org.apache.kafka.common.KafkaException;

public class KeyedTxnProducer {
    public static void main(String[] args) throws InterruptedException {
        String id = args[0], topic = args[1], action = args[2];
        long seconds = Long.parseLong(args[3]);
        Properties props = new Properties();
        props.put("bootstrap.servers", "localhost:9092");
        props.put("transactional.id", id);
        props.put("transaction.timeout.ms", System.getProperty("txn.timeout.ms", "60000"));
        props.put("key.serializer", "org.apache.kafka.common.serialization.StringSerializer");
        props.put("value.serializer", "org.apache.kafka.common.serialization.StringSerializer");
        KafkaProducer<String, String> producer = new KafkaProducer<>(props);
        try {
            producer.initTransactions();
            System.out.println("initTransactions done for " + id);
            producer.beginTransaction();
            for (int i = 4; i < args.length; i++) {
                String[] kv = args[i].split(":", 2);
                producer.send(new ProducerRecord<>(topic, kv[0], kv[1]));
                System.out.println("sent " + args[i]);
            }
            producer.flush();
            System.out.println("flushed");
            Thread.sleep(seconds * 1000);
            if (action.equals("commit")) {
                producer.commitTransaction();
                System.out.println("committed");
            } else if (action.equals("abort")) {
                producer.abortTransaction();
                System.out.println("aborted");
            } else {
                System.out.println("exiting with the transaction open");
                Runtime.getRuntime().halt(0);
            }
        } catch (KafkaException e) {
            System.out.println("failed: " + e.getClass().getSimpleName() + ": " + e.getMessage());
            producer.close();
            System.exit(1);
        }
        producer.close();
    }
}
