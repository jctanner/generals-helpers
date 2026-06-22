#!/usr/bin/env bash
set -euo pipefail

# Installs or repairs Generals Online for the Steam release of C&C Generals
# Zero Hour. This script is intentionally biased toward this workstation's
# working setup: Steam and Protontricks may both be Flatpak apps, Zero Hour may
# live under Flatpak Steam's hidden ~/.var tree, and the Windows installer file
# picker may start in C:\users\steamuser where hidden Linux paths are awkward to
# browse.
#
# The script therefore:
# - discovers native or Flatpak Steam libraries for app 2732960;
# - discovers host or Flatpak protontricks-launch;
# - downloads the current official GeneralsOnline_setup*.exe when needed;
# - creates visible shortcuts/symlinks to the game directory; and
# - pre-seeds the Inno Setup installer with /DIR=<Wine-visible game dir>.
#
# If the installer still asks for Generals.exe, use the Wine-profile shortcut:
#   C:\users\steamuser\GeneralsZeroHour\Generals.exe

APPID="${APPID:-2732960}"
if [ "${GAME_DIR+x}" ]; then
  GAME_DIR_SET=1
fi
STEAM_ROOT="${STEAM_ROOT:-}"
STEAMAPPS_DIR="$STEAM_ROOT/steamapps"
COMMON_DIR="$STEAMAPPS_DIR/common"
MANIFEST="$STEAMAPPS_DIR/appmanifest_${APPID}.acf"
DEFAULT_INSTALL_DIR_NAME="Command & Conquer Generals - Zero Hour"
GAME_DIR="${GAME_DIR:-$COMMON_DIR/$DEFAULT_INSTALL_DIR_NAME}"
PREFIX_DIR="$STEAMAPPS_DIR/compatdata/$APPID/pfx"
VISIBLE_LINK="${VISIBLE_LINK:-$HOME/GeneralsZeroHour}"
LAUNCHER_SCRIPT="${LAUNCHER_SCRIPT:-$HOME/bin/generals-online-windowed}"
DESKTOP_FILE="${DESKTOP_FILE:-$HOME/.local/share/applications/generals-online-windowed.desktop}"
PROTONTRICKS_LAUNCH="${PROTONTRICKS_LAUNCH:-protontricks-launch}"
PROTONTRICKS_MODE=""
PROFILE_LINK_NAME="${PROFILE_LINK_NAME:-GeneralsZeroHour}"
if [ "${INSTALLER_URL+x}" ]; then
  INSTALLER_URL_SET=1
else
  INSTALLER_URL="https://cdn.playgenerals.online/GeneralsOnline_setup_042826_QFE5_EAC.exe"
  INSTALLER_URL_SET=0
fi
DOWNLOAD_PAGE_URL="${DOWNLOAD_PAGE_URL:-https://www.playgenerals.online/}"
DOWNLOAD_DIR="${DOWNLOAD_DIR:-$HOME/Downloads}"
XRES="${XRES:-3840}"
YRES="${YRES:-2160}"

INSTALLER=""
INSTALLER_SET=0
INSTALLER_EXTRA_ARGS=()
SKIP_PACKAGES=0
SKIP_INSTALLER=0
DOWNLOAD_INSTALLER=1
CREATE_DESKTOP=1

