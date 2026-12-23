#!/usr/bin/env bash
#
# ISP Management Solution - bootstrap installer
# Downloads the package from GitHub, opens the password-protected .rar in a
# temporary folder, runs the installer, then deletes the temporary folder.
#
# Run it ON THE ISP SERVER (the Ubuntu machine), as root:
#
#     curl -fsSL https://raw.githubusercontent.com/dcfiberinet/ispmsfull/main/ispmsfull.sh | sudo bash
#
#   or download it first, then run:
#
#     sudo bash ispmansol.sh
#
# On a terminal the installer asks only: Dashboard port, Local Address, Client Portal port and
# Media Server port, then shows a progress bar for each stage. The install folder is not asked or shown.
#
# Optional settings (put them after sudo):
#     COMPILE=1        compile the program on this server (no readable source) and turn the machine lock on
#                        curl -fsSL .../ispmansol.sh | sudo COMPILE=1 bash
#     VERBOSE=1        show every step and package message (for troubleshooting)
#     INSTALL_ARGS="8080 /opt/ispdash ispdash"
#                      advanced: pass port / folder / service name straight to install.sh
#                      (this skips the questions and shows the detailed output)
#     RAR_PASSWORD=... give the package password ahead of time instead of being asked
#
set -euo pipefail

# ============================ settings ============================
# The GitHub repository that holds the release.
REPO="${REPO:-dcfiberinet/ispmsfull}"

# Leave PKG_URL empty to pick the .rar from the repo's latest release.
# Or set it to a direct .rar link (a release asset, or a raw file in the repo).
PKG_URL="${PKG_URL:-}"

# Only needed if the repo is PRIVATE: a GitHub token with read access.
GITHUB_TOKEN="${GITHUB_TOKEN:-}"

# Advanced: passed straight to install.sh (e.g. "8080 /opt/ispdash ispdash"). Empty = the short questions.
INSTALL_ARGS="${INSTALL_ARGS:-}"
# ==================================================================

