#!/bin/bash
# Branche FloDNS dans les sources de dnscrypt-proxy, avec la pile réseau gVisor pour le coupe-circuit.
# Usage : patch.sh <dnscrypt-proxy> <gvisor> <btree> <time>
set -euo pipefail
src="$1/dnscrypt-proxy"
cp "$(dirname "$0")"/flo_*.go "$src/"
perl -0pi -e 's/serverInfo = proxy\.serversInfo\.getOne\(\)/serverInfo = floPick(proxy)/g; s/exchangeResponse, err := handleDNSExchange\(/exchangeResponse, err := floExchange(/' "$src/proxy.go"
test "$(grep -c 'floPick(proxy)' "$src/proxy.go")" = 2
test "$(grep -c 'floExchange(proxy' "$src/proxy.go")" = 1
# Batterie : dnscrypt-proxy réveille l'iPhone toutes les 5 et 10 secondes, même sans rien à faire. Sans effet si son code change.
perl -0pi -e 's/(\tgo func\(\) \{\n)(\t\tlastLogTime := time\.Now\(\)\n)/$1\t\tif len(proxy.sources) == 0 {\n\t\t\treturn\n\t\t}\n$2/' "$src/proxy.go"
perl -0pi -e 'my $s = $_; if (s/\tgo pool\.cleanupLoop\(\)\n// && s/(lastUsed: time\.Now\(\),\n\t\}\)\n\tshard\.Unlock\(\)\n)/$1\tfloTidy(p)\n/) {} else { $_ = $s }' "$src/udp_conn_pool.go"
echo "Minuteries endormies : $(grep -c 'len(proxy.sources) == 0' "$src/proxy.go") et $(grep -c 'floTidy(p)' "$src/udp_conn_pool.go")"
v="$1/vendor"
need="atomicbitops bits buffer context cpuid goid gohacks gomaxprocs linewriter log rand refs sleep state sync tcpip waiter"
for p in $need; do mkdir -p "$v/gvisor.dev/gvisor/pkg"; cp -R "$2/pkg/$p" "$v/gvisor.dev/gvisor/pkg/"; done
find "$v/gvisor.dev" -name '*_test.go' -delete
cp "$2/LICENSE" "$v/gvisor.dev/gvisor/"
mkdir -p "$v/github.com/google/btree" "$v/golang.org/x/time/rate"
cp "$3"/{btree.go,btree_generic.go,LICENSE} "$v/github.com/google/btree/"
cp "$4/rate/"{rate,sometimes}.go "$v/golang.org/x/time/rate/"; cp "$4/LICENSE" "$v/golang.org/x/time/"
add() { (cd "$1" && go mod edit -require "$2@v0.0.0"); { echo "# $2 v0.0.0"; echo "## explicit; go 1.23"; shift 2; printf '%s\n' "$@"; } >> "$v/modules.txt"; }
mkdir -p "$v/golang.org/x/exp/constraints"
printf "package constraints\n\ntype Integer interface {\n\t~int | ~int8 | ~int16 | ~int32 | ~int64 | ~uint | ~uint8 | ~uint16 | ~uint32 | ~uint64 | ~uintptr\n}\n" > "$v/golang.org/x/exp/constraints/constraints.go"
add "$1" golang.org/x/exp golang.org/x/exp/constraints
add "$1" gvisor.dev/gvisor $(cd "$v" && find gvisor.dev -name '*.go' -exec dirname {} \; | sort -u)
add "$1" github.com/google/btree github.com/google/btree
add "$1" golang.org/x/time golang.org/x/time/rate
