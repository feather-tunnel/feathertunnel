FROM cgr.dev/chainguard/wolfi-base:latest

# openvpn is only needed to generate the tls-crypt key; the ldconfig cache
# is removed to keep builds reproducible
RUN apk add --no-cache openssl openvpn \
    && rm -f /var/cache/ldconfig/aux-cache

COPY feathertunnel-admin.sh /usr/local/bin/feathertunnel-admin

# CA, server and tls-crypt material
VOLUME [ "/pki" ]
# Generated client profiles
VOLUME [ "/clients" ]

ENTRYPOINT [ "feathertunnel-admin" ]
