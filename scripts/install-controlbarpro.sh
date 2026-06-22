#!/usr/bin/env bash
set -euo pipefail

# Installs Control Bar Pro for Zero Hour from the GenTool download archive.
# Control Bar Pro ships resolution-specific ZIPs. This script defaults to the
# highest package, 3840x2160, matching the default Generals Online launcher.
# Existing ControlBarPro .big files in the game root are backed up first.

APPID="${APPID:-2732960}"
STEAM_ROOT="${STEAM_ROOT:-}"
DEFAULT_INSTALL_DIR_NAME="Command & Conquer Generals - Zero Hour"
GAME_DIR="${GAME_DIR:-}"
VERSION="${VERSION:-1.2}"
RESOLUTION="${RESOLUTION:-3840x2160}"
DOWNLOAD_BASE_URL="${DOWNLOAD_BASE_URL:-https://www.gentool.net/download/controlbarpro}"
DOWNLOAD_DIR="${DOWNLOAD_DIR:-$HOME/Downloads}"
CONTROLBAR_ZIP="${CONTROLBAR_ZIP:-}"
CONTROLBAR_URL="${CONTROLBAR_URL:-}"
BACKUP_DIR="${BACKUP_DIR:-}"
DOWNLOAD_CONTROLBAR=1
DRY_RUN=0
FORCE=0

usage() {
  cat <<USAGE
Usage: $0 [options]

Install Control Bar Pro for Steam Zero Hour app $APPID.

Options:
  --resolution RES        Package resolution. Default: $RESOLUTION.
                          Known: 1280x720, 1600x900, 1920x1080, 2560x1440, 3840x2160.
  --version VERSION       Control Bar Pro version. Default: $VERSION.
  --zip PATH              Use a pre-downloaded ControlBarProZH_v*.zip.
  --url URL               Download a specific Control Bar Pro ZIP URL.
  --download-dir DIR      Directory for downloaded ZIP. Default: $DOWNLOAD_DIR.
  --game-dir DIR          Override detected Zero Hour game directory.
  --backup-dir DIR        Where to put backups. Default: GAME_DIR/controlbarpro-backups.
  --no-download           Do not download when no local/current ZIP is found.
  --force                 Reinstall even if installed files already match.
  --dry-run               Show what would happen without writing game files.
  -h, --help              Show this help.

Environment overrides:
  APPID, STEAM_ROOT, GAME_DIR, VERSION, RESOLUTION, CONTROLBAR_ZIP,
  CONTROLBAR_URL, DOWNLOAD_BASE_URL, DOWNLOAD_DIR, BACKUP_DIR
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

download_url_to_file() {
  local url="$1"
  local destination="$2"

  if have curl; then
    curl -fL --retry 3 --output "$destination" "$url"
  elif have wget; then
    wget -O "$destination" "$url"
  else
    die "curl or wget is required to download Control Bar Pro"
  fi
}

parse_args() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --resolution)
        [ "$#" -ge 2 ] || die "--resolution requires a value"
        RESOLUTION="$2"
        shift 2
        ;;
      --version)
        [ "$#" -ge 2 ] || die "--version requires a value"
        VERSION="$2"
        shift 2
        ;;
      --zip)
        [ "$#" -ge 2 ] || die "--zip requires a path"
        CONTROLBAR_ZIP="$2"
        shift 2
        ;;
      --url)
        [ "$#" -ge 2 ] || die "--url requires a URL"
        CONTROLBAR_URL="$2"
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
        DOWNLOAD_CONTROLBAR=0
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

resolution_suffix() {
  case "$RESOLUTION" in
    1280x720) printf '720' ;;
    1600x900) printf '900' ;;
    1920x1080) printf '1080' ;;
    2560x1440) printf '1440' ;;
    3840x2160) printf '2160' ;;
    *) die "unsupported resolution: $RESOLUTION" ;;
  esac
}

controlbar_filename() {
  printf 'ControlBarProZH_v%s_%s.zip' "$VERSION" "$RESOLUTION"
}

