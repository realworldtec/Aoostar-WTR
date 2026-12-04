#!/usr/bin/env bash
# patch-shredos-stick.sh - put a known-good grub.cfg on ShredOS USB sticks and prove it landed.
#
# Config over code: the source of truth is a reference grub.cfg (default: ShredOS_grub_opt.cfg next to this
# script). The script does not edit the stick's file in place; it copies the reference over
# <stick>/boot/grub/grub.cfg and <stick>/EFI/BOOT/grub.cfg, reads both back and compares them byte for byte.
#
#   ./patch-shredos-stick.sh --selftest         prove the script works on this machine (mock stick in a temp folder)
#   ./patch-shredos-stick.sh                    dry run: find USB ShredOS sticks, show what would change
#   ./patch-shredos-stick.sh --apply            copy the reference onto every USB ShredOS stick found
#   ./patch-shredos-stick.sh --apply /Volumes/SHREDOS      only this stick
#   REF=/path/to/other.cfg ./patch-shredos-stick.sh --apply   use another reference file
#   --force        also accept a volume whose transport is not USB (named volumes only)
#
# A stick is a mounted volume with boot/shredos.id on a USB device. Volumes you name are processed even when the
# transport can't be read (non-USB ones need --force). (that file is what ShredOS's built-in GRUB searches for).
# macOS: the transport is read with diskutil (Protocol: USB). Linux: findmnt + lsblk (TRAN=usb).
# Every run is logged to ~/patch-shredos-stick_<timestamp>.log - send that file if anything looks wrong.
# Works with macOS's bash 3.2 (no bash 4 features).
set -euo pipefail
VERSION="2.0.0"
HERE="$(cd "$(dirname "$0")" && pwd)"
REF="${REF:-$HERE/ShredOS_grub_opt.cfg}"
STAMP="$(date '+%Y%m%d_%H%M%S')"
LOG="${LOG:-$HOME/patch-shredos-stick_$STAMP.log}"

APPLY=0; FORCE=0; SELFTEST=0; NOUSBCHECK=0; ROOTS=()
for a in "$@"; do
  case "$a" in
    --apply) APPLY=1 ;;
    --force) FORCE=1 ;;
    --selftest) SELFTEST=1 ;;
    --no-usb-check) NOUSBCHECK=1 ;;          # used by --selftest for the temp folder
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    -*) echo "unknown option: $a" >&2; exit 2 ;;
    *) ROOTS+=("${a%/}") ;;
  esac
done

exec > >(tee -a "$LOG") 2>&1
MODE=DRY-RUN; ((APPLY)) && MODE=APPLY; ((SELFTEST)) && MODE=SELFTEST
echo "patch-shredos-stick.sh $VERSION  $(date '+%F %T')  mode: $MODE"
echo "  host: $(uname -sr)  bash: $BASH_VERSION  log: $LOG"
echo "  reference: $REF"

fail() { echo "FAIL  $*"; exit 1; }

# --- the reference file must be right before anything is copied -------------------------------------------
check_ref() {
  [[ -f "$REF" ]] || fail "reference not found: $REF"
  head -c 5 "$REF" | grep -q '{\\rtf' && fail "reference is RTF (TextEdit rich text) - save it as plain text"
  local n bad
  n="$(grep -Eic '^[[:space:]]*linux[[:space:]]+/boot/bzImage' "$REF" || true)"
  ((n > 0)) || fail "reference has no 'linux /boot/bzImage' line"
  bad="$(grep -Ei '^[[:space:]]*linux[[:space:]]+/boot/bzImage' "$REF" | grep -vc 'ahci\.mobile_lpm_policy=' || true)"
  ((bad == 0)) || fail "reference: $bad bzImage line(s) without ahci.mobile_lpm_policy="
  grep -q 'ahci\.lpm_policy=' "$REF" && fail "reference still has ahci.lpm_policy= (not a kernel parameter; use ahci.mobile_lpm_policy=)"
  echo "  reference OK: $n ShredOS kernel line(s), each with ahci.mobile_lpm_policy; sha256 $(shasum -a 256 "$REF" 2>/dev/null | cut -c1-16 || sha256sum "$REF" | cut -c1-16)"
}

# --- is this volume on a USB device? prints usb | other:<what> | unknown -----------------------------------
transport() {
  local v="$1" p src dev
  if [[ "$(uname -s)" == Darwin ]]; then
    p="$(diskutil info "$v" 2>/dev/null | awk -F: '/^[[:space:]]*Protocol:/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2; exit}')"
    dev="$(diskutil info "$v" 2>/dev/null | awk -F: '/^[[:space:]]*Device Node:/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2; exit}')"
    [[ -n "$dev" ]] && echo "    device: $dev  protocol: ${p:-?}" >&2
  else
    src="$(findmnt -no SOURCE --target "$v" 2>/dev/null || true)"
    p="$( [[ -n "$src" ]] && lsblk -no TRAN "/dev/$(lsblk -no PKNAME "$src" 2>/dev/null | head -1)" 2>/dev/null | head -1 || true)"
    [[ -n "$src" ]] && echo "    device: $src  transport: ${p:-?}" >&2
  fi
  case "$(printf '%s' "$p" | tr '[:upper:]' '[:lower:]')" in
    usb) echo usb ;;
    "") echo unknown ;;
    *) echo "other:$p" ;;
  esac
}

