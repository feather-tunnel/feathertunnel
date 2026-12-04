FROM cgr.dev/chainguard/wolfi-base:latest

# Users are appended directly (not via adduser) and the ldconfig cache is removed
# to keep builds reproducible, so the image digest only changes when content does
RUN apk add --no-cache openvpn iptables dumb-init \
    && echo "openvpn:x:1194:1194:openvpn:/var/empty:/sbin/nologin" >> /etc/passwd \
    && echo "openvpn:x:1194:" >> /etc/group \
    && install -d -o openvpn -g openvpn -m 0750 /var/lib/openvpn /run/openvpn \
    && rm -f /var/cache/ldconfig/aux-cache

COPY config/server.conf /etc/openvpn/server.conf
COPY scripts/start.sh /usr/local/bin/start.sh

# Pre-created PKI (ca.crt, server.crt, server.key, ta.key, crl.pem) is mounted here
VOLUME [ "/etc/openvpn/pki" ]

EXPOSE 1194/udp

ENTRYPOINT [ "dumb-init", "start.sh" ]
