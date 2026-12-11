# ADR-0004: Self-hosted PostgreSQL 18, async streaming replica, manual promotion

**Status:** accepted (variant `db_engine = postgresql`, RPO 15 min, RTO 4 h)

## Context
The database must run on VMs in the db subnets (no RDS, not in Kubernetes), one primary and one replica in different AZs. RPO is 15 minutes, RTO 4 hours.

## Decision
- PostgreSQL 18 from the PGDG apt repo on Ubuntu 24.04 (`t3.micro`), data on a separate encrypted gp3 EBS volume mounted at `/var/lib/postgresql`.
- **Asynchronous streaming replication** with a physical replication slot (`replica_1`), TLS (`hostssl`) and SCRAM.
- Backups: `pg_dump -Fc` every **15 min** to `s3://…-files/backups/` (S3 lifecycle deletes after 7 days) + hourly EBS snapshots of the data volume pruned after 7 days.
- Failover is **manual/scripted** (`scripts/ops/db-failover.sh`): stop primary, `pg_promote()`, switch `DB_HOST` in the ConfigMap, rolling restart.
- PostgreSQL 18 because `passwordcheck.min_password_length` (new in 18) enforces my variant's 16-character minimum inside the server.

## Alternatives considered
- Synchronous replication: zero data loss, but every commit waits for the other AZ, and with one replica the primary blocks when the replica is down.
- Patroni + etcd for automatic failover: the right production answer, but three more moving parts; my RTO (4 h) allows a scripted manual promotion.
- Data Lifecycle Manager for snapshots: needs a DLM service role, which the lab can't create, so a systemd timer runs the same schedule.

## Consequences
- + Replica lag is normally < 1 s, so real data loss on failover is far below the 15-minute RPO; dumps cover logical errors (a bad DELETE) that replication would copy.
- − After a failover the old primary must be rebuilt as a replica (or recreated by Terraform); there is no automatic fencing.
