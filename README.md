# renardOS

A gaming-oriented Linux distribution built on the PikaOS component set,
recompiled and retargeted for **x86-64-v2** hardware — which means it actually
runs on **Sandy Bridge and Ivy Bridge** machines such as the Core i5-3550.

The desktop is **KDE Plasma 6**.

---

## Why this exists

Upstream PikaOS compiles its components with:

```
DEB_CFLAGS_MAINT_APPEND="-march=x86-64-v3 -O3 -flto -fuse-linker-plugin"
```

(see `pika-build-config/amd64-v3.sh` in the upstream `pkg-pika-wallpapers`
repo). That is fine for a Haswell-or-newer machine and **fatal** for anything
older: the i5-3550 is Ivy Bridge, which has **AVX but no AVX2, FMA or BMI**.
A v3-targeted binary on that CPU dies with `SIGILL` before `main()`.

This project takes the same PikaOS components and runs the *same* build
pipeline against `config/build-config/amd64-v2.sh`, which is a line-for-line
port of upstream's v3 script with every level pinned to v2:

```
-march=x86-64-v2 -mtune=generic -O3 -flto -fuse-linker-plugin -falign-functions=32
```

For Go components (`pikman`) the equivalent knob is `GOAMD64=v2`.

### The result

| Component | Upstream | Here |
|---|---|---|
| userspace baseline | `x86-64-v3` | **`x86-64-v2`** |
| Go components | `GOAMD64=v3` | **`GOAMD64=v2`** |
| lowest CPU | Haswell (2013) | **Nehalem (2008)** |
| bootloader | rEFInd | **GRUB** (BIOS + UEFI) |

---

## Architecture levels detected at install time

The installer runs a CPU-level detector **before it touches any disk**, so a
user on unsupported hardware is told immediately instead of getting a mystery
crash later.

```
$ pika-cpuidetect
level=v2
model=Intel(R) Core(TM) i5-3550 CPU @ 3.30GHz
vendor=GenuineIntel
v2_ok=1
v3_ok=0
missing_v3=avx2 bmi1 bmi2 fma movbe
verdict=x86-64-v2: this image is a perfect fit. x86-64-v3 packages would SIGILL.
```

| Level | CPU generation | renardOS | v3 build |
|---|---|---|---|
| `v1` | pre-2008 | may not run | no |
| `v2` | Nehalem (2008) → Ivy Bridge (2012) | **runs** | no |
| `v3` | Haswell (2013)+ | runs | runs |

It reads `/proc/cpuinfo` flags rather than requiring the `cpuid` userspace
tool, so it works on a live session with nothing installed. Note that Linux
reports SSE3 under its historical name `pni`, which the detector accounts for.

---

## Bootloader: GRUB, not rEFInd

Upstream PikaOS ships rEFInd. This image installs **GRUB** instead:

* **UEFI** → `grub-efi-amd64`, installed to the ESP (`--efi-directory=/boot/efi`)
* **BIOS** → `grub-pc`, installed to the disk MBR (`--target=i386-pc`)

The installer detects which firmware mode it booted under via
`/sys/firmware/efi` and picks accordingly. `refind` is explicitly purged if it
ever arrives as a transitive dependency.

The ISO itself is a hybrid image: El Torito BIOS boot via `isolinux`, plus
UEFI boot via a GRUB `BOOTX64.EFI` El Torito image.

---

## Branding

renardOS keeps the PikaOS **packages** — pikman, the themes, the tools — but
does not present PikaOS branding. `iso-v2/config/renardos-port.sh` writes the
identity and removes the PikaOS artwork from the image:

| Item | Value |
|---|---|
| name | `renardOS` (`ID=renardos`, `ID_LIKE=debian`) |
| logo | `branding/renardOS.png`, installed as `renardos-logo` |
| accent colour | red `#c82d2d` (`200,45,45`) |
| colour scheme | `RenardOS.colors`, a Breeze Dark scheme with a red accent |
| look-and-feel | `org.renardos.desktop` |
| wallpaper | Adventure Time day/night pair by default; every image in `wallpapers/` is selectable |
| plymouth | `renardos` theme: logo on a dark red background |
| GRUB | red highlight, in the live menu and on the installed system |
| live user | `renard` / `renard` |

