# OpenWrt CLAT failover

Prefer native IPv4 when it actually works. Fall back to an existing [464XLAT](https://www.rfc-editor.org/rfc/rfc6877) interface when a cellular modem still hands out a DHCP lease but can't reach the IPv4 Internet.

This is an OpenWrt `procd` service, **not a CLAT installer**. It doesn't change your IPv6, DNS, firewall or persistent network settings. Tested on OpenWrt 25.12.6 with a Jio 5G uplink.

## Routing model

The router needs a working IPv6 uplink, provider NAT64 and a working CLAT interface. Check both paths before installing. Example main IPv4 table (lower metric wins):

| Metric | Route | Owner |
| ---: | --- | --- |
| 5 | Native gateway, only when healthy | This service (protocol 242) |
| 10 | `default dev 464-clat` | Your CLAT configuration |
| 3000 | `default via <gateway> dev wan` | DHCP / netifd |

OpenWrt's additional CLAT default at metric 2048 is fine. **With the service off, CLAT must already win over native WAN.** Keep the DHCP default installed at a higher metric so probes can reach it. Reserve metric 5 and protocol 242 for this service. A separate lower-metric route or a policy-routing rule can override these choices.

```sh
ip -4 route show default
ip -4 route get 1.1.1.1 oif wan
curl -4 --interface 'if!wan' --max-time 5 https://one.one.one.one/cdn-cgi/trace
curl -4 --interface 'if!464-clat' --max-time 5 https://one.one.one.one/cdn-cgi/trace
```

Use actual Linux device names, not logical interface names. The native link must have one IPv4 gateway (`default via ... dev ...`); gatewayless PPP, multi-WAN managers and custom policy routing are outside this project's scope. If you need to rearrange route metrics, back up `/etc/config/network` and use local access. Changing the default route remotely can disconnect you.

## Install

Requires BusyBox `ash`, `awk`, `logger`, `ip` with route filters (e.g. `ip-full`), `curl` 8.9+ with HTTPS, a trusted CA bundle and a correct clock. On OpenWrt 25.12 use `apk add curl ca-bundle ip-full` if needed. Review the two small scripts first. From a checkout on your computer:

```sh
ROUTER=root@openwrt.lan
ssh "$ROUTER" 'cat > /tmp/clat-failover' < files/clat-failover
ssh "$ROUTER" 'cat > /tmp/clat-failover.init' < files/clat-failover.init
```

On the router, for a fresh installation:

```sh
mkdir -p /usr/libexec
cp /tmp/clat-failover /usr/libexec/clat-failover
cp /tmp/clat-failover.init /etc/init.d/clat-failover
chmod 755 /usr/libexec/clat-failover /etc/init.d/clat-failover
# Optional: only if the native device isn't wan, e.g. eth1:
# touch /etc/config/clat_failover
# uci set clat_failover.main=service
# uci set clat_failover.main.device='eth1'
# uci commit clat_failover
/etc/init.d/clat-failover start
```

Wait for three successful rounds, check the routes and verify browsing from a LAN client. Then enable at boot:

```sh
/usr/libexec/clat-failover check wan  # substitute your native device
ip -4 route show default
logread -e clat-failover
/etc/init.d/clat-failover enable
```

## How it works

Every round tries HTTPS on the native device only, with certificate verification, no proxy, fixed IPv4 destinations and a four-second timeout per endpoint. Cloudflare (`one.one.one.one`, 1.1.1.1) is tried first; Google (`dns.google`, 8.8.8.8, querying `example.com`) is tried only if needed. These providers can see your public IP. No LAN traffic or device identifiers are sent by the monitor.

- Three consecutive rounds with at least one HTTP 200 add a temporary native default. Two consecutive rounds where both probes fail remove it. The service sleeps 20 seconds **between** rounds. Expect about 40–60 seconds for recovery and up to about a minute for fallback, not instant switching.
- A missing or changed gateway clears the old preference on the next check. No flash writes per round. Stopping the service removes its route; restarting starts on the baseline routes.
- The service does not test or fix CLAT itself. If both links fail, the baseline routes remain. Blocking both probe providers, expired certificates or clock errors can cause a false failure. Existing TCP sessions may need to reconnect when the public IP changes.

## Remove

```sh
/etc/init.d/clat-failover disable
/etc/init.d/clat-failover stop
rm -f /etc/init.d/clat-failover /usr/libexec/clat-failover
# Remove /etc/config/clat_failover if you created it for this service.
ip -4 route show default
```

## Tests

Run `sh tests/failover.sh` from this checkout. The tests mock routing and HTTPS, require no root access and do not modify your network. Lint with `shellcheck -x files/* tests/*`.

MIT licensed. No affiliation with OpenWrt or any carrier.