say(){ printf '\n\033[1;36m==>\033[0m %s\n' "$*"; }
die(){ printf '\n\033[1;31mError:\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "Please run as root, e.g.  sudo bash $0   (or  curl ... | sudo bash )"

# Is there a real terminal to ask questions on? (works even when this script is piped from curl)
if ( exec 3<>/dev/tty ) 2>/dev/null; then HAS_TTY=1; else HAS_TTY=0; fi

AUTH=()
[ -n "$GITHUB_TOKEN" ] && AUTH=(-H "Authorization: Bearer $GITHUB_TOKEN")

# ---- temporary folder, always wiped on exit (success or failure) ----
TMP="$(mktemp -d /tmp/ispman-pkg.XXXXXX)"
LOG="$TMP/setup.log"; : > "$LOG"
cleanup(){
  local rc=$?
  rm -rf -- "$TMP"
  if [ "$rc" -ne 0 ]; then
    printf '\n\033[1;31mStopped before finishing.\033[0m Temporary files were deleted. You can run this again.\n' >&2
  fi
}
trap cleanup EXIT

# run a command quietly; VERBOSE=1 shows everything
quiet(){
  if [ "${VERBOSE:-0}" = "1" ]; then "$@"; return; fi
  "$@" >>"$LOG" 2>&1
}
show_log_tail(){ if [ -s "$LOG" ]; then printf '\nRecent details:\n' >&2; tail -n 20 "$LOG" >&2; fi; }

printf '\n  ISP Management Solution - getting the package\n'

# ---------- apt helpers (Ubuntu/Debian) ----------
# A local mirror (for example ph.archive.ubuntu.com) is sometimes half-way through a sync: apt update then ends with
# "File has unexpected size ... Mirror sync in progress?" and "Some index files failed to download". When only
# app-store metadata (DEP-11 / command-not-found / translations) failed, nothing we install needs it, so carry on.
# When a needed package still cannot be downloaded, try once more from the main Ubuntu/Debian server through a
# temporary source list in the temp folder. The server's own /etc/apt sources are never changed by this script.
export DEBIAN_FRONTEND=noninteractive
APT_OUT="$TMP/apt-last.log"
# apt_meta_only LOG: true when every failed download in LOG is optional metadata
apt_meta_only(){
  local failed
  failed="$(grep -E '^(Err:|E: Failed to fetch)' "$1" 2>/dev/null || true)"
  [ -n "$failed" ] || return 1
  ! printf '%s\n' "$failed" | grep -viqE 'DEP-11|/dep11/|/cnf/|Commands-|Translation-|/i18n/|icons-[0-9]'
}
# apt_run ARGS...: apt-get, output to the log (screen with VERBOSE=1), last output kept in APT_OUT
apt_run(){
  local rc
  set +e
  if [ "${VERBOSE:-0}" = "1" ]; then apt-get "$@" 2>&1 | tee "$APT_OUT"; rc=${PIPESTATUS[0]}
  else apt-get "$@" >"$APT_OUT" 2>&1; rc=$?; fi
  set -e
  cat "$APT_OUT" >> "$LOG" 2>/dev/null || true
  return "$rc"
}
# apt_update [EXTRA_OPTS...]: refresh package lists; succeeds when only optional metadata failed
apt_update(){
  apt_run "$@" update -y && return 0
  if apt_meta_only "$APT_OUT"; then
    [ "${VERBOSE:-0}" = "1" ] && printf '    (some optional app-store data could not be refreshed; not needed, carrying on)\n'
    return 0
  fi
  return 1
}
# alt_sources: write a temporary source list for the main Ubuntu/Debian server; sets ALT_OPTS. Fails on other systems.
ALT_OPTS=()
alt_sources(){
  [ -r /etc/os-release ] || return 1
  local ID="" ID_LIKE="" VERSION_CODENAME="" UBUNTU_CODENAME="" cn arch base sec
  # shellcheck disable=SC1091
  . /etc/os-release
  arch="$(dpkg --print-architecture 2>/dev/null || echo amd64)"
  mkdir -p "$TMP/alt.d" "$TMP/alt-lists/partial"
  if [ "$ID" = ubuntu ] || [ -n "$UBUNTU_CODENAME" ] || printf '%s' "$ID_LIKE" | grep -qw ubuntu; then
    cn="${UBUNTU_CODENAME:-$VERSION_CODENAME}"; [ -n "$cn" ] || return 1
    case "$arch" in amd64|i386) base="http://archive.ubuntu.com/ubuntu"; sec="http://security.ubuntu.com/ubuntu";;
                    *) base="http://ports.ubuntu.com/ubuntu-ports"; sec="$base";; esac
    printf 'deb %s %s main universe multiverse\ndeb %s %s-updates main universe multiverse\ndeb %s %s-security main universe multiverse\n' \
      "$base" "$cn" "$base" "$cn" "$sec" "$cn" > "$TMP/alt.list"
  elif [ "$ID" = debian ] || printf '%s' "$ID_LIKE" | grep -qw debian; then
    cn="$VERSION_CODENAME"; [ -n "$cn" ] || return 1
    printf 'deb http://deb.debian.org/debian %s main contrib non-free non-free-firmware\ndeb http://deb.debian.org/debian %s-updates main contrib non-free non-free-firmware\n' \
      "$cn" "$cn" > "$TMP/alt.list"
  else
    return 1
  fi
  ALT_OPTS=(-o "Dir::Etc::SourceList=$TMP/alt.list" -o "Dir::Etc::SourceParts=$TMP/alt.d" -o "Dir::State::Lists=$TMP/alt-lists")
}
# apt_install_any PKG...: install the first package of the list that works (each tried on its own)
apt_install_any(){
  local p
  for p in "$@"; do apt_run "${ALT_OPTS[@]+"${ALT_OPTS[@]}"}" install -y --no-install-recommends "$p" && return 0; done
  return 1
}
# apt_get_tool PKG...: update (tolerant), install; if that fails, retry from the main server once
apt_get_tool(){
  ALT_OPTS=()
  apt_update || true
  apt_install_any "$@" && return 0
  if alt_sources; then
    printf '    The local package mirror did not have it; trying the main server\n'
    apt_update "${ALT_OPTS[@]}" || true
    apt_install_any "$@" && { ALT_OPTS=(); return 0; }
  fi
  ALT_OPTS=()
  return 1
}

