#!/usr/bin/env python3
"""
BLE PHY reference models (Bluetooth Core Spec v5.3, Vol 6 Part B).

VALIDATION STATUS
-----------------
* CRC-24: validated against a REAL captured Nordic UART ADV_IND packet:
  PDU 60 16 A7 AC F3 DD 67 F3 02 01 05 0C 09 4E 6F 72 64 69 63 5F 55 41 52 54
  -> computed CRC value 0xA3B99D == wire bytes 9D B9 A3 (LSB-first byte order).
  Algorithm (matches pypacker crc-24/ble + ubertooth btle_calc_crc):
    state = bitrev24(0x555555) = 0xAAAAAA   (advertising channels)
    for each bit LSB-first: fb = (state ^ bit) & 1; state >>= 1;
                            if fb: state ^= 0xDA6000
    transmitted as 3 bytes, value LSB-first (byte0 = state[7:0]).
* Whitening: LFSR x^7+x^4+1; output = lfsr[6] BEFORE shift; shift toward MSB
  with feedback lfsr[6]^lfsr[2] (0-indexed taps (2,6) — empirically matches the
  ubertooth real-world whitening table for channel 0). Per-channel init from
  the spec (Vol 6 Part B Sec 3.2): init = {1, channel[5:0]} with channel MSB at
  position 1 -> lfsr = (bitrev6(channel) << 1) | 1.

GFSK: h=0.5, BT=0.5, 1 Msym/s, OS=8 Gaussian FIR (span 3 symbols).
"""
import math, os

# ---------------------------------------------------------------------------
# CRC-24 (validated)
# ---------------------------------------------------------------------------
CRC_POLY_REFLECTED = 0xDA6000

def bitrev(v, n):
    r = 0
    for _ in range(n):
        r = (r << 1) | (v & 1)
        v >>= 1
    return r

def crc24_update(data: bytes, init_value: int = 0x555555) -> int:
    """CRC-24 over PDU (LSB-first bit stream). init_value is the spec init
    (0x555555 for advertising); internally bit-reversed for the reflected
    algorithm. Returns the 24-bit value transmitted LSB-first byte-wise."""
    state = bitrev(init_value, 24) & 0xFFFFFF
    for byte in data:
        for i in range(8):
            bit = (byte >> i) & 1
            fb = (state & 1) ^ bit
            state >>= 1
            if fb:
                state ^= CRC_POLY_REFLECTED
    return state & 0xFFFFFF

def crc24_bytes(data, init_value=0x555555):
    """Return the 3 CRC bytes in transmission order (LSB-first)."""
    v = crc24_update(data, init_value)
    return bytes([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF])

# ---------------------------------------------------------------------------
# Whitening (spec init formula; (2,6) taps empirically validated)
# ---------------------------------------------------------------------------
def whiten_init(channel: int) -> int:
    """LFSR init for a given LE channel index (0..39)."""
    return (bitrev(channel, 6) << 1) | 1

def whiten(data: bytes, channel: int) -> bytes:
    """Whiten PDU+CRC bytes, LSB-first bit stream."""
    state = whiten_init(channel)
    out = bytearray()
    for byte in data:
        res = 0
        for i in range(8):
            res |= (((byte >> i) & 1) ^ ((state >> 6) & 1)) << i
            fb = ((state >> 6) ^ (state >> 2)) & 1
            state = ((state << 1) | fb) & 0x7F
        out.append(res)
    return bytes(out)

def dewhiten(data: bytes, channel: int) -> bytes:
    return whiten(data, channel)  # XOR with same stream

# ---------------------------------------------------------------------------
# GFSK (Vol 6 Part B Sec 3.2): h=0.5, BT=0.5
# ---------------------------------------------------------------------------
def gaussian_taps(bt=0.5, span=3, os=8):
    sigma = math.sqrt(math.log(2)) / (2 * math.pi * bt)
    taps = []
    n = span * os
    for i in range(n):
        t = (i - (n - 1) / 2.0) / os
        taps.append(math.exp(-t * t / (2 * sigma * sigma)))
    total = sum(taps)
    # normalize so that the sum over the whole FIR == os (one symbol window == 1)
    return [t / total * os for t in taps]

def gfsk_freqs(bits, bt=0.5, h=0.5, os=8, span=3, init_bits=None):
    """Per-sample frequency offsets (in symbol-rate units) for the bit list.
    bits: list of 0/1. Returns os*len(bits) samples."""
    taps = gaussian_taps(bt, span, os)
    n = span * os
    if init_bits is None:
        init_bits = [1] * (span - 1)   # preamble 0xAA => leading 1s
    padded = init_bits + list(bits)
    freqs = []
    L = len(padded)
    for k in range(os * len(bits)):
        acc = 0.0
        for j in range(n):
            sym = (k - j) // os
            if 0 <= sym < L:
                acc += taps[j] * (1.0 if padded[sym] else -1.0)
        freqs.append(acc)
    return freqs

