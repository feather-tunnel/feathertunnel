#!/bin/sh
set -eu

PKI_DIR="${PKI_DIR:-/pki}"
OUT_DIR="${OUT_DIR:-/clients}"
REMOTE_PORT="${REMOTE_PORT:-1194}"
CA_DAYS="${CA_DAYS:-3650}"
SERVER_DAYS="${SERVER_DAYS:-825}"
CLIENT_DAYS="${CLIENT_DAYS:-365}"
CRL_DAYS="${CRL_DAYS:-180}"

usage() {
    cat >&2 <<USAGE
Usage: <image> <command> [args]

Commands:
  init               Create CA, server certificate, tls-crypt key and CRL in /pki
  add <name>...      Create client profiles in /clients (requires REMOTE_HOST)
  revoke <name>...   Revoke clients and regenerate the CRL
  crl                Regenerate the CRL (run before CRL_DAYS expires)
USAGE
    exit 1
}

die() { echo "$*" >&2; exit 1; }

require() {
    for f in "$@"; do
        [ -r "$PKI_DIR/$f" ] || die "Missing $PKI_DIR/$f (did you run 'init'?)"
    done
}

valid_name() {
    case "$1" in
        "" | *[!A-Za-z0-9._-]* | .*) die "Invalid client name: $1" ;;
    esac
}

new_key() {
    openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:prime256v1 -out "$1" 2>/dev/null
}

# Random serial so certificates stay unique without tracking issued certs
sign() { # <csr> <out> <days> <extfile>
    openssl x509 -req -in "$1" -CA "$PKI_DIR/ca.crt" -CAkey "$PKI_DIR/ca.key" \
        -set_serial "0x$(openssl rand -hex 16)" -days "$3" -sha256 -extfile "$4" -out "$2" 2>/dev/null
}

ca_config() {
    cat > "$WORK/ca.cnf" <<CNF
[ ca ]
default_ca = ca_default
[ ca_default ]
database = $PKI_DIR/index.txt
certificate = $PKI_DIR/ca.crt
private_key = $PKI_DIR/ca.key
default_md = sha256
default_crl_days = $CRL_DAYS
CNF
}

gen_crl() {
    openssl ca -config "$WORK/ca.cnf" -gencrl -out "$PKI_DIR/crl.pem" 2>/dev/null
    chmod 644 "$PKI_DIR/crl.pem"
    echo "CRL written to $PKI_DIR/crl.pem (valid $CRL_DAYS days)"
}

cmd_init() {
    [ ! -e "$PKI_DIR/ca.key" ] && [ ! -e "$PKI_DIR/ca.crt" ] || die "PKI already exists in $PKI_DIR, refusing to overwrite"

    new_key "$PKI_DIR/ca.key"
    openssl req -x509 -new -key "$PKI_DIR/ca.key" -out "$PKI_DIR/ca.crt" -days "$CA_DAYS" -sha256 \
        -subj "/CN=FeatherTunnel CA" \
        -addext "basicConstraints=critical,CA:TRUE" \
        -addext "keyUsage=critical,keyCertSign,cRLSign"

    cat > "$WORK/server.ext" <<EXT
basicConstraints = CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = serverAuth
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid,issuer
EXT
    new_key "$PKI_DIR/server.key"
    openssl req -new -key "$PKI_DIR/server.key" -out "$WORK/server.csr" -subj "/CN=server"
    sign "$WORK/server.csr" "$PKI_DIR/server.crt" "$SERVER_DAYS" "$WORK/server.ext"

    openvpn --genkey secret "$PKI_DIR/ta.key" 2>/dev/null
    : > "$PKI_DIR/index.txt"
    ca_config
    gen_crl

    chmod 600 "$PKI_DIR/ca.key" "$PKI_DIR/server.key" "$PKI_DIR/ta.key"
    chmod 644 "$PKI_DIR/ca.crt" "$PKI_DIR/server.crt"
    echo "PKI initialised in $PKI_DIR"
}

cmd_add() {
    [ "$#" -gt 0 ] || usage
    [ -n "${REMOTE_HOST:-}" ] || die "REMOTE_HOST is required"
    require ca.crt ca.key ta.key

    cat > "$WORK/client.ext" <<EXT
basicConstraints = CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = clientAuth
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid,issuer
EXT

    for name in "$@"; do
        valid_name "$name"
        dir="$OUT_DIR/$name"
        if [ -e "$dir" ]; then
            echo "Client '$name' already exists in $dir, skipping" >&2
            continue
        fi
        mkdir -p "$dir"

        new_key "$dir/$name.key"
        openssl req -new -key "$dir/$name.key" -out "$WORK/$name.csr" -subj "/CN=$name"
        sign "$WORK/$name.csr" "$dir/$name.crt" "$CLIENT_DAYS" "$WORK/client.ext"

        {
            cat <<CONF
client
dev tun
proto udp
remote $REMOTE_HOST $REMOTE_PORT
resolv-retry infinite
nobind
persist-key
persist-tun
remote-cert-tls server
tls-version-min 1.2
data-ciphers AES-256-GCM:CHACHA20-POLY1305
auth SHA512
verb 3
CONF
            echo "<ca>";        cat "$PKI_DIR/ca.crt";             echo "</ca>"
            echo "<cert>";      openssl x509 -in "$dir/$name.crt"; echo "</cert>"
            echo "<key>";       cat "$dir/$name.key";              echo "</key>"
            echo "<tls-crypt>"; cat "$PKI_DIR/ta.key";             echo "</tls-crypt>"
        } > "$dir/$name.ovpn"

        echo "Created $dir/$name.ovpn"
    done
}

cmd_revoke() {
    [ "$#" -gt 0 ] || usage
    require ca.crt ca.key
    [ -e "$PKI_DIR/index.txt" ] || : > "$PKI_DIR/index.txt"
    ca_config

    for name in "$@"; do
        valid_name "$name"
        crt="$OUT_DIR/$name/$name.crt"
        [ -r "$crt" ] || die "No certificate found for '$name' at $crt"
        serial="$(openssl x509 -in "$crt" -noout -serial | cut -d= -f2)"
        openssl ca -config "$WORK/ca.cnf" -revoke "$crt" 2>/dev/null
        # Move aside so the name can be reused; leading dot cannot clash with client names
        mkdir -p "$OUT_DIR/.revoked"
        mv "$OUT_DIR/$name" "$OUT_DIR/.revoked/$name-$serial"
        echo "Revoked '$name' (serial $serial)"
    done
    gen_crl
}

cmd_crl() {
    require ca.crt ca.key
    [ -e "$PKI_DIR/index.txt" ] || : > "$PKI_DIR/index.txt"
    ca_config
    gen_crl
}

[ "$#" -gt 0 ] || usage
umask 077
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cmd="$1"; shift
case "$cmd" in
    init)   cmd_init ;;
    add)    cmd_add "$@" ;;
    revoke) cmd_revoke "$@" ;;
    crl)    cmd_crl ;;
    *)      usage ;;
esac