# ---- make sure a downloader is present ----
if command -v curl >/dev/null 2>&1; then DL=curl
elif command -v wget >/dev/null 2>&1; then DL=wget
else
  say "Installing curl"
  if command -v apt-get >/dev/null 2>&1; then
    apt_get_tool curl || { show_log_tail; die "Could not install curl."; }
  else die "Please install curl or wget first."; fi
  DL=curl
fi
fetch(){  # fetch URL OUTFILE   (OUTFILE "-" = print)
  if [ "$DL" = curl ]; then curl -fsSL "${AUTH[@]+"${AUTH[@]}"}" -o "$2" "$1"
  else
    local wa=(); [ -n "$GITHUB_TOKEN" ] && wa=(--header="Authorization: Bearer $GITHUB_TOKEN")
    wget -q "${wa[@]+"${wa[@]}"}" -O "$2" "$1"
  fi
}

# ---- make sure we can open .rar files ----
have_rar(){ command -v unrar >/dev/null 2>&1 || command -v 7zz >/dev/null 2>&1 || command -v 7z >/dev/null 2>&1; }
if ! have_rar; then
  say "Installing RAR support"
  if command -v apt-get >/dev/null 2>&1; then
    apt_get_tool unrar 7zip-rar p7zip-rar || true
  elif command -v dnf >/dev/null 2>&1; then quiet dnf install -y unrar || quiet dnf install -y p7zip p7zip-plugins || true
  elif command -v yum >/dev/null 2>&1; then quiet yum install -y unrar || quiet yum install -y p7zip p7zip-plugins || true
  elif command -v zypper >/dev/null 2>&1; then quiet zypper --non-interactive install unrar || quiet zypper --non-interactive install 7zip || true
  elif command -v pacman >/dev/null 2>&1; then quiet pacman -Sy --noconfirm unrar || quiet pacman -S --noconfirm p7zip || true
  fi
  have_rar || { show_log_tail; die "Could not install a RAR tool (unrar or 7z). Install one by hand and run again."; }
fi

