# Elkan: S3 replication to chango

For the full details (setup, testing and troubleshooting), see the technote
**[ITTN-088](https://ittn-088.lsst.io)**.

**Elkan** is the name of a replicated S3 object store, the RGW, and the zone.
Buckets created in elkan are kept on two clusters at once: the **source**,
where data is written, and **chango**, which holds a read-only copy.

In Ceph terms, elkan is a **realm**: a group of storage sites (called
**zones**) that share the same buckets, users and access keys. Elkan has two
zones:

- **Primary zone** on the source cluster. It accepts writes and is the
  authority for buckets and users.
- **Replica zone** on chango. It copies everything from the primary and
  refuses writes.

## What this is

**Elkan** is an S3 object store that is replicated from a **source** cluster
to **chango**:

| Role    | Cluster       | Endpoint                                     |
| ------- | ------------- | -------------------------------------------- |
| Source  | kueyen (test) | `https://s3.elkan.kueyen.dev.lsst.org`       |
| Replica | chango        | `https://s3.elkan-kueyen.chango.ls.lsst.org` |

Each source cluster gets its own realm, named `elkan-<source>`, so sources are
independent of each other. Kueyen is the test source: its realm is
`elkan-kueyen`, with the zone `elkan-kueyen` on kueyen and the zone
`elkan-kueyen-chango` on chango.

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

## Adding a bucket

Create new buckets **on the source**, using the `ittn-088` bucket as a
template. They appear on chango by themselves.
[ITTN-088](https://ittn-088.lsst.io) walks through it step by step, starting on
page 4.

## Things to know

- **Write only on the source.** Writes to chango are refused.
- **Space is limited by the source.** All elkan buckets share the source's
  capacity (a 1 TiB cap on kueyen), so keep bucket sizes small.
- **Deleting on the source deletes on chango too.** This is a mirror, not a
  backup with history.
