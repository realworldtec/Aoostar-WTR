# Aoostar-WTR

**Field-tested fixes for running large Seagate drives in AOOSTAR WTR MAX, WTR PRO and R7 NAS boxes under TrueNAS SCALE.**

[![lint](https://github.com/RealWorldTec/Aoostar-WTR/actions/workflows/lint.yml/badge.svg)](https://github.com/RealWorldTec/Aoostar-WTR/actions/workflows/lint.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![TrueNAS SCALE 25.10](https://img.shields.io/badge/TrueNAS%20SCALE-25.10-0095d5)
![ShredOS](https://img.shields.io/badge/ShredOS-nwipe-555)

AOOSTAR rates the WTR PRO for drives up to 22 TB, and its support team confirmed why: larger drives need more power to cold-start, and four 28 TB drives exceed the design. With four 28 TB drives it hangs at POST on every cold boot ([what AOOSTAR said](docs/inrush-current.md#what-the-manufacturer-said)). This repository documents how we got those boxes running reliably with 24 TB and 28 TB Seagate Exos drives: tested on real hardware, measured at the wall, and scripted so the result can be repeated.

It covers three things:

| | Problem | Fix | Guide |
|---|---|---|---|
| 1 | **Cold-boot hang:** four large drives start their motors at once and exceed the 120 W adapter | Seagate *low current spin-up* (`ultra`), set once in each drive's firmware with openSeaChest | [Inrush current](docs/inrush-current.md) |
| 2 | **SATA link errors:** link power management (LPM) transitions on a marginal link (UDMA CRC errors, link falling back to 1.5 Gb/s) | `ahci.mobile_lpm_policy=1`, made persistent with two layers; optional boot-time link speed cap for one bay | [TrueNAS SATA LPM](docs/truenas-sata-lpm.md) · [Proxmox, and disks passed through to a TrueNAS VM](docs/proxmox-sata-lpm.md) |
| 3 | **Burning in new drives** (mandatory: 3–4 days for 24–28 TB) under the same link settings as production | A ShredOS USB stick with a known-good `grub.cfg` template and a one-line check script | [ShredOS burn-in](docs/shredos-burn-in.md) |

Plus the [hardware notes](docs/hardware.md) (cooling, BIOS fan curve, bay order) and the [SMART counters](docs/smart-counters.md) worth watching.

## Results

Wall power during a cold boot, measured with a TP-Link HS300 on the stock 120 W adapter:

| Box | Drives | Spin-up setting | Result |
|---|---|---|---|
| WTR PRO | 4 × ST28000NM000C (28 TB) | Seagate default | **hangs at POST** |
| WTR PRO | 4 × ST28000NM000C | `low` | boots, 117 W peak: **3 W from the adapter's rating** |
| WTR PRO | 4 × ST28000NM000C | `ultra` | boots every time; 58 W after the BIOS splash |
| WTR PRO | 2 × ST28000NM001C + 2 × ST24000NM000H | `ultra` | boots every time; **87 W peak**, ~59 W after the splash |

Drive temperatures in a WTR PRO under a sustained ShredOS write, after replacing the stock fan with a Noctua NF-F12 iPPC-3000 and adjusting the BIOS fan curve: **47 °C → 40–41 °C**. Details in [docs/hardware.md](docs/hardware.md).

Burn-in time, from the nwipe certificates (one zero pass plus a full verify, four drives in parallel): **about 74 hours per 28 TB drive and 59 hours per 24 TB**. Plan on 3 to 4 days. One of our first four new 28 TB drives took 96 hours with CRC errors and went back under RMA before it held any data: [why we certify every drive](docs/shredos-burn-in.md#certify-every-drive-before-it-holds-data).

Full data and method: [docs/measurements.md](docs/measurements.md).

## Tested hardware

| Model | Bays | Drives tested | Spin-up (`ultra`) | LPM off (TrueNAS) | ShredOS burn-in |
|---|---|---|---|---|---|
| **WTR PRO** (Ryzen 7 5825U) | 4 | 4 × 28 TB; 2 × 28 TB + 2 × 24 TB | **required** to cold-boot four 28 TB drives; power-cycle tested | ✅ all ports `max_performance` after reboot | ✅ 4 drives |
| **WTR MAX** | 6 | 4 × 28 TB | set on every drive; power-cycle tested | ✅ needed the boot task (hot-plug ports, see below) | — |
| **R7** | 2 | 2 × 24 TB | fleet standard: set on every drive | — | ✅ 2 drives |

**Why `ultra` on every box, even where it boots without it:** the goal is longevity. A lower cold-start peak means less stress on the power adapter, the board's voltage regulation and the drives' own motors, every time the box powers on. The only cost is a few seconds of spin-up. One standard across the fleet also means a drive moved between boxes is already set.

All on TrueNAS SCALE 25.10 (kernel 6.12). Seagate Exos ST28000NM000C, ST28000NM001C and ST24000NM000H. Your results with other drives or models are welcome: open a [hardware report](../../issues/new?template=hardware-report.yml).

## Quick start

### 1. Inrush: set low current spin-up (TrueNAS, as root)

```sh
./scripts/truenas/set-lowcurrent-spinup.sh             # report: matching Seagate drives and their current state
./scripts/truenas/set-lowcurrent-spinup.sh --apply     # set 'ultra' on each (20/22/24/26/28 TB Seagate by default)
# then a FULL power cycle: shut down, unplug ~10 s, power on. A reboot does not apply it.
./scripts/truenas/set-lowcurrent-spinup.sh             # read back: "Low Current Spinup: Ultra Low Enabled"
```

If the box won't complete a cold boot yet, the guide's **stage 1** gets all four drives detected first.

### 2. SATA LPM off (TrueNAS, as root)

```sh
./scripts/truenas/set-sata-lpm.sh                   # report: policy per port, kernel option, boot task
./scripts/truenas/set-sata-lpm.sh --apply --now     # store both layers and switch the running ports
# after the next reboot:
./scripts/truenas/set-sata-lpm.sh                   # expect: OK  all N port(s) with disks are at max_performance
```

### 2b. SATA LPM off and link speed (Proxmox VE, as root, on the host)

```sh
./scripts/truenas/set-sata-lpm.sh --apply --now                  # same script; detects Proxmox and its boot loader
./scripts/truenas/set-sata-lpm.sh --apply --force-speed 3:3.0Gbps  # optional, on top of LPM off: cap ata3 at 3.0 Gb/s from boot
```

The speed cap supplements LPM off; it never replaces it. A user report ([issue #1](https://github.com/realworldtec/Aoostar-WTR/issues/1)) saw the cap alone change nothing while LPM stayed at Proxmox's default; setting `max_performance` cleared the errors with all four links back at 6.0 Gb/s.

Disks passed through to a TrueNAS VM: set this on the **Proxmox host**, which owns the SATA links ([why](docs/proxmox-sata-lpm.md#disks-passed-through-to-a-truenas-vm)).

### 3. ShredOS burn-in stick (from a Mac or Linux workstation)

```sh
./scripts/shredos/patch-shredos-stick.sh --selftest   # prove the script on this machine first
./scripts/shredos/patch-shredos-stick.sh --apply      # copy ShredOS_grub_opt.cfg onto every ShredOS USB stick found
```

On the box, at the ShredOS shell (ALT-F2), with `certify-checks.sh` copied to the stick's `tools/` folder:

```sh
mkdir -p /m && mount $(cat /boot_device.txt)1 /m && sh /m/tools/certify-checks.sh wtr-pro-1
```

## Repository layout

```text
docs/
  inrush-current.md        the staged procedure for the cold-boot hang
  truenas-sata-lpm.md      ahci.mobile_lpm_policy on TrueNAS SCALE, and why one layer isn't enough
  proxmox-sata-lpm.md      the same on Proxmox VE, the link speed cap, and disks passed through to a TrueNAS VM
  shredos-burn-in.md       the grub.cfg template, the stick patcher and the certify checks
  smart-counters.md        which SMART attributes to watch, and how to read Seagate's packed 188
  hardware.md              models, power adapter, bay order, cooling and the BIOS fan curve
  measurements.md          the numbers, how they were taken, and their limits
scripts/
  truenas/set-lowcurrent-spinup.sh   openSeaChest wrapper: report, apply, undo, clean up
  truenas/set-sata-lpm.sh            LPM kernel option + boot task (TrueNAS) or udev rule (Proxmox); --force-speed
  proxmox/pve-tn-passthrough-test.sh TrueNAS VM with one disk passed through, to test the above
  shredos/ShredOS_grub_opt.cfg       the ShredOS grub.cfg template (LPM off, nwipe defaults)
  shredos/patch-shredos-stick.sh     copies the template onto USB sticks and verifies it byte for byte
  shredos/certify-checks.sh          the three burn-in checks, saved to the stick
```

Every script prints its version, defaults to a read-only report, and changes something only with `--apply`.

## Three things worth knowing before you start

1. **The kernel parameter is `ahci.mobile_lpm_policy`, not `ahci.lpm_policy`.** The second one doesn't exist: the kernel ignores it silently, and your ports stay where they were. Despite its name, the `mobile_` parameter applies to every AHCI controller.
2. **On TrueNAS the kernel option alone may not reach every port.** Kernel 6.12 skips LPM setup on ports that advertise hot-plug or eSATA, which is what the WTR MAX's ports do, even though AOOSTAR states they are not hot-plug capable. A POSTINIT boot task covers them. [Why](docs/truenas-sata-lpm.md#two-layers).
3. **Low current spin-up only takes effect after a full power cycle.** A reboot leaves the drive at its old behaviour, so test with the cord pulled.

## Safety

- These are changes to drive firmware settings and kernel parameters. Each one is reversible (`--disable --apply`, `--remove`), and each guide says how.
- Running more or larger drives than the manufacturer rates the box for is your decision. This repository documents what worked on our hardware; it is not a guarantee for yours. Measure your own cold boot.
- `ultra` makes the drives take a few seconds longer to become ready at power-on. AOOSTAR's advice, which we follow: **disable drive spin-down/standby** and let the drives run continuously.
- The ShredOS stick **erases drives**. In nwipe, select only the drives you mean to wipe.

## How we got here

None of this came from a manual. It took about two weeks, from the first POST hang on 2026-11-23 to this release:

- the four-drive boot hang, and the question to AOOSTAR that answered why ([what they said](docs/inrush-current.md#what-the-manufacturer-said));
- fan swaps after drives reached 45–47 °C under burn-in;
- a slow drive with CRC errors, bay-versus-drive testing, and an RMA;
- the discovery that ShredOS defaults SATA links to a power-saving mode;
- `ultra` spin-up proven over repeated cold power cycles;
- finally, the kernel source, to explain why the WTR MAX's ports ignored the LPM setting.

Each burn-in ran for days. Every claim here was tested on our own units before it was written down.

## Credits

- **[Seagate openSeaChest](https://github.com/Seagate/openSeaChest)**: the tools that set low current spin-up.
- **[ShredOS](https://github.com/PartialVolume/shredos.x86_64)** and **[nwipe](https://github.com/martijnvanbrummelen/nwipe)**: the burn-in platform.
- **[TrueNAS SCALE](https://www.truenas.com/truenas-scale/)**: middleware API used for persistent kernel options and boot tasks.
- **The Linux kernel** `drivers/ata`: the LPM behaviour documented here was traced in its source.
- **AOOSTAR** support, for explaining the 22 TB rating and the cold-boot power limit.

## Disclaimer

Not affiliated with or endorsed by AOOSTAR, Seagate, iXsystems or the ShredOS project. Product names are trademarks of their owners. Provided as is, under the [MIT License](LICENSE).
