# FeatherTunnel

**A lightweight, hardened OpenVPN server you can set up once and leave running.**

FeatherTunnel is for homelabbers and anyone who wants secure remote access to their network without looking after a VPN appliance. You get a VPN in three commands, secure defaults you don't have to research, and images that keep themselves up to date.

| Image | Purpose |
| --- | --- |
| [`feathertunnel/server`](https://hub.docker.com/r/feathertunnel/server) | OpenVPN server |
| [`feathertunnel/admin`](https://hub.docker.com/r/feathertunnel/admin) | Creates the PKI, adds and revokes clients |

## Why FeatherTunnel

### Built on Wolfi

Both images are based on [Wolfi](https://wolfi.dev), the security-focused, minimal "undistro" from [Chainguard](https://www.chainguard.dev/). Wolfi images contain only what is needed to run, which means fewer packages and far fewer CVEs than typical Debian- or Alpine-based images. Packages are rebuilt quickly when fixes are released, which gives Wolfi-based images a consistently strong vulnerability score in scanners such as [Grype](https://github.com/anchore/grype) and [Trivy](https://github.com/aquasecurity/trivy).

### Secure by default

- **Modern cryptography only**: TLS 1.2+, AES-256-GCM or ChaCha20-Poly1305, and ECDSA certificates. No legacy CBC ciphers or compression.
- **Invisible to port scanners**: `tls-crypt` encrypts and authenticates the handshake, so the server ignores any packet that isn't signed with your key. Scans, probes and handshake floods get no response.
- **One certificate per device**: profiles can't be shared unnoticed, and you can cut off a single lost phone without touching anyone else.
- **Instant revocation**: revoked clients are refused on their next connection attempt, without restarting the server.
- **Least privilege**: OpenVPN drops root right after startup and runs as a dedicated user.
- **Leak protection**: all IPv4 traffic goes through the tunnel, IPv6 is blocked to prevent leaks, and Windows clients are protected against DNS leaks.

### Keeps itself up to date

- **Daily rebuilds**: both images are rebuilt every day on the latest Wolfi packages.
- **Pushed only when something changed**: builds are reproducible, so `:latest` only moves when the image content actually changes. Auto-updaters such as Watchtower or Diun won't restart your VPN for nothing.
- **Multi-arch**: native `linux/amd64` and `linux/arm64` images, so it runs on a mini PC, a NAS, a VPS or a 64-bit Raspberry Pi.

### Simple to run

- **Three commands** to go from nothing to a working VPN (see [Quick start](#quick-start)).
- **One file per device**: each client gets a single `.ovpn` file with everything inlined. Import it into OpenVPN Connect, Tunnelblick or the `openvpn` CLI and connect.
- **No web UI, database or telemetry**: just OpenVPN, `iptables` and a PKI in a folder you control. Less to configure, less to break, less to attack.
- **Open and auditable**: the whole setup is a few short Dockerfiles, one server config and one shell script.

## How the pieces fit together

Two images share one `pki` folder:

- **`feathertunnel/server`**: the OpenVPN server. It mounts the PKI read-only.
- **`feathertunnel/admin`**: manages the PKI and creates client profiles.

```
   feathertunnel/admin                   ./pki                            feathertunnel/server
 ┌─────────────────────┐  init     ┌──────────────────────┐   read-only  ┌─────────────────────┐
 │ init                │ ────────► │ ca.crt   ca.key      │ ───────────► │ OpenVPN, UDP 1194   │
 │ add <name>...       │  revoke   │ server.crt/key       │              │                     │
 │ revoke <name>...    │ ────────► │ ta.key   crl.pem     │              └──────────▲──────────┘
 │ crl                 │  crl      │ index.txt            │                         │
 └─────────┬───────────┘           └──────────────────────┘                         │
           │ add                                                                    │
           ▼                                                                        │
   ./myclients/<name>/<name>.ovpn      ──── hand out ────►  VPN client ─────────────┘
```

- **`ca.crt` / `ca.key`**: the admin image signs the server and client certificates with them, and the server trusts any certificate signed by `ca.crt`.
- **`ta.key`**: the shared `tls-crypt` key. It is embedded in every `.ovpn` file.
- **`crl.pem`**: the revocation list. The server checks it on every new connection, so revoking a client takes effect without a restart.

## Quick start

```sh
mkdir -p pki myclients

# 1. Create the PKI (once)
docker run --rm --user "$(id -u):$(id -g)" -v ./pki:/pki feathertunnel/admin init

# 2. Start the server
docker run -d --name feathertunnel \
  --cap-add NET_ADMIN --sysctl net.ipv4.ip_forward=1 \
  -p 1194:1194/udp \
  -v ./pki:/etc/openvpn/pki:ro \
  feathertunnel/server

# 3. Create client profiles
docker run --rm --user "$(id -u):$(id -g)" -v ./pki:/pki -v ./myclients:/clients \
  -e REMOTE_HOST=vpn.example.com feathertunnel/admin add alice bob
```

Give `./myclients/alice/alice.ovpn` to that user. Every user needs their own profile: if two people share one, each new connection kicks off the other.
Set `-e NET_ADAPTER=<iface>` on the server if its outbound interface is not `eth0`.

## Docker Compose

Prefer Compose? Use [`compose.yaml`](compose.yaml) and change `REMOTE_HOST` to your public hostname or IP:

```yaml
services:
  server:
    image: feathertunnel/server:latest
    container_name: feathertunnel
    restart: unless-stopped
    cap_add:
      - NET_ADMIN
    sysctls:
      net.ipv4.ip_forward: 1
    ports:
      - "1194:1194/udp"
    volumes:
      - ./pki:/etc/openvpn/pki:ro

  # Run on demand only: docker compose run --rm admin <command>
  admin:
    image: feathertunnel/admin:latest
    profiles:
      - admin
    user: "1000:1000" # your `id -u`:`id -g`, so generated files are owned by you
    environment:
      REMOTE_HOST: vpn.example.com
    volumes:
      - ./pki:/pki
      - ./myclients:/clients
```

```sh
mkdir -p pki myclients
docker compose run --rm admin init          # once, before the first start
docker compose up -d
docker compose run --rm admin add alice bob
docker compose run --rm admin revoke bob
```

The `admin` service is in a profile, so `docker compose up` only starts the server.

## Revoking clients and renewing the CRL

```sh
docker run --rm --user "$(id -u):$(id -g)" -v ./pki:/pki -v ./myclients:/clients feathertunnel/admin revoke alice
docker run --rm --user "$(id -u):$(id -g)" -v ./pki:/pki feathertunnel/admin crl
```

`revoke` updates `crl.pem` and moves the client's files to `./myclients/.revoked/`, so the name can be used again. The server refuses new connections with that certificate straight away. A session that is already connected is dropped at its next key renegotiation (within an hour by default), or restart the server to drop it immediately.
Run `crl` before the CRL expires (180 days by default), otherwise **all** clients are rejected.
See [`admin/README.md`](admin/README.md) for all commands and environment variables.

## Security notes

- The server drops root after startup and runs as the `openvpn` user, so `crl.pem` must stay readable by everyone (`644`).
- The server never uses `ca.key`. For better isolation, back up `./pki` and remove `ca.key` from it, then put it back only when running `add`, `revoke` or `crl`.
- Anyone who has an `.ovpn` file can connect with it, so treat the files as secrets. The same goes for `./pki` and `./myclients`: keep them out of version control and include them in your backups.
- Create `./pki` and `./myclients` yourself before the first run. If Docker creates them, they are owned by root.

## Development

```
.
├── Dockerfile                    # Server image
├── compose.yaml                  # Docker Compose example
├── config/server.conf            # Server configuration
├── scripts/start.sh              # Server entrypoint (iptables/NAT + openvpn)
└── admin/
    ├── Dockerfile                # Admin image
    └── feathertunnel-admin.sh    # init / add / revoke / crl
```

Build the images locally:

```sh
docker build -t feathertunnel/server .
docker build -t feathertunnel/admin admin/
```

The client settings written by `admin/feathertunnel-admin.sh` (ciphers, `auth`, `tls-crypt`, `remote-cert-tls`) must match `config/server.conf`. If you change one side, change the other too.

### Publishing

[`.github/workflows/publish.yml`](.github/workflows/publish.yml) runs daily (and on demand via *Run workflow*). It builds both images for `linux/amd64` and `linux/arm64` and pushes `:latest` to Docker Hub only when the image digest differs from the published one, for example after a base image or package update.

Builds are reproducible (`SOURCE_DATE_EPOCH=0`, `rewrite-timestamp`, no attestations), so an unchanged build produces an identical digest. Keep new Dockerfile steps deterministic. Avoid anything that writes timestamps or caches into the image, such as `adduser` or `ldconfig`'s `aux-cache`.

Repository settings required:

| Name | Type | Value |
| --- | --- | --- |
| `DOCKERHUB_TOKEN` | Secret | Docker Hub access token with *Read & Write* scope |
| `DOCKERHUB_USERNAME` | Variable (optional) | Docker Hub user with push access to the `feathertunnel` org, defaults to `kwarkjes` |
