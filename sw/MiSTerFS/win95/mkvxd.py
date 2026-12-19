#!/usr/bin/env python3
"""Makes a static Windows 95 VxD (LE file) out of a 32-bit ELF file.

usage: mkvxd.py in.elf out.vxd NAME

The ELF file is linked from address 0 with vxd.ld and its relocations kept
(ld -q). NAME_DDB is the symbol of the device description.
"""
import struct
import sys

PAGE = 4096


def read_elf(path, symbol):
    """The memory image, the places that hold an address in it, and the address of symbol"""
    d = open(path, 'rb').read()
    assert d[:6] == b'\x7fELF\x01\x01', 'not a 32-bit little endian ELF file'
    shoff, = struct.unpack_from('<I', d, 32)
    shentsize, shnum = struct.unpack_from('<HH', d, 46)
    sections = [struct.unpack_from('<10I', d, shoff + i * shentsize) for i in range(shnum)]

    image, fixups, address = bytearray(), [], None
    for _, kind, flags, addr, offset, size, link, info, _, entsize in sections:
        if flags & 2 and size:                              # in memory
            assert kind in (1, 8) and not image and not addr, 'one section from address 0 expected'
            image += d[offset:offset + size] if kind == 1 else bytes(size)
        elif kind == 2:                                     # symbols
            names = sections[link][4]
            for o in range(offset, offset + size, entsize):
                name, value = struct.unpack_from('<II', d, o)
                if d[names + name:].startswith(symbol.encode() + b'\0'):
                    address = value
        elif kind == 9 and sections[info][2] & 2:           # relocations
            for o in range(offset, offset + size, entsize):
                place, what = struct.unpack_from('<II', d, o)
                assert what & 0xFF in (1, 2, 4), 'relocation type %d' % (what & 0xFF)
                if what & 0xFF == 1:                        # an absolute address
                    fixups.append(place)
    assert address is not None, symbol + ' not found'
    return image, sorted(fixups), address


def make_vxd(image, fixups, ddb, name):
    npages = (len(image) + PAGE - 1) // PAGE

    # addresses that cross a page belong to both of them
    records = [b''] * npages
    for place in fixups:
        target, = struct.unpack_from('<I', image, place)
        assert target <= len(image), 'address outside of the image at %x' % place
        for page in {place // PAGE, (place + 3) // PAGE}:
            record = struct.pack('<BBhB', 7, 0x10 if target > 0xFFFF else 0, place - page * PAGE, 1)
            records[page] += record + struct.pack('<I' if target > 0xFFFF else '<H', target)

    def string(s, ordinal):
        return bytes([len(s)]) + s.encode() + struct.pack('<H', ordinal)

    le = 0x80
    tables = b''
    where = {}

    def table(key, data):
        nonlocal tables
        where[key] = 0xC4 + len(tables)
        tables += data

    table('objects', struct.pack('<IIIII4s', len(image), 0, 0x2045, 1, npages, b'LCOD'))
    table('pages', b''.join(struct.pack('>HBB', 0, i + 1, 0) for i in range(npages)))
    table('names', string(name, 0) + b'\0')
    table('entries', struct.pack('<BBHBIB', 1, 3, 1, 3, ddb, 0))
    loader_end = len(tables)
    position = 0
    starts = []
    for r in records + [b'']:
        starts.append(position)
        position += len(r)
    table('fixup pages', struct.pack('<%dI' % len(starts), *starts))
    table('fixups', b''.join(records))
    table('imports', b'')

    data_pages = (le + 0xC4 + len(tables) + PAGE - 1) // PAGE * PAGE
    other_names = string(name + ' MiSTerFS long names (Version 1.0)', 0) + string(name + '_DDB', 1) + b'\0'

    header = struct.pack('<2sBBIHHIII', b'LE', 0, 0, 0, 2, 4, 0, 0x28000, npages)
    header += struct.pack('<IIII', 0, 0, 0, 0)                          # no entry point, no stack
    header += struct.pack('<II', PAGE, len(image) - (npages - 1) * PAGE)
    header += struct.pack('<II', 0xC4 + len(tables) - where['fixup pages'], 0)
    header += struct.pack('<II', loader_end, 0)
    header += struct.pack('<II', where['objects'], 1)
    header += struct.pack('<IIII', where['pages'], 0, 0, 0)             # no iterated pages, no resources
    header += struct.pack('<II', where['names'], where['entries'])
    header += struct.pack('<II', 0, 0)                                  # no module directives
    header += struct.pack('<II', where['fixup pages'], where['fixups'])
    header += struct.pack('<III', where['imports'], 0, where['imports'])
    header += struct.pack('<III', 0, data_pages, npages)                # no page checksums; pages to preload
    header += struct.pack('<III', data_pages + len(image), len(other_names), 0)
    header += bytes(0xC2 - len(header)) + struct.pack('<H', 0x0400)     # made for Windows 4.0
    assert len(header) == 0xC4

    text = b'This is a driver for Windows 95.\r\n$'
    stub = struct.pack('<2s29H', b'MZ', le + len(text), 1, 0, 4, 0, 0xFFFF, 0, 0xB8, 0, 0, 0, 0x40, *[0] * 17)
    stub = stub[:60] + struct.pack('<I', le)
    stub += bytes.fromhex('0e1fba0e00b409cd21b8014ccd21') + text
    assert len(stub) <= le
    stub = struct.pack('<2sHH', b'MZ', len(stub) % 512, 1) + stub[6:]
    out = stub.ljust(le, b'\0') + header + tables
    return out.ljust(data_pages, b'\0') + bytes(image) + other_names


if __name__ == '__main__':
    elf, vxd, name = sys.argv[1:]
    image, fixups, ddb = read_elf(elf, name + '_DDB')
    data = make_vxd(image, fixups, ddb, name)
    open(vxd, 'wb').write(data)
    print('%s: %d bytes, %d of code and data, %d addresses' % (vxd, len(data), len(image), len(fixups)))
