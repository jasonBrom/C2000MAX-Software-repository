#!/bin/sh
# Run with OpenWrt uci on PATH. All UCI reads and writes use the fixture.
set -eu
control=${1:-"$(dirname "$0")/../files/control"}
uci_bin=$(command -v uci)
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
R=$fixture/run C=$fixture/config L=/usr/lib/nradio-pdu second=eth4
F=$fixture/uci/firewall
mkdir -p "$R" "$C/journal" "$fixture/uci" "$fixture/delta"
uci() {
    "$uci_bin" -c "$fixture/uci" -t "$fixture/delta" "$@"
}
fw3() { :; }
die() { echo "$*" >&2; exit 1; }
sed -n '/^fwsections() {/,/^}/p; /^digest()/p; /^zone_rows() {/,/^}/p;
    /^zone_plan() (/,/^)/p; /^installzone() {/,/^}/p; /^removezone() {/,/^}/p' "$control" > "$fixture/functions"
. "$fixture/functions"
printf "config defaults 'defaults'\n option input 'REJECT'\n" > "$F"
cp "$F" "$fixture/original"
installzone
test -f "$C/journal/fw.after"
removezone
cmp "$fixture/original" "$F"
rm "$C/journal/fw.after" "$C/journal/fw.before"

# uci commit normalizes formatting and strips the original marker comments.
fwsections >> "$F"
uci set firewall.defaults.forward=REJECT
uci commit firewall
cp "$F" "$fixture/borrowed"
installzone
test ! -e "$C/journal/fw.after"
removezone
cmp "$fixture/borrowed" "$F"

reject() {
    cp "$F" "$fixture/conflicting"
    if (installzone); then echo "unexpectedly accepted: $1" >&2; exit 1; fi
    cmp "$fixture/conflicting" "$F"
    test ! -e "$C/journal/fw.after"
    cp "$fixture/borrowed" "$F"
}
uci set firewall.npdu_zone.device=eth9; uci commit firewall; reject 'different device'
uci set firewall.npdu_zone.input=ACCEPT; uci commit firewall; reject 'changed policy'
uci delete firewall.npdu_dhcp6; uci commit firewall; reject 'missing section'
uci set firewall.extra=forwarding; uci set firewall.extra.dest=npduwan; uci commit firewall; reject 'foreign reference'
echo 'PASS: fresh zone, preserved existing zone, four conflicting layouts'
