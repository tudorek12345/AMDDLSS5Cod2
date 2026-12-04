"""Build the CoD2-specific frame-gap correction for AMDLSS5 2.5.0 x64."""
import hashlib
import os
import struct
import sys
import tempfile
from pathlib import Path

STOCK = '8a2f2ce89ef960ec40713f620a9bfefdda90e6a0c7f0accce9d8d73027171a2a'
CODE_RVA = 0x368D0
TIME_RVA = 0x55770


def build(stock, assembly):
    if hashlib.sha256(stock).hexdigest() != STOCK:
        raise ValueError('This correction requires the original AMDLSS5 2.5.0 x64 helper')
    image = bytearray(stock)
    pe, = struct.unpack_from('<I', image, 0x3C)
    opt_size, = struct.unpack_from('<H', image, pe + 20)
    text = pe + 24 + opt_size
    data = text + 80
    if image[text:text + 5] != b'.text' or image[data:data + 5] != b'.data':
        raise ValueError('Unexpected helper sections')

    text_size, text_rva, raw_size, raw_at = struct.unpack_from('<4I', image, text + 8)
    data_size, data_rva = struct.unpack_from('<II', image, data + 8)
    if CODE_RVA < text_rva + text_size or TIME_RVA < data_rva + data_size:
        raise ValueError('Expected free section padding')
    def image_at(rva):
        return rva - text_rva + raw_at

    hook = 0xE6BD
    if image[image_at(hook - 2):image_at(hook + 14)] != bytes.fromhex(
        '75 15 49 8D 46 01 48 3B D8 75 0C 80 7C 24 7D 00'
    ):
        raise ValueError('Expected epoch, sequence and timeout checks')

    machine, _, _, symbols, num_symbols, opt, _ = struct.unpack_from('<HHIIIHH', assembly)
    if machine != 0x8664 or opt or assembly[20:28] != b'.text$mn':
        raise ValueError('Expected the x64 frame_gap MASM object')
    length, start, reloc = struct.unpack_from('<III', assembly, 20 + 16)
    count, = struct.unpack_from('<H', assembly, 20 + 32)
    code = bytearray(assembly[start:start + length])
    if length > text_rva + raw_size - CODE_RVA or TIME_RVA + 8 >= 0x56000:
        raise ValueError('Helper section is too small')
    string_table = symbols + 18 * num_symbols
    resolved = []
    for i in range(count):
        offset, index, kind = struct.unpack_from('<IIH', assembly, reloc + i * 10)
        sym = symbols + index * 18
        name = assembly[sym:sym + 8]
        if name.startswith(bytes(4)):
            name_at = string_table + struct.unpack_from('<I', name, 4)[0]
            name = assembly[name_at:assembly.index(b'\0', name_at)]
        else:
            name = name.rstrip(b'\0')
        value, section = struct.unpack_from('<Ih', assembly, sym + 8)
        if kind != 4 or bytes(code[offset:offset + 4]) != bytes(4):
            raise ValueError('Unexpected relocation in frame_gap')
        if name == b'last_observation_ms' and section == 0:
            dest = TIME_RVA
        elif name in (b'zero_ms', b'maximum_ms') and section == 1:
            dest = CODE_RVA + value
        else:
            raise ValueError('Unexpected symbol in frame_gap')
        struct.pack_into('<i', code, offset, dest - (CODE_RVA + offset + 4))
        resolved.append(name)
    if sorted(resolved) != sorted([b'last_observation_ms'] * 2 + [b'zero_ms', b'maximum_ms']):
        raise ValueError('Expected the clock and its two bounds')
    image[image_at(CODE_RVA):image_at(CODE_RVA) + length] = code
    struct.pack_into('<I', image, text + 8, CODE_RVA + length - text_rva)
    struct.pack_into('<I', image, data + 8, TIME_RVA + 8 - data_rva)
    # CALL preserves the code section's relative addressing under ASLR. On a
    # discontinuity JNE still reaches the original hard-reset assignment.
    jump = b'\xE8' + struct.pack('<i', CODE_RVA - hook - 5) + bytes.fromhex('75 0E 90 90')
    image[image_at(hook):image_at(hook + 9)] = jump
    return image


if __name__ == '__main__':
    stock, assembly, output = map(Path, sys.argv[1:])
    if output.resolve() in (stock.resolve(), assembly.resolve()):
        raise ValueError('Choose a separate output file')
    result = build(stock.read_bytes(), assembly.read_bytes())
    with tempfile.NamedTemporaryFile(dir=output.parent, delete=False) as file:
        staged = Path(file.name)
    try:
        staged.write_bytes(result)
        os.replace(staged, output)
    finally:
        staged.unlink(missing_ok=True)
    print(hashlib.sha256(result).hexdigest(), output)
