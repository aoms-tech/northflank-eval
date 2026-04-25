# Custom Domain: *.internal.brickeye.io via Route53 + Northflank

## Summary

Provision `chat.internal.brickeye.io` (and future subdomains) for Northflank services
using a single wildcard DNS delegation from Route53 to Northflank, with no per-subdomain
DNS changes required after initial setup.

## Architecture

```mermaid
flowchart TD
    user["Browser: chat.internal.brickeye.io"] --> route53
    route53["Route53\n*.internal.brickeye.io CNAME\n→ Northflank-provided record"] --> nlb["AWS NLB on openwebui-byoc cluster\n(Northflank-managed)"]
    nlb --> svc["Open WebUI service :8080"]
```

## Chosen Approach: Option B — Wildcard CNAME + Wildcard DCV Certificate

### Why not Option A (per-subdomain CNAME)
Each new service would need a manual Route53 record + Northflank verification step.
Not scalable.

### Why not Option C (BYOC vanity domains / Route53 AWS integration)
Requires additional AWS IAM permissions on the Northflank integration. More powerful
but more setup. Good future consideration once wildcard approach is proven.

## One-time Setup Steps

### Route53 (two records, one-time only)

1. `*.internal.brickeye.io` — CNAME → *(Northflank-provided record shown after adding domain)*
2. `_acme-challenge.internal.brickeye.io` — CNAME → *(Northflank DCV record for wildcard cert)*

Both records are shown in the Northflank UI when you add the domain with wildcard settings.

### Northflank Account Domains (one-time only)

1. Account → Domains → Add domain: `internal.brickeye.io`
2. Advanced options:
   - Domain routing: **Wildcard redirect**
   - Region: **us-east-1** (must match cluster region; locks domain to one cluster)
   - Certificate generation: **Wildcard via DCV**
3. Create the two Route53 records above
4. Click Verify on Northflank

## Template Changes (when ready to implement)

### `northflank/openwebui-resources-template.json`

Add argument:
```json
"WEBUI_DOMAIN": "chat.internal.brickeye.io"
```

Update port spec to include domain:
```json
"ports": [{
  "name": "http",
  "internalPort": 8080,
  "public": true,
  "protocol": "HTTP",
  "domains": ["${args.WEBUI_DOMAIN}"],
  "disableNfDomain": false
}]
```

Update SecretGroup variables:
```json
"WEBUI_URL": "https://${args.WEBUI_DOMAIN}",
"CORS_ALLOW_ORIGIN": "https://${args.WEBUI_DOMAIN}"
```

### `.env` / `.env.example`

Add:
```
WEBUI_DOMAIN=chat.internal.brickeye.io
```

### `scripts/northflank-run-template.sh`

Add `WEBUI_DOMAIN` to the `openwebui-byoc-resources` arguments block.

## Constraints / Notes

- Wildcard routing locks `internal.brickeye.io` to a single Northflank region/cluster.
  Cannot split subdomains across clusters. Use a different subdomain level (e.g.
  `*.prod.brickeye.io`, `*.staging.brickeye.io`) for multi-cluster setups.
- `disableNfDomain: false` is recommended during initial setup so the Northflank DNS
  name remains available as a fallback while the custom domain propagates.
- After the wildcard domain is verified, adding new service domains (e.g.
  `admin.internal.brickeye.io`) requires ONLY a change to the Northflank template —
  zero Route53 changes.
- TLS cert is shared across all subdomains (wildcard cert). Note the Chromium quirk:
  concurrent access to multiple subdomains sharing a wildcard cert can return 404.
  Unlikely to be an issue for internal tooling.

## Future: Option C (BYOC Vanity Domains)

The `openwebui-byoc` cluster already has a `vanityDomains` field in the Northflank API:
```json
"settings": {
  "vanityDomains": {
    "apps": { "zoneName": "...", "integrationId": "..." },
    "customDomains": { "zoneName": "...", "integrationId": "..." }
  }
}
```
This would allow Northflank to manage Route53 records automatically. Requires a dedicated
AWS Route53 integration with `route53:ChangeResourceRecordSets` and related permissions.
Worth evaluating once the team is comfortable with the BYOC setup.
