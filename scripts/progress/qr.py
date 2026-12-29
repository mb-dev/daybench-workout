"""A QR code as SVG, for the pairing page. Standard library only.

Byte mode at error correction level M, versions 1 to 10 (up to 213 bytes),
which is far more than a pairing link needs. Follows ISO/IEC 18004.
"""

from __future__ import annotations

# Per version: error-correction codewords per block, number of blocks, total
# codewords, and the alignment pattern centres.
VERSIONS = {
    1: (10, 1, 26, []), 2: (16, 1, 44, [6, 18]), 3: (26, 1, 70, [6, 22]), 4: (18, 2, 100, [6, 26]),
    5: (24, 2, 134, [6, 30]), 6: (16, 4, 172, [6, 34]), 7: (18, 4, 196, [6, 22, 38]),
    8: (22, 4, 242, [6, 24, 42]), 9: (22, 5, 292, [6, 26, 46]), 10: (26, 5, 346, [6, 28, 50]),
}
MASKS = (
    lambda x, y: (x + y) % 2 == 0,
    lambda x, y: y % 2 == 0,
    lambda x, y: x % 3 == 0,
    lambda x, y: (x + y) % 3 == 0,
    lambda x, y: (x // 3 + y // 2) % 2 == 0,
    lambda x, y: x * y % 2 + x * y % 3 == 0,
    lambda x, y: (x * y % 2 + x * y % 3) % 2 == 0,
    lambda x, y: ((x + y) % 2 + x * y % 3) % 2 == 0,
)


def multiply(a: int, b: int) -> int:
    """In GF(256) with the QR polynomial."""
    result = 0
    for bit in range(7, -1, -1):
        result = (result << 1) ^ ((result >> 7) * 0x11D)
        result ^= ((b >> bit) & 1) * a
    return result


def reed_solomon(data: list[int], length: int) -> list[int]:
    divisor = [0] * (length - 1) + [1]
    root = 1
    for _ in range(length):
        for i in range(length):
            divisor[i] = multiply(divisor[i], root)
            if i + 1 < length:
                divisor[i] ^= divisor[i + 1]
        root = multiply(root, 2)
    remainder = [0] * length
    for byte in data:
        factor = byte ^ remainder.pop(0)
        remainder.append(0)
        remainder = [r ^ multiply(d, factor) for r, d in zip(remainder, divisor)]
    return remainder


def codewords(data: bytes) -> tuple[int, list[int]]:
    """The smallest version that holds `data`, and its interleaved codewords."""
    for version, (ecc, blocks, total, _) in VERSIONS.items():
        capacity = total - ecc * blocks
        count_bits = 8 if version < 10 else 16
        if 4 + count_bits + 8 * len(data) <= capacity * 8:
            break
    else:
        raise ValueError("too long for a QR code")
    bits = "0100" + format(len(data), f"0{count_bits}b") + "".join(format(b, "08b") for b in data)
    bits += "0" * min(4, capacity * 8 - len(bits))
    bits += "0" * (-len(bits) % 8)
    words = [int(bits[i:i + 8], 2) for i in range(0, len(bits), 8)]
    words += [(0xEC, 0x11)[i % 2] for i in range(capacity - len(words))]

    short_count = blocks - total % blocks
    short_data = total // blocks - ecc
    split, start = [], 0
    for i in range(blocks):
        size = short_data + (i >= short_count)
        split.append(words[start:start + size])
        start += size
    checks = [reed_solomon(block, ecc) for block in split]
    mixed = [block[i] for i in range(short_data + 1) for block in split if i < len(block)]
    mixed += [check[i] for i in range(ecc) for check in checks]
    return version, mixed


def matrix(data: bytes) -> list[list[bool]]:
    """The symbol as rows of modules, True meaning dark."""
    version, words = codewords(data)
    size = version * 4 + 17
    modules = [[False] * size for _ in range(size)]
    fixed = [[False] * size for _ in range(size)]

    def put(x: int, y: int, dark: bool) -> None:
        modules[y][x] = dark
        fixed[y][x] = True

    for i in range(size):
        put(6, i, i % 2 == 0)
        put(i, 6, i % 2 == 0)
    for cx, cy in ((3, 3), (size - 4, 3), (3, size - 4)):
        for dy in range(-4, 5):
            for dx in range(-4, 5):
                if 0 <= cx + dx < size and 0 <= cy + dy < size:
                    put(cx + dx, cy + dy, max(abs(dx), abs(dy)) not in (2, 4))
    centres = VERSIONS[version][3]
    last = len(centres) - 1
    for i, cx in enumerate(centres):
        for j, cy in enumerate(centres):
            if (i, j) not in ((0, 0), (0, last), (last, 0)):
                for dy in range(-2, 3):
                    for dx in range(-2, 3):
                        put(cx + dx, cy + dy, max(abs(dx), abs(dy)) != 1)

    def put_format(mask: int) -> None:
        remainder = mask  # level M is 00
        for _ in range(10):
            remainder = (remainder << 1) ^ ((remainder >> 9) * 0x537)
        bits = ((mask << 10) | remainder) ^ 0x5412
        bit = lambda i: bool(bits >> i & 1)  # noqa: E731
        for i in range(6):
            put(8, i, bit(i))
        put(8, 7, bit(6))
        put(8, 8, bit(7))
        put(7, 8, bit(8))
        for i in range(9, 15):
            put(14 - i, 8, bit(i))
        for i in range(8):
            put(size - 1 - i, 8, bit(i))
        for i in range(8, 15):
            put(8, size - 15 + i, bit(i))
        put(8, size - 8, True)

    put_format(0)  # reserves the area; written again once the mask is chosen
    if version >= 7:
        remainder = version
        for _ in range(12):
            remainder = (remainder << 1) ^ ((remainder >> 11) * 0x1F25)
        bits = version << 12 | remainder
        for i in range(18):
            dark = bool(bits >> i & 1)
            put(size - 11 + i % 3, i // 3, dark)
            put(i // 3, size - 11 + i % 3, dark)

    index = 0
    for right in range(size - 1, 0, -2):
        right = right - 1 if right <= 6 else right
        upward = (right + 1) & 2 == 0
        for step in range(size):
            y = size - 1 - step if upward else step
            for x in (right, right - 1):
                if not fixed[y][x] and index < len(words) * 8:
                    modules[y][x] = bool(words[index // 8] >> (7 - index % 8) & 1)
                    index += 1

    def apply(mask: int) -> None:
        for y in range(size):
            for x in range(size):
                if not fixed[y][x] and MASKS[mask](x, y):
                    modules[y][x] = not modules[y][x]

    def penalty() -> int:
        score = 0
        for line in [*modules, *zip(*modules)]:
            run = 1
            for before, after in zip(line, line[1:]):
                run = run + 1 if before == after else 1
                score += 3 if run == 5 else 1 if run > 5 else 0
        for y in range(size - 1):
            for x in range(size - 1):
                if modules[y][x] == modules[y][x + 1] == modules[y + 1][x] == modules[y + 1][x + 1]:
                    score += 3
        dark = sum(map(sum, modules))
        return score + 10 * (abs(dark * 20 - size * size * 10) // (size * size))

    scores = []
    for mask in range(8):
        apply(mask)
        put_format(mask)
        scores.append(penalty())
        apply(mask)
    best = scores.index(min(scores))
    apply(best)
    put_format(best)
    return modules


def svg(text: str, margin: int = 4) -> str:
    rows = matrix(text.encode())
    side = len(rows) + 2 * margin
    path = "".join(
        f"M{x + margin} {y + margin}h1v1h-1z" for y, row in enumerate(rows) for x, dark in enumerate(row) if dark
    )
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {side} {side}" shape-rendering="crispEdges" '
        f'role="img" aria-label="Pairing code"><rect width="{side}" height="{side}" fill="#fff"/>'
        f'<path d="{path}" fill="#000"/></svg>'
    )
