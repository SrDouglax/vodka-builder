#!/usr/bin/env bash
# Standalone entry point for a reviewed local copy or a pipe from curl.
set -Eeuo pipefail

upstream=https://github.com/skuza-oss/vodka
node_version=24.24.0
pnpm_version=11.21.0
rustup_version=1.29.3
target=x86_64-unknown-linux-gnu
step=0
work='' log='' stage='' staged=''
blue='' green='' yellow='' red='' bold='' reset=''
if [[ -t 1 && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then
    blue=$'\e[1;36m' green=$'\e[1;32m' yellow=$'\e[1;33m' red=$'\e[1;31m'
    bold=$'\e[1m' reset=$'\e[0m'
fi

begin() {
    step=$((step + 1))
    stage=$1
    printf '\n%s[%d/5]%s %s%s%s\n' "$blue" "$step" "$reset" "$bold" "$stage" "$reset"
    printf '\n[%d/5] %s\n' "$step" "$stage" >> "$log"
}
info() { printf '      %s\n' "$*"; }
ok()   { printf '  %s✓%s   %s\n' "$green" "$reset" "$*"; }
warn() { printf '  %s!%s   %s\n' "$yellow" "$reset" "$*" >&2; }
fail() { printf '  %s×%s   %s\n' "$red" "$reset" "$*" >&2; exit 1; }

finish() {
    local status=$?
    if (( status != 0 )) && [[ -n $stage ]]; then
        printf '\n%sStopped at step %s%s  %s\n' "$red" "$step" "$reset" "$stage" >&2
        if [[ -s $log ]]; then
            awk -v prefix="[$step/5] " 'seen {print} index($0, prefix) == 1 {seen=1}' "$log" | tail -n 10 >&2
            printf 'Full log  %s\n' "$log" >&2
        fi
    fi
    [[ -z $work ]] || rm -rf -- "$work"
    [[ -z $staged ]] || rm -rf -- "$staged"
}
quiet() { "$@" >> "$log" 2>&1; }
download() {
    curl -q -fsSL --retry 3 --connect-timeout 20 --proto '=https' "$1" -o "$2" 2>> "$log"
}
verified() {
    download "$1" "$2"
    local actual
    actual=$(sha256sum < "$2")
    [[ ${actual%% *} == "$3" ]] || fail "Checksum mismatch for ${2##*/}. Discarding this download."
}

check_system() {
    local tool lib
    missing=()
    for tool in git python3 tar xz gzip zip unzip make cc c++ pkg-config; do
        command -v "$tool" >/dev/null || missing+=("$tool")
    done
    if command -v python3 >/dev/null && ! python3 -c 'import sys; sys.exit(sys.version_info < (3, 10))'; then
        fail 'Python 3.10 or newer is required. Update Python before retrying.'
    fi
    for lib in gtk+-3.0 webkit2gtk-4.1 openssl librsvg-2.0; do
        pkg-config --exists "$lib" 2>/dev/null || missing+=("$lib")
    done
    pkg-config --exists ayatana-appindicator3-0.1 2>/dev/null ||
        pkg-config --exists appindicator3-0.1 2>/dev/null || missing+=(appindicator)
    [[ -f /usr/include/xdo.h ]] || missing+=(xdo.h)
}

install_system() {
    local -a packages install
    local answer family
    # shellcheck disable=SC1091
    family=$( . /etc/os-release && printf ' %s %s ' "$ID" "${ID_LIKE:-}" )
    packages=(git tar gzip zip unzip)
    case "$family" in
        *' debian '*|*' ubuntu '*)
            install=(apt-get install --no-install-recommends --no-remove --no-upgrade)
            packages+=(python3 xz-utils build-essential pkg-config libgtk-3-dev libwebkit2gtk-4.1-dev
                libxdo-dev libssl-dev libayatana-appindicator3-dev librsvg2-dev) ;;
        *' fedora '*)
            install=(dnf install)
            packages+=(python3 xz gcc gcc-c++ make pkgconf-pkg-config gtk3-devel webkit2gtk4.1-devel
                libxdo-devel openssl-devel libappindicator-gtk3-devel librsvg2-devel) ;;
        *' arch '*)
            install=(pacman -S --needed)
            packages+=(python xz base-devel gtk3 webkit2gtk-4.1 xdotool openssl libappindicator-gtk3 librsvg) ;;
        *) fail 'Install the missing build dependencies above, then rerun this command.' ;;
    esac
    info 'System packages for this build'
    if [[ ${install[0]} == apt-get ]]; then info 'sudo apt-get update'; fi
    printf '      sudo %s %s\n' "${install[*]}" "${packages[*]}"
    command -v sudo >/dev/null || fail 'Ask an administrator to install these packages, then retry.'
    printf '      Install missing packages with sudo? [y/N] ' >&2
    if ! { read -r answer < /dev/tty; } 2>/dev/null; then
        fail 'Open an interactive terminal to approve packages, or install them first.'
    fi
    [[ $answer == [yY] || $answer == [yY][eE][sS] ]] || fail 'Package installation cancelled.'
    {
        if [[ ${install[0]} == apt-get ]]; then
            sudo apt-get update
        fi
        sudo "${install[@]}" "${packages[@]}"
    } < /dev/tty
    check_system
    (( ${#missing[@]} == 0 )) || fail "Still missing ${missing[*]}. Check your distribution version."
}

recent_versions() {
    # Keep the menu optional if GitHub's public API is unavailable or rate limited.
    curl -q -fsSL --proto '=https' --max-time 8 \
        'https://api.github.com/repos/skuza-oss/vodka/releases?per_page=30' \
        -o "$work/releases.json" 2>> "$log" || return 1
    python3 - "$work/releases.json" "$tag" 2>> "$log" <<'PY'
import json, re, sys

with open(sys.argv[1], encoding="utf-8") as data:
    releases = json.load(data)
if not isinstance(releases, list):
    sys.exit(1)
seen = {sys.argv[2]}
for release in releases:
    name = release["tag_name"]
    if release["draft"] or release["prerelease"] or name in seen:
        continue
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", name):
        continue
    # The first release with linux/build-native.sh was v0.7.2.
    if tuple(map(int, name[1:].split("."))) < (0, 7, 2):
        continue
    assets = {asset["name"] for asset in release["assets"]}
    if {"SHA256SUMS.txt", "vodka-win64.zip"} <= assets:
        print(name)
        seen.add(name)
        if len(seen) == 8:
            break
PY
}

choose_version() {
    local list choice index
    local -a versions=("$tag")
    if list=$(recent_versions); then
        if [[ -n $list ]]; then mapfile -t -O 1 versions <<< "$list"; fi
    else
        warn 'Could not list older releases. You can still type a version tag.'
    fi
    printf '      %s1%s   %s%s%s   Latest stable  ·  Enter\n' "$blue" "$reset" "$bold" "$tag" "$reset"
    for ((index = 1; index < ${#versions[@]}; index++)); do
        printf '      %s%d%s   %s\n' "$blue" "$((index + 1))" "$reset" "${versions[index]}"
    done
    while true; do
        printf '      Number or version tag  ·  q to cancel  %s›%s ' "$blue" "$reset"
        read -r choice || choice=q
        case "$choice" in
            ''|latest) return 0 ;;
            q|Q) info 'Build cancelled.'; exit 0 ;;
        esac
        if [[ $choice =~ ^[1-9]$ ]] && (( choice <= ${#versions[@]} )); then
            tag=${versions[choice-1]}
            return 0
        fi
        if [[ $choice =~ ^v?[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
            tag=v${choice#v}
            return 0
        fi
        warn "Choose 1 to ${#versions[@]}, type a tag like v0.7.5 or press Enter for $tag."
    done
}

get_release() {
    local url expected sums
    tag=${VODKA_VERSION:-latest}
    if [[ $tag == latest ]]; then
        url=$(curl -q -fsSL --retry 3 --connect-timeout 20 --proto '=https' \
            -o /dev/null -w '%{url_effective}' "$upstream/releases/latest" 2>> "$log")
        tag=${url##*/}
    else
        tag=v${tag#v}
    fi
    [[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail 'Expected a stable release tag such as v0.7.6.'
    # With curl | bash, stdin contains the script. Read choices only from the terminal.
    if [[ -t 1 && -z ${VODKA_VERSION:-} && -z ${CI:-} ]] && { : < /dev/tty; } 2>/dev/null; then
        choose_version < /dev/tty
    fi
    info "Fetching skuza-oss/vodka $tag"
    quiet git -c advice.detachedHead=false clone --quiet --depth=1 --branch "$tag" "$upstream.git" "$work/src" ||
        fail "Could not fetch $tag. Check the release tag and your connection."
    commit=$(git -C "$work/src" rev-parse HEAD)
    [[ $(git -C "$work/src" rev-parse "refs/tags/$tag^{commit}") == "$commit" ]] ||
        fail "Could not verify the $tag source tag."
    [[ -f $work/src/linux/build-native.sh && -f $work/src/linux/package.py ]] ||
        fail "Release $tag lacks the native Linux build scripts. Try a newer release."
    url=$upstream/releases/download/$tag
    sums=$work/SHA256SUMS.txt
    download "$url/SHA256SUMS.txt" "$sums"
    expected=$(tr -d '\r' < "$sums" | awk '$2 == "vodka-win64.zip" {print $1}')
    [[ $expected =~ ^[0-9a-f]{64}$ ]] || fail "No unique SHA-256 for vodka-win64.zip in $tag."
    info 'Verifying the official runtime and shaders'
    verified "$url/vodka-win64.zip" "$work/vodka-win64.zip" "$expected"
    quiet unzip -q "$work/vodka-win64.zip" -d "$work/portable"
    build_id=$(python3 - "$work/portable/vodka.exe" "$commit" <<'PY'
from pathlib import Path
import re, sys
ids = set(re.findall(rb"VODKA-BUILD-ID:([^;\x00]{1,96});", Path(sys.argv[1]).read_bytes()))
if len(ids) != 1 or not re.fullmatch(sys.argv[2][:12].encode() + rb"-[0-9]{14}", next(iter(ids))):
    sys.exit("The Windows runtime and source tag do not match. Try a different release.")
print(ids.pop().decode("ascii"))
PY
    )
    export VODKA_BUILD_ID="$build_id"
    ok "$tag  ·  ${commit:0:12}  ·  SHA-256 and build ID verified"
}

archive_tool() {
    local name=$1 url=$2 digest=$3
    if [[ ! -d $cache/$name ]]; then
        info "Downloading $name"
        verified "$url" "$work/$name.tar" "$digest"
        mkdir "$work/$name"
        quiet tar -xf "$work/$name.tar" --strip-components=1 -C "$work/$name"
        mv -T "$work/$name" "$cache/$name"
    fi
    export PATH="$cache/$name/bin:$PATH"
}

prepare_tools() {
    local channel rust
    channel=$(sed -n 's/^channel = "\([0-9.]*\)".*/\1/p' "$work/src/rust-toolchain.toml")
    [[ $channel =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail 'This release needs a different Rust toolchain.'
    export CARGO_HOME="$cache/cargo" RUSTUP_HOME="$cache/rustup" RUSTUP_TOOLCHAIN="$channel"
    export CARGO_TARGET_DIR="$cache/target"
    rust=$RUSTUP_HOME/toolchains/$channel-$target
    if [[ ! -x $rust/bin/cargo ]]; then
        info "Installing Rust $channel in the build cache"
        if command -v rustup >/dev/null; then
            quiet rustup toolchain install "$channel" --profile minimal --no-self-update
        else
            verified "https://static.rust-lang.org/rustup/archive/$rustup_version/$target/rustup-init" \
                "$work/rustup-init" b1c8cb14e30889e7e2999e6b69e62d9e9b9ffc0f4df8180564d306d9680e6c55
            chmod +x "$work/rustup-init"
            quiet "$work/rustup-init" -y --profile minimal --no-modify-path --default-toolchain "$channel"
        fi
    fi
    export PATH="$rust/bin:$PATH"
    archive_tool "node-$node_version" \
        "https://nodejs.org/dist/v$node_version/node-v$node_version-linux-x64.tar.xz" \
        e18f625c59096773a08eabc889e41a9b44a265478ca3ad36441b66f8216dde17
    archive_tool "pnpm-$pnpm_version" \
        "https://registry.npmjs.org/pnpm/-/pnpm-$pnpm_version.tgz" \
        87237d37eadb79dc626a0576eb3a52d23d70422c323ae5e00fc05c91f4323780
    ln -s "$cache/pnpm-$pnpm_version/bin/pnpm.mjs" "$work/pnpm"
    export PATH="$work:$PATH"
    [[ $(rustc --version) == "rustc $channel "* && $(node -v) == "v$node_version" &&
       $(pnpm --version) == "$pnpm_version" ]] || fail "Check the tool versions in $cache."
    ok "Rust $channel  ·  Node $node_version  ·  pnpm $pnpm_version"
}

build_launcher() {
    local jobs
    jobs=$(nproc)
    if (( jobs > 4 )); then jobs=4; fi
    export CARGO_BUILD_JOBS=${CARGO_BUILD_JOBS:-$jobs}
    [[ $CARGO_BUILD_JOBS =~ ^[1-9][0-9]*$ ]] || fail 'Use a positive number for CARGO_BUILD_JOBS.'
    info "Parallel jobs  $CARGO_BUILD_JOBS  ·  The first build can take several minutes"
    info 'Installing the locked frontend dependencies'
    nice -n 10 bash "$work/src/linux/build-native.sh" 2>&1 | tee -a "$log" | awk -v live="${blue:+1}" '
        BEGIN {start = systime()}
        /vite .* building/ {print "      Bundling the interface"; fflush()}
        $1 == "Compiling" {
            count++
            now = systime()
            if (now - last < (live ? 1 : 20) && $2 != "larp-launcher") next
            last = now
            elapsed = now - start
            if (live) printf "\r\033[K"
            printf "      %dm %02ds  ·  Rust  ·  Package %d  ·  %s%s", elapsed / 60, elapsed % 60, count, $2, (live ? "" : "\n")
            fflush()
        }
        END {if (live && count) print ""}'
    native=$CARGO_TARGET_DIR/release/larp-launcher
    digest=$(sed -n 's/^LinuxLauncherSha256=//p' "$log")
    [[ $digest =~ ^[0-9a-f]{64}$ ]] || fail 'The launcher build did not return a SHA-256 digest.'
    ok 'Native Linux launcher compiled'
}

make_zip() {
    local filename launcher=vodka-launcher
    quiet python3 -B "$work/src/linux/package.py" "$work/portable" "$work/linux.tar.gz" \
        --native "$native" --sha256 "$digest" --commit "$commit" --version "${tag#v}" --build-id "$build_id"
    quiet tar -xzf "$work/linux.tar.gz" -C "$work"
    # v0.7.2 ships the native launcher alongside the older Python entry point.
    if [[ -f $work/vodka/vodka-launcher-native ]]; then launcher=vodka-launcher-native; fi
    [[ -x $work/vodka/$launcher ]] || fail 'The packaged launcher is not executable.'
    staged=$(mktemp -d "$PWD/.vodka-output.XXXXXXXX")
    filename=vodka-$tag-linux-x86_64.zip
    if [[ -e $filename || -L $filename || -e $filename.sha256 || -L $filename.sha256 ]]; then
        filename=vodka-$tag-linux-x86_64-${staged##*.}.zip
        info 'Keeping the existing ZIP and checksum'
    fi
    (cd "$work" && quiet zip -q -X -r "$staged/$filename" vodka)
    quiet unzip -tq "$staged/$filename"
    (cd "$staged" && sha256sum "$filename" > "$filename.sha256")
    mv -n "$staged/$filename" "$staged/$filename.sha256" .
    [[ ! -f $staged/$filename && ! -f $staged/$filename.sha256 ]] || fail 'A file appeared in the output folder. Retry in an empty folder.'
    ok "ZIP tested  ·  $(du -h "$filename" | cut -f1)  ·  $((SECONDS / 60))m $((SECONDS % 60))s"
    printf '\n%sReady%s  %s/%s\n' "$green" "$reset" "$PWD" "$filename"
    info "SHA-256  $(cut -c1-64 "$filename.sha256")"
    info "Extract into a new folder on a Linux filesystem and run ./$launcher."
}

check_runtime() {
    local result
    printf '\n%sBefore playing%s\n' "$bold" "$reset"
    if result=$(bash "$work/vodka/linux/setup.sh" --check 2>&1); then
        ok 'Runner and shader compiler detected. Select your game in the launcher.'
    elif [[ $result == *'Missing Microsoft shader compiler'* ]]; then
        warn 'Open System in the launcher and choose Install shader compiler.'
        command -v cabextract >/dev/null || info 'Install cabextract first to extract the compiler.'
    else
        warn "${result#VODKA: }"
        info 'Open System in the launcher and select Check setup for Proton or Wine.'
    fi
}

main() {
    [[ $(uname -sm) == 'Linux x86_64' ]] || fail 'Use an x86-64 Linux machine.'
    (( EUID != 0 )) || fail 'Run as your normal user. Only system packages may need sudo.'
    command -v curl >/dev/null || fail 'Install curl and try again.'
    [[ -w $PWD ]] || fail 'Run the command in a writable folder for the ZIP.'
    cache=${XDG_CACHE_HOME:-"$HOME/.cache"}/vodka-build
    [[ $cache == /* ]] || fail 'Use an absolute XDG_CACHE_HOME path.'
    mkdir -p "$cache"
    log=$(mktemp "$cache/build.XXXXXXXX.log")
    trap finish EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    work=$(mktemp -d "$cache/run.XXXXXXXX")
    printf '\n%sVODKA%s   Linux build  ·  x86_64\n' "$bold" "$reset"
    info "Full log  $log"
    begin 'Check build dependencies'
    check_system
    if (( ${#missing[@]} )); then
        warn "Missing ${missing[*]}"
        install_system
    fi
    ok 'Compiler, Python, GTK and WebKitGTK ready'
    begin 'Select a VODKA version and verify its files'
    get_release
    begin 'Prepare the local toolchain'
    prepare_tools
    begin 'Build the native launcher'
    build_launcher
    begin 'Package and verify the ZIP'
    make_zip
    check_runtime
}

main "$@"
