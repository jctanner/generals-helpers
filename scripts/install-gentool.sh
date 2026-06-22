#!/usr/bin/env bash
set -euo pipefail

# Installs GenTool's manual ZIP package into the Steam Zero Hour game root.
# The GenTool ZIP currently contains d3d8.dll, ReadMe.txt, and link files. For
# Zero Hour, the relevant install step is placing d3d8.dll next to Generals.exe.
# Existing d3d8.dll files are backed up before replacement.
#
# This script mirrors the local setup used by the Generals Online scripts:
# native or Flatpak Steam is discovered, Steam app 2732960 is used, and the game
# directory can be overridden with GAME_DIR or --game-dir.

APPID="${APPID:-2732960}"
STEAM_ROOT="${STEAM_ROOT:-}"
DEFAULT_INSTALL_DIR_NAME="Command & Conquer Generals - Zero Hour"
GAME_DIR="${GAME_DIR:-}"
DOWNLOAD_INDEX_URL="${DOWNLOAD_INDEX_URL:-https://www.gentool.net/download/}"
DOWNLOAD_DIR="${DOWNLOAD_DIR:-$HOME/Downloads}"
GENTOOL_ZIP="${GENTOOL_ZIP:-}"
GENTOOL_URL="${GENTOOL_URL:-}"
BACKUP_DIR="${BACKUP_DIR:-}"
DOWNLOAD_GENTOOL=1
DRY_RUN=0
FORCE=0

usage() {
  cat <<USAGE
Usage: $0 [options]

Install GenTool from the manual ZIP into Steam Zero Hour app $APPID.

Options:
  --zip PATH              Use a pre-downloaded GenTool_v*.zip.
  --url URL               Download a specific GenTool ZIP URL.
  --download-index URL    Page to inspect for latest GenTool_v*.zip.
                           Default: $DOWNLOAD_INDEX_URL
  --download-dir DIR      Directory for downloaded ZIP. Default: $DOWNLOAD_DIR.
  --game-dir DIR          Override detected Zero Hour game directory.
  --backup-dir DIR        Where to put d3d8.dll backups. Default: GAME_DIR/gentool-backups.
  --no-download           Do not download when no local/current ZIP is found.
  --force                 Reinstall even if d3d8.dll already matches the ZIP.
  --dry-run               Show what would happen without writing game files.
  -h, --help              Show this help.

Environment overrides:
  APPID, STEAM_ROOT, GAME_DIR, GENTOOL_ZIP, GENTOOL_URL,
  DOWNLOAD_INDEX_URL, DOWNLOAD_DIR, BACKUP_DIR
USAGE
}

log() {
  printf '==> %s\n' "$*"
}

warn() {
  printf 'warning: %s\n' "$*" >&2
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

have() {
  command -v "$1" >/dev/null 2>&1
}

fetch_url_to_stdout() {
  local url="$1"

  if have curl; then
    curl -fsSL "$url"
  elif have wget; then
    wget -qO- "$url"
  else
    return 1
  fi
}

download_url_to_file() {
  local url="$1"
  local destination="$2"

  if have curl; then
    curl -fL --retry 3 --output "$destination" "$url"
  elif have wget; then
    wget -O "$destination" "$url"
  else
    die "curl or wget is required to download GenTool"
  fi
}

parse_args() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --zip)
        [ "$#" -ge 2 ] || die "--zip requires a path"
        GENTOOL_ZIP="$2"
        shift 2
        ;;
      --url)
        [ "$#" -ge 2 ] || die "--url requires a URL"
        GENTOOL_URL="$2"
        shift 2
        ;;
      --download-index)
        [ "$#" -ge 2 ] || die "--download-index requires a URL"
        DOWNLOAD_INDEX_URL="$2"
        shift 2
        ;;
      --download-dir)
        [ "$#" -ge 2 ] || die "--download-dir requires a directory"
        DOWNLOAD_DIR="$2"
        shift 2
        ;;
      --game-dir)
        [ "$#" -ge 2 ] || die "--game-dir requires a directory"
        GAME_DIR="$2"
        shift 2
        ;;
      --backup-dir)
        [ "$#" -ge 2 ] || die "--backup-dir requires a directory"
        BACKUP_DIR="$2"
        shift 2
        ;;
      --no-download)
        DOWNLOAD_GENTOOL=0
        shift
        ;;
      --force)
        FORCE=1
        shift
        ;;
      --dry-run)
        DRY_RUN=1
        shift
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
      log "detected Steam root: $STEAM_ROOT"
      return 0
    fi
  done

  die "could not find Steam appmanifest_${APPID}.acf; set STEAM_ROOT or GAME_DIR"
}

manifest_install_dir() {
  local manifest="$STEAM_ROOT/steamapps/appmanifest_${APPID}.acf"

  awk -F '"' '/"installdir"/ { print $4; exit }' "$manifest"
}

resolve_game_dir() {
  local install_dir

  if [ -n "$GAME_DIR" ]; then
    return 0
  fi

  detect_steam_root
  install_dir="$(manifest_install_dir)"
  if [ -z "$install_dir" ]; then
    install_dir="$DEFAULT_INSTALL_DIR_NAME"
  fi

  GAME_DIR="$STEAM_ROOT/steamapps/common/$install_dir"
}

require_game_dir() {
  resolve_game_dir

  [ -d "$GAME_DIR" ] || die "game directory not found: $GAME_DIR"
  [ -f "$GAME_DIR/Generals.exe" ] || die "Generals.exe not found in: $GAME_DIR"

  if [ -z "$BACKUP_DIR" ]; then
    BACKUP_DIR="$GAME_DIR/gentool-backups"
  fi
}

