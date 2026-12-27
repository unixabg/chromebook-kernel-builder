# Chromebook Custom Kernel Builder

A layered kernel build system for x86_64, ARM64 (aarch64) and 32-bit ARM
(armhf) Chromebooks running any Debian-based Linux distribution. x86_64
builds are per-device; ARM builds are per device *family* — one kernel
whose FIT image carries all family DTBs, with depthcharge selecting the
right one at boot.

x86_64 builds are designed to work alongside
[WeirdTreeThing/chromebook-linux-audio](https://github.com/WeirdTreeThing/chromebook-linux-audio)
for boards that need UCM/topology files installed after boot.

ARM64 builds target [velvet-os](https://github.com/velvet-os/velvet-os.github.io)
and are managed on-device using
[velvet-tools](https://github.com/velvet-os/velvet-tools).

---

## The Problem This Solves

Stock distro kernels don't always work correctly on Chromebook hardware.
Some platforms benefit from specific kernel compile-time options or config
tweaks that can't easily be fixed after the fact — this project is a
starting point for building kernels that address those gaps on a
per-platform and per-device basis.

A few examples:

**AMD Stoneyridge — e.g., Acer CB315-2H, Lenovo 300e Gen2 AMD:**
Some Stoney boards work better with GPU firmware compiled directly into
the kernel rather than loaded as a module, which can help the audio
subsystem initialize correctly on boot.

**MediaTek MT8183 — e.g., HP Chromebook 11MK G9 EE (esche):**
ARM64 Chromebooks using depthcharge require a FIT image (kernel + device
tree blobs) packed into a signed kpart. There is no initramfs: USB storage
and the btrfs root filesystem are built into the kernel, `rootwait` covers
USB enumeration, and `root=` must use a kernel-resolvable form
(`PARTUUID=`/`PARTLABEL=` — filesystem `LABEL=` needs an initramfs and
will panic).

These configs are not guaranteed to be perfect for every board or use
case — they are a community-maintained starting point. Testing and
contributions are very welcome.

---

## Audio Support

### x86_64

For most x86 platforms, install the kernel then run
[chromebook-linux-audio](https://github.com/WeirdTreeThing/chromebook-linux-audio)
to install UCM configs and topology files:

```bash
git clone https://github.com/WeirdTreeThing/chromebook-linux-audio
cd chromebook-linux-audio && sudo ./setup-audio
```

**Stoney Ridge (6.19+):** Some users have reported full audio including
microphone working on a pristine install with no additional steps required.
Your experience may vary — if audio does not work,
[chromebook-linux-audio](https://github.com/WeirdTreeThing/chromebook-linux-audio)
is the recommended next step.

### ARM64 (MT8183)

chromebook-linux-audio is x86-only and does not support ARM platforms.
Audio support for MT8183 depends on mainline ASoC drivers and is handled
differently per board. This is an area where community contributions and
testing reports are especially welcome.

---

## Config Layer Architecture

Every kernel config is assembled from layers merged in order.
Later layers override earlier ones for any conflicting option.

### x86_64

```
Layer 0 — BASE (always applied)
  configs/base/chromebooks-x86_64.cfg
  Full curated Chromebook config. Contains: CrOS EC, input, MMC, WiFi,
  BT, SOF core, ALSA, common codecs, crypto, filesystems, Virtio, etc.

Layer 1 — PLATFORM (per SoC family)
  configs/platform/<platform>.cfg
  Contains: GPU driver settings, SOF/ACP backend, platform-specific
            codecs, built-in firmware requirements.

Layer 2 — DEVICE (per board codename, optional)
  configs/device/<codename>.cfg
  Contains: only what differs from the platform default
            (e.g., specific codec present/absent on this board)
```

The merge uses the kernel's own `scripts/kconfig/merge_config.sh`.

### ARM64

The ARM64 pipeline replicates hexdump0815's build recipe for each kernel
flavor, then adds local fixes on top. `configs/arm64_flavors.conf` maps each
platform to its hexdump0815 flavor:

| Platform | Flavor | hexdump0815 tree |
|---|---|---|
| `mediatek-mt81xx` | cbm | `ARM64_EXTERNAL_REPO_URL_MEDIATEK` → linux-mainline-mediatek-mt81xx-kernel |
| `mediatek-mt8173` | cbo | `ARM64_EXTERNAL_REPO_URL_MEDIATEK` → linux-mainline-mediatek-mt81xx-kernel |
| `rockchip-gru` | cbg | `ARM64_EXTERNAL_REPO_URL_GENERIC` → linux-mainline-and-mali-generic-stable-kernel |
| `qcom-trogdor` | cbq | `ARM64_EXTERNAL_REPO_URL_GENERIC` → linux-mainline-and-mali-generic-stable-kernel |

The tree, `ARM64_KERNEL_CONFIG_OPTIONS_URL` (kernel-config-options) and
`ARM64_KERNEL_EXTRA_PATCHES_URL` (kernel-extra-patches) are all cloned from
`ARM64_EXTERNAL_REPO_BRANCH` (e.g. `lts-v6.18`), set in
`configs/kernel_versions.conf`.

Patches are applied in readme order: the tree patches, then the
kernel-extra-patches each flavor lists (log-spam fixes and the kernel
version fix), then any local `patches/<patch_dir>/`.

**Test builds of another series from the run form.** Actions → Build ARM64
Chromebook Kernels → Run workflow accepts overrides, so a newer hexdump0815
series can be tried without changing the config files:

| Field | Example | Overrides |
|---|---|---|
| `kernel_version` | `7.3` | `DEFAULT_SERIES_ARM64` |
| `tree_branch` | `v7.3-wip` | `ARM64_EXTERNAL_REPO_BRANCH` for the kernel trees |
| `support_branch` | `main` | branch of kernel-config-options and kernel-extra-patches (defaults to the tree branch) |

If `configs/arm64_flavors-<series>.conf` exists (e.g. `arm64_flavors-7.3.conf`),
it replaces `arm64_flavors.conf` for that series, for recipes that differ
between series. Any run with an override is published as a `test-`
prerelease and never as the latest release.

Layer order (mirrors hexdump0815's readme.<flavor> recipe):

```
Layer 0 — ARM64 DEFCONFIG
  arch/arm64/configs/defconfig
  The fragments below are merged onto this file itself, as in
  hexdump's recipe (not onto an expanded "make defconfig" .config).

Layer 1 — GENERIC CHROMEBOOK ARM64
  kernel-config-options/chromebooks-aarch64.cfg

Layer 2 — PLATFORM SPECIFIC
  kernel-config-options/<KCO_PLATFORM>.cfg from arm64_flavors.conf
  (mediatek.cfg for cbm and cbq, none for cbg)

Layer 3 — DOCKER / CONTAINER SUPPORT
  kernel-config-options/docker-options.cfg

Layer 4 — GENERIC REMOVALS
  kernel-config-options/options-to-remove-generic.cfg

Layer 5 — PLATFORM REMOVALS
  misc.<flavor>/options/options-to-remove-special.cfg

Layer 6 — GENERIC ADDITIONS
  kernel-config-options/additional-options-generic.cfg

Layer 7 — ARM64 ADDITIONS
  kernel-config-options/additional-options-aarch64.cfg

Layer 8 — PLATFORM ADDITIONS
  misc.<flavor>/options/additional-options-special.cfg

  make ARCH=arm64 olddefconfig run after all hexdump layers. The config
  at this point is compared with hexdump's shipped
  config.<flavor>-<series>.* ("Compare config with hexdump0815" step,
  warning only).

Layer 9 — LOCAL PLATFORM CONFIG (our additions, applied LAST)
  configs/platform/<platform>.cfg
  Guarantees critical options for this SoC family regardless of what
  hexdump's stack provides. e.g. configs/platform/mediatek-mt81xx.cfg
  Add a new file here when adding a new ARM64 platform.

Layer 10 — ARM64 COMMON FIXES (our additions, applied LAST)
  configs/base/arm64-common-fixes.cfg
  Fixes for issues found in hexdump's pipeline. These are candidates
  to PR back to hexdump0815's kernel-config-options repo.

Layer 11 — DEVICE (per board codename, optional)
  configs/device/<codename>.cfg
  Only options absent from or wrong in hexdump's full stack.
  Keep this minimal. NOTE: arm64 family builds pass the family name
  here, so per-codename overlays no longer apply to arm64 — family-wide
  options belong in the platform fragment (Layer 9). A device that truly
  needs different options needs its own platform value in
  hardware_map.conf.
```

Fallback: if `ARM64_KERNEL_CONFIG_OPTIONS_URL` is not set, the pipeline
falls back to using `configs/base/<platform>.cfg` (if it contains CONFIG_
lines) or the newest `config.<flavor>-*` from hexdump's tree.

The ARM64 merge is handled by `scripts/merge_kernel_config_arm64.sh`.

### ARMHF (32-bit ARM)

`build_armhf.yml` builds hexdump0815's 32-bit Chromebook flavors, which he
keeps on 6.12. They are cross-compiled on an x86_64 runner
(`arm-linux-gnueabihf-gcc`). `configs/armhf_flavors.conf` holds each
flavor's whole recipe (base config, fragments, tree patches,
kernel-extra-patches and how the kpart is packed), copied from
readme.<flavor>:

| Platform | Flavor | Devices |
|---|---|---|
| `samsung-snow` | cbe | Exynos 5250: snow, spring |
| `samsung-peach` | cbp | Exynos 5420/5800: peach-pit, peach-pi |
| `rockchip-veyron` | cbr | RK3288 veyron boards |
| `nvidia-nyan` | cbt | Tegra K1 nyan boards (big, blaze) |

The generic tree (`ARM64_EXTERNAL_REPO_URL_GENERIC`), kernel-config-options
and kernel-extra-patches are cloned from `ARMHF_EXTERNAL_REPO_BRANCH`
(`lts-v6.12`); the series is `DEFAULT_SERIES_ARMHF` (both in
`configs/kernel_versions.conf`). The run form has the same
`kernel_version`, `tree_branch` and `support_branch` overrides as ARM64.
The config merge is `scripts/merge_kernel_config_armhf.sh`, and each build
compares its config with the one hexdump0815 shipped, as on ARM64.

velvet-os boots these Chromebooks with u-boot and
`/boot/extlinux/extlinux.conf`, not with the kpart, so the release notes
describe installing a kernel as an extra extlinux entry. The kpart stays
in the tarball because hexdump0815's readme builds it too.

None of these kernels are boot-tested by this project yet.

---

## Directory Structure

```
chromebook-kernel-builder/
├── configs/
│   ├── hardware_map.conf            ← Maps codename → platform + kernel version
│   ├── kernel_versions.conf         ← Kernel series + external repo URLs
│   ├── arm64_flavors.conf           ← ARM64: platform → hexdump0815 flavor, tree, patches
│   ├── armhf_flavors.conf           ← ARMHF: platform → hexdump0815 flavor and full recipe
│   ├── base/
│   │   ├── chromebooks-x86_64.cfg       ← Layer 0: full curated x86_64 base config
│   │   ├── arm64-common-fixes.cfg       ← ARM64: fixes for hexdump pipeline (PR candidates)
│   │   └── mediatek-mt81xx.cfg          ← ARM64: placeholder (populate to override hexdump base)
│   ├── cmdline/
│   │   ├── mediatek-mt81xx.cmdline  ← Kernel cmdline for mt81xx family kpart
│   │   ├── mediatek-mt8173.cmdline  ← Kernel cmdline for mt8173 (oak) family kpart
│   │   ├── rockchip-gru.cmdline     ← Kernel cmdline for gru family kpart
│   │   ├── qcom-trogdor.cmdline     ← Kernel cmdline for trogdor family kpart
│   │   ├── velvet-tools-arm64.cmdline ← ARM64: shipped as /boot/cmdline-<kver> for vtbuild
│   │   └── samsung-snow.cmdline, …  ← ARMHF: one per family (snow, peach, veyron, nyan)
│   ├── platform/
│   │   ├── stoney-ridge.cfg             ← AMD Stoneyridge (TREEYA360/GRUNT)
│   │   ├── amd-grunt.cfg                ← AMD GRUNT family
│   │   ├── amd-ryzen-zork.cfg           ← AMD Ryzen (Zork family)
│   │   ├── geminilake.cfg               ← Intel GeminiLake (PHASER360)
│   │   ├── intel-braswell.cfg           ← Intel Braswell (STRAGO)
│   │   ├── intel-cometlake.cfg          ← Intel 10th Gen (HATCH)
│   │   └── mediatek-mt81xx.cfg          ← ARM64: MT81xx critical options (Layer 9)
│   └── device/
│       ├── aleena.cfg               ← Acer CB315-2H (DA7219 codec)
│       ├── treeya.cfg               ← Lenovo 300e Gen2 AMD (RT5682 codec)
│       ├── relm.cfg                 ← CTL NL61 (RT5650 codec)
│       └── setzer.cfg               ← HP Chromebook 11 G5 EE (RT5650 codec)

├── patches/
│   └── stoney-ridge/                ← Platform patches if needed
├── scripts/
│   ├── build_kernel.sh              ← Main build orchestrator (x86_64)
│   ├── merge_kernel_config.sh       ← Config layer merger + verification
│   ├── merge_kernel_config_arm64.sh ← ARM64 config merger
│   ├── merge_kernel_config_armhf.sh ← ARMHF config merger
│   ├── install_apt_pin.sh           ← APT pinning to protect custom kernel
│   └── add_device.sh                ← Helper: register a new board
└── output/                          ← Built artifacts land here
```

---

## Quick Start (x86_64)

### Install build dependencies

```bash
sudo apt-get install build-essential bc bison flex libssl-dev libelf-dev \
     libncurses-dev dwarves pahole debhelper rsync ccache zstd
```

### Build for the current machine (auto-detect):

```bash
sudo ./scripts/build_kernel.sh
```

### Build for a specific codename:

```bash
sudo ./scripts/build_kernel.sh --codename aleena
```

### Start from your running kernel config:

```bash
sudo ./scripts/build_kernel.sh --codename aleena --base-config running
```

### Dry run (no build):

```bash
./scripts/build_kernel.sh --codename treeya --dry-run
```

### Build and install in one step:

```bash
sudo ./scripts/build_kernel.sh --codename aleena --install
```

---

## GitHub Actions

This repo includes workflows that build kernels automatically on push
or on a weekly schedule, publishing artifacts to the
[Releases](../../releases) page.

### Commit message triggers

Push builds are controlled by tags in the commit message. No tag means
no build — this prevents every commit from triggering a full kernel build.

| Commit message | Effect |
|---|---|
| `[build:all]` | Build all platforms, default kernel version |
| `[build:stoney-ridge]` | Build one platform, default kernel version |
| `[build:esche]` | Build the family containing that device (arm64) |
| `[build:arm64]` / `[build:armhf]` | Build every family of that architecture |
| `[build:all][kernel:6.12]` | Build all, resolve latest 6.12.x |
| `[build:esche][kernel:6.12.80]` | Build one family, exact kernel version |
| `[build:stoney-ridge][kernel:6.19.6]` | Build one platform, exact version |

The `[kernel:x.y]` tag resolves the latest point release in that series.
The `[kernel:x.y.z]` tag uses that exact version directly.
Omitting `[kernel:]` uses the default series from `configs/kernel_versions.conf`.
A `[kernel:]` tag applies to every workflow the push starts, so combine it
with a platform or architecture tag rather than `[build:all]` when the
architectures are on different series (armhf stays on 6.12).

### Manual trigger (workflow_dispatch)

1. Go to **Actions** → select the relevant workflow
2. Click **Run workflow**
3. Optionally specify a kernel series, platform, or codename filter
4. Download artifacts from the completed run, or wait for the release to publish

### Weekly schedule

Builds run automatically every Sunday — x86_64 at 02:00 UTC, ARM64 at
04:00 UTC — and publish a pre-release to the
[Releases](../../releases) page. No commit needed.

### Workflows

- **build.yml** — x86_64 Chromebooks, produces `.deb` packages
- **build_arm64.yml** — ARM64 Chromebooks, one build per device family
  (mt81xx, mt8173, gru, trogdor), each producing a signed kpart tarball for velvet-os
- **cleanup_runs.yml** — weekly, deletes completed workflow runs older than
  30 days (their artifacts have already expired). Run it by hand with
  `dry_run` to see what it would delete. Releases are pruned separately by
  the build workflows, which keep the newest 6 per architecture.

---

## ARM64 device families (velvet-os)

ARM64 builds target [velvet-os](https://github.com/velvet-os/velvet-os.github.io)
images. The GitHub Actions workflow produces one `.tar.gz` per device
family containing the signed kpart, Image, all family DTBs, and kernel
modules. The FIT image inside the kpart carries every DTB the family's
`DTB_PREFIX` globs match, and depthcharge selects the correct one by
compatible string — so one tarball boots every family member.

On-device kernel management is handled by
[velvet-tools](https://github.com/velvet-os/velvet-tools), which
automates test-booting and permanently flashing new kernels via the
two depthcharge kernel partitions.

### Supported devices

| Family | Codename | Device | SoC | DTBs |
|---|---|---|---|---|
| mt81xx | esche | HP Chromebook 11MK G9 EE | MT8183 | mt8183-kukui-* |
| mt81xx | corsola | corsola boards (untested) | MT8186 | mt8186-corsola-* |
| mt81xx | asurada | hayato, spherion (untested) | MT8192 | mt8192-asurada-* |
| mt81xx | cherry | dojo, tomato (untested) | MT8195 | mt8195-cherry-* |
| mt8173 | oak | elm (Acer Chromebook R13) and hana boards (untested) | MT8173 | mt8173-elm, mt8173-elm-* |
| gru | kevin | Samsung Chromebook Plus (untested) | RK3399 | rk3399-gru-* |
| gru | bob | Asus Chromebook Flip C101PA (untested) | RK3399 | rk3399-gru-* |
| gru | scarlet | RK3399 scarlet tablets (untested) | RK3399 | rk3399-gru-* |
| trogdor | trogdor | trogdor boards: lazor, pompom, coachz, ... (untested) | SC7180 | sc7180-trogdor-* |

Because DTBs are collected by glob, the family tarball implicitly covers
every board those globs match — all kukui variants (Acer 311, Lenovo
Duet, Lenovo 10e, ...), elm and hana, corsola, asurada, cherry, and the
gru boards — not just
the codenames listed. A device only needs its own `hardware_map.conf`
row to be targetable by `[build:<codename>]` filters or to add a new
DTB glob to its family; boards sharing an existing glob boot the
existing tarball as-is. Testing reports welcome — see
[Contributing](#contributing).

### Installing a new kernel on velvet-os

**Prerequisites:** velvet-tools must be installed on the target system.
See [velvet-tools](https://github.com/velvet-os/velvet-tools) for
installation instructions.

**Tarball naming convention:**
```
linux-<kver>-<date>-r<N>.tar.gz

Example:
linux-6.18.71-stb-cbm-velvet-mt81xx-20261227-r180.tar.gz
```

`<kver>` is the kernel release string (`uname -r`). It is the version,
hexdump0815's suffix for the flavor it was built from (`CONFIG_LOCALVERSION`
in his config, e.g. `-stb-cbm`), and the family:
```
<x.y.z><hexdump0815 suffix>-velvet-<family>

Examples:
6.18.71-stb-cbm-velvet-mt81xx    (arm64)
6.12.121-stb-cbr-velvet-veyron   (armhf)
```
The suffix comes from his config as it is, so if he changes or drops it,
the kernel names follow.

**1. Download the tarball** from the [Releases](../../releases) page and
extract it to the root of your velvet-os install:

```bash
sudo tar xzf linux-6.18.71-stb-cbm-velvet-mt81xx-<date>-r<N>.tar.gz -C / --no-same-owner
```

This places the kernel Image, DTBs, modules, kpart, and
`/boot/cmdline-<kver>` (the kernel parameters for `vtbuild`) under `/boot`
and `/lib/modules`.

**2. Check what was installed:**

```bash
sudo vtlist
```

Look for the newly extracted kernel — it will appear as:
`6.18.71-stb-cbm-velvet-mt81xx`

**3. Build and flash the kpart:**

```bash
sudo vtbuild 6.18.71-stb-cbm-velvet-mt81xx
```

`vtbuild` rebuilds the signed kpart incorporating the correct cmdline (the
root it detects, `/boot/cmdline-<kver>`, `/boot/cmdline-custom` if there is
one, and `KERNEL_HASH`) and test-flashes it to the secondary kernel
partition. If `init_gen_hook=y` is set in
`/etc/velvettools/config` (the default), this step runs automatically
after the tar extraction — you can skip it if so.

**4. Reboot** — depthcharge boots once from the secondary partition.
On successful boot, `vtcheck` permanently promotes the new kernel to
the primary partition. If the boot fails, depthcharge automatically
falls back to the previous kernel on the next boot.

```bash
sudo reboot
```

### velvet-os partition layout (USB)

| Partition | Label | Role |
|---|---|---|
| sda1 | — | Primary kernel (kpart, depthcharge) |
| sda2 | — | Secondary kernel (test boots) |
| sda3 | bootpart | /boot (ext4) |
| sda4 | rootpart | / (btrfs) |

### Useful velvet-tools commands

```bash
vtlist                    # list available kernel versions
vtbuild <kver>            # rebuild kpart for a kernel version
vttest <kver> /dev/sda    # manually test-flash to secondary partition
vtflash <kver> /dev/sda   # permanently flash to primary partition
vtdisable /dev/sda        # make a partition unbootable
```

For full documentation see
[velvet-tools](https://github.com/velvet-os/velvet-tools) and the
[velvet-os kernel docs](https://github.com/velvet-os/velvet-os.github.io/tree/main/chromebooks/kernel).

---

## Installing a Pre-built x86_64 Kernel

```bash
# Find your board codename
cat /sys/class/dmi/id/board_name

# Look up your platform in hardware_map.conf, then install
PLATFORM=stoney-ridge
sudo dpkg -i linux-image-*-chromebook-${PLATFORM}*.deb \
             linux-headers-*-chromebook-${PLATFORM}*.deb

# Pin to prevent apt upgrades overwriting this kernel
sudo cp 99-chromebook-kernel-${PLATFORM} /etc/apt/preferences.d/

# Reboot, then set up audio if needed
git clone https://github.com/WeirdTreeThing/chromebook-linux-audio
cd chromebook-linux-audio && sudo ./setup-audio
```

---

## Adding a New Device

If your board isn't in `hardware_map.conf`:

```bash
# Auto-detect current hardware and register it
sudo ./scripts/add_device.sh

# Or specify manually
sudo ./scripts/add_device.sh --codename mynewboard --platform intel-alderlake
```

Then edit `configs/device/mynewboard.cfg` to add any board-specific
overrides (codec drivers, disabled options, etc.) and rebuild.

---

## APT Pinning

After a successful build, `install_apt_pin.sh` writes a pin file which:

- Pins your custom kernel at priority **1001** (protected from all upgrades)
- Blocks kernel meta-packages at priority **-1** (never auto-install)
- Runs `apt-mark hold` as a second layer of protection

Check the pin is working:
```bash
apt-cache policy linux-image-$(uname -r)
# Should show: *** <version> 1001
```

Remove pinning to replace the kernel:
```bash
sudo rm /etc/apt/preferences.d/99-chromebook-kernel-<platform>
sudo apt-mark unhold linux-image-<version> linux-headers-<version>
```

---

## Contributing

Contributions are welcome — the configs in this repo are a starting point,
not a finished product, and real-world testing on real hardware is the only
way to improve them.

---

### Adding a new x86_64 device

**Files to edit or create:**

| File | Required | What to do |
|---|---|---|
| `configs/hardware_map.conf` | ✅ | Add one line for your board |
| `configs/device/<codename>.cfg` | ✅ | Create with any board-specific overrides (can be empty) |
| `patches/<platform>/` | only if needed | Drop a `.patch` file here if your board needs a kernel patch |

**`hardware_map.conf` format:**
```
CODENAME|PLATFORM|KERNEL_SERIES|PATCH_DIR|ARCH|DTB_PREFIX|NOTES
```

Example:
```
myboard|intel-cometlake|default|none|x86_64|none|Acme Chromebook XYZ
```

- `CODENAME` — ChromeOS board codename (check `cat /sys/class/dmi/id/board_name`)
- `PLATFORM` — must match an existing `configs/platform/<platform>.cfg`
- `KERNEL_SERIES` — use `default` unless your board needs a specific series (e.g. `6.12`)
- `PATCH_DIR` — subdirectory under `patches/` to apply, or `none`
- `ARCH` — `x86_64` for Intel/AMD boards
- `DTB_PREFIX` — `none` for x86_64 boards
- `NOTES` — human-readable device name

**`configs/device/<codename>.cfg`:**
Only include options that differ from the platform default. If the platform
config works as-is, the file can be empty. Do not copy the entire platform
config — keep it minimal.

---

### Adding a new ARM64 device

ARM64 kernels are built per family by GitHub Actions (`build_arm64.yml`)
from hexdump0815's trees, cloned at build time — do not copy or maintain
any of those files here. `scripts/build_kernel_arm64.sh` builds locally
from a kernel tree you have already prepared.

**Our own layers** are applied after all of hexdump's, so keep them minimal
— if hexdump already provides an option correctly, don't repeat it:

- `configs/base/arm64-common-fixes.cfg` — fixes for all ARM64 builds that
  should eventually be PRed back to hexdump0815
- `configs/platform/<platform>.cfg` — options one family needs regardless
  of hexdump's stack (optional, e.g. `configs/platform/mediatek-mt81xx.cfg`)
- `configs/device/<family>.cfg` — the workflow passes the family name
  (e.g. `mt81xx`), so this applies to the whole family, not one board

**A board in an existing family** — add one line to `configs/hardware_map.conf`:
```
myboard|mediatek-mt81xx|default|none|arm64|mt8183-kukui|Acme Chromebook ARM
```

`ARCH` must be `arm64`. `DTB_PREFIX` selects `<prefix>.dtb` and
`<prefix>-*.dtb` from the kernel's device trees (e.g. `mt8173-elm` gives
`mt8173-elm.dtb`, `mt8173-elm-hana.dtb`, ...). If the family already has
that prefix, the row only makes the board targetable by `[build:<codename>]`;
a new prefix adds its DTBs to the family kernel. The fourth field names a
`patches/<patch_dir>/` for local patches, or `none`.

**A new family** — in addition to its `hardware_map.conf` rows:

| File | What to do |
|---|---|
| `configs/arm64_flavors.conf` | Map the platform to its hexdump0815 flavor, tree, kernel-config-options fragment, tree patches and kernel-extra-patches, copied from `readme.<flavor>` on the lts branch |
| `configs/kernel_versions.conf` | Add `ARM64_EXTERNAL_REPO_URL_<REPO_KEY>` if the flavor lives in a tree not listed yet |
| `configs/cmdline/<platform>.cmdline` | Required — the build fails without it. hexdump's is in `misc.<flavor>/misc/cmdline` |

Patches from hexdump's tree are applied automatically. After a build,
check the "Compare config with hexdump0815" step: differences there mean
the result does not match hexdump's own kernel.

---

### What to include in a Pull Request

Whether x86_64 or ARM64, a good PR includes:

- **The config files** — `hardware_map.conf` entry + `configs/device/<codename>.cfg`
- **Board codename and full device name**
- **Kernel version tested** (from `uname -r`)
- **What works** — boot, WiFi, display, keyboard/touchpad, audio, suspend, camera
- **What doesn't work or is untested**
- **For ARM64** — which DTB was used, whether velvet-tools handled the kpart
  correctly, and whether any cmdline changes were needed

Keep the PR focused on one device. If you find a fix that helps the whole
platform (not just your board), note that in the PR description and we can
apply it to the platform config instead.

---

### Not ready to open a PR? Open an Issue instead

If you've tested a kernel on your device but aren't sure the config is
ready to merge, open an **Issue** using the *Device Support* template.
Partial reports — even just "it boots and WiFi works" — are useful for
tracking community coverage across devices.

---

### General guidelines

- Keep device configs minimal — if an option fixes something that affects
  the whole SoC family, it belongs in the platform config, not the device config
- If a config option fixes a regression, note the kernel version where it
  was introduced
- Tested-on reports in PRs and Issues are just as valuable as code changes

---

## Supported Platforms

### x86_64

| Platform config | Chromebook family | Devices | Audio notes |
|---|---|---|---|
| `stoney-ridge.cfg` | TREEYA360 | Lenovo 300e Gen2 AMD | Audio works out of box on 6.19+ |
| `amd-grunt.cfg` | GRUNT | Aleena, Barla, Careena, etc. | chromebook-linux-audio recommended |
| `amd-ryzen-zork.cfg` | ZORK | Morphius, Dalboz, Vilboz, etc. | chromebook-linux-audio recommended |
| `geminilake.cfg` | PHASER360 | Lenovo 500e Gen2, C340, etc. | chromebook-linux-audio recommended |
| `intel-braswell.cfg` | STRAGO | Gnawty, Relm, Setzer, etc. | chromebook-linux-audio recommended |
| `intel-cometlake.cfg` | HATCH | Kohaku, Helios, etc. | chromebook-linux-audio recommended |

### ARM64

| Codename | Device | SoC | Base config | Notes |
|---|---|---|---|---|
| `esche` | HP Chromebook 11MK G9 EE | MT8183 | hexdump0815 config.cbm | velvet-os + velvet-tools required |

---

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).

## Credits

- [hexdump0815/kernel-config-options](https://github.com/hexdump0815/kernel-config-options) — base config approach
- [WeirdTreeThing/chromebook-linux-audio](https://github.com/WeirdTreeThing/chromebook-linux-audio) — x86 UCM/audio setup (BSD-3-Clause)
- [velvet-os/velvet-os.github.io](https://github.com/velvet-os/velvet-os.github.io) — target OS for ARM64 builds (GPL-3.0)
- [velvet-os/velvet-tools](https://github.com/velvet-os/velvet-tools) — on-device kernel management (MIT)
