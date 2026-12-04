# feathertunnel/admin

Manages the FeatherTunnel PKI and creates client profiles (`.ovpn` files with certificates and keys inline).

| Command | Mounts | Description |
| --- | --- | --- |
| `init` | `/pki` | Creates the CA, server certificate, `tls-crypt` key, empty CRL and `index.txt`. Refuses to overwrite an existing PKI. |
| `add <name>...` | `/pki`, `/clients` | Creates `/clients/<name>/<name>.ovpn` plus its `.crt` and `.key`. Existing names are skipped. Requires `REMOTE_HOST`. |
| `revoke <name>...` | `/pki`, `/clients` | Revokes the clients, regenerates `crl.pem` and moves their files to `/clients/.revoked/<name>-<serial>/`. |
| `crl` | `/pki` | Regenerates `crl.pem`. Run this before the CRL expires. |

Run it as your own user so the generated files in `./pki` and `./myclients` are owned by you:

```sh
mkdir -p pki myclients
docker run --rm --user "$(id -u):$(id -g)" -v ./pki:/pki feathertunnel/admin init
docker run --rm --user "$(id -u):$(id -g)" -v ./pki:/pki -v ./myclients:/clients -e REMOTE_HOST=vpn.example.com feathertunnel/admin add alice bob
docker run --rm --user "$(id -u):$(id -g)" -v ./pki:/pki -v ./myclients:/clients feathertunnel/admin revoke alice
docker run --rm --user "$(id -u):$(id -g)" -v ./pki:/pki feathertunnel/admin crl
```

## Environment variables

| Variable | Default | Used by |
| --- | --- | --- |
| `REMOTE_HOST` | *(required)* | `add`: public hostname or IP of the server |
| `REMOTE_PORT` | `1194` | `add` |
| `CLIENT_DAYS` | `365` | `add`: client certificate validity |
| `SERVER_DAYS` | `825` | `init`: server certificate validity |
| `CA_DAYS` | `3650` | `init`: CA validity |
| `CRL_DAYS` | `180` | `init`, `revoke`, `crl`: CRL validity |

Revocation needs the client's `.crt` in `/clients`, so keep `./myclients` (or a backup of it).

To build the image locally instead of pulling it, run `docker build -t feathertunnel/admin admin/` from the repository root.