controlbar_url() {
  if [ -n "$CONTROLBAR_URL" ]; then
    printf '%s\n' "$CONTROLBAR_URL"
  else
    printf '%s/%s/%s\n' "${DOWNLOAD_BASE_URL%/}" "$VERSION" "$(controlbar_filename)"
  fi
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
    BACKUP_DIR="$GAME_DIR/controlbarpro-backups"
  fi
}

find_local_zip() {
  local expected="$DOWNLOAD_DIR/$(controlbar_filename)"

  if [ -n "$CONTROLBAR_ZIP" ]; then
    return 0
  fi

  if [ -f "$expected" ]; then
    CONTROLBAR_ZIP="$expected"
  fi
}

download_zip() {
  local url
  local destination

  [ "$DOWNLOAD_CONTROLBAR" -eq 1 ] || return 1

  mkdir -p "$DOWNLOAD_DIR"
  url="$(controlbar_url)"
  destination="$DOWNLOAD_DIR/$(controlbar_filename)"

  log "downloading Control Bar Pro"
  log "source: $url"
  log "output: $destination"
  download_url_to_file "$url" "$destination"
  CONTROLBAR_ZIP="$destination"
}

require_zip() {
  find_local_zip

  if [ -z "$CONTROLBAR_ZIP" ]; then
    if download_zip; then
      return 0
    fi
    die "no Control Bar Pro ZIP found; pass --zip PATH or allow download"
  fi

  [ -f "$CONTROLBAR_ZIP" ] || die "Control Bar Pro ZIP not found: $CONTROLBAR_ZIP"
  unzip -t "$CONTROLBAR_ZIP" >/dev/null || die "ZIP failed integrity check: $CONTROLBAR_ZIP"
}

extract_zip() {
  local extract_dir="$1"

  unzip -q "$CONTROLBAR_ZIP" -d "$extract_dir"
}

install_files() {
  local tmp_dir=""
  local suffix
  local src
  local dest
  local timestamp
  local -a files

  trap 'if [ -n "${tmp_dir:-}" ]; then rm -rf "$tmp_dir"; fi' RETURN

  require_game_dir
  require_zip

  suffix="$(resolution_suffix)"
  files=(
    "340_ControlBarPro${suffix}ZH.big"
    "340_ControlBarProArt${suffix}ZH.big"
    "340_ControlBarProData${suffix}ZH.big"
    "340_ControlBarProZH.big"
  )

  log "game directory: $GAME_DIR"
  log "Control Bar Pro ZIP: $CONTROLBAR_ZIP"
  log "ZIP SHA256: $(sha256sum "$CONTROLBAR_ZIP" | awk '{ print $1 }')"

  tmp_dir="$(mktemp -d /tmp/controlbarpro-install.XXXXXX)"
  extract_zip "$tmp_dir"

  for src_name in "${files[@]}"; do
    src="$(find "$tmp_dir" -type f -name "$src_name" | head -n 1)"
    [ -n "$src" ] || die "$src_name was not found in $CONTROLBAR_ZIP"
  done

  if [ "$DRY_RUN" -eq 1 ]; then
    for src_name in "${files[@]}"; do
      log "dry-run: would install $src_name to $GAME_DIR/$src_name"
    done
    return 0
  fi

  timestamp="$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$BACKUP_DIR"

  for src_name in "${files[@]}"; do
    src="$(find "$tmp_dir" -type f -name "$src_name" | head -n 1)"
    dest="$GAME_DIR/$src_name"

    if [ -f "$dest" ] && cmp -s "$src" "$dest" && [ "$FORCE" -eq 0 ]; then
      log "$src_name already matches; skipping"
      continue
    fi

    if [ -f "$dest" ]; then
      cp -a "$dest" "$BACKUP_DIR/$src_name.$timestamp.bak"
      log "backed up existing $src_name"
    fi

    cp -f "$src" "$dest"
    log "installed $src_name"
  done
}

main() {
  parse_args "$@"
  have unzip || die "unzip is required"
  have sha256sum || die "sha256sum is required"
  install_files
}

main "$@"
