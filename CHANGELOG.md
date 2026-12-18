# Changelog

All notable changes to this project. Versions follow [Semantic Versioning](https://semver.org/); each script also prints its own version.

## [1.1.1] - 2026-12-17

### Changed
- Docs ([README](README.md), [docs/proxmox-sata-lpm.md](docs/proxmox-sata-lpm.md)): the link speed cap supplements LPM off and never replaces it. From [issue #1](https://github.com/realworldtec/Aoostar-WTR/issues/1): on a 5825U WTR PRO, a 3.0 Gb/s cap alone did not stop the `BadCRC` errors on ata3 (bay 3, second from the top) while LPM stayed at Proxmox's default; `max_performance` on every port did, with all links at 6.0 Gb/s. No script changes.

## [1.1.0] - 2026-12-13

### Added
- **Proxmox VE** ([docs/proxmox-sata-lpm.md](docs/proxmox-sata-lpm.md)): `set-sata-lpm.sh` on Proxmox (systemd-boot or GRUB, udev rule for layer 2), Proxmox's `med_power_with_dipm` default, a boot-time link speed cap, and a tested TrueNAS VM with a disk passed through by disk: the host owns the link and the drive's SMART; a 3.0 Gb/s cap cost a hard drive nothing measurable.
- **`scripts/truenas/set-sata-lpm.sh` 1.2.0**: Proxmox VE / Debian; `--force-speed PORT:SPEED|none` (`libata.force`, other entries kept); the report lists ata port, controller:port, disk, serial, link speed and limit.
- **`scripts/proxmox/pve-tn-passthrough-test.sh`**: builds the TrueNAS VM with one disk passed through (refuses a disk the host or another VM uses; `--destroy` never touches the disk).
- Docs: bay-to-port map for the AMD WTR PRO (bay 3, second from the top = `ata3` = second controller, port 1); drive caddies (use the screws, not only the snaps); why not a bigger power adapter than the supplied 120 W.

## [1.0.1] - 2026-12-04

### Changed
- Docs: where the WTR PRO fan values live in the BIOS (System Monitoring › System Fan); the WTR MAX's SATA ports advertise hot-plug even though AOOSTAR states they are not hot-plug capable.
- Docs: ShredOS burn-in is mandatory, with expected vs actual certification times from the nwipe certificates (about 74 h per 28 TB drive, 59 h per 24 TB; plan on 3 to 4 days) and the drive the burn-in caught.
- README: "How we got here", the two weeks of testing behind this release.

## [1.0.0] - 2026-12-04

First public release.

### Added
- **Inrush current guide** ([docs/inrush-current.md](docs/inrush-current.md)): what AOOSTAR support said about the 22 TB rating and cold-boot power, why `ultra` is the standard on every model (longevity of the power supply, voltage regulation and drives), and the staged procedure (three-then-four detection, `ultra`, full power cycle, verify).
- **`scripts/truenas/set-lowcurrent-spinup.sh` 1.3.0**: report / apply / undo / clean up Seagate low current spin-up with openSeaChest (latest release looked up automatically). Default model match `ST2[02468]000`: 20, 22, 24, 26 and 28 TB Seagate drives.
- **`scripts/truenas/set-sata-lpm.sh` 1.1.0**: `ahci.mobile_lpm_policy` on TrueNAS SCALE as a kernel option plus a POSTINIT boot task, for ports the kernel skips at probe time.
- **ShredOS burn-in**: the `ShredOS_grub_opt.cfg` template, `patch-shredos-stick.sh` 2.0.0 (copies it to USB sticks and verifies byte for byte) and `certify-checks.sh` 2026-12-03.1 (the three checks with baselines, saved to the stick).
- Hardware notes (bay order, BIOS, the WTR PRO and WTR MAX fan swaps with BIOS fan values), SMART counter guide, and the measurements behind every recommendation.
- CI: shellcheck, `bash -n` and a template check on every push.
