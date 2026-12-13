#!/usr/bin/env bash
# =============================================================================
# pve-tn-passthrough-test.sh — reproduce the Aoostar-WTR issue #1 setup on a Proxmox host:
#   a TrueNAS SCALE VM with ONE physical SATA disk passed through BY DISK (qm set ... /dev/disk/by-id/...),
#   the way the reporter runs four Exos X16 into a TrueNAS VM on a WTR PRO.
#
# Run as root on the Proxmox host.
#   ./pve-tn-passthrough-test.sh --serial SERIAL                         preview: disk, ISO, storage, the qm commands
#   ./pve-tn-passthrough-test.sh --serial SERIAL   --iso FILE|URL --create   create the VM (not started)
#   ./pve-tn-passthrough-test.sh --destroy                               stop and delete the VM and its OWN volumes
#                                                                        (the passed-through disk is never touched)
# Options: --vmid 9001  --name tn-passthrough-test  --memory 8192  --cores 2  --storage STORAGEID (default: the
#          first storage that holds VM images)  --bridge vmbr0  --boot-size 32
#   --iso: a file name already in local:iso (/var/lib/vz/template/iso), or an https URL to download there.
#          Default: TrueNAS 25.10.8 (ISO_DEFAULT below), downloaded once into local:iso.
#
# What it shows (docs/proxmox-sata-lpm.md has the results):
#   with disk passthrough the Proxmox HOST's libata runs the SATA link. LPM and libata.force are host settings
#   (set-sata-lpm.sh on the host); the TrueNAS guest sees a virtio-scsi disk with no SATA link of its own.
# =============================================================================
set -euo pipefail
VERSION="2026-12-13.3"   # 2026-12-13.3: --vga virtio (default std garbles the TrueNAS installer under OVMF; console: noVNC). 2026-12-13.2: default ISO = TrueNAS 25.10.8 direct download
VMID=9001; NAME="tn-passthrough-test"; MEM=8192; CORES=2; STOR=""; BRIDGE="vmbr0"; BOOTGB=32
SERIAL=""; ISO=""; CREATE=0; DESTROY=0
ISO_DEFAULT="https://download.truenas.com/TrueNAS-SCALE-Goldeye/25.10.8/TrueNAS-SCALE-25.10.8.iso"
while (( $# )); do
  case "$1" in
    --serial) SERIAL="${2:?}"; shift ;; --iso) ISO="${2:?}"; shift ;;
    --vmid) VMID="${2:?}"; shift ;; --name) NAME="${2:?}"; shift ;; --memory) MEM="${2:?}"; shift ;;
    --cores) CORES="${2:?}"; shift ;; --storage) STOR="${2:?}"; shift ;; --bridge) BRIDGE="${2:?}"; shift ;;
    --boot-size) BOOTGB="${2:?}"; shift ;;
    --create) CREATE=1 ;; --destroy) DESTROY=1 ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    *) echo "unknown option: $1 (--help)" >&2; exit 2 ;;
  esac; shift
done
((EUID == 0)) || { echo "run as root" >&2; exit 2; }
command -v qm >/dev/null || { echo "qm not found - run this on the Proxmox host" >&2; exit 2; }
G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; N=$'\e[0m'
ok()  { printf '  %s[ok]%s   %s\n' "$G" "$N" "$*"; }
die() { printf '  %s[FAIL]%s %s\n' "$R" "$N" "$*"; exit 1; }
echo "pve-tn-passthrough-test.sh $VERSION  $(date '+%F %T')  host $(hostname)  vmid $VMID"

if ((DESTROY)); then
  qm status "$VMID" >/dev/null 2>&1 || { ok "no VM $VMID - nothing to destroy"; exit 0; }
  [[ "$(qm config "$VMID" | sed -n 's/^name: //p')" == "$NAME" ]] || die "VM $VMID is not named $NAME - refusing to destroy someone else's VM"
  qm stop "$VMID" >/dev/null 2>&1 || true
  qm destroy "$VMID" --purge 1 --destroy-unreferenced-disks 1
  ok "VM $VMID destroyed (its boot disk and EFI disk deleted; the passed-through disk is a raw device path and is not a VM volume - untouched)"
  exit 0
fi

