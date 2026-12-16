#!/usr/bin/env bash
#
# play.sh — launch Hitman: Contracts.
#
#   ./play.sh                      fullscreen (native resolution)
#   ./play.sh --windowed           1280x720 window
#   ./play.sh --windowed 1600x900  custom window size
#   ./play.sh --force-fullscreen   skip the display-mode check
#
# Set WINEDEBUG to see Wine output, e.g.  WINEDEBUG=+loaddll ./play.sh
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '3,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

[ -f "$SCRIPT_DIR/env.sh" ] || { echo "error: env.sh not found next to play.sh — run setup.sh first" >&2; exit 1; }
# shellcheck source=/dev/null
source "$SCRIPT_DIR/env.sh"

GDIR="$WINEPREFIX/drive_c/Games/HitmanContracts"
[ -f "$GDIR/HitmanContracts.exe" ] || { echo "error: game not found at $GDIR" >&2; exit 1; }

MODE="${1:-}"
SIZE="${2:-1280x720}"
CHECK_MODE=1

case "$MODE" in
  ""|--fullscreen) MODE="fullscreen" ;;
  --force-fullscreen) MODE="fullscreen"; CHECK_MODE=0 ;;
  --windowed)
      printf '%s' "$SIZE" | grep -qE '^[0-9]{3,5}x[0-9]{3,5}$' \
        || { echo "error: window size must look like 1600x900, got: $SIZE" >&2; exit 1; }
      MODE="windowed" ;;
  *)  echo "error: unknown option: $MODE  (try --help)" >&2; exit 1 ;;
esac

# Going fullscreen means asking macOS to switch the display to the resolution in
# HitmanContracts.ini. If this display has no such mode the switch fails, the D3D
# swapchain fails with it, and the game dies before drawing a frame:
#
#   err:display:macdrv_ChangeDisplaySettingsEx No matching mode found 1920x1080x32 @0!
#   warn:d3d8:d3d8_CreateDevice Failed to initialize device, hr 0x8876086a
#
# The display can change between setup and now (external monitor plugged or
# unplugged), so re-check here and drop into a same-size Wine virtual desktop
# rather than failing. A virtual desktop never changes the display mode.
if [ "$MODE" = "fullscreen" ] && [ "$CHECK_MODE" = "1" ] && [ -f "$SCRIPT_DIR/display.sh" ]; then
  # shellcheck source=lib/display.sh
  source "$SCRIPT_DIR/display.sh"
  INI_RES="$(awk '$1=="Resolution"{print $2; exit}' "$GDIR/HitmanContracts.ini" 2>/dev/null || true)"
  if printf '%s' "${INI_RES:-}" | grep -qE '^[0-9]{3,5}x[0-9]{3,5}$'; then
    rc=0; hc_mode_available "$INI_RES" || rc=$?
    if [ "$rc" = "1" ]; then
      echo "note: this display has no $INI_RES mode, so fullscreen would fail." >&2
      echo "      Running in a $INI_RES virtual desktop instead." >&2
      echo "      To fix properly, re-run setup.sh --resolution <one of:>" >&2
      hc_display_modes | tr '\n' ' ' | sed 's/^/        /;s/ $/\n/' >&2
      MODE="windowed"
      SIZE="$INI_RES"
    fi
  fi
fi

# Wine's virtual desktop is a per-prefix registry setting, so set it to match the
# mode we were asked for rather than inheriting whatever the last run used.
REG="$(mktemp "${TMPDIR:-/tmp}/hitman-vd.XXXXXX")"
trap 'rm -f "$REG"' EXIT
if [ "$MODE" = "windowed" ]; then
  printf 'Windows Registry Editor Version 5.00\n\n[HKEY_CURRENT_USER\\Software\\Wine\\Explorer]\n"Desktop"="Default"\n\n[HKEY_CURRENT_USER\\Software\\Wine\\Explorer\\Desktops]\n"Default"="%s"\n' "$SIZE" > "$REG"
else
  printf 'Windows Registry Editor Version 5.00\n\n[HKEY_CURRENT_USER\\Software\\Wine\\Explorer]\n"Desktop"=-\n' > "$REG"
fi
WINEDEBUG=-all "$WINE" regedit "$REG" >/dev/null 2>&1 || true

cd "$GDIR"
# Note: deliberately no "$@" here — our own flags are not the game's flags.
exec "$WINE" 'C:\Games\HitmanContracts\HitmanContracts.exe'
