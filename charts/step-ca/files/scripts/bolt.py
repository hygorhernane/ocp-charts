"""Reads the file of the embedded database (bbolt): which state it is in, and whether all of it is there."""
import mmap
import struct


def state(f):
    """Number of the last change and page of the first table. f: an open file."""
    best = None
    f.seek(0)
    head = f.read(80)
    if len(head) < 80:
        raise ValueError("the file is too short")
    for at in (0, struct.unpack_from("<I", head, 24)[0]):
        f.seek(at)
        p = f.read(80)
        if len(p) < 80:
            continue
        magic, version, size = struct.unpack_from("<III", p, 16)
        root, _, _, _, change, checksum = struct.unpack_from("<QQQQQQ", p, 32)
        h = 0xCBF29CE484222325      # FNV-1a over all fields before the checksum
        for b in p[16:72]:
            h = ((h ^ b) * 0x100000001B3) & 0xFFFFFFFFFFFFFFFF
        if magic == 0xED0CDAED and version == 2 and h == checksum and (not best or change > best[0]):
            best = (change, root, size)
    if not best:
        raise ValueError("this is not a database of step-ca, or it is damaged")
    return best


def tables(path):
    """Walks through every page. {table: entries}; an error when something is missing."""
    with open(path, "rb") as f:
        _, root, size = state(f)
        m = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)

        def leaves(at):
            flags, count = struct.unpack_from("<HH", m, at + 8)
            for i in range(count):
                e = at + 16 + 16 * i
                if flags & 1:
                    yield from page(struct.unpack_from("<Q", m, e + 8)[0])
                elif flags & 2:
                    kind, pos, k, v = struct.unpack_from("<IIII", m, e)
                    key = m[e + pos:e + pos + k]
                    if len(key) != k or e + pos + k + v > len(m):
                        raise ValueError("an entry is cut off")
                    yield kind, key, e + pos + k
            if not flags & 3:
                raise ValueError(f"page at {at} is not part of the data")

        def page(n):
            if n < 2 or (n + 1) * size > len(m) or struct.unpack_from("<Q", m, n * size)[0] != n:
                raise ValueError(f"page {n} is missing")
            yield from leaves(n * size)

        found = {}
        for kind, name, value in page(root):
            if kind & 1:
                top = struct.unpack_from("<Q", m, value)[0]
                found[name.decode(errors="replace")] = sum(1 for _ in (page(top) if top else leaves(value + 16)))
        m.close()
        return found
