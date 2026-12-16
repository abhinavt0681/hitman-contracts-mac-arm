# display.sh — what resolutions this Mac can actually go fullscreen at.
#
# Sourced by setup.sh and play.sh. Defines:
#   hc_display_modes          list available modes, one "WxH" per line
#   hc_mode_available WxH     0 if that mode exists, 1 if not, 2 if unknown
#   hc_default_mode           a sensible render resolution for this display
#
# Why this exists: Wine's macdrv can only switch to a mode CoreGraphics actually
# reports for the display. Asking for one that does not exist fails the mode switch,
# which fails the D3D swapchain, which kills the game before it draws a frame:
#
#   err:display:macdrv_ChangeDisplaySettingsEx No matching mode found 1920x1080x32 @0!
#   warn:d3d8:d3d8_CreateDevice Failed to initialize device, hr 0x8876086a
#
# A 16:10 Retina panel offers no 16:9 modes at all, so the old hardcoded 1920x1080
# default broke on exactly the machines this script targets.
#
# macOS ships no CLI that lists display modes, so we compile a tiny CoreGraphics
# probe on demand. Without a compiler we fall back to the modes we can read from
# system_profiler, and report "unknown" rather than guessing.

# Modes are reported in *points*, not pixels. That is what winemac.drv matches
# against with Retina mode off (the default): on a 2560x1664 panel the usable
# fullscreen mode is the one listed as 1920x1200, whose pixel size is also
# 1920x1200, while 1280x832 points backs onto 2560x1664 pixels.
_hc_probe_src() {
  cat <<'PROBE'
#include <CoreGraphics/CoreGraphics.h>
#include <stdio.h>
int main(void) {
    CFStringRef k[] = { kCGDisplayShowDuplicateLowResolutionModes };
    CFBooleanRef v[] = { kCFBooleanTrue };
    CFDictionaryRef opts = CFDictionaryCreate(NULL, (const void **)k, (const void **)v,
        1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFArrayRef modes = CGDisplayCopyAllDisplayModes(CGMainDisplayID(), opts);
    if (!modes) return 1;
    for (CFIndex i = 0, n = CFArrayGetCount(modes); i < n; i++) {
        CGDisplayModeRef m = (CGDisplayModeRef)CFArrayGetValueAtIndex(modes, i);
        printf("%zux%zu\n", CGDisplayModeGetWidth(m), CGDisplayModeGetHeight(m));
    }
    return 0;
}
PROBE
}

# Build the probe once and cache it. Prints the binary path, or nothing if it
# cannot be built (no compiler, no SDK, read-only cache).
_hc_probe_bin() {
  local cache bin
  cache="${GAMEDIR:-${TMPDIR:-/tmp}}/.cache"
  bin="$cache/hc-modes"
  [ -x "$bin" ] && { printf '%s' "$bin"; return 0; }
  command -v clang >/dev/null 2>&1 || return 1
  mkdir -p "$cache" 2>/dev/null || return 1
  _hc_probe_src > "$cache/hc-modes.c" 2>/dev/null || return 1
  clang -o "$bin" "$cache/hc-modes.c" \
      -framework CoreGraphics -framework CoreFoundation >/dev/null 2>&1 || return 1
  printf '%s' "$bin"
}

# Fallback: the current mode and its "looks like" scaled size are both, by
# definition, modes this display supports. Far from the full list, but never wrong.
_hc_modes_from_profiler() {
  system_profiler SPDisplaysDataType 2>/dev/null | awk '
    /Resolution:/   { if ($2 ~ /^[0-9]+$/ && $4 ~ /^[0-9]+$/) print $2 "x" $4 }
    /UI Looks like:/{ if ($4 ~ /^[0-9]+$/ && $6 ~ /^[0-9]+$/) print $4 "x" $6 }'
}

# One "WxH" per line, deduplicated, ascending by width. Empty if nothing is known.
hc_display_modes() {
  local bin out
  if bin="$(_hc_probe_bin)" && [ -n "$bin" ]; then
    out="$("$bin" 2>/dev/null)"
  fi
  [ -n "${out:-}" ] || out="$(_hc_modes_from_profiler)"
  printf '%s\n' "$out" | grep -E '^[0-9]+x[0-9]+$' | sort -t x -k1,1n -k2,2n -u
}

# 0 = mode exists, 1 = it does not, 2 = we could not determine the mode list.
hc_mode_available() {
  local want="$1" modes
  modes="$(hc_display_modes)"
  [ -n "$modes" ] || return 2
  printf '%s\n' "$modes" | grep -qx "$want" && return 0
  # The profiler fallback knows only a mode or two, so a miss proves nothing.
  command -v clang >/dev/null 2>&1 || return 2
  [ -n "$(_hc_probe_bin)" ] || return 2
  return 1
}

# Pick a render resolution for this display: the widest mode up to 1920, which
# keeps the game's fixed-size HUD usable instead of shrinking it onto a 5K panel.
# Falls back to the narrowest mode available, then to the current desktop size.
hc_default_mode() {
  local modes pick
  modes="$(hc_display_modes)"
  if [ -n "$modes" ]; then
    pick="$(printf '%s\n' "$modes" | awk -F x '$1 <= 1920' | tail -1)"
    [ -n "$pick" ] || pick="$(printf '%s\n' "$modes" | head -1)"
    printf '%s' "$pick"
    return 0
  fi
  printf '1280x800'
}
