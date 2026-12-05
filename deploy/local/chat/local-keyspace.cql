-- Single-node development environment. Production provisions its keyspace independently.
CREATE KEYSPACE IF NOT EXISTS dating_chat WITH replication = {'class':'NetworkTopologyStrategy','datacenter1':1};