usage() {
  cat <<USAGE
Usage: $0 [options]

Install or repair Generals Online for Steam Zero Hour app $APPID.

Options:
  --installer PATH        Generals Online setup .exe to run in the Proton prefix.
                          If omitted, the newest ~/Downloads/GeneralsOnline_setup*.exe is used.
  --installer-url URL     Download URL to use when no installer is found.
                          Supplying this disables official-page discovery.
  --download-page URL     Page to inspect for the current installer URL.
                          Default: $DOWNLOAD_PAGE_URL
  --download-dir DIR      Directory for downloaded installer. Default: $DOWNLOAD_DIR.
  --no-download           Do not download the installer when no local copy is found.
  --installer-arg ARG     Extra argument passed to the Windows installer. Repeatable.
  --skip-packages         Do not offer to install missing host packages with dnf.
  --skip-installer        Do not run the Generals Online installer; only create symlink/launchers.
  --no-desktop            Do not create ~/.local/share/applications desktop launcher.
  --xres WIDTH            Windowed launch width. Default: $XRES.
  --yres HEIGHT           Windowed launch height. Default: $YRES.
  -h, --help              Show this help.

Environment overrides:
  STEAM_ROOT, GAME_DIR, VISIBLE_LINK, LAUNCHER_SCRIPT, DESKTOP_FILE,
  PROTONTRICKS_LAUNCH, PROFILE_LINK_NAME, INSTALLER_URL, DOWNLOAD_PAGE_URL,
  DOWNLOAD_DIR, XRES, YRES

Prerequisites:
  1. Install Steam.
  2. Install "Command & Conquer Generals Zero Hour" in Steam.
  3. Select "Proton - Experimental" for compatibility.
  4. Download the official Generals Online installer from https://www.playgenerals.online/.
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

confirm() {
  local prompt="$1"
  local answer

  printf '%s [y/N] ' "$prompt"
  read -r answer
  case "$answer" in
    y|Y|yes|YES) return 0 ;;
    *) return 1 ;;
  esac
}

parse_args() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --installer)
        [ "$#" -ge 2 ] || die "--installer requires a path"
        INSTALLER="$2"
        INSTALLER_SET=1
        shift 2
        ;;
      --installer-url)
        [ "$#" -ge 2 ] || die "--installer-url requires a URL"
        INSTALLER_URL="$2"
        INSTALLER_URL_SET=1
        shift 2
        ;;
      --download-page)
        [ "$#" -ge 2 ] || die "--download-page requires a URL"
        DOWNLOAD_PAGE_URL="$2"
        shift 2
        ;;
      --download-dir)
        [ "$#" -ge 2 ] || die "--download-dir requires a directory"
        DOWNLOAD_DIR="$2"
        shift 2
        ;;
      --no-download)
        DOWNLOAD_INSTALLER=0
        shift
        ;;
      --installer-arg)
        [ "$#" -ge 2 ] || die "--installer-arg requires an argument"
        INSTALLER_EXTRA_ARGS+=("$2")
        shift 2
        ;;
      --skip-packages)
        SKIP_PACKAGES=1
        shift
        ;;
      --skip-installer)
        SKIP_INSTALLER=1
        shift
        ;;
      --no-desktop)
        CREATE_DESKTOP=0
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

maybe_install_packages() {
  local missing=()
  local steam_is_flatpak=0

  if flatpak_app_installed com.valvesoftware.Steam; then
    steam_is_flatpak=1
  fi

  if ! have steam && [ "$steam_is_flatpak" -eq 0 ]; then
    missing+=("steam")
  fi

  if ! detect_protontricks_launcher; then
    missing+=("protontricks")
  fi

  if [ "${#missing[@]}" -eq 0 ]; then
    return 0
  fi

  warn "missing command(s): ${missing[*]}"

  if [ "$steam_is_flatpak" -eq 1 ] && ! detect_protontricks_launcher; then
    warn "Steam is installed as Flatpak; Flatpak Protontricks is usually the better match:"
    warn "  flatpak install flathub com.github.Matoking.protontricks"
  fi

  if [ "$SKIP_PACKAGES" -eq 1 ]; then
    die "install missing package(s), then rerun this script"
  fi

  have dnf || die "dnf is unavailable; install ${missing[*]} manually"

  if confirm "Install missing package(s) with sudo dnf now?"; then
    sudo dnf install -y "${missing[@]}"
  else
    die "cannot continue without ${missing[*]}"
  fi
}

read_manifest_install_dir() {
  if [ ! -f "$MANIFEST" ]; then
    return 0
  fi

  awk -F '"' '/"installdir"/ { print $4; exit }' "$MANIFEST"
}

set_steam_paths() {
  STEAMAPPS_DIR="$STEAM_ROOT/steamapps"
  COMMON_DIR="$STEAMAPPS_DIR/common"
  MANIFEST="$STEAMAPPS_DIR/appmanifest_${APPID}.acf"

  if [ -z "${GAME_DIR_SET:-}" ]; then
    GAME_DIR="$COMMON_DIR/$DEFAULT_INSTALL_DIR_NAME"
  fi

  PREFIX_DIR="$STEAMAPPS_DIR/compatdata/$APPID/pfx"
}

