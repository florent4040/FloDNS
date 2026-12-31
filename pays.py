# Réduit la base libre ip-location-db (domaine public) à un fichier compact : début de plage et pays.
import csv, ipaddress, struct, sys
codes = ["--"]; index = {"": 0}; out = []
for path, bits, shift in ((sys.argv[1], 32, 0), (sys.argv[2], 64, 64)):
    rows = []; end = -1; last = 0
    def put(start, code):
        if rows and rows[-1][0] == start: rows.pop()
        if (rows[-1][1] if rows else 0) != code: rows.append((start, code))
    for first, stop, land in csv.reader(open(path)):
        a, b = int(ipaddress.ip_address(first)) >> shift, int(ipaddress.ip_address(stop)) >> shift
        if land not in index:
            index[land] = len(codes); codes.append(land)
        if a > end + 1: put(end + 1, 0)
        if a > end or not shift: put(a, index[land])
        end = max(end, b)
    if end + 1 < 1 << bits: put(end + 1, 0)
    out.append(b"".join(struct.pack(">IB" if bits == 32 else ">QB", *r) for r in rows)); print(len(rows), "plages")
assert len(codes) < 256 and all(len(c) == 2 for c in codes)
open(sys.argv[3], "wb").write(b"FLO1" + struct.pack(">III", len(codes), len(out[0]) // 5, len(out[1]) // 9) + "".join(codes).encode() + b"".join(out))
