# Arcana Linux

Arcana Linux is a Linux desktop distribution for older 64-bit PCs. It is built on
Debian sid and on the PikaOS packages, rebuilt for the **x86-64-v2**
instruction set.

It runs on Intel Sandy Bridge and Ivy Bridge, and on AMD Bulldozer and later.
It does not run on 32-bit-only PCs.

The desktop is **KDE Plasma 6**.

## What is different

- **x86-64-v2 target.** PikaOS builds for x86-64-v3, which needs AVX2, FMA and
  BMI. Many older CPUs do not have these, and a v3 program stops with `SIGILL`.
  Arcana Linux rebuilds every PikaOS package for v2.
- **CPU check before install.** The installer stops on a CPU that cannot run
  the system, before it touches a disk.
- **Calamares installer.** A graphical installer that uses GRUB for UEFI and
  for BIOS.
- **Own identity.** Own name, logo, colours and wallpapers. The PikaOS packages
  stay, with their licences.

## Requirements

- 64-bit CPU with x86-64-v2: SSE4.2, POPCNT and AVX.
- 4 GB RAM.
- 20 GB disk.

## Build the ISO

```
./iso-v2/make-iso.sh full
```

The ISO is written to `iso-v2/build/output/`.

## Licence

GPL-3.0. The PikaOS packages keep their own licences. See
`/usr/share/doc/arcana/copyright` on the installed system.
