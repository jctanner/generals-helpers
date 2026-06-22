#!/usr/bin/env bash
set -euo pipefail

# Launches Generals Online from the Steam Zero Hour Proton prefix.
# This mirrors the working workstation setup:
# - Steam is installed as Flatpak or native Steam;
# - Protontricks may be installed as Flatpak or host binary;
# - Zero Hour is Steam app 2732960;
# - GeneralsOnlineZH_60.exe is launched directly in windowed mode by default.

APPID="${APPID:-2732960}"
STEAM_ROOT="${STEAM_ROOT:-}"
DEFAULT_INSTALL_DIR_NAME="Command & Conquer Generals - Zero Hour"
GAME_DIR="${GAME_DIR:-}"
PROTONTRICKS_LAUNCH="${PROTONTRICKS_LAUNCH:-protontricks-launch}"
PROTONTRICKS_MODE=""
CLIENT="${CLIENT:-60}"
WINDOWED=1
XRES="${XRES:-3840}"
YRES="${YRES:-2160}"
EXTRA_ARGS=()

usage() {
  cat <<USAGE
Usage: $0 [options]

Launch Generals Online for Steam Zero Hour app $APPID.

Options:
  --client 60|launcher|eac  Executable to launch. Default: 60.
  --windowed                Pass -win -xres WIDTH -yres HEIGHT. Default.
  --fullscreen              Do not pass windowed flags.
  --xres WIDTH              Windowed width. Default: $XRES.
  --yres HEIGHT             Windowed height. Default: $YRES.
  --arg ARG                 Extra game argument. Repeatable.
  -h, --help                Show this help.

Environment overrides:
  APPID, STEAM_ROOT, GAME_DIR, PROTONTRICKS_LAUNCH, CLIENT, XRES, YRES
USAGE
}

log() {
  printf '==> %s\n' "$*"
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

have() {
  command -v "$1" >/dev/null 2>&1
}

flatpak_app_installed() {
  have flatpak && flatpak list --app --columns=application 2>/dev/null | grep -Fxq "$1"
}

detect_protontricks_launcher() {
  if have "$PROTONTRICKS_LAUNCH"; then
    PROTONTRICKS_MODE="host"
    return 0
  fi

  if flatpak_app_installed com.github.Matoking.protontricks; then
    PROTONTRICKS_MODE="flatpak"
    return 0
  fi

  return 1
}

detect_steam_root() {
  local candidate
  local candidates=(
    "$HOME/.local/share/Steam"
    "$HOME/.steam/steam"
    "$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam"
  )

  if [ -n "$STEAM_ROOT" ]; then
    return 0
  fi

  for candidate in "${candidates[@]}"; do
    if [ -f "$candidate/steamapps/appmanifest_${APPID}.acf" ]; then
      STEAM_ROOT="$candidate"
      return 0
    fi
  done

  die "could not find Steam appmanifest_${APPID}.acf; set STEAM_ROOT"
}

manifest_install_dir() {
  local manifest="$STEAM_ROOT/steamapps/appmanifest_${APPID}.acf"

  awk -F '"' '/"installdir"/ { print $4; exit }' "$manifest"
}

resolve_game_dir() {
  local install_dir

  detect_steam_root

  if [ -n "$GAME_DIR" ]; then
    return 0
  fi

  install_dir="$(manifest_install_dir)"
  if [ -z "$install_dir" ]; then
    install_dir="$DEFAULT_INSTALL_DIR_NAME"
  fi

  GAME_DIR="$STEAM_ROOT/steamapps/common/$install_dir"
}

client_exe_name() {
  case "$CLIENT" in
    60)
      printf 'GeneralsOnlineZH_60.exe'
      ;;
    launcher)
      printf 'GeneralsOnlineZH.exe'
      ;;
    eac)
      printf 'EAC_LaunchGeneralsOnline.exe'
      ;;
    *)
      die "unknown client: $CLIENT"
      ;;
  esac
}

parse_args() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --client)
        [ "$#" -ge 2 ] || die "--client requires 60, launcher, or eac"
        CLIENT="$2"
        shift 2
        ;;
      --windowed)
        WINDOWED=1
        shift
        ;;
      --fullscreen)
        WINDOWED=0
        shift
        ;;
      --xres)
        [ "$#" -ge 2 ] || die "--xres requires a width"
        XRES="$2"
        shift 2
        ;;
      --yres)
        [ "$#" -ge 2 ] || die "--yres requires a height"
        YRES="$2"
        shift 2
        ;;
      --arg)
        [ "$#" -ge 2 ] || die "--arg requires a value"
        EXTRA_ARGS+=("$2")
        shift 2
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "unknown argument: $1"
        ;;
    esac
  done
}

run_with_protontricks() {
  case "$PROTONTRICKS_MODE" in
    host)
      exec "$PROTONTRICKS_LAUNCH" --appid "$APPID" "$@"
      ;;
    flatpak)
      exec flatpak run --command=protontricks-launch com.github.Matoking.protontricks --appid "$APPID" "$@"
      ;;
    *)
      die "unknown Protontricks mode: $PROTONTRICKS_MODE"
      ;;
  esac
}

main() {
  local exe_name
  local exe_path
  local -a args

  parse_args "$@"
  resolve_game_dir
  detect_protontricks_launcher || die "protontricks-launch is unavailable"

  exe_name="$(client_exe_name)"
  exe_path="$GAME_DIR/$exe_name"
  [ -f "$exe_path" ] || die "executable not found: $exe_path"

  export __NV_PRIME_RENDER_OFFLOAD=1
  export __GLX_VENDOR_LIBRARY_NAME=nvidia
  export __VK_LAYER_NV_optimus=NVIDIA_only

  args=("$exe_path")
  if [ "$WINDOWED" -eq 1 ]; then
    args+=("-win" "-xres" "$XRES" "-yres" "$YRES")
  fi
  args+=("${EXTRA_ARGS[@]}")

  log "Steam root: $STEAM_ROOT"
  log "Launching: $exe_path"
  run_with_protontricks "${args[@]}"
}

main "$@"
