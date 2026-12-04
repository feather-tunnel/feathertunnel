#!/bin/sh
set -eu

ADAPTER="${NET_ADAPTER:-eth0}"
SUBNET="10.8.0.0/24"

mkdir -p /dev/net
[ -c /dev/net/tun ] || mknod /dev/net/tun c 10 200

iptables -A INPUT -i "$ADAPTER" -p udp --dport 1194 -j ACCEPT
iptables -A FORWARD -i tun0 -o "$ADAPTER" -s "$SUBNET" -j ACCEPT
iptables -A FORWARD -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -t nat -A POSTROUTING -s "$SUBNET" -o "$ADAPTER" -j MASQUERADE

exec openvpn --config /etc/openvpn/server.conf
