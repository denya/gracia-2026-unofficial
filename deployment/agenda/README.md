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

The repository includes an unshipped 1.1 tombstone extension schema and fixture for forward-contract testing only. Run `./deployment/publish-agenda-r2.sh --self-test`. A future reviewed dry run may point `AGENDA_PAYLOAD`, `AGENDA_SCHEMA`, and `AGENDA_MANIFEST` at matching 1.1 files; the publisher requires `payloadSchemaVersion == minimumSupportedSchemaVersion`. Do not point these variables at unreviewed inputs and do not publish 1.1 from this branch.

`AGENDA_PREVIOUS_PAYLOAD` is an offline dry-run/self-test override only. `--publish` always verifies the current live manifest and payload before validating the candidate delta and rejects that override before any network or Wrangler mutation.

Rollback uses only a committed manifest and verifies its already-published immutable payload before changing the live pointer:

```sh
./deployment/publish-agenda-r2.sh --rollback deployment/agenda/manifests/1.json
```

Never delete or overwrite an immutable payload.

A manifest-pointer rollback protects clients that have not installed the bad version. The app intentionally rejects lower `dataVersion` values, so a device already cached at version N is not downgraded by repointing the manifest. Repair affected devices with a reviewed forward corrective payload and manifest at N+1; never overwrite or reuse N.
