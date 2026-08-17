# R2 dataset publication

The app uses the existing `denyamsk-public-bucket` through `data.denyamsk.ru`. No Worker or new Cloudflare resource is required.

The publisher verifies the canonical bundled payload digest, uploads the immutable versioned object first, and publishes the mutable manifest last:

```sh
./deployment/publish-r2.sh --dry-run
./deployment/publish-r2.sh --publish
```

The dry run uses Wrangler's local R2 implementation and does not contact or mutate Cloudflare. Run it before every publication. `wrangler r2 object put` has no remote `--dry-run` flag.

For a later data version, add the two version fields to the canonical bundled JSON, update the manifest/digest/script paths together, and never overwrite a versioned path with different bytes.

## Rollback

Keep every previously published manifest in version control. The checked rollback command first fetches and hashes its immutable payload, then uploads only the selected manifest with the same manifest cache headers:

```sh
./deployment/publish-r2.sh --rollback deployment/manifests/1.json
```

Do not delete immutable payloads.
