#!/usr/bin/env bash
# set-lowcurrent-spinup.sh - set Seagate SATA "low current spin-up" on a TrueNAS host with openSeaChest.
#
# Run as root on the host that holds the drives (TrueNAS SCALE: sudo -i first).
#   ./set-lowcurrent-spinup.sh                 report: every matching Seagate drive and its current state
#   ./set-lowcurrent-spinup.sh --apply         set MODE (default ultra) on every matching drive
#   ./set-lowcurrent-spinup.sh --disable --apply   restore the drives to the Seagate default (MODE=disable)
#   ./set-lowcurrent-spinup.sh --cleanup       remove the downloaded openSeaChest tarballs and folders (keeps this script)
#   MODE=ultra|low|disable  (default ultra)    MATCH='ST2[02468]000' (model regex, default 20/22/24/26/28 TB Seagate)
#   OSC_VER=latest|vNN.NN.N (default latest: looked up on GitHub; falls back to the newest one already downloaded)
#   WORK=/root/seachest
#
# The setting is stored in the drive's firmware: it survives reboots and moves with the drive.
# It only takes effect after a FULL power cycle (power off, pull the plug ~10 s, power on).
# No automatic fallback from ultra to low: on the WTR PRO "low" peaked at 117 W on a 120 W adapter.
#
# Console noise: reading drive info (-i) makes openSeaChest ask "is SCSI command X supported" with REPORT SUPPORTED
# OPERATION CODES reporting option 2 (and 0). libata's SCSI-to-ATA layer only implements options 1 and 3, so the
# KERNEL rejects the query - it never reaches the drive - and logs "ataN.00: invalid command format 2" (Linux v6.18
# drivers/ata/libata-scsi.c, ata_scsiop_maint_in). openSeaChest then retries with option 1. Harmless, but it floods
# the TrueNAS console menu. While this script runs, the console log level is lowered to 4 so warnings stay in
# dmesg/journal only, and it is restored on exit. Set QUIET_CONSOLE=0 to leave the console alone.
# At the end, any NEW ata kernel messages other than that one are listed (link resets, errors = something real).
set -euo pipefail
VERSION="1.3.0"   # 1.3.0: default MATCH ST2[02468]000 = the 20, 22, 24, 26 and 28 TB Seagate models (was ST2[48]000, 24/28 TB only)
MODE="${MODE:-ultra}"
MATCH="${MATCH:-ST2[02468]000}"
OSC_VER="${OSC_VER:-latest}"
WORK="${WORK:-/root/seachest}"
QUIET_CONSOLE="${QUIET_CONSOLE:-1}"

APPLY=0; CLEANUP=0
for a in "$@"; do
  case "$a" in
    --apply) APPLY=1 ;;
    --disable) MODE=disable ;;
    --cleanup) CLEANUP=1 ;;
    -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
    *) echo "unknown option: $a" >&2; exit 2 ;;
  esac
done
case "$MODE" in ultra|low|disable) ;; *) echo "MODE must be ultra, low or disable" >&2; exit 2 ;; esac
((EUID == 0)) || { echo "run as root (sudo -i)" >&2; exit 1; }

if ((CLEANUP)); then   # downloads only: the script itself may live in $WORK
  echo "set-lowcurrent-spinup.sh $VERSION  cleanup of ${WORK:?}"
  find "$WORK" -maxdepth 1 -mindepth 1 \( -type d -name 'v[0-9]*' -o -type f -name 'openSeaChest-*-linux-*.tar.xz*' \) -print -exec rm -rf {} +
  exit 0
fi

