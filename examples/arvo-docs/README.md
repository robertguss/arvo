# Arvo Docs (`examples/arvo-docs`)

Single-binary zero-Node documentation server built with pure Mo + MoDB:

- **`Arvo.Seo`**: OpenGraph/canonical `<head>` tags, dynamic `/sitemap.xml`, and `/robots.txt`
- **`Arvo.Modb.Rag`**: Offline hybrid BM25+ + vector search (`GET /api/search?q=...`) with `Modb.Policy` scope governance
- **`Arvo.Health` + `Arvo.Metrics`**: `/healthz`, `/readyz`, and `/metrics` Prometheus exposition
- **`deploy/`**: Sample `systemd` unit and Caddy reverse proxy config for `exe.dev` VMs

## Verify & Run

```sh
mo check main.mo && mo test main.mo
mo serve main.mo --bind 127.0.0.1 --port 8080
arvo deploy arvo-docs.exe.xyz --blue-green --dry-run
```
