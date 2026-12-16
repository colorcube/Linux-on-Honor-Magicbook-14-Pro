#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 the Linux-on-Honor-Magicbook-14-Pro contributors
#
# Interactive Arch Linux installer for the HONOR MagicBook Pro 14 2025 (FMB-P).
#
#   ./packaging/arch/install.sh
#
# Installs released packages from the AUR (via yay/paru) or builds locally from
# the current Git checkout. Run as a regular user in an interactive terminal.
# DKMS requires the kernel headers matching your installed kernels.
set -euo pipefail

arch_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd -- "$arch_dir/../.." && pwd)

# =====================================================================
# UI helpers
# =====================================================================

if [[ -t 1 && -z ${NO_COLOR-} ]]; then
    C_BOLD=$'\033[1m'
    C_DIM=$'\033[2m'
    C_CYAN=$'\033[1;36m'
    C_GREEN=$'\033[1;32m'
    C_YELLOW=$'\033[1;33m'
    C_RED=$'\033[1;31m'
    C_RESET=$'\033[0m'
else
    C_BOLD='' C_DIM='' C_CYAN='' C_GREEN='' C_YELLOW='' C_RED='' C_RESET=''
fi

fail() {
    printf '%sError:%s %s\n' "$C_RED" "$C_RESET" "$*" >&2
    exit 1
}

warn() {
    printf '  %s!%s %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2
}

banner() {
    printf '\n%s================================================================%s\n' "$C_CYAN" "$C_RESET"
    printf '  %s%s%s\n' "$C_BOLD" "$1" "$C_RESET"
    printf '%s================================================================%s\n' "$C_CYAN" "$C_RESET"
}

step() {
    printf '\n%s::%s %s%s%s\n' "$C_CYAN" "$C_RESET" "$C_BOLD" "$1" "$C_RESET"
}

section_heading() {
    printf '\n%s==>%s %s%s%s\n' "$C_GREEN" "$C_RESET" "$C_BOLD" "$1" "$C_RESET"
}

# Ask a yes/no question. An empty answer counts as yes.
confirm() {
    local prompt=$1 answer
    while true; do
        read -r -p "  ${prompt} [Y/n] " answer || fail 'Installation cancelled (end of input).'
        case "${answer,,}" in
            ''|y|yes) return 0 ;;
            n|no)     return 1 ;;
            *)        warn 'Please enter y or n.' ;;
        esac
    done
}

# =====================================================================
# Fingerprint detection & metadata
# =====================================================================

# USB IDs of fingerprint sensors this installer has a recipe for.
# 10a5:9924 is the built-in FMB-P reader; the other two use external recipes.
supported_fingerprint_ids='10a5:9924 1c7a:05aa 10a5:a920'

# USB vendors used by this product line's fingerprint sensors. A device from one
# of these vendors not in supported_fingerprint_ids is reported as unsupported.
fingerprint_vendors='10a5 1c7a'

# Current and legacy fingerprint packages that cannot coexist.
known_fingerprint_packages=(
    honor-fmbp-libfprint-10a5-9924
    honor-fmbp-libfprint-1c7a-05aa
    honor-fmbp-libfprint-10a5-a920
    honor-fmbp-libfprint-sdcp
    honor-fmbp-libfprint
    libfprint-fpc1022
    libfprint-fpc1022-a920
)