detect_steam_root() {
  local candidate
  local candidates=(
    "$HOME/.local/share/Steam"
    "$HOME/.steam/steam"
    "$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam"
  )

  if [ -n "$STEAM_ROOT" ]; then
    set_steam_paths
    return 0
  fi

  for candidate in "${candidates[@]}"; do
    if [ -f "$candidate/steamapps/appmanifest_${APPID}.acf" ]; then
      STEAM_ROOT="$candidate"
      set_steam_paths
      log "detected Steam root: $STEAM_ROOT"
      return 0
    fi
  done

  for candidate in "${candidates[@]}"; do
    if [ -d "$candidate/steamapps" ]; then
      STEAM_ROOT="$candidate"
      set_steam_paths
      log "detected Steam root: $STEAM_ROOT"
      return 0
    fi
  done

  STEAM_ROOT="$HOME/.local/share/Steam"
  set_steam_paths
}

resolve_game_dir() {
  local manifest_install_dir

  manifest_install_dir="$(read_manifest_install_dir || true)"
  if [ -n "$manifest_install_dir" ]; then
    GAME_DIR="$COMMON_DIR/$manifest_install_dir"
  fi
}

require_zero_hour_install() {
  detect_steam_root
  resolve_game_dir

  if [ ! -f "$MANIFEST" ]; then
    cat >&2 <<EOF
Steam app manifest was not found:
  $MANIFEST

Install "Command & Conquer Generals Zero Hour" in Steam first.
EOF
    exit 2
  fi

  if [ ! -d "$GAME_DIR" ]; then
    cat >&2 <<EOF
Steam app manifest exists, but the game directory was not found:
  $GAME_DIR

Open Steam, verify the Zero Hour install, then rerun this script.
EOF
    exit 2
  fi

  if [ ! -d "$PREFIX_DIR" ]; then
    cat >&2 <<EOF
The Proton prefix was not found:
  $PREFIX_DIR

Launch Zero Hour once with Proton Experimental so Steam creates the prefix, then rerun this script.
EOF
    exit 2
  fi
}

find_installer() {
  local newest

  if [ -n "$INSTALLER" ]; then
    return 0
  fi

  newest="$(find "$DOWNLOAD_DIR" -maxdepth 1 -type f -name 'GeneralsOnline_setup*.exe' -printf '%T@ %p\n' 2>/dev/null | sort -nr | awk 'NR == 1 { sub(/^[^ ]+ /, ""); print }')"
  if [ -n "$newest" ]; then
    INSTALLER="$newest"
  fi
}

installer_filename_from_url() {
  local url_path

  url_path="${INSTALLER_URL%%\?*}"
  basename "$url_path"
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

discover_installer_url() {
  local discovered

  if [ "$INSTALLER_URL_SET" -eq 1 ]; then
    return 0
  fi

  log "checking official Generals Online download page"
  discovered="$(
    fetch_url_to_stdout "$DOWNLOAD_PAGE_URL" \
      | grep -Eo 'https://cdn\.playgenerals\.online/[^"'"'"' <>]+GeneralsOnline_setup[^"'"'"' <>]+\.exe' \
      | sort -Vr \
      | head -n 1
  )" || true

  if [ -n "$discovered" ]; then
    INSTALLER_URL="$discovered"
    INSTALLER_URL_SET=1
    log "discovered installer URL: $INSTALLER_URL"
    return 0
  fi

  warn "could not discover installer URL from $DOWNLOAD_PAGE_URL; falling back to $INSTALLER_URL"
}

download_installer() {
  local filename
  local destination

  if [ "$DOWNLOAD_INSTALLER" -eq 0 ]; then
    return 1
  fi

  discover_installer_url

  filename="$(installer_filename_from_url)"
  if [ -z "$filename" ] || [ "$filename" = "/" ] || [ "$filename" = "." ]; then
    filename="GeneralsOnline_setup.exe"
  fi

  mkdir -p "$DOWNLOAD_DIR"
  destination="$DOWNLOAD_DIR/$filename"

  log "downloading Generals Online installer"
  log "source: $INSTALLER_URL"
  log "output: $destination"

  if have curl; then
    curl -fL --retry 3 --output "$destination" "$INSTALLER_URL"
  elif have wget; then
    wget -O "$destination" "$INSTALLER_URL"
  else
    die "curl or wget is required to download the installer"
  fi

  INSTALLER="$destination"
}

