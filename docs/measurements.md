# Measurements

## Cold-boot power, WTR PRO

Measured at the wall with a **TP-Link HS300** smart strip on the WTR PRO's stock **120 W** adapter. Each test is a cold boot: shut down, unplug about 10 seconds, plug in, power on.

| Drives | Low current spin-up | Result |
|---|---|---|
| 4 × Seagate Exos ST28000NM000C (28 TB) | default (off) | **hangs at POST** |
| 4 × ST28000NM000C | `low` | boots; **117 W** peak |
| 4 × ST28000NM000C | `ultra` | boots every time; 58 W read after the BIOS splash cleared |
| 2 × ST28000NM001C (28 TB) + 2 × ST24000NM000H (24 TB) | `ultra` | boots every time; **87 W peak** through initialization, ~59 W after the splash |

**Reading the numbers:**

- The Tapo app refreshes slowly, so a short spike can be missed. Swiping between ports forces a refresh. The 87 W figure was taken that way and is the better number for planning. The 58 W figure was probably read after the peak.
- Either way, `ultra` leaves about 30 W of headroom on the 120 W adapter, where `low` left almost none.
- These are one meter's readings on one model of adapter. Measure your own box.

## Burn-in throughput and power, WTR PRO

ShredOS / nwipe, zero pass with verify, four drives in parallel, LPM off:

| Drive | Write speed per drive |
|---|---|
| ST28000NM000C | 269–273 MB/s |
| ST28000NM001C | 257 MB/s |

Those are the speeds at the start of a pass. Whole-pass durations and averages, taken from the nwipe certificates, are in [shredos-burn-in.md](shredos-burn-in.md#how-long-it-takes): about 74 h per 28 TB drive and 59 h per 24 TB drive.

About 1,080 MB/s across four drives, so no controller bottleneck. The box drew about **53 W** at the wall during the wipe.

## Drive temperature, WTR PRO

Four 28 TB drives under a sustained ShredOS write:

| Fan | Temperature |
|---|---|
| stock, ~1,000 RPM | 45–47 °C |
| Noctua NF-F12 iPPC-3000 PWM + BIOS curve ([hardware.md](hardware.md#cooling)) | 40–41 °C |

## SATA LPM, TrueNAS SCALE 25.10 (kernel 6.12)

| Box | Ports with disks | After the kernel option alone | After kernel option + boot task |
|---|---|---|---|
| WTR PRO | 4 | `max_performance` | `max_performance` |
| WTR MAX | 6 | still `keep_firmware_settings` (hot-plug ports) | `max_performance` |

## Burn-in record (SMART 188 / 199 at the start of each run)

| Box | Drives | 188 / 199 | Note |
|---|---|---|---|
| WTR PRO | 3 × ST28000NM000C + 1 × ST28000NM001C | 0 / 0 on all four | after replacing the drive whose bay-3 link had failed under LPM |
| WTR PRO | 4 × 28 TB | 0 / 0 on all four | LPM off |
| R7 | 2 × 24 TB | carried lifetime counts from a previous board | pass = no rise during the run |