# ---- work out the download URL ----
if [ -z "$PKG_URL" ]; then
  say "Finding the newest package"
  api="https://api.github.com/repos/$REPO/releases/latest"
  if [ "$DL" = curl ]; then
    rel="$(curl -fsSL "${AUTH[@]+"${AUTH[@]}"}" -H 'Accept: application/vnd.github+json' "$api" 2>/dev/null || true)"
  else
    rel="$(fetch "$api" - 2>/dev/null || true)"
  fi
  PKG_URL="$(printf '%s' "$rel" \
            | grep -o '"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]*\.rar"' | head -1 \
            | sed 's/.*"\(https\?:\/\/[^"]*\)"$/\1/' || true)"
  [ -n "$PKG_URL" ] || die "No .rar package found in the latest release (check the release, and GITHUB_TOKEN if the repo is private)."
fi

# ---- download ----
say "Downloading the package"
PKG="$TMP/package.rar"
fetch "$PKG_URL" "$PKG" || die "Download failed. Check the internet connection and the release, then run this again."

# ---- sanity: is it really a .rar? ----
magic="$(head -c4 "$PKG" 2>/dev/null || true)"
if [ "$magic" != "Rar!" ]; then
  if head -c2 "$PKG" 2>/dev/null | grep -q 'PK'; then
    die "That file is a .zip, not a password-protected .rar. Point PKG_URL at the .rar package."
  fi
  die "The downloaded file is not a .rar package (wrong URL, a private repo without a token, or a changed file name)."
fi
printf '    Downloaded %s KB\n' "$(( $(wc -c < "$PKG") / 1024 ))"

# ---- ask for the password and open the package (up to 3 tries) ----
EXD="$TMP/files"; mkdir -p "$EXD"
got=0
for try in 1 2 3; do
  if [ -n "${RAR_PASSWORD:-}" ] && [ "$try" -eq 1 ]; then
    PW="$RAR_PASSWORD"
  elif [ "$HAS_TTY" -eq 1 ]; then
    printf '\n  Enter the package password: ' >/dev/tty
    read -rs PW </dev/tty || PW=""
    printf '\n' >/dev/tty
  else
    die "No terminal to read the password from. Re-run with RAR_PASSWORD=yourpassword set, or download the script first and run it directly."
  fi
  [ -n "$PW" ] || { [ "$HAS_TTY" -eq 1 ] && printf '  No password entered.\n' > /dev/tty; continue; }

  say "Opening the package"
  rm -rf "${EXD:?}/"* 2>/dev/null || true
  # x = keep folders (static/leaflet must stay beside install.sh)
  if command -v unrar >/dev/null 2>&1; then
    unrar x -y -o+ -p"$PW" -inul "$PKG" "$EXD/" >/dev/null 2>&1 || true
  else
    SZ="$(command -v 7zz || command -v 7z)"
    "$SZ" x -y -p"$PW" -o"$EXD" "$PKG" >/dev/null 2>&1 || true
  fi

  # A correct password opens files; a wrong one opens nothing.
  if [ -n "$(find "$EXD" -mindepth 1 -print -quit 2>/dev/null)" ]; then got=1; break; fi
  msg="  That password did not work (attempt $try of 3)."
  if [ "$HAS_TTY" -eq 1 ]; then printf '%s\n' "$msg" >/dev/tty; else printf '%s\n' "$msg" >&2; fi
done
[ "$got" -eq 1 ] || die "Could not open the package. The password may be wrong, or the RAR tool cannot read this archive."
# clear the password from memory
PW=""; unset PW RAR_PASSWORD 2>/dev/null || true

# ---- if the files were wrapped in a .zip, unpack that too ----
if ! find "$EXD" -name install.sh -print -quit 2>/dev/null | grep -q .; then
  Z="$(find "$EXD" -name '*.zip' -print -quit 2>/dev/null || true)"
  if [ -n "$Z" ]; then
    UZD="$EXD/_unzipped"; mkdir -p "$UZD"
    if command -v unzip >/dev/null 2>&1; then unzip -o -q "$Z" -d "$UZD" >>"$LOG" 2>&1 || true
    elif command -v 7z   >/dev/null 2>&1; then 7z  x -y -o"$UZD" "$Z" >/dev/null 2>&1 || true
    elif command -v 7zz  >/dev/null 2>&1; then 7zz x -y -o"$UZD" "$Z" >/dev/null 2>&1 || true
    elif command -v python3 >/dev/null 2>&1; then python3 -m zipfile -e "$Z" "$UZD" >/dev/null 2>&1 || true
    elif command -v apt-get >/dev/null 2>&1; then
      { quiet apt-get install -y unzip && unzip -o -q "$Z" -d "$UZD" >>"$LOG" 2>&1; } || true
    fi
  fi
fi

# ---- find install.sh ----
INSTALL_SH="$(find "$EXD" -name install.sh | head -1)"
[ -n "$INSTALL_SH" ] || die "The package opened, but install.sh was not found inside it."
SRCDIR="$(dirname "$INSTALL_SH")"
chmod +x "$INSTALL_SH"
# install.sh copies Leaflet (the map) from static/leaflet beside it; say so if the package was made without folders
if [ ! -s "$SRCDIR/static/leaflet/leaflet.js" ]; then
  printf '    Note: this package has no static/leaflet folder, so the installer will download the map files.\n'
fi

# ---- run the installer ----
# install.sh shows its short questions and progress bars only when it gets no arguments and its input is a
# terminal. When this script is piped from curl, its input is the pipe, so give install.sh the terminal itself.
ARGS=()
[ -n "$INSTALL_ARGS" ] && read -r -a ARGS <<< "$INSTALL_ARGS"
set +e
if [ "$HAS_TTY" -eq 1 ]; then
  ( cd "$SRCDIR" && ./install.sh "${ARGS[@]+"${ARGS[@]}"}" ) </dev/tty
else
  ( cd "$SRCDIR" && ./install.sh "${ARGS[@]+"${ARGS[@]}"}" )
fi
rc=$?
set -e
[ "$rc" -eq 0 ] || exit "$rc"
# the EXIT trap removes the temporary files