require_installer() {
  local expected_filename
  local expected_path

  if [ "$SKIP_INSTALLER" -eq 1 ]; then
    return 0
  fi

  if [ "$INSTALLER_SET" -eq 1 ]; then
    [ -f "$INSTALLER" ] || die "installer does not exist: $INSTALLER"
    return 0
  fi

  if [ "$DOWNLOAD_INSTALLER" -eq 1 ]; then
    discover_installer_url
  fi

  find_installer

  if [ -z "$INSTALLER" ]; then
    if download_installer; then
      return 0
    fi

    cat >&2 <<EOF
No Generals Online installer was found.

Download the official installer from:
  https://www.playgenerals.online/

Then rerun:
  $0 --installer /path/to/GeneralsOnline_setup_*.exe

Or let this script download it:
  $0
EOF
    exit 2
  fi

  if [ "$DOWNLOAD_INSTALLER" -eq 1 ]; then
    expected_filename="$(installer_filename_from_url)"
    expected_path="$DOWNLOAD_DIR/$expected_filename"

    if [ -f "$expected_path" ]; then
      INSTALLER="$expected_path"
    elif [ "$(basename "$INSTALLER")" != "$expected_filename" ]; then
      warn "newer official installer appears to be available: $expected_filename"
      download_installer
      return 0
    fi
  fi

  [ -f "$INSTALLER" ] || die "installer does not exist: $INSTALLER"
}

create_visible_link() {
  if [ -L "$VISIBLE_LINK" ]; then
    local target
    target="$(readlink "$VISIBLE_LINK")"
    if [ "$target" = "$GAME_DIR" ]; then
      log "visible game symlink already exists: $VISIBLE_LINK -> $GAME_DIR"
      return 0
    fi
    die "$VISIBLE_LINK already points to $target; move it aside or set VISIBLE_LINK"
  fi

  if [ -e "$VISIBLE_LINK" ]; then
    die "$VISIBLE_LINK already exists and is not a symlink; move it aside or set VISIBLE_LINK"
  fi

  ln -s "$GAME_DIR" "$VISIBLE_LINK"
  log "created visible game symlink: $VISIBLE_LINK -> $GAME_DIR"
}

profile_link_path() {
  printf '%s/drive_c/users/steamuser/%s' "$PREFIX_DIR" "$PROFILE_LINK_NAME"
}

create_profile_link() {
  local link
  local target

  link="$(profile_link_path)"

  if [ -L "$link" ]; then
    target="$(readlink "$link")"
    if [ "$target" = "$GAME_DIR" ]; then
      log "Wine profile game symlink already exists: $link -> $GAME_DIR"
      return 0
    fi
    die "$link already points to $target; move it aside or set PROFILE_LINK_NAME"
  fi

  if [ -e "$link" ]; then
    die "$link already exists and is not a symlink; move it aside or set PROFILE_LINK_NAME"
  fi

  ln -s "$GAME_DIR" "$link"
  log "created Wine profile game symlink: $link -> $GAME_DIR"
}

wine_z_path() {
  local path="$1"

  printf 'Z:%s' "${path//\//\\}"
}

