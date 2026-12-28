# tcloud-nginx documentation

Start at [README.md](../README.md) (overview, diagram, quick start, commands). This folder explains how the edge works
and how to run it.

| File | Topic |
|---|---|
| [architecture.md](architecture.md) | the image, containers, networks, request path, certificate lifecycle, HTTPS switch-on |
| [deployment.md](deployment.md) | server checklist, `.env`, versions and updates, staging, changing the domain, Flower, troubleshooting |
| [security.md](security.md) | TLS, HSTS, edge vs backend rate limits, client IP, non-root containers, keys, Flower allowlist |

## Development

- `make test` builds `ghcr.io/nikitkazxc/tcloud-nginx:local`, runs `tests/config.sh` (renders every template with
  `DOMAIN`, `FLOWER_DOMAIN`, `FLOWER_ALLOW` and a self-signed certificate, then `nginx -t` inside the image, read-only
  like in production; then checks access-log redaction, that an upstream failure reaches the error log for a plain
  path but not for share paths (on its own throwaway network, so Docker DNS answers), that Flower answers `403` to an
  address outside `FLOWER_ALLOW` and not to one inside it, the edge's own `429` on sign-in, and that a bad `DOMAIN` or
  `FLOWER_ALLOW` such as `0.0.0.0/0`, `::/0`, `all`, `*` or empty refuses to start) and `tests/acme.sh` (the ACME end-to-end test below). Needs only Docker.
- `tests/acme.sh` runs the production compose with `tests/docker-compose.acme.yml` (project `tcloud-nginx-test`, own
  network, no host ports) against [Pebble](https://github.com/letsencrypt/pebble), the Let's Encrypt test CA, with a
  stub `tcloud-frontend` (`nginxinc/nginx-unprivileged` on 8080, like the real one). It proves: HTTPS is off before the certificate exists; first issuance over http-01 through the
  shared webroot; HTTPS switch-on and proxying to the frontend; HTTP redirects to HTTPS; an unknown SNI and a client
  without SNI are rejected on 443 and an unknown `Host` on 80 is not redirected; the private key is `600` and
  owned by `nginx`; a forced renewal is served without a restart; a stale lineage is deleted; changing `DOMAIN` and
  adding then removing `FLOWER_DOMAIN` reissue the certificate with exactly the configured names; after an
  interrupted first issuance (an empty renewal conf, alone or with partial files) the certificate still lands in
  `live/tcloud`, and a working certificate without its conf survives a failed run. It removes its
  containers, volumes and network on exit. Each wait polls a concrete condition with a timeout: Pebble answering its
  directory before Certbot starts (otherwise Certbot fails and `certbot-loop` sleeps 1 h), and after the renewal a
  served serial different from the first one. The renewal runs with `--no-random-sleep-on-renew`, because `certbot
  renew` without a TTY sleeps a random 1–480 s first.
- `tests/shared.sh` runs the production compose with the Flower and shared files and a client that plays the shared
  entrance: the client address of the PROXY protocol reaches the frontend, `FLOWER_ALLOW` and the limits; a container of
  another network cannot fake it; no port is published; 200 parallel HTTP/2 requests from one address, held open by a
  slow stub, all get `200`.
- CI (`.github/workflows/ci.yml`) on push to `main` and on pull requests (a new run cancels the previous one): `lint`
  (shellcheck of `scripts/` and `tests/`, `docker compose config` with and without the Flower and shared files) and `test`
  (image build, `tests/config.sh`, `tests/acme.sh`, `tests/shared.sh`). Locally: `docker run --rm -v "$PWD:/mnt" -w /mnt
  koalaman/shellcheck:stable scripts/*.sh tests/*.sh` and `docker run --rm -v "$PWD:/repo" -w /repo rhysd/actionlint`.
- Every action is pinned by full commit SHA with the version in a comment (`@<sha> # vX.Y.Z`); update both
  together. Look up a SHA with `git ls-remote https://github.com/<owner>/<repo> refs/tags/<tag>`.
- Release (`.github/workflows/release-please.yml`, release-please, `release-type: simple`): every push to `main`
  updates a release PR built from Conventional Commits (every version part is one digit: the patch grows whatever
  the commit types, 1.0.9 → 1.1.0, 1.9.9 → 2.0.0; the `bump` step picks `release-please-config.json`,
  `release-please-config.minor.json` or `release-please-config.major.json` by the manifest, they differ only in
  `versioning` and CI compares them) that bumps
  `version.txt`, `.release-please-manifest.json` and `CHANGELOG.md`. Merging it tags `vX.Y.Z`, creates the GitHub
  release and calls `.github/workflows/release.yml` in the same run, which builds the `Dockerfile` and pushes
  `ghcr.io/nikitkazxc/tcloud-nginx:{X.Y.Z,X.Y,latest}` with OCI labels. `release.yml` also runs on a pushed `v*.*.*`
  tag (a tag made by `GITHUB_TOKEN` triggers nothing, hence the call). Never bump the version or edit released
  `CHANGELOG.md` entries by hand.
- The `Dockerfile` base image is pinned by digest (`nginx:X.Y.Z-alpine@sha256:…`). It, the test
  images in `tests/` and the GitHub Actions (pinned by SHA) are updated by hand.
- Certbot and OpenSSL come
  from the Alpine packages of the base image, so a base bump updates them too.
