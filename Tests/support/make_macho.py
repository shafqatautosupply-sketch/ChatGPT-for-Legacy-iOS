#!/usr/bin/env python3
"""Writes tiny armv7 Mach-O files for the disassembler tests into the folder given as argv[1]."""
import struct, sys, os
out = sys.argv[1]

def macho(subtype=9, nsyms=2):
    f = bytearray(0x100)
    # header: magic, cputype ARM, subtype, filetype EXECUTE, ncmds, sizeofcmds, flags
    struct.pack_into('<7I', f, 0, 0xfeedface, 12, subtype, 2, 2, 56 + 24, 0)
    # LC_SEGMENT __TEXT: vmaddr 0x1000, vmsize/filesize 0x100, fileoff 0
    struct.pack_into('<II16s8I', f, 28, 1, 56, b'__TEXT', 0x1000, 0x100, 0, 0x100, 7, 5, 0, 0)
    # LC_SYMTAB: symbols at 0xc0, strings at 0xe0
    struct.pack_into('<6I', f, 84, 2, 24, 0xc0, nsyms, 0xe0, 0x20)
    # ARM code at vm 0x1080 (file 0x80): mov r0,r0 / add r0,r0,#1 / bl 0x1080 / bx lr
    f[0x80:0x90] = bytes.fromhex('0000a0e1' '010080e2' 'fcffffeb' '1eff2fe1')
    # Thumb code at vm 0x10a0 (file 0xa0): push {r4,r5,r7,lr} / add r7,sp,#0 / pop {r4,r5,r7,pc}
    f[0xa0:0xa6] = bytes.fromhex('b0b5' '00af' 'b0bd')
    strings = b'\0_arm_fn\0_thumb_fn\0'
    f[0xe0:0xe0 + len(strings)] = strings
    # nlist: strx, type (N_SECT|N_EXT), sect, desc, value. N_ARM_THUMB_DEF (0x8) marks Thumb.
    struct.pack_into('<IBBhI', f, 0xc0, 1, 0x0f, 1, 0, 0x1080)
    struct.pack_into('<IBBhI', f, 0xcc, 9, 0x0f, 1, 8, 0x10a0)
    return bytes(f)

def fat(slices):
    head = struct.pack('>II', 0xcafebabe, len(slices))
    body = b''
    offset = 0x1000
    blobs = []
    for subtype, data in slices:
        head += struct.pack('>5I', 12, subtype, offset, len(data), 12)
        blobs.append((offset, data))
        offset += 0x1000
    buf = bytearray(offset)
    buf[:len(head)] = head
    for off, data in blobs:
        buf[off:off + len(data)] = data
    return bytes(buf)

def write(name, data):
    with open(os.path.join(out, name), 'wb') as fh:
        fh.write(data)

write('thin.macho', macho())
write('fat.macho', fat([(9, macho(9)), (11, macho(11))]))
write('trunc.macho', macho()[:60])
write('badsym.macho', macho(nsyms=0xffffffff))
write('raw.bin', bytes.fromhex('0000a0e1' '1eff2fe1' 'b0b5' '00af' 'b0bd'))
write('junk.bin', bytes(range(256)) * 4)