wine_game_dir_path() {
  local link
  local target
  local drive
  local drive_letter
  local rel

  if [ -e "$(profile_link_path)" ]; then
    printf 'C:\\users\\steamuser\\%s' "$PROFILE_LINK_NAME"
    return 0
  fi

  for link in "$PREFIX_DIR"/dosdevices/[a-z]:; do
    [ -L "$link" ] || continue
    target="$(readlink "$link")"

    if [ "$GAME_DIR" = "$target" ]; then
      drive="$(basename "$link")"
      drive_letter="$(printf '%s' "${drive%:}" | tr '[:lower:]' '[:upper:]')"
      printf '%s:' "$drive_letter"
      return 0
    fi

    case "$GAME_DIR" in
      "$target"/*)
        rel="${GAME_DIR#"$target"/}"
        drive="$(basename "$link")"
        drive_letter="$(printf '%s' "${drive%:}" | tr '[:lower:]' '[:upper:]')"
        printf '%s:\\%s' "$drive_letter" "${rel//\//\\}"
        return 0
        ;;
    esac
  done

  wine_z_path "$VISIBLE_LINK"
}

installer_args() {
  local wine_game_dir

  wine_game_dir="$(wine_game_dir_path)"
  printf '%s\n' "/DIR=$wine_game_dir"

  if [ "${#INSTALLER_EXTRA_ARGS[@]}" -gt 0 ]; then
    printf '%s\n' "${INSTALLER_EXTRA_ARGS[@]}"
  fi
}

run_generals_online_installer() {
  local -a args

  if [ "$SKIP_INSTALLER" -eq 1 ]; then
    log "skipping Generals Online installer"
    return 0
  fi

  log "running Generals Online installer in Steam Proton prefix"
  log "when asked for Generals.exe, use: $(wine_game_dir_path)\\Generals.exe"
  log "preseeding installer directory: $(wine_game_dir_path)"
  mapfile -t args < <(installer_args)
  run_protontricks_launch "$INSTALLER" "${args[@]}"
}

run_protontricks_launch() {
  if [ -z "$PROTONTRICKS_MODE" ]; then
    detect_protontricks_launcher || die "protontricks-launch is unavailable"
  fi

  case "$PROTONTRICKS_MODE" in
    host)
      "$PROTONTRICKS_LAUNCH" --appid "$APPID" "$@"
      ;;
    flatpak)
      flatpak run --command=protontricks-launch com.github.Matoking.protontricks --appid "$APPID" "$@"
      ;;
    *)
      die "unknown Protontricks mode: $PROTONTRICKS_MODE"
      ;;
  esac
}

launcher_exec_command() {
  case "$PROTONTRICKS_MODE" in
    host)
      printf '%q --appid %q' "$PROTONTRICKS_LAUNCH" "$APPID"
      ;;
    flatpak)
      printf 'flatpak run --command=protontricks-launch com.github.Matoking.protontricks --appid %q' "$APPID"
      ;;
    *)
      die "unknown Protontricks mode: $PROTONTRICKS_MODE"
      ;;
  esac
}

write_launcher_script() {
  mkdir -p "$(dirname "$LAUNCHER_SCRIPT")"
  detect_protontricks_launcher || die "protontricks-launch is unavailable"

  cat >"$LAUNCHER_SCRIPT" <<EOF
#!/usr/bin/env bash
set -euo pipefail

export __NV_PRIME_RENDER_OFFLOAD=1
export __GLX_VENDOR_LIBRARY_NAME=nvidia
export __VK_LAYER_NV_optimus=NVIDIA_only

exec $(launcher_exec_command) \\
  "$GAME_DIR/GeneralsOnlineZH_60.exe" \\
  -win -xres $XRES -yres $YRES
EOF

  chmod +x "$LAUNCHER_SCRIPT"
  log "wrote launcher script: $LAUNCHER_SCRIPT"
}

write_desktop_file() {
  if [ "$CREATE_DESKTOP" -eq 0 ]; then
    return 0
  fi

  mkdir -p "$(dirname "$DESKTOP_FILE")"

  cat >"$DESKTOP_FILE" <<EOF
[Desktop Entry]
Type=Application
Name=Generals Online Windowed
Comment=Launch Generals Online for Command & Conquer Generals Zero Hour
Exec=$LAUNCHER_SCRIPT
Terminal=false
Categories=Game;
EOF

  chmod 0644 "$DESKTOP_FILE"
  log "wrote desktop launcher: $DESKTOP_FILE"
}

print_summary() {
  cat <<EOF

Done.

Launch manually:
  $LAUNCHER_SCRIPT

Useful checks:
  nvidia-smi
  ps -eo pid,ppid,stat,comm,args | rg -i '2732960|generals|game\\.dat|proton|wine|GeneralsOnline'
EOF
}

main() {
  parse_args "$@"
  maybe_install_packages
  require_zero_hour_install
  require_installer
  create_visible_link
  create_profile_link
  run_generals_online_installer
  write_launcher_script
  write_desktop_file
  print_summary
}

main "$@"
