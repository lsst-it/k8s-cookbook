# Elkan: S3 replication to chango

For the full details (setup, testing and troubleshooting), see the technote
**[ITTN-088](https://ittn-088.lsst.io)**.

**Elkan** is the name of a replicated S3 object storage service. Buckets
created in elkan are kept on two clusters at once: the **source**, where data
is written, and **chango**, which holds a read-only copy.

In Ceph terms, each source has its own **realm**: a group of storage sites
(called **zones**) that share the same users, access keys and bucket names.
Inside a realm, zones are organized in **zone groups**, and objects are only
replicated between zones of the same zone group. The replicated zone group
contains two zones:

- **Primary zone** on the source cluster. It accepts writes and is the
  authority for buckets and users.
- **Replica zone** on chango. It copies everything from the primary and
  refuses writes.

A realm can hold more than one zone group. See
[More than one zone group](#more-than-one-zone-group) for an example.

## What this is

**Elkan** is an S3 object store that is replicated from a **source** cluster
to **chango**:

| Role    | Cluster       | Endpoint                                     |
| ------- | ------------- | -------------------------------------------- |
| Source  | kueyen (test) | `https://s3.elkan.kueyen.dev.lsst.org`       |
| Replica | chango        | `https://s3.elkan-kueyen.chango.ls.lsst.org` |

Each source cluster gets its own realm, named `elkan-realm-<source>`, so
sources are independent of each other. Kueyen is the test source, and its
resources are named:

| Component             | Name                       |
| --------------------- | -------------------------- |
| Realm                 | `elkan-realm-kueyen`       |
| Zone group            | `elkan-zonegroup-kueyen`   |
| Source zone (kueyen)  | `elkan-zone-kueyen`        |
| Replica zone (chango) | `elkan-zone-kueyen-chango` |
| Object store (RGW)    | `elkan-kueyen`             |

The object store has the same name on both clusters.

All writes go to the source. Anything written to a bucket on the source is
automatically copied to chango within seconds. Chango is read-only, so it
always matches the source.

This uses Ceph's built-in **RGW multisite** replication, with one realm per
source to replicate across sites. No extra software is involved.

## Why

- **A second copy of the data** on a much larger cluster. Chango has far more
  disk than a typical source cluster.
- **Simple for users.** They write to one place, and the copy happens on its
  own.
- **Read access from either site,** with the same bucket names and the same
  keys.

## How it works

```mermaid
flowchart LR
    user([User]) -->|writes| src

    subgraph source["Source cluster (e.g. kueyen)"]
        src[RGW<br/>primary zone]
    end

    subgraph chango["chango"]
        rep[RGW<br/>read-only copy] --> repdata[(Replicated<br/>objects)]
    end

    rep -->|"1. checks for changes (HTTPS)"| src
    src -->|"2. new objects downloaded"| rep
```

1. A user writes an object to a bucket on the source.
1. The source stores it and notes the change in a log.
1. Chango regularly checks the source's log over HTTPS and downloads anything
   new or changed. Deletes are copied too.

What gets copied:

- **Buckets and users:** created on the source, they appear on chango
  automatically.
- **Objects:** all data, plus deletes.
- **Access keys:** the same keys work on both clusters.

Only chango connects to the source (HTTPS, port 443). The source never
connects to chango.

## More than one zone group

The kueyen realm also has a second zone group, `elkan-zonegroup-kueyen-local`,
which is **not replicated**. It is there as an example: it has only one zone,
so its objects have nowhere else to go and stay on kueyen.

```mermaid
flowchart TB
    subgraph realm["Realm: elkan-realm-kueyen"]
        subgraph zg1["Zone group: elkan-zonegroup-kueyen (master)"]
            z1["elkan-zone-kueyen<br/>on kueyen"] -->|objects| z2["elkan-zone-kueyen-chango<br/>on chango, read-only"]
        end
        subgraph zg2["Zone group: elkan-zonegroup-kueyen-local"]
            z3["elkan-zone-kueyen-local<br/>on kueyen, no replica"]
        end
        z1 -.->|users and bucket names| z3
    end
```

| Component          | Name                                         |
| ------------------ | -------------------------------------------- |
| Zone group         | `elkan-zonegroup-kueyen-local`               |
| Zone               | `elkan-zone-kueyen-local`                    |
| Object store (RGW) | `elkan-kueyen-local`                         |
| Storage class      | `elkan-kueyen-local`                         |
| Endpoint           | `https://s3.elkan-local.kueyen.dev.lsst.org` |

- **Shared across the realm:** users, access keys and bucket names. A bucket
  name can be used only once in the realm, whichever zone group it is in.
- **Kept in the zone group:** objects. Chango knows that these buckets exist,
  but it does not hold their data.
- **One master zone group:** `elkan-zonegroup-kueyen` is the authority for
  users and buckets in the whole realm, so creating them in the local zone
  group depends on it.

The storage class of a bucket decides its zone group: `elkan-kueyen` is
replicated to chango, `elkan-kueyen-local` is not.

## Adding a bucket

Create new buckets **on the source**, using the `ittn-088` bucket as a
template. They appear on chango by themselves.
[ITTN-088](https://ittn-088.lsst.io) walks through it step by step, starting on
page 4.

## Things to know

- **Write only on the source.** Writes to chango are refused.
- **Space is limited by the source.** All replicated elkan buckets share
  the source's capacity (a 1 TiB cap on kueyen), so keep bucket sizes small.
- **Deleting on the source deletes on chango too.** This is a mirror, not a
  backup with history.

## backups-core: hypervisor backups (not replicated)

Chango also hosts one **writable** object store that is not part of elkan:
**backups-core**, which holds the weekly restic backups of the Puppet
`hypervisor` hosts (`profile::core::libvirt_backup` in lsst-control). It is
written to directly on chango and copied nowhere. The rules above about
read-only replicas do not apply to it.

| Component          | Name                                         |
| ------------------ | -------------------------------------------- |
| Realm              | `backups-realm-core`                         |
| Zone group         | `backups-zonegroup-core`                     |
| Zone               | `backups-zone-core`                          |
| Object store (RGW) | `backups-core`                               |
| Storage class      | `backups-core`                               |
| User and bucket    | `backups-core`                               |
| Endpoint           | `https://s3.backups-core.chango.ls.lsst.org` |

- **Its own realm.** It has one zone group with one zone, so nothing is
  replicated, and a problem in elkan cannot affect it. Chango's default realm
  stays `elkan-realm-kueyen`, so `radosgw-admin` commands for this store need
  `--rgw-realm=backups-realm-core`.
- **Keys.** Rook puts the user's keys in the secret
  `rook-ceph-object-user-backups-core-backups-core`. They are stored,
  eyaml-encrypted, in `role/hypervisor.eyaml` in lsst-puppet-hiera-private.
- **No expiring lifecycle rules.** restic manages its own retention; expiring
  its objects would corrupt the repositories.
