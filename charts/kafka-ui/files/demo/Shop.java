// The demo's web shop: makes four topics, sends an order every second, and lets two slower programs read them.
import java.time.*;
import java.util.*;
import java.util.concurrent.*;
import org.apache.kafka.clients.admin.*;
import org.apache.kafka.clients.consumer.*;
import org.apache.kafka.clients.producer.*;
import org.apache.kafka.common.serialization.*;

public class Shop {
  static Properties settings() {
    var p = new Properties();
    p.put("bootstrap.servers", System.getenv("SERVERS")); p.put("security.protocol", "SASL_PLAINTEXT"); p.put("sasl.mechanism", "PLAIN");
    p.put("sasl.jaas.config", "org.apache.kafka.common.security.plain.PlainLoginModule required username=\"shop\" password=\"" + System.getenv("SHOP_PASSWORD") + "\";");
    return p;
  }

  static void reader(String group, String topic, int pause) {
    Thread.startVirtualThread(() -> {
      var p = settings(); p.put("group.id", group); p.put("auto.offset.reset", "earliest"); p.put("max.poll.records", "1");
      try (var c = new KafkaConsumer<>(p, new StringDeserializer(), new StringDeserializer())) {
        c.subscribe(List.of(topic));
        while (true) if (!c.poll(Duration.ofSeconds(1)).isEmpty()) { c.commitSync(); Thread.sleep(pause); }
      } catch (Exception e) { e.printStackTrace(); System.exit(1); }
    });
  }

  public static void main(String[] a) throws Exception {
    try (var admin = Admin.create(settings())) {
      var have = admin.listTopics().names().get(300, TimeUnit.SECONDS);
      for (var t : List.of("shop.orders", "shop.payments", "shop.parcels", "shop.alerts"))
        if (!have.contains(t)) admin.createTopics(List.of(new NewTopic(t, t.equals("shop.alerts") ? 1 : 3, (short) 1).configs(Map.of("retention.ms", "86400000", "segment.ms", "3600000")))).all().get();
    }
    reader("warehouse", "shop.orders", 900); reader("bookkeeping", "shop.payments", 1500);
    var goods = new String[]{"Teapot", "Notebook", "Lamp", "Bicycle bell", "Umbrella"};
    var towns = new String[]{"Lisbon", "Recife", "Utrecht", "Graz", "Porto"};
    var r = new Random();
    try (var out = new KafkaProducer<>(settings(), new StringSerializer(), new StringSerializer())) {
      System.out.println("chart: the shop is open");
      for (long n = System.currentTimeMillis() / 1000 % 1000000; ; n++) {
        int g = r.nextInt(goods.length), pieces = 1 + r.nextInt(3); var key = "customer-" + r.nextInt(40); double sum = pieces * (4 + g * 7.5);
        out.send(new ProducerRecord<>("shop.orders", key, "{\"order\":%d,\"article\":\"%s\",\"pieces\":%d,\"town\":\"%s\",\"at\":\"%s\"}".formatted(n, goods[g], pieces, towns[r.nextInt(towns.length)], Instant.now())));
        out.send(new ProducerRecord<>("shop.payments", key, String.format(Locale.ROOT, "{\"order\":%d,\"amount\":%.2f,\"currency\":\"EUR\",\"card\":\"4000-0000-0000-%04d\"}", n, sum, r.nextInt(10000))));
        if (n % 5 == 0) out.send(new ProducerRecord<>("shop.parcels", key, "{\"order\":%d,\"state\":\"%s\"}".formatted(n - 5, r.nextBoolean() ? "packed" : "on its way")));
        if (n % 60 == 0) out.send(new ProducerRecord<>("shop.alerts", "stock", "{\"article\":\"%s\",\"left\":%d}".formatted(goods[g], r.nextInt(5))));
        Thread.sleep(1000);
      }
    }
  }
}