The default wallpaper is a day/night pair from the repo's `wallpapers/` folder:
`adventure-time-daytime.jpg` by day and `adventure-time-sunrise.jpg` at night.
`renardos-port.sh` builds it as one KDE wallpaper package,
`/usr/share/wallpapers/renardOS-adventure-time/`, with the light image in
`contents/images/` and the dark image in `contents/images_dark/`. The layout
sets `DynamicMode` to 1 (`DayNight`), so Plasma switches the image by time of
day. This needs Plasma 6.4 or later.

Every other image in `wallpapers/` is installed twice: as a plain file in
`/usr/share/backgrounds/renardOS/`, and as its own KDE wallpaper package under
`/usr/share/wallpapers/renardOS-<name>/`, so each one is selectable in Desktop
Settings. The day/night XMLs in `wallpapers/dynamic/` are installed with their
paths rewritten.

Debian's `desktop-base` is installed as well, so every Debian theme is in the
chooser too, including the swirl without the wordmark (`FuturePrototype`) and
the with-logo variant. The PikaOS `desktop-base` is not installed, because it
would replace Debian's and take the Debian wallpapers with it.

The PikaOS logo, wallpapers and plymouth theme are deleted from the image. The
packages that shipped them stay installed, and their copyright notices stay in
`/usr/share/doc/renardos/copyright`.

---

## Installer: Calamares, with a CLI fallback

The live session offers **Calamares** — the same graphical installer most
Debian derivatives use — from a desktop icon, the application menu, and a
once-per-boot prompt. It unpacks the live squashfs onto the target disk and
configures it: locale, keyboard, user, hostname, fstab, GRUB, initramfs.

Configuration lives in `iso-v2/config/calamares/` and is installed to
`/etc/calamares/`:

| File | What it decides |
|---|---|
| `settings.conf` | the page sequence and the two custom steps |
| `modules/partition.conf` | GPT, ESP at `/boot/efi`, ext4 default, zram instead of swap |
| `modules/users.conf` | groups, `sudo`, no root password, autologin optional |
| `modules/bootloader.conf` | **GRUB** for UEFI and BIOS, EFI fallback path |
| `modules/packages.conf` | removes `live-boot` from the target |
| `modules/unpackfs.conf` | the live squashfs (path rewritten at launch) |
| `branding/renardos/` | product name, logo, red colours |

Two custom steps run outside the stock modules:

* `pika-cpu-gate` is the **first** exec step, before `partition`. It runs the
  same detector as the live session and aborts the install on a CPU below
  x86-64-v2. The launcher (`pika-installer`) runs the check again before
  Calamares starts, so the user normally sees a dialog, not a failed install.
* `pika-target-config` turns the unpacked live rootfs into an installed
  system: it rewrites apt sources (the live `file:/opt/v2repo` repo is gone),
  drops the live autologin and passwordless sudo, removes the install prompt,
  and resets the initramfs module list.

`config/pika-install` stays as the text-mode installer (`pika-install-cli`).
It does the same job without a GUI and is the fallback when Calamares cannot
start.

---

## Daily-driver defaults

A fresh install is meant to be usable on first boot, not after a day of
fixing things. `iso-v2/config/pika-qol.sh` writes these into the image, so the
installer copies them to the target:

| Area | What you get |
|---|---|
| memory | zram swap (`systemd-zram-generator`, zstd, half of RAM up to 4G) and `earlyoom` |
| audio | PipeWire + WirePlumber, Bluetooth codecs |
| Bluetooth | `bluez` + the Plasma applet |
| printing | CUPS, the KDE print manager, Avahi discovery |
| updates | Discover + PackageKit, firmware updates through `fwupd` |
| hardware | power profiles, `thermald`, KScreen, screen locker, firewall settings |
| files | Dolphin with thumbnails, Ark, Kate, Okular, Gwenview, Spectacle, KCalc |
| browser | Firefox ESR |
| fonts | Noto + colour emoji |
| gaming | `gamemode`, MangoHud, vkBasalt, GOverlay, and the Proton sysctls |
| comfort | `xdg-user-dirs`, KWallet PAM unlock, a 200M journal cap |