# --- which openSeaChest release ------------------------------------------------------------------------------
if [[ "$OSC_VER" == latest ]]; then
  # github.com/<repo>/releases/latest redirects to .../releases/tag/<tag>; no API token or rate limit involved
  url="$(curl -fsSIL -o /dev/null -w '%{url_effective}' https://github.com/Seagate/openSeaChest/releases/latest 2>/dev/null || true)"
  tag="${url##*/tag/}"
  if [[ "$url" == */tag/* && "$tag" =~ ^v[0-9][0-9.A-Za-z-]*$ ]]; then
    OSC_VER="$tag"
  else
    OSC_VER="$(find "$WORK" -maxdepth 1 -mindepth 1 -type d -name 'v*' -printf '%f\n' 2>/dev/null | sort -V | tail -1)"
    [[ -n "$OSC_VER" ]] || { echo "FAIL  could not look up the latest openSeaChest release and none is downloaded; set OSC_VER=vNN.NN.N" >&2; exit 1; }
    echo "WARN  latest-release lookup failed - using the newest downloaded one: $OSC_VER"
  fi
fi

echo "set-lowcurrent-spinup.sh $VERSION  $(date '+%F %T')  host: $(hostname)  mode: $( ((APPLY)) && echo "APPLY $MODE" || echo REPORT)  match: $MATCH  openSeaChest $OSC_VER"

# --- get the tools (portable static build, once) ---------------------------------------------------------
TAR="openSeaChest-${OSC_VER}-linux-x86_64-portable.tar.xz"
mkdir -p "$WORK/$OSC_VER"
if [[ ! -s "$WORK/$TAR" ]]; then
  echo "downloading $TAR"
  curl -fL --retry 3 -o "$WORK/$TAR.part" "https://github.com/Seagate/openSeaChest/releases/download/${OSC_VER}/${TAR}"
  mv "$WORK/$TAR.part" "$WORK/$TAR"
fi
[[ -n "$(find "$WORK/$OSC_VER" -name openSeaChest_Configure -type f -print -quit)" ]] || tar -xf "$WORK/$TAR" -C "$WORK/$OSC_VER"
C="$(find "$WORK/$OSC_VER" -name openSeaChest_Configure -type f -print -quit)"
P="$(find "$WORK/$OSC_VER" -name openSeaChest_PowerControl -type f -print -quit)"
[[ -n "$C" && -n "$P" ]] || { echo "FAIL  openSeaChest_Configure / _PowerControl not found in $WORK/$OSC_VER" >&2; exit 1; }
chmod +x "$C" "$P"
"$C" --version 2>/dev/null | grep -m1 -i 'version' || true

# --- find the drives ---------------------------------------------------------------------------------------
# --scan prints: Vendor  Handle  Model  Serial  FwRev  (SATA on AHCI shows vendor "ATA", handle /dev/sgN)
# --- keep libata's "invalid command format" warnings off the console; restore on exit -------------------------
PRINTK="${PRINTK:-/proc/sys/kernel/printk}"   # overridable for testing
if ((QUIET_CONSOLE)) && [[ -w "$PRINTK" ]]; then
  PRINTK_OLD="$(cut -f1 "$PRINTK")"
  if ((PRINTK_OLD > 4)); then
    trap 'echo "$PRINTK_OLD" > "$PRINTK" 2>/dev/null || true' EXIT
    echo 4 > "$PRINTK"
    echo "console log level $PRINTK_OLD -> 4 for this run (kernel warnings go to dmesg only; restored on exit)"
  fi
fi
DMESG_START="$(dmesg 2>/dev/null | wc -l || echo 0)"

echo; "$P" --scan
mapfile -t ROWS < <("$P" --scan | awk -v m="$MATCH" '$3 ~ m {print $2" "$3" "$4" "$5}')
((${#ROWS[@]})) || { echo; echo "No drive model matches '$MATCH' - nothing to do."; exit 0; }

state() { "$C" -d "$1" -i 2>/dev/null | grep -m1 -i 'Low Current Spinup' | sed 's/^[[:space:]]*//' || true; }

rc=0; changed=0
echo
for row in "${ROWS[@]}"; do
  read -r dev model serial fw <<<"$row"
  now="$(state "$dev")"; [[ -n "$now" ]] || now="Low Current Spinup: (not reported)"
  echo "== $dev  $model  $serial  fw $fw   $now"
  ((APPLY)) || continue
  out="$("$C" -d "$dev" --lowCurrentSpinup "$MODE" 2>&1)" || true
  if grep -q 'Successfully' <<<"$out"; then
    echo "    DONE  $(grep -m1 'Successfully' <<<"$out")"; changed=$((changed + 1))
  else
    echo "    FAIL  $(grep -v '^[[:space:]]*$' <<<"$out" | tail -2 | tr '\n' ' ')"; rc=1
  fi
done

echo
if ((APPLY)); then
  echo "Set $MODE on $changed of ${#ROWS[@]} drive(s)."
  echo "Next: shut down, pull the power cord ~10 s, power on. Then run this script again without --apply"
  echo "to read the state back, and '$0 --cleanup' when you're done."
else
  echo "Report only. Re-run with --apply to set '$MODE'$([[ $MODE == disable ]] || echo " (or --disable --apply to restore the default)")."
fi
# --- anything real in the kernel log while we ran? ---------------------------------------------------------
NOISE="$(dmesg 2>/dev/null | tail -n +"$((DMESG_START + 1))" | grep -c 'invalid command format' || true)"
REAL="$(dmesg 2>/dev/null | tail -n +"$((DMESG_START + 1))" | grep -E '\bata[0-9]+' | grep -v 'invalid command format' || true)"
echo
echo "kernel log during this run: $NOISE x 'invalid command format' (harmless: libata refusing openSeaChest's query)"
if [[ -n "$REAL" ]]; then
  echo "WARN  other ata messages during this run - check them:"; while IFS= read -r l; do printf '    %s\n' "$l"; done <<<"$REAL"
else
  echo "      no other ata messages (no link resets, no errors)"
fi
exit $rc