# Print the USB IDs of supported fingerprint readers, one per line.
fingerprint_ids() {
    local device vendor product id
    for device in "${1:-/sys/bus/usb/devices}"/*; do
        [[ -r $device/idVendor && -r $device/idProduct ]] || continue
        read -r vendor < "$device/idVendor" && read -r product < "$device/idProduct" || continue
        id="${vendor,,}:${product,,}"
        case " $supported_fingerprint_ids " in
            *" $id "*) printf '%s\n' "$id" ;;
        esac
    done | sort -u
}

# Print the USB IDs of detected readers that have no recipe yet, one per line.
unsupported_fingerprint_ids() {
    local device vendor product id
    for device in "${1:-/sys/bus/usb/devices}"/*; do
        [[ -r $device/idVendor && -r $device/idProduct ]] || continue
        read -r vendor < "$device/idVendor" && read -r product < "$device/idProduct" || continue
        id="${vendor,,}:${product,,}"
        case " $fingerprint_vendors " in
            *" ${vendor,,} "*) ;;
            *) continue ;;
        esac
        case " $supported_fingerprint_ids " in
            *" $id "*) continue ;;
        esac
        printf '%s\n' "$id"
    done | sort -u
}

# Print the ID of the reader to install, or nothing when skipped / not found.
select_fingerprint() {
    local -a ids=() unknown=()
    local choice
    mapfile -t ids < <(fingerprint_ids "${1:-}")
    case ${#ids[@]} in
        0)
            mapfile -t unknown < <(unsupported_fingerprint_ids "${1:-}")
            if (( ${#unknown[@]} )); then
                warn "Detected unsupported fingerprint reader (${unknown[*]})."
                printf '    %sSkipping fingerprint support. Please open an issue with the USB ID above:%s\n' "$C_DIM" "$C_RESET" >&2
                printf '    %shttps://github.com/colorcube/Linux-on-Honor-Magicbook-14-Pro/issues%s\n' "$C_DIM" "$C_RESET" >&2
            else
                printf '    %sNo supported fingerprint reader detected; skipping.%s\n' "$C_DIM" "$C_RESET" >&2
            fi
            ;;
        1)
            printf '%s\n' "${ids[0]}"
            ;;
        *)
            printf '    Multiple supported readers detected. Choose one:\n' >&2
            select choice in "${ids[@]}" Skip; do
                case "$choice" in
                    Skip) return 0 ;;
                    '')   warn 'Select a listed option.' ;;
                    *)    printf '%s\n' "$choice"; return 0 ;;
                esac
            done
            fail 'Installation cancelled (end of input).'
            ;;
    esac
}

# Populate fp_pkg, fp_repo, fp_recipe, fp_maintainer, fp_source_url for a USB ID.
resolve_fingerprint_package() {
    local id=$1
    fp_pkg="honor-fmbp-libfprint-${id/:/-}"
    fp_repo='' fp_recipe='' fp_upstream_pkg='' fp_install='' fp_maintainer='' fp_source_url=''
    case "$id" in
        10a5:9924)
            fp_maintainer='this project and the libfprint MR !666 contributors'
            fp_source_url='https://gitlab.freedesktop.org/libfprint/libfprint/-/merge_requests/666'
            ;;
        1c7a:05aa)
            fp_upstream_pkg=honor-fmbp-libfprint-sdcp
            fp_install=honor-fmbp-libfprint-sdcp.install
            fp_repo='https://github.com/drphilth/honor-fmbp-libfprint-sdcp'
            fp_recipe='arch'
            fp_maintainer='drphilth'
            fp_source_url="$fp_repo/tree/HEAD/$fp_recipe"
            ;;
        10a5:a920)
            fp_upstream_pkg=libfprint-fpc1022
            fp_repo='https://github.com/feraxtx/libfprint-10a5-a920'
            fp_recipe='packaging/arch'
            fp_maintainer='feraxtx'
            fp_source_url="$fp_repo/tree/HEAD/$fp_recipe"
            ;;
    esac
}

# Only one libfprint flavour can be active at a time: the SDCP library comes
# first in the ld.so search order and would shadow another driver.
check_fingerprint_conflicts() {
    [[ -n $fp_id ]] || return 0
    local installed
    for installed in "${known_fingerprint_packages[@]}"; do
        [[ $installed != "$fp_pkg" ]] || continue
        if pacman -Q "$installed" >/dev/null 2>&1; then
            fail "Remove the previous fingerprint package ($installed) before switching drivers."
        fi
    done
}

# =====================================================================
# Interactive steps
# =====================================================================

choose_install_source() {
    local -a options=() labels=() descs=()
    local i answer choice

    if command -v yay >/dev/null; then
        options+=(yay)
        labels+=('AUR via yay')
        descs+=("Recommended — released packages, updates via 'yay -Syu'")
    fi
    if command -v paru >/dev/null; then
        options+=(paru)
        labels+=('AUR via paru')
        descs+=("Recommended — released packages, updates via 'paru -Syu'")
    fi

    options+=(local)
    labels+=('Local build')
    descs+=('Build from this Git checkout without waiting for a release')

    if (( ${#options[@]} == 1 )); then
        printf '  %sNo AUR helper (yay/paru) detected; defaulting to local build.%s\n' "$C_DIM" "$C_RESET"
    fi

    for (( i = 0; i < ${#options[@]}; i++ )); do
        printf '  %s%d)%s %-14s %s%s%s\n' \
            "$C_BOLD" "$(( i + 1 ))" "$C_RESET" \
            "${labels[i]}" \
            "$C_DIM" "${descs[i]}" "$C_RESET"
    done

    printf '\n'
    while true; do
        read -r -p "  Choose source [1-${#options[@]}, default 1]: " answer \
            || fail 'Installation cancelled (end of input).'
        answer=${answer,,}

        if [[ -z $answer ]]; then
            choice=${options[0]}
        elif [[ $answer =~ ^[0-9]+$ ]] && (( answer >= 1 && answer <= ${#options[@]} )); then
            choice=${options[$(( answer - 1 ))]}
        else
            choice=$answer
        fi

        case "$choice" in
            yay|paru)
                if command -v "$choice" >/dev/null; then
                    helper=$choice
                    return 0
                fi
                warn "$choice is not installed. Pick a listed option."
                ;;
            local)
                helper=''
                return 0
                ;;
            *)
                warn "Enter a number (1-${#options[@]}) or a source name (yay, paru, local)."
                ;;
        esac
    done
}

select_packages() {
    # 1. Core hardware support
    printf '  %s• honor-magicbook-pro-14%s\n' "$C_BOLD" "$C_RESET"
    printf '    %sPrebuilt DSDT override, DKMS drivers (hwmon, kbdlight, huawei-wmi),%s\n' "$C_DIM" "$C_RESET"
    printf '    %sudev quirks, diagnostics, and battery charge-limit service.%s\n' "$C_DIM" "$C_RESET"
    if confirm 'Install honor-magicbook-pro-14?'; then
        install_main=1
        selected_packages+=(honor-magicbook-pro-14)
    fi

    # 2. Optional HDR EDID
    printf '\n  %s• honor-fmbp-edid%s %s(optional)%s\n' "$C_BOLD" "$C_RESET" "$C_DIM" "$C_RESET"
    printf '    %sPatched HDR EDID firmware for the internal OLED panel.%s\n' "$C_DIM" "$C_RESET"
    printf '    %sDocs: https://github.com/colorcube/Linux-on-Honor-Magicbook-14-Pro/blob/main/fixes/edid/README.md%s\n' "$C_DIM" "$C_RESET"
    if confirm 'Install honor-fmbp-edid?'; then
        install_edid=1
        selected_packages+=(honor-fmbp-edid)
    fi

    # 3. Optional fingerprint driver
    printf '\n  %s• Fingerprint driver%s %s(optional)%s\n' "$C_BOLD" "$C_RESET" "$C_DIM" "$C_RESET"
    fp_id=$(select_fingerprint)
    if [[ -n $fp_id ]]; then
        resolve_fingerprint_package "$fp_id"
        printf '    Detected sensor %s%s%s -> %s%s%s\n' \
            "$C_BOLD" "$fp_id" "$C_RESET" "$C_BOLD" "$fp_pkg" "$C_RESET"
        printf '    %sMaintained by: %s%s\n' "$C_DIM" "$fp_maintainer" "$C_RESET"
        printf '    %sSource: %s%s\n' "$C_DIM" "$fp_source_url" "$C_RESET"
        if confirm "Install $fp_pkg and fprintd?"; then
            if [[ -n $helper || -z $fp_repo ]]; then
                selected_packages+=("$fp_pkg")
            fi
        else
            fp_id='' fp_pkg='' fp_repo='' fp_recipe=''
        fi
    fi
}

confirm_plan() {
    local -a display_pkgs=("${selected_packages[@]}")
    if [[ -n $fp_id && -z $helper && -n $fp_repo ]]; then
        display_pkgs+=("$fp_pkg (external)")
    fi
    if [[ -n $fp_id ]]; then
        display_pkgs+=(fprintd)
    fi

    local source_label
    if [[ -n $helper ]]; then
        source_label="AUR ($helper)"
    else
        source_label='Local Git checkout (makepkg)'
    fi

    local pkg_list
    pkg_list=$(printf '%s, ' "${display_pkgs[@]}")
    pkg_list=${pkg_list%, }

    printf '  %sSource:%s   %s\n' "$C_BOLD" "$C_RESET" "$source_label"
    printf '  %sPackages:%s %s\n\n' "$C_BOLD" "$C_RESET" "$pkg_list"

    confirm 'Proceed with installation?'
}

# =====================================================================
# Build & install backends
# =====================================================================

install_from_aur() {
    local -a targets=("${selected_packages[@]/#/aur/}")
    if [[ -n $fp_id ]]; then
        targets+=(extra/fprintd)
    fi

    section_heading "Installing packages via $helper..."
    "$helper" -S --needed -- "${targets[@]}"
}

# Build one package recipe and append the resulting archive to built_archives.
build_package() {
    local name=$1 recipe=$2 output=$work/output/$1 archive
    shift 2
    mkdir -p -- "$output"

    # PKGDEST keeps archives inside the temp build tree; --syncdeps installs
    # build dependencies as the regular user.
    (cd -- "$recipe" && PKGDEST="$output" makepkg --syncdeps "$@")

    local -a archives=("$output/$name"-*.pkg.tar.*)
    for archive in "${archives[@]}"; do
        [[ -f $archive && $archive != *.sig ]] || continue
        built_archives+=("$archive")
        return 0
    done
    fail "No package archive produced for $name."
}

install_from_local() {
    local cmd package source_dir
    local -a built_archives=()

    for cmd in makepkg pacman sudo; do
        command -v "$cmd" >/dev/null || fail "Required command not found: $cmd"
    done

    work=$(mktemp -d)
    trap 'rm -rf -- '"$(printf '%q' "$work")" EXIT

    for package in "${selected_packages[@]}"; do
        cp -a -- "$arch_dir/$package" "$work/$package"
        section_heading "Building $package from local checkout..."
        if [[ $package == honor-fmbp-libfprint-10a5-9924 ]]; then
            source_dir="$work/fingerprint-sources"
            mkdir -p -- "$source_dir"
            install -m644 "$repo_root/fixes/libfprint/fpcmoc-10a5-9924.patch" \
                "$source_dir/fpcmoc-10a5-9924.patch"
            HONOR_FMBP_SOURCE_DIR="$repo_root" SRCDEST="$source_dir" \
                build_package "$package" "$work/$package"
        else
            HONOR_FMBP_SOURCE_DIR="$repo_root" build_package "$package" "$work/$package"
        fi
    done

    if [[ -n $fp_id && -n $fp_repo ]]; then
        command -v git >/dev/null || fail 'Install git to build the external fingerprint package.'
        git clone --depth=1 -- "$fp_repo.git" "$work/external"
        section_heading "Building $fp_pkg (external commit $(git -C "$work/external" rev-parse --short HEAD))..."
        local external_recipe="$work/external/$fp_recipe"
        # Keep the upstream recipe intact outside the temporary checkout.
        local pkgbuild="$external_recipe/PKGBUILD"
        local contents
        contents=$(<"$pkgbuild")
        [[ $'\n'"$contents"$'\n' == *$'\n'"pkgname=$fp_upstream_pkg"$'\n'* ]] ||
            fail "Upstream recipe no longer declares pkgname=$fp_upstream_pkg."
        sed -i "s/^pkgname=$fp_upstream_pkg$/pkgname=$fp_pkg/" "$pkgbuild"
        if [[ -n $fp_install ]]; then
            printf 'install=%s\n' "$fp_install" >> "$pkgbuild"
        fi
        build_package "$fp_pkg" "$external_recipe"
    fi

    section_heading 'Installing built packages...'
    # Single transaction so pacman resolves libfprint conflicts in one step.
    sudo pacman -U -- "${built_archives[@]}"
    if [[ -n $fp_id ]]; then
        sudo pacman -S --needed fprintd
    fi
}

# =====================================================================
# Summary & entry point
# =====================================================================

print_usage() {
    printf '%s\n' \
        'Usage: ./packaging/arch/install.sh' \
        '' \
        'Interactive installer for HONOR MagicBook Pro 14 2025 (FMB-P) hardware' \
        'support packages on Arch Linux.'
}

print_next_steps() {
    local n=1
    banner 'Installation complete!'
    printf '\n%sNext steps:%s\n' "$C_BOLD" "$C_RESET"
    if (( install_main )); then
        printf '  %d. Check DKMS module status:   %sdkms status%s\n'       "$((n++))" "$C_CYAN" "$C_RESET"
    fi
    if (( install_main || install_edid )); then
        printf '  %d. Reboot your system:         %ssudo reboot%s\n'       "$((n++))" "$C_CYAN" "$C_RESET"
    fi
    if (( install_main )); then
        printf '  %d. Verify after reboot:        %ssudo honor-fmbp-diag%s\n'   "$((n++))" "$C_CYAN" "$C_RESET"
    fi
    if [[ -n $fp_id ]]; then
        printf '  %d. Enroll your fingerprint:    %sfprintd-enroll%s\n'    "$((n++))" "$C_CYAN" "$C_RESET"
    fi
    if [[ -n $helper ]]; then
        printf '  %d. Future package updates:     %s%s -Syu%s\n'           "$((n++))" "$C_CYAN" "$helper" "$C_RESET"
    fi
    printf '\n'
}

main() {
    local work='' helper='' install_main=0 install_edid=0
    local fp_id='' fp_pkg='' fp_repo='' fp_recipe='' fp_upstream_pkg='' fp_install=''
    local fp_maintainer='' fp_source_url=''
    local -a selected_packages=()

    if [[ ${1-} == --help || ${1-} == -h ]]; then
        print_usage
        return 0
    fi

    (( $# == 0 )) || fail 'Unknown arguments. See --help for usage.'
    (( EUID != 0 )) || fail 'Run this script as a regular user, without sudo.'
    [[ -t 0 ]] || fail 'Run this script in an interactive terminal.'

    banner 'HONOR MagicBook Pro 14 (FMB-P) — Arch Linux Installer'

    step '[1/3] Installation source'
    choose_install_source

    step '[2/3] Select packages'
    select_packages

    if (( ${#selected_packages[@]} == 0 )) && [[ -z $fp_id ]]; then
        printf '\nNo packages selected. Nothing to do.\n'
        return 0
    fi

    check_fingerprint_conflicts

    step '[3/3] Review & install'
    if ! confirm_plan; then
        printf '\nInstallation cancelled.\n'
        return 0
    fi

    if [[ -n $helper ]]; then
        install_from_aur
    else
        install_from_local
    fi

    print_next_steps
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    main "$@"
fi
