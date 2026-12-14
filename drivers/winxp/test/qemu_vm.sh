#!/bin/bash
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# QEMU test machine for the Windows 2000 / XP display driver (spec 4.1): an overlay on a read-only base image,
# the ISA VGA (DISPI at 1CEh, 2 MB framebuffer at E0000000h - the board's layout), a CD with the driver and the
# test scripts, COM1 -> NAME.com.txt, port E9h -> NAME.e9.txt, monitor socket NAME.sock. Runs in the foreground.
#   qemu_vm.sh WORK BASE.qcow2 NAME CD.iso [extra qemu args]
W=$(readlink -f "$1"); BASE=$(readlink -f "$2"); N="$3"; CD=$(readlink -f "$4"); shift 4
OV="$W/$N.qcow2"
[ -f "$OV" ] || qemu-img create -q -f qcow2 -b "$BASE" -F qcow2 "$OV"
exec qemu-system-i386 -enable-kvm -machine pc,acpi=off -cpu pentium -m 256 \
  -vga none -device isa-vga,vgamem_mb=2 \
  -drive file="$OV",if=ide,index=0,media=disk \
  -drive file="$CD",if=ide,index=2,media=cdrom,readonly=on \
  -nic none -serial file:"$W/$N.com.txt" -debugcon file:"$W/$N.e9.txt" \
  -display none -monitor unix:"$W/$N.sock",server,nowait -rtc base=localtime "$@"
