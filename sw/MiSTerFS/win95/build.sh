#!/bin/sh
# Builds MFSLFN.VXD. Needs gcc with 32-bit x86 output (no 32-bit libraries) and Python 3.
set -e
cd "$(dirname "$0")"
gcc -m32 -march=i486 -Os -std=gnu11 -Wall -Wextra -Wno-address-of-packed-member \
	-ffreestanding -fno-pic -fno-pie -fno-stack-protector -fcf-protection=none -fomit-frame-pointer \
	-fno-asynchronous-unwind-tables -fno-strict-aliasing -fno-toplevel-reorder \
	-mno-mmx -mno-sse -msoft-float -mpreferred-stack-boundary=2 -c mfslfn.c -o mfslfn.o
ld -m elf_i386 -q --no-warn-rwx-segments -T vxd.ld mfslfn.o -o mfslfn.elf
python3 mkvxd.py mfslfn.elf MFSLFN.VXD MFSLFN