discover_gentool_url() {
  local discovered

  if [ -n "$GENTOOL_URL" ]; then
    return 0
  fi

  log "checking GenTool download index"
  discovered="$(
    fetch_url_to_stdout "$DOWNLOAD_INDEX_URL" \
      | grep -Eo 'GenTool_v[0-9.]+\.zip' \
      | sort -Vr \
      | head -n 1
  )" || true

  [ -n "$discovered" ] || die "could not discover GenTool ZIP from $DOWNLOAD_INDEX_URL"
  GENTOOL_URL="${DOWNLOAD_INDEX_URL%/}/$discovered"
  log "discovered GenTool URL: $GENTOOL_URL"
}

gentool_filename_from_url() {
  local url_path

  url_path="${GENTOOL_URL%%\?*}"
  basename "$url_path"
}

find_local_gentool_zip() {
  local newest

  if [ -n "$GENTOOL_ZIP" ]; then
    return 0
  fi

  newest="$(find "$DOWNLOAD_DIR" -maxdepth 1 -type f -name 'GenTool_v*.zip' -printf '%T@ %p\n' 2>/dev/null | sort -nr | awk 'NR == 1 { sub(/^[^ ]+ /, ""); print }')"
  if [ -n "$newest" ]; then
    GENTOOL_ZIP="$newest"
  fi
}

download_gentool_zip() {
  local filename
  local destination

  [ "$DOWNLOAD_GENTOOL" -eq 1 ] || return 1

  discover_gentool_url
  filename="$(gentool_filename_from_url)"
  mkdir -p "$DOWNLOAD_DIR"
  destination="$DOWNLOAD_DIR/$filename"

  log "downloading GenTool ZIP"
  log "source: $GENTOOL_URL"
  log "output: $destination"

  download_url_to_file "$GENTOOL_URL" "$destination"
  GENTOOL_ZIP="$destination"
}

require_gentool_zip() {
  local expected_filename
  local expected_path

  if [ "$DOWNLOAD_GENTOOL" -eq 1 ]; then
    discover_gentool_url
  fi

  find_local_gentool_zip

  if [ -z "$GENTOOL_ZIP" ]; then
    if download_gentool_zip; then
      return 0
    fi
    die "no GenTool ZIP found; pass --zip PATH or allow download"
  fi

  if [ "$DOWNLOAD_GENTOOL" -eq 1 ]; then
    expected_filename="$(gentool_filename_from_url)"
    expected_path="$DOWNLOAD_DIR/$expected_filename"

    if [ -f "$expected_path" ]; then
      GENTOOL_ZIP="$expected_path"
    elif [ "$(basename "$GENTOOL_ZIP")" != "$expected_filename" ]; then
      warn "newer official GenTool ZIP appears to be available: $expected_filename"
      download_gentool_zip
      return 0
    fi
  fi

  [ -f "$GENTOOL_ZIP" ] || die "GenTool ZIP not found: $GENTOOL_ZIP"
  unzip -t "$GENTOOL_ZIP" >/dev/null || die "GenTool ZIP failed integrity check: $GENTOOL_ZIP"
}

extract_gentool_dll() {
  local extract_dir="$1"
  local dll_path

  unzip -q "$GENTOOL_ZIP" -d "$extract_dir"
  dll_path="$(find "$extract_dir" -type f -name d3d8.dll | sort | head -n 1)"
  [ -n "$dll_path" ] || die "d3d8.dll was not found in $GENTOOL_ZIP"

  printf '%s\n' "$dll_path"
}

install_gentool() {
  local tmp_dir=""
  local src_dll
  local dest_dll
  local backup_path
  local timestamp

  trap 'if [ -n "${tmp_dir:-}" ]; then rm -rf "$tmp_dir"; fi' RETURN

  require_game_dir
  require_gentool_zip
  dest_dll="$GAME_DIR/d3d8.dll"

  log "game directory: $GAME_DIR"
  log "GenTool ZIP: $GENTOOL_ZIP"
  log "ZIP SHA256: $(sha256sum "$GENTOOL_ZIP" | awk '{ print $1 }')"

  tmp_dir="$(mktemp -d /tmp/gentool-install.XXXXXX)"
  src_dll="$(extract_gentool_dll "$tmp_dir")"
  log "GenTool DLL SHA256: $(sha256sum "$src_dll" | awk '{ print $1 }')"

  if [ -f "$dest_dll" ] && cmp -s "$src_dll" "$dest_dll" && [ "$FORCE" -eq 0 ]; then
    log "installed d3d8.dll already matches GenTool ZIP; nothing to do"
    return 0
  fi

  if [ "$DRY_RUN" -eq 1 ]; then
    log "dry-run: would install $src_dll to $dest_dll"
    if [ -f "$dest_dll" ]; then
      log "dry-run: would back up existing $dest_dll to $BACKUP_DIR"
    fi
    return 0
  fi

  if [ -f "$dest_dll" ]; then
    timestamp="$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$BACKUP_DIR"
    backup_path="$BACKUP_DIR/d3d8.dll.$timestamp.bak"
    cp -a "$dest_dll" "$backup_path"
    log "backed up existing d3d8.dll: $backup_path"
  fi

  cp -f "$src_dll" "$dest_dll"
  log "installed GenTool d3d8.dll: $dest_dll"

  if cmp -s "$src_dll" "$dest_dll"; then
    log "verified installed d3d8.dll"
  else
    die "installed d3d8.dll did not match extracted GenTool DLL"
  fi
}

main() {
  parse_args "$@"
  have unzip || die "unzip is required"
  have sha256sum || die "sha256sum is required"
  install_gentool
}

main "$@"
