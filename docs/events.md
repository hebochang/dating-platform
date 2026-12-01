# Durable event infrastructure

This package supplies infrastructure only. Domain handlers are intentionally absent.

## Runtime integration contract

- `events.NewSQLStore(db *sql.DB) *events.SQLStore`
- `events.Append(ctx context.Context, tx *sql.Tx, event events.Envelope) error`
- `events.NewKafkaPublisher(brokers []string, topic string, options ...events.KafkaOption) (*events.KafkaPublisher, error)`
- `events.WithKafkaTransport(transport kafka.RoundTripper) events.KafkaOption` supports a `*kafka.Transport` with TLS and SASL configured by the runtime.
- `events.NewRelay(store events.OutboxStore, publisher events.Publisher, options events.RelayOptions) (*events.Relay, error)`
- `events.DefaultRelayOptions() events.RelayOptions`
- `relay.Run(ctx context.Context) error` blocks and exits on cancellation. `relay.RunOnce(ctx context.Context) (int, error)` processes one bounded batch.
- `publisher.Close() error` flushes and closes its Kafka writer. Cancel and wait for the relay before closing the publisher.
- `events.ProcessOnce(ctx context.Context, db *sql.DB, consumerName string, envelope events.Envelope, handler events.Handler) (bool, error)` executes the receipt and domain handler in one transaction.
- `events.UnimplementedHandler` returns `events.ErrHandlerNotImplemented`; an unimplemented handler never records successful processing.
- `events.NewKafkaConsumer(db *sql.DB, handler events.Handler, options events.KafkaConsumerOptions) (*events.KafkaConsumer, error)` creates a synchronous fetch/process/commit consumer. `Run(ctx) error` and `Close() error` manage its lifecycle.

Apply `migrations/000001_event_infrastructure.up.sql` to every independent write database. MySQL 8.0+ is required for `FOR UPDATE SKIP LOCKED`. Set each database/session timezone to UTC. Validate equivalent SQL and locking behavior against the chosen PolarDB-X edition before production rollout.

## Relay lifecycle

```go
publisher, err := events.NewKafkaPublisher(brokers, topic)
if err != nil {
    return err
}
defer publisher.Close()

options := events.DefaultRelayOptions()
options.OnError = func(err error) {
    // Send error metadata to the application's structured logger.
}
relay, err := events.NewRelay(events.NewSQLStore(db), publisher, options)
if err != nil {
    return err
}
return relay.Run(ctx)
```

The caller supplies the database pool, cancellation and logger. TLS and SASL can be supplied using `WithKafkaTransport`. The transport's idle connections belong to the component that constructed that transport.

Default relay parameters are a 32-row batch, a one-second idle poll, a one-minute lease, a ten-second publish timeout, exponentially increasing retry delays from one second to five minutes, and 20 publish attempts. Exhausted events stay in `platform_outbox` with `failed_at` set. Invalid envelopes are retained in the same state immediately. Alert on failed rows and the age of the oldest undelivered event. An operator can repair and requeue a specific failed event after inspecting its cause.

The relay uses a new random lease token per batch and claims rows inside a short transaction. Each row is renewed immediately before publishing. A stale token cannot complete or retry a row that has been reclaimed. If the process stops after Kafka accepted an event and before the database records completion, publishing repeats after lease expiry.

## Event contract and delivery semantics

Every event requires version `1`, an immutable event ID, a type, an aggregate type and ID, a positive aggregate sequence, a timestamp and valid JSON data. Data is limited to 64 KiB. Carry references and the minimum projection data required by a consumer. Private game answers and identity documents belong in restricted authoritative storage.

The writer publishes synchronously with `acks=all`, automatic topic creation disabled and a hash key derived from the aggregate. Kafka topics must be provisioned with the replication factor and `min.insync.replicas` that match their deployment. This adapter provides at-least-once delivery. It does not expose transactional or idempotent-producer settings; the database event ID, handler receipt and domain sequence handle duplicate delivery.

Concurrent relays can publish two events from an aggregate out of sequence. Consumers must detect gaps or use version-conditional projections. Strict-order domain processing requires a per-aggregate sequencer or a coordinated relay partitioning policy when the domain is implemented. Increasing a Kafka topic's partition count can move the same key to a different partition, so migrate or drain ordered traffic with an explicit routing plan.

`ProcessOnce` inserts the consumer receipt and invokes the handler inside one database transaction. A duplicate event returns `false, nil`. Reusing the same ID with different content returns `ErrEventIDConflict`. A handler failure rolls back both receipt and effects. A receipt protects database effects in that transaction. External calls should be represented by a further outbox entry so a retry cannot duplicate an untracked external effect.

The Kafka consumer uses `FetchMessage` and synchronous `CommitMessages`. It commits the offset only after a successful database transaction or a verified duplicate. A malformed event, an unimplemented handler or exhausted processing retries stops that consumer without committing the offset. A dead-letter policy can be added explicitly when domain-specific handling is defined.

## Sharding and operations

The supplied migration is a portable local MySQL schema. Co-locate each outbox with its domain write transaction when implementing distributed table placement. Validate the distributed database's locking, unique-key and partition rules before running relays there.

Keep successfully delivered rows long enough for diagnosis and the recovery window, then delete them in bounded batches. Keep consumer receipts for at least the maximum event replay and backup-restore window. Replaying an older event after its receipt expires can repeat its database effect, so retention and replay policies must be coordinated.

Monitor publication errors, lease loss, failed rows, oldest pending age, database pool waits, Kafka lag and handler errors. Consumer services start with business processing disabled until their handlers have been implemented. Graceful shutdown cancels workers, waits for them to exit, then closes Kafka and database resources.

## Verification

Run these commands from the `dating-workers` repository. The deployable schema lives in `dating-platform/migrations`. Set `EVENTS_TEST_MIGRATION` to its absolute up-migration path to verify the deployed schema against the worker.

```sh
go test ./internal/events
```

The opt-in MySQL test creates a unique temporary database on the supplied development server and drops that database after the test. It checks transactional append rollback, exclusive leases and stale-owner rejection, concurrent duplicate processing, event-ID conflicts and rollback of unimplemented handlers.

```sh
EVENTS_MYSQL_TEST_DSN='user:password@tcp(127.0.0.1:3307)/?parseTime=true' \
  go test ./internal/events -run TestSQLIntegration -count=1
```

Use a development account with create/drop database permission for this test. The test never truncates an existing database.

For a real Kafka round trip, also provide a private development broker. This test creates and removes a uniquely named topic with one partition and one replica. It verifies SQL outbox publication, broker acknowledgment, duplicate delivery with one committed SQL effect, offset progression and failure without offset commit for an unimplemented handler.

```sh
EVENTS_MYSQL_TEST_DSN='user:password@tcp(127.0.0.1:3307)/?parseTime=true' \
EVENTS_KAFKA_TEST_BROKERS='127.0.0.1:19092' \
  go test ./internal/events -run 'TestSQLIntegration|TestKafkaRelayRoundTrip' -count=1 -v
```

The one-replica test topic verifies application protocol behavior. Production broker replication and availability require separate multi-node failure tests.

The transactional test and Kafka round trip passed on 2026-11-27 using isolated local MySQL 8.4.11 and Apache Kafka 4.1.1 containers. Test databases and topics were removed by the test cleanup, and the temporary containers were stopped after verification. This check covers the event adapter, not the full production deployment or capacity targets.