The KDE debloat list was also cut back: it used to purge Kate, Okular,
Gwenview, Spectacle, `kio-extras` and `bluedevil`, which left the desktop
without a text editor, a screenshot tool, thumbnails or Bluetooth.

---

## Editions

| ISO | Size | Desktop |
|---|---|---|
| `renardOS-KDE-amd64-<date>-<patch>.iso` | ~4.5G | KDE Plasma 6 + SDDM |

Live user: **`renard`** / **`renard`**

---

## Building

The image is built in CI; `pipeline.yml` runs the whole chain
(builder images -> package fleet -> apt index -> ISO -> Pages).

```bash
gh workflow run pipeline.yml -f recipe=full -f push_images=true
```

To build one ISO locally, after `v2/repo/pool/main` has debs (the CI step
"Upload built debs" or `v2/pkg-build.sh` for each package):

```bash
./iso-v2/make-iso.sh full          # containerised, needs root and ~20G free
./iso-v2/qemu-test.sh              # boot it under OVMF and dump the serial log
```

`v2/pkg-build.sh <org>/<name>` builds a single package. It skips the build
when the upstream commit and our injected build inputs (the v2 ISA flags and the
dependency shims) are unchanged since the last successful build, so iterating on
one package does not rebuild the fleet.

---

## Independence from upstream

* Packages are rebuilt from `git.pika-os.com` with their upstream names intact,
  so they stay trackable against upstream; nothing is forked silently.
* The image itself needs no PikaOS apt repo: `sources.list` is plain Debian sid
  CI enforces both. Third-party repositories are not used.
* `pikman`'s Debian dependencies were reduced to what we actually ship
  (`apt-utils`, `flatpak`, `podman`), dropping the PikaOS-only
  `pika-apx-configs` / `vanilla-apx-gui`.

---

## CI

`.github/workflows/ci.yml` runs fast checks on every push — deliberately no
full ISO build, since the rootfs alone exceeds a runner's ephemeral disk:

* kernel fragment applies and keeps every Ivy Bridge driver
* no `x86-64-v3` / `mavx2` / `mfma` flag anywhere in the v2 build config
* the CPU level detector classifies v1/v2/v3 correctly
* the installer targets GRUB for both UEFI and BIOS and never rEFInd
* every Calamares YAML file parses, the page sequence is complete, and the CPU
  gate is the first exec step
* the Calamares target step removes `live-boot` and rewrites apt sources
* the identity is renardOS, the colours are red, every image in `wallpapers/`
  becomes a KDE wallpaper package, and the PikaOS artwork is removed while the
  packages stay
* no reference to the PikaOS upstream apt repo
* `shellcheck` over the image build, both installers and the v2 tooling

The package fleet, the ISO and the boot smoke test live in `pipeline.yml`,
because they need the builder images and the full disk a runner only has once.

---

## Layout

```
config/
  pika.conf               version, target arch, flavours
  build-config/
    amd64-v2.sh           the v2 port of upstream's amd64-v3.sh
    i386.sh               32-bit (Steam/Proton) build flags
  kernel/pika-v2.fragment kernel tuning
  pika-cpuidetect         x86-64 level detector
  pika-install            text-mode installer (detector gate + GRUB)
  pika-installer          graphical installer launcher (CPU gate + pkexec)
  pika-installer-root     root helper: resolves the squashfs, starts Calamares
  pika-installer-prompt   once-per-boot install prompt
  pika-cpu-gate           Calamares' first exec step
  pika-target-config      live rootfs -> installed system
branding/
  renardOS.png            the distro logo
wallpapers/               the distro wallpaper set (installed as KDE packages)
iso-v2/                   the v2 live ISO build (GRUB2 + Debian live-boot)
  config/calamares/       Calamares settings, modules and renardOS branding
  config/renardos/        red colour scheme, look-and-feel, plymouth theme
  config/renardos-port.sh os-release, logo, wallpaper, PikaOS artwork removal
  config/pika-qol.sh      daily-driver defaults (zram, services, sysctls)
v2/                       x86-64-v2 package fleet, build cache and apt index
.github/workflows/ci.yml  fast checks on every push
.github/workflows/pipeline.yml  images -> packages -> repo -> ISO
```

## License

The vendored upstream components keep their original licenses (mostly MIT).
This build system is MIT.