# ---------------------------------------------------------------------------
# Packet assembly (LE 1M)
# ---------------------------------------------------------------------------
ADV_AA = 0x8E89BED6
ADV_CHANNELS = (37, 38, 39)

def build_adv_packet(pdu: bytes, channel: int, aa: int = ADV_AA):
    """Assemble full on-air packet bytes: preamble + AA + whitened PDU + CRC.
    Returns (preamble_byte, aa_bytes, whitened_pdu, whitened_crc)."""
    # preamble: 0xAA if AA LSB == 0 else 0x55
    preamble = 0xAA if (aa & 1) == 0 else 0x55
    aa_bytes = aa.to_bytes(4, 'little')
    crc = crc24_bytes(pdu)          # 3 bytes, transmission order
    whitened_pdu = whiten(pdu, channel)
    whitened_crc = whiten(crc, channel)
    return preamble, aa_bytes, whitened_pdu, whitened_crc

# ---------------------------------------------------------------------------
# Golden vector generation
# ---------------------------------------------------------------------------
def emit_vectors():
    lines = []
    lines.append("// AUTO-GENERATED golden vectors (scripts/ble_ref.py) — do not edit")
    lines.append("// Verilog-2001 compatible (iverilog): reg arrays via initial blocks.")
    # CRC cases
    cases = [
        (b"", 0x555555),
        (bytes([0x00]), 0x555555),
        (bytes([0x0E, 0x00]), 0x555555),
        (bytes([0x60, 0x16, 0xA7, 0xAC, 0xF3, 0xDD, 0x67, 0xF3, 0x02, 0x01,
                0x05, 0x0C, 0x09, 0x4E, 0x6F, 0x72, 0x64, 0x69, 0x63, 0x5F,
                0x55, 0x41, 0x52, 0x54]), 0x555555),   # real packet
        (bytes(range(16)), 0x555555),
    ]
    lines.append("localparam CRC_NCASES = %d;" % len(cases))
    lines.append("reg [23:0] CRC_GOLDEN [0:CRC_NCASES-1];")
    lines.append("initial begin")
    for i, (data, init) in enumerate(cases):
        c = crc24_update(data, init)
        hexstr = "".join(f"{b:02X}" for b in data)
        lines.append(f"    CRC_GOLDEN[{i}] = 24'h{c:06X}; // case {i}: PDU={hexstr or '<empty>'}")
    lines.append("end")

    # Whitening cases (channels 0, 12, 37, 38, 39)
    chans = [0, 12, 37, 38, 39]
    wdata = [
        b"",
        bytes([0x00]),
        bytes([0xAA, 0x00]),
        bytes([0x2E, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]),
        bytes(range(16)),
    ]
    lines.append("localparam WHITEN_NCHAN = %d;" % len(chans))
    lines.append("localparam WHITEN_NCASE = %d;" % len(wdata))
    lines.append("reg [6:0] WHITEN_CHANNELS [0:WHITEN_NCHAN-1];")
    lines.append("reg [7:0] WHITEN_GOLDEN [0:WHITEN_NCHAN-1][0:WHITEN_NCASE-1][0:15];")
    lines.append("initial begin")
    for ci, ch in enumerate(chans):
        lines.append(f"    WHITEN_CHANNELS[{ci}] = 7'd{ch};")
        for si, data in enumerate(wdata):
            w = whiten(data, ch)
            for j in range(16):
                v = w[j] if j < len(w) else 0
                lines.append(f"    WHITEN_GOLDEN[{ci}][{si}][{j}] = 8'h{v:02X};")
    lines.append("end")

    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tb", "ble_golden.vh")
    with open(out, "w") as f:
        f.write("\n".join(lines) + "\n")
    print(f"[VECTORS] wrote {out}")

    # self-check against the real packet
    pdu = bytes.fromhex("60 16 A7 AC F3 DD 67 F3 02 01 05 0C 09 4E 6F 72 64 69 63 5F 55 41 52 54")
    crc = crc24_update(pdu)
    wire = bytes([crc & 0xFF, (crc >> 8) & 0xFF, (crc >> 16) & 0xFF])
    print(f"[CHECK] real-packet CRC value {crc:06X}, wire bytes {wire.hex(' ')} (expect 9d b9 a3)")

if __name__ == "__main__":
    emit_vectors()