[[ -n "$SERIAL" ]] || die "--serial SERIAL is required (the disk to pass through; set-sata-lpm.sh lists the serials)"
# ---- the disk -------------------------------------------------------------------------------------------------
mapfile -t ids < <(find /dev/disk/by-id -maxdepth 1 -name "ata-*_${SERIAL}" ! -name '*-part*' 2>/dev/null)
(( ${#ids[@]} == 1 )) || die "expected exactly one /dev/disk/by-id/ata-*_${SERIAL}, found ${#ids[@]}"
DISK="${ids[0]}"; DEV="$(readlink -f "$DISK")"
ok "disk: $DISK -> $DEV ($(lsblk -dno SIZE,MODEL "$DEV" | tr -s ' '))"
# not in use by the host: no mounted partition, not in a host zpool, not an LVM PV
if lsblk -no MOUNTPOINTS "$DEV" 2>/dev/null | grep -q .; then die "$DEV has a mounted filesystem on the host"; fi
if zpool status -LP 2>/dev/null | grep -q "${DEV}"; then die "$DEV is part of a zpool on the HOST - the VM must own it alone"; fi
if pvs --noheadings -o pv_name 2>/dev/null | grep -q "${DEV}"; then die "$DEV is an LVM physical volume on the host"; fi
ok "disk not in use by the host (no mount, no host zpool, no LVM)"
# not already given to another VM
if grep -lE "(${DISK}|${DEV})([,[:space:]]|$)" /etc/pve/qemu-server/*.conf 2>/dev/null | grep -v "/${VMID}.conf" | grep -q .; then
  die "$DISK is already passed to another VM: $(grep -lE "${DISK}|${DEV}" /etc/pve/qemu-server/*.conf | tr '\n' ' ')"
fi
# ---- storage and ISO --------------------------------------------------------------------------------------------
[[ -n "$STOR" ]] || STOR="$(pvesm status --content images 2>/dev/null | awk 'NR>1 && $3=="active" {print $1; exit}')"
[[ -n "$STOR" ]] || die "no active storage for VM images (pvesm status --content images)"
ok "VM volumes on storage '$STOR'"
ISODIR=/var/lib/vz/template/iso
ISOFILE=""
[[ -n "$ISO" ]] || ISO="$ISO_DEFAULT"
if [[ -n "$ISO" ]]; then
  ISOFILE="${ISO##*/}"
  if [[ "$ISO" == https://* ]]; then
    if [[ -f "$ISODIR/$ISOFILE" ]]; then ok "ISO already downloaded: $ISODIR/$ISOFILE"
    elif ((CREATE)); then echo "  downloading $ISO"; wget -q --show-progress -O "$ISODIR/$ISOFILE.part" "$ISO" && mv "$ISODIR/$ISOFILE.part" "$ISODIR/$ISOFILE"
    else echo "  would download $ISO -> $ISODIR/$ISOFILE"; fi
  else [[ -f "$ISODIR/$ISOFILE" ]] || die "ISO $ISODIR/$ISOFILE not found (give a file in local:iso or an https URL)"; ok "ISO: $ISODIR/$ISOFILE"; fi
else
  ISOFILE="$(ls -1t "$ISODIR"/TrueNAS*.iso 2>/dev/null | head -1 || true)"; ISOFILE="${ISOFILE##*/}"
  [[ -n "$ISOFILE" ]] && ok "ISO (newest TrueNAS*.iso in local:iso): $ISOFILE" || echo "  ${Y}[todo]${N} no TrueNAS ISO in $ISODIR - pass --iso FILE|URL"
fi
# ---- the VM -----------------------------------------------------------------------------------------------------
if qm status "$VMID" >/dev/null 2>&1; then die "VMID $VMID already exists ($(qm config "$VMID" | sed -n 's/^name: //p')) - --destroy it or pick --vmid"; fi
CREATE_CMD=(qm create "$VMID" --name "$NAME" --ostype l26 --machine q35 --bios ovmf
  --efidisk0 "$STOR:1,efitype=4m,pre-enrolled-keys=0"
  --cpu host --cores "$CORES" --memory "$MEM" --balloon 0
  --scsihw virtio-scsi-single
  --scsi0 "$STOR:$BOOTGB,iothread=1,discard=on"
  --scsi1 "$DISK,serial=$SERIAL,iothread=1"
  --net0 "virtio,bridge=$BRIDGE" --vga virtio
  --boot "order=scsi0;ide2" --onboot 0)
[[ -n "$ISOFILE" ]] && CREATE_CMD+=(--ide2 "local:iso/$ISOFILE,media=cdrom")
echo; echo "  ${CREATE_CMD[*]}"
if ((CREATE)); then
  [[ -n "$ISOFILE" && -f "$ISODIR/$ISOFILE" ]] || die "no ISO - pass --iso"
  "${CREATE_CMD[@]}"
  ok "VM $VMID created (not started)"
  echo
  echo "Next: qm start $VMID, open its console in the Proxmox UI and install TrueNAS on the ${BOOTGB} GB 'QEMU HARDDISK'"
  echo "      (scsi0) - NOT the $(lsblk -dno SIZE "$DEV" | tr -d ' ') disk with serial $SERIAL. Then follow the test document."
else
  echo; echo "Preview only - add --create (and --iso if none is shown above)."
fi
