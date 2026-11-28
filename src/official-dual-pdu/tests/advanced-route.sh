#!/bin/sh
# Run with: unshare -n sh tests/advanced-route.sh (requires CAP_NET_ADMIN).
set -eu
[ "$(readlink /proc/self/ns/net)" != "$(readlink /proc/1/ns/net)" ] || exit 2
files=$(cd "$(dirname "$0")/../files" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
R=$work C=$work L=$work T=28602 second=pdu2
printf '#!/bin/sh\n[ "$1" = clear6-secondary ]\n' >"$L/ct-clean"; chmod +x "$L/ct-clean"
. "$files/route6"
for dev in br-lan pdu1 pdu2; do ip link add "$dev" type dummy; ip link set "$dev" up; done
ip -6 addr add 2001:db8:10::1/64 dev br-lan nodad
ip -6 addr add 2001:db8:1::1/64 dev pdu1 nodad
ip -6 route add default dev pdu1
ip -6 route add default dev pdu2 table "$T"
ip -6 rule add pref 87 iif br-lan fwmark 0x10000000/0x30000000 lookup main
route() { ip -6 route get 2001:db8:ff::1 from 2001:db8:10::7 iif br-lan mark "$1"; }
primary() { route 0x10000000 | grep -q 'dev pdu1'; }
uses() { route 0x20000000 | grep -q "dev $1"; primary; }
blocked() {
    if route 0x20000000 >"$work/error" 2>&1; then echo 'PDU 2 IPv6 leaked'; exit 1; fi
    grep -qi 'denied' "$work/error"; primary
}
mode() { echo "$1" >"$C/fallback6"; sync_route6; sync_route6; }
mode block; blocked
ip -6 addr add 2001:db8:2::1/64 dev pdu2 nodad
sync_route6; uses pdu2
ip -6 route del default dev pdu2 table "$T"; blocked
mode allow; uses pdu1
ip -6 route add default dev pdu2 table "$T"; sync_route6; uses pdu2
echo IP >"$R/secondary-type"; sync_route6; uses pdu1
mode block; blocked
echo IPV4V6 >"$R/secondary-type"; sync_route6; uses pdu2
ip -6 addr del 2001:db8:2::1/64 dev pdu2
sync_route6; blocked
mode allow; uses pdu1
mode inherit; uses pdu2
ip -6 route del default dev pdu2 table "$T"; uses pdu1
clear_route6
[ "$(ip -6 rule show | grep -c '^86:')" = 1 ]
! ip -6 rule show | grep -q '^89:'
echo 'PASS: protected client, marked PDU 2, IPv4-only APN, missing address, route loss, recovery, original policy'