kernel_lines() { grep -Ein '^[[:space:]]*linux[[:space:]]+/boot/bzImage' "$1" | sed 's/^/          /' || true; }

# --- one stick ----------------------------------------------------------------------------------------------
NDONE=0; NSAME=0; NFAIL=0
do_stick() {
  local r="$1" named="$2" t rel f
  echo; echo "== $r"
  [[ -f "$r/boot/shredos.id" ]] || { echo "    SKIP  no boot/shredos.id - not a ShredOS stick"; return 0; }
  [[ -f "$r/boot/version.txt" ]] && echo "    ShredOS: $(head -1 "$r/boot/version.txt")"
  if ((NOUSBCHECK == 0)); then
    t="$(transport "$r")"
    case "$t" in
      usb) ;;
      unknown) if ((named)); then echo "    WARN  could not read the transport; continuing because you named this volume";
               else echo "    SKIP  could not confirm this is a USB device. Name the volume to process it anyway."; return 0; fi ;;
      *) if ((FORCE && named)); then echo "    WARN  not USB ($t) - continuing because of --force";
         else echo "    SKIP  not a USB device ($t). Name it and add --force if this is really a ShredOS stick."; return 0; fi ;;
    esac
  fi
  for rel in boot/grub/grub.cfg EFI/BOOT/grub.cfg; do
    f="$r/$rel"
    if [[ ! -f "$f" ]]; then
      f="$(find "$r" -maxdepth 3 -type f -iname grub.cfg 2>/dev/null | grep -i "/$rel\$" | head -1 || true)"
    fi
    [[ -n "$f" && -f "$f" ]] || { echo "    FAIL  $rel not found"; NFAIL=$((NFAIL + 1)); continue; }
    if cmp -s "$REF" "$f"; then
      echo "    OK    $rel already identical to the reference"; NSAME=$((NSAME + 1)); continue
    fi
    if ((APPLY == 0)); then
      echo "    WOULD replace $rel. Kernel lines now:"; kernel_lines "$f"
      continue
    fi
    [[ -f "$f.orig" ]] || cp "$f" "$f.orig"
    cat "$REF" > "$f"
    sync
    if cmp -s "$REF" "$f"; then
      echo "    DONE  $rel replaced and read back identical. Kernel lines now:"; kernel_lines "$f"
      NDONE=$((NDONE + 1))
    else
      echo "    FAIL  $rel read back DIFFERENT from the reference after the write"; NFAIL=$((NFAIL + 1))
    fi
  done
}

# --- self-test: a mock stick in a temp folder ---------------------------------------------------------------
if ((SELFTEST)); then
  check_ref
  T="$(mktemp -d "${TMPDIR:-/tmp}/shredos-selftest.XXXXXX")"
  mkdir -p "$T/STICK/boot/grub" "$T/STICK/EFI/BOOT"; : > "$T/STICK/boot/shredos.id"
  sed 's/ ahci\.mobile_lpm_policy=[^[:space:]]*//' "$REF" > "$T/STICK/boot/grub/grub.cfg"
  cp "$T/STICK/boot/grub/grub.cfg" "$T/STICK/EFI/BOOT/grub.cfg"
  echo "  mock stick: $T/STICK (reference minus ahci.mobile_lpm_policy)"
  APPLY=1; NOUSBCHECK=1; do_stick "$T/STICK" 1
  ok=1
  for rel in boot/grub/grub.cfg EFI/BOOT/grub.cfg; do cmp -s "$REF" "$T/STICK/$rel" || ok=0; done
  [[ -f "$T/STICK/boot/grub/grub.cfg.orig" ]] || ok=0
  APPLY=1; NDONE=0; NSAME=0; do_stick "$T/STICK" 1      # second run must change nothing
  ((NDONE == 0 && NSAME == 2)) || ok=0
  echo
  if ((ok)); then echo "SELFTEST PASS - copy, read-back and re-run all behave on this machine. Mock left in $T"; exit 0
  else echo "SELFTEST FAIL - send $LOG"; exit 1; fi
fi

# --- real run -----------------------------------------------------------------------------------------------
check_ref
if ((${#ROOTS[@]} == 0)); then
  for d in /Volumes/* /media/* /media/*/* /run/media/*/* /mnt/*; do
    [[ -d "$d" && -f "$d/boot/shredos.id" ]] && ROOTS+=("$d")
  done
  ((${#ROOTS[@]})) || fail "no mounted volume has boot/shredos.id. Is the stick plugged in and shown in Finder? Name its mount point to be sure."
  for r in "${ROOTS[@]}"; do do_stick "$r" 0; done
else
  for r in "${ROOTS[@]}"; do do_stick "$r" 1; done
fi

echo
echo "Sticks: ${#ROOTS[@]}   replaced: $NDONE   already identical: $NSAME   failed: $NFAIL"
if ((APPLY)); then
  echo "Eject each stick before pulling it:  diskutil eject /Volumes/<name>   (Linux: umount + sync)"
  echo "Boot it with no other ShredOS stick plugged in, then from ALT-F2:"
  echo "  cat /proc/cmdline                                              -> ahci.mobile_lpm_policy=1"
  echo "  cat /sys/class/scsi_host/host*/link_power_management_policy    -> max_performance on every port"
else
  echo "Dry run only. Re-run with --apply."
fi
((NFAIL == 0))
