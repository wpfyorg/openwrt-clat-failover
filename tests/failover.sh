#!/bin/sh
# SPDX-License-Identifier: MIT
set -eu
cd "$(dirname "$0")/.."
set -- library wan
# shellcheck source=files/clat-failover
. ./files/clat-failover

# No real network access or routing changes. Match the iproute2 output shape.
lease=192.0.2.1
route=''
cloudflare=200
google=200
conflict=no
ip() {
    case "$*" in
        '-4 -o route show default dev wan')
            if [ -n "$route" ]; then echo "default via $route proto 242 metric 5"; fi
            if [ -n "$lease" ]; then echo "default via $lease proto static metric 3000"; fi ;;
        '-4 -o route show default proto 242 metric 5')
            if [ -n "$route" ]; then echo "default via $route dev wan proto 242 metric 5"; fi ;;
        "-4 route add default via $lease dev wan proto 242 metric 5")
            [ "$conflict" = no ] && [ -z "$route" ] || return 1
            route=$lease ;;
        "-4 route del default via $route dev wan proto 242 metric 5") route='' ;;
        *) echo "Unexpected ip: $*" >&2; exit 2 ;;
    esac
}
curl() {
    case "$*" in
        *'--interface if!wan '*'--resolve one.one.one.one:443:1.1.1.1 '*) echo "$cloudflare" ;;
        *'--interface if!wan '*'--resolve dns.google:443:8.8.8.8 '*) echo "$google" ;;
        *) return 1 ;;
    esac
}
log() { :; }
expect() { [ "$route" = "$1" ] || { echo "expected '$1', got '$route'" >&2; exit 1; }; }
last_gw=''
reset_counts
step; step; expect ''
cloudflare=503
step; expect "$lease" # second endpoint works
google=302
step; expect "$lease"
cloudflare=200
step; expect "$lease" # isolated failure is forgotten
cloudflare=000
step; step; expect ''
google=200
step; step; expect ''
step; expect "$lease"
lease=192.0.2.2
step; expect ''
step; step; expect "$lease"
lease=''
step; expect '' # preference cannot outlive lease
lease=192.0.2.3
conflict=yes
step; step
if step; then echo 'metric conflict was ignored' >&2; exit 1; fi
expect ''
conflict=no
step; expect "$lease"
clear_route; clear_route; expect ''
echo 'PASS: bound probes, hysteresis, fallback, recovery, lease changes, conflict, cleanup'
