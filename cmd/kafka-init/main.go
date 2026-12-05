// Command kafka-init 初始化单代理的本地开发集群。
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"log"
	"time"

	"github.com/segmentio/kafka-go"
)

var topics = []string{"dating.events", "dating.notifications", "dating.search", "dating.analytics", "dating.dead-letter", "dating.chat.commands.v1", "dating.chat.accepted.v1", "dating.chat.inbox.v1"}

func main() {
	broker := flag.String("broker", "kafka:9092", "local broker bootstrap address")
	flag.Parse()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	client := &kafka.Client{Addr: kafka.TCP(*broker), Timeout: 20 * time.Second}
	for {
		if err := ensureTopics(ctx, client); err == nil {
			log.Printf("All %d dating topics are ready.", len(topics))
			return
		} else {
			log.Printf("Waiting for Kafka: %v", err)
		}
		select {
		case <-ctx.Done():
			log.Fatal(ctx.Err())
		case <-time.After(3 * time.Second):
		}
	}
}

func ensureTopics(ctx context.Context, client *kafka.Client) error {
	meta, err := client.Metadata(ctx, &kafka.MetadataRequest{})
	if err != nil {
		return err
	}
	present := make(map[string]bool)
	for _, t := range meta.Topics {
		if t.Error == nil {
			present[t.Name] = true
		}
	}
	var missing []kafka.TopicConfig
	for _, name := range topics {
		if !present[name] {
			missing = append(missing, kafka.TopicConfig{
				Topic: name, NumPartitions: 6, ReplicationFactor: 1,
				ConfigEntries: []kafka.ConfigEntry{{ConfigName: "min.insync.replicas", ConfigValue: "1"}, {ConfigName: "retention.ms", ConfigValue: "604800000"}},
			})
		}
	}
	if len(missing) == 0 {
		return nil
	}
	res, err := client.CreateTopics(ctx, &kafka.CreateTopicsRequest{Topics: missing})
	if err != nil {
		return err
	}
	for _, t := range missing {
		creationErr, ok := res.Errors[t.Topic]
		if !ok {
			return fmt.Errorf("broker returned no result for %s", t.Topic)
		}
		if creationErr != nil && !errors.Is(creationErr, kafka.TopicAlreadyExists) {
			return fmt.Errorf("%s: %w", t.Topic, creationErr)
		}
	}
	return nil
}
