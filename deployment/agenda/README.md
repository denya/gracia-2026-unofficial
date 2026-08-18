# Agenda R2 publication

The agenda uses a separate prefix in the existing public R2 bucket:

- manifest: `https://data.denyamsk.ru/gracia2026/agenda/manifest.json`
- immutable payload: `https://data.denyamsk.ru/gracia2026/agenda/datasets/<version>.json`

No Worker, bucket, domain, database, or change to the working map prefix is needed.

Run the local R2 dry-run before any remote mutation:

```sh
./deployment/publish-agenda-r2.sh --dry-run
./deployment/publish-agenda-r2.sh --publish
```

The publisher validates schema/semantics, canonical bytes, manifest shape, digest, byte size, supported schema, approved direct-source liveness, and Wrangler 4. It refuses to overwrite an immutable payload with different bytes and publishes the mutable manifest last.

Rollback uses only a committed manifest and verifies its already-published immutable payload before changing the live pointer:

```sh
./deployment/publish-agenda-r2.sh --rollback deployment/agenda/manifests/1.json
```

Never delete or overwrite an immutable payload.
