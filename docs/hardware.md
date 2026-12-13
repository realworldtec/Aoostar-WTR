# Hardware notes

## Models covered

| Model | CPU | Data bays | Power | Notes |
|---|---|---|---|---|
| **WTR PRO** | AMD Ryzen 7 5825U | 4 × 3.5" SATA | external **120 W** adapter | rated by AOOSTAR for drives **up to 22 TB**; four 28 TB drives need [low current spin-up](inrush-current.md) to cold-boot |
| **WTR MAX** | | 6 × 3.5" SATA | | four 28 TB drives cold-boot without changes; we set `ultra` anyway ([why](inrush-current.md#why-set-it-on-every-box)). Its SATA ports advertise hot-plug, which matters for [LPM](truenas-sata-lpm.md#two-layers) |
| **R7** | | 2 × 3.5" SATA | | runs 24 TB and 28 TB drives without changes; `ultra` set as the fleet standard |

All units run TrueNAS SCALE 25.10 from an M.2 NVMe boot drive (a 256 GB 2230 on the WTR PRO and R7). The CPU column is filled in only where we've confirmed it from the product listing.

## Bay order and device names (WTR PRO)

- **Bay 1 is the bottom bay, bay 4 the top.**
- Linux `sdX` letters follow the SATA ports, not the bays, and can change between boots and operating systems. Always identify a drive by its **serial number** (`smartctl -i`, or Storage › Disks in TrueNAS).
- **Bays to SATA ports (AMD WTR PRO, checked by serial with the unit open, 2026-12-13):**

  | Bay | Position | Linux port | AHCI controller : port |
  |---|---|---|---|
  | 1 | bottom | `ata1` | first controller : 1 |
  | 2 | | `ata2` | first controller : 2 |
  | 3 | second from the top | `ata3` | second controller : 1 |
  | 4 | top | `ata4` | second controller : 2 |

  The PCI bus number of the controllers differs between units and operating systems (`05:00.0/.1` on one,
  `07:00.0/.1` on another); the order does not. `set-sata-lpm.sh` (report mode) lists port, controller, disk
  and serial side by side.

## Drive caddies

The caddies hold a drive with **four plastic snaps**, but the caddy rails also have **screw holes that line up
with the drive's centre mounting holes. Use the screws.**

- **Why:** a 7200 rpm drive produces torque and vibration, and the snaps alone leave some play. Over time that
  vibration can work the drive out of alignment with the backplane connector in the chassis slot. A connector
  that is no longer fully seated looks like a bad cable: UDMA CRC errors and the link falling back to a lower
  speed.
- **Seating:** with the caddy's retention lever still **open**, push the caddy in by pressing on its **centre**
  until the drive is firmly home in the backplane connector, then close the lever. That gives a positive lock
  in the seated position, rather than letting the lever pull a half-seated drive in.

Small points, real consequences.

## BIOS

- **Aggressive SATA Device Sleep:** disabled. It controls DevSleep only; SATA LPM is set by the kernel ([truenas-sata-lpm.md](truenas-sata-lpm.md)).
- **HDD standby / spin-down:** disable it in TrueNAS (Storage › Disks › Edit › HDD Standby: Always On). Drives with low current spin-up take longer to start, and frequent spin-down/spin-up cycles add wear.

## Cooling

Large Exos drives run warm. Seagate's in-service target that we work to is **40 °C or below**; sustained higher temperatures shorten drive life.

### WTR PRO: fan swap + BIOS fan curve

With the stock fan, four 28 TB drives under a sustained ShredOS write reached **45–47 °C**, with the fan at about 1,000 RPM.

We replaced the stock 120 mm fan with a **Noctua NF-F12 iPPC-3000 PWM** and changed the BIOS system fan settings, under **System Monitoring › System Fan**:

| BIOS item | Register | Value |
|---|---|---|
| Fan off | 0x70 | 0 |
| Fan start | 0x71 | 25 |
| Full speed | 0x72 | 34 |
| Start PWM | 0x73 | 102 |
| Delta / Auto | | left at the defaults (1 / 4) |

Result under the same sustained write: **40–41 °C**, steady over a multi-day burn-in.

- The fan is louder. These units sit in a server room; in a living space you may prefer a quieter curve and accept a warmer drive.
- The hardest part of the swap is removing and refitting the power switch. Take your time with it.

### WTR MAX: fan swap

We replaced the WTR MAX's fans with a pair of **Noctua NF-A9x14 HS-PWM chromax.black.swap** (92 mm). Drives stay within the recommended temperature. This swap is much easier than on the WTR PRO.

## Power measurement

A smart plug that reports power is the easiest way to see the cold-boot peak. We used a **TP-Link HS300** strip and its Tapo app. See [measurements.md](measurements.md) for the readings and how to catch a short peak.
