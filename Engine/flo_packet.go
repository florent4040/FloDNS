package main

// Paquets IPv4/UDP du tunnel : seule l'adresse DNS locale y est routée.

import "encoding/binary"

func floChecksum(sum uint32, data []byte) uint32 {
	for ; len(data) > 1; data = data[2:] {
		sum += uint32(binary.BigEndian.Uint16(data))
	}
	if len(data) == 1 {
		sum += uint32(data[0]) << 8
	}
	return sum
}

func floFold(sum uint32) uint16 {
	for sum>>16 != 0 {
		sum = sum&0xffff + sum>>16
	}
	return ^uint16(sum)
}

// floParse rend la requête DNS et une fonction qui fabrique le paquet de réponse.
func floParse(p []byte) ([]byte, func([]byte) []byte) {
	if len(p) < 28 || p[0]>>4 != 4 || p[9] != 17 {
		return nil, nil
	}
	head := int(p[0]&15) * 4
	if head < 20 || len(p) < head+8 || binary.BigEndian.Uint16(p[6:])&0x3fff != 0 || binary.BigEndian.Uint16(p[head+2:]) != 53 {
		return nil, nil
	}
	size := int(binary.BigEndian.Uint16(p[head+4:]))
	if size < 8 || head+size > len(p) {
		return nil, nil
	}
	query := append([]byte(nil), p[head+8:head+size]...)
	var source, target [4]byte
	copy(source[:], p[12:16])
	copy(target[:], p[16:20])
	port := binary.BigEndian.Uint16(p[head:])
	return query, func(answer []byte) []byte {
		out := make([]byte, 28+len(answer))
		out[0], out[8], out[9] = 0x45, 64, 17
		binary.BigEndian.PutUint16(out[2:], uint16(len(out)))
		copy(out[12:], target[:])
		copy(out[16:], source[:])
		binary.BigEndian.PutUint16(out[10:], floFold(floChecksum(0, out[:20])))
		binary.BigEndian.PutUint16(out[20:], 53)
		binary.BigEndian.PutUint16(out[22:], port)
		binary.BigEndian.PutUint16(out[24:], uint16(8+len(answer)))
		copy(out[28:], answer)
		sum := floFold(floChecksum(floChecksum(17+uint32(8+len(answer)), out[12:20]), out[20:]))
		if sum == 0 {
			sum = 0xffff
		}
		binary.BigEndian.PutUint16(out[26:], sum)
		return out
	}
}

func floHandlePacket(packet []byte, output func([]byte)) {
	query, wrap := floParse(packet)
	if len(query) < MinDNSPacketSize {
		if e := flo.Load(); e != nil && e.full != nil {
			e.full.inject(packet, output)
			return
		}
		if out, target, port := floRefuse(packet); out != nil {
			output(out)
			if e := flo.Load(); e != nil {
				e.refuse(target, port)
			}
		}
		return
	}
	go func() {
		backup := append([]byte(nil), query...)
		answer := floResolve(query)
		if len(answer) == 0 {
			// Échec rapide plutôt que silence : iOS réessaie aussitôt.
			answer = backup
			answer[2] = answer[2]&1 | 0x80
			answer[3] = 0x82
		}
		output(wrap(answer))
	}()
}
