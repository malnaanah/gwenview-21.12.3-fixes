#!/usr/bin/env bash
#
# build.sh - Build the patched Gwenview 21.12.3 Debian packages.
#
# The script
#
#   1. downloads the Gwenview source package from the Ubuntu (Kubuntu)
#      archive,
#   2. applies the patches found in the "patches" directory,
#   3. builds the binary Debian packages and
#   4. copies the resulting packages into the "build" directory.
#
# Usage:
#   ./build.sh [options]
#
# Options:
#   -h, --help          show this help
#   -c, --clean         remove the downloaded sources and the build artifacts
#                       before starting
#   -f, --force         rebuild even if the packages are already there
#       --skip-build-deps
#                       do not check the build dependencies at all
#
# Environment variables:
#   GV_JOBS             number of parallel build jobs (default: nproc)
#   GV_BUILD_DEPS       "auto" (default), "install" or "sysroot"
#                       how to satisfy the missing build dependencies
#

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
readonly SCRIPT_DIR

readonly SRC_DIR="${SCRIPT_DIR}/src"
readonly PATCH_DIR="${SCRIPT_DIR}/patches"
readonly BUILD_DIR="${SCRIPT_DIR}/build"
readonly WORK_DIR="${SCRIPT_DIR}/.work"
readonly SYSROOT_DIR="${WORK_DIR}/sysroot"

readonly SOURCE_PACKAGE="gwenview"
readonly SOURCE_VERSION="4:21.12.3-0ubuntu1"
readonly UPSTREAM_VERSION="21.12.3"
readonly SOURCE_DIR_NAME="gwenview-${UPSTREAM_VERSION}"

# Use the distribution tools, not the ones possibly installed in ~/.local
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:${PATH}"

CLEAN=0
FORCE=0
SKIP_BUILD_DEPS=0

# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

msg() {
    printf '\n==> %s\n' "$*"
}

info() {
    printf '    %s\n' "$*"
}

die() {
    printf '\nERROR: %s\n' "$*" >&2
    exit 1
}

usage() {
    sed -n '2,/^$/p' "${BASH_SOURCE[0]}" | sed -e 's/^# \{0,1\}//'
    exit 0
}

# ---------------------------------------------------------------------------
# command line
# ---------------------------------------------------------------------------

while [ $# -gt 0 ]; do
    case "$1" in
        -h|--help)
            usage
            ;;
        -c|--clean)
            CLEAN=1
            ;;
        -f|--force)
            FORCE=1
            ;;
        --skip-build-deps)
            SKIP_BUILD_DEPS=1
            ;;
        *)
            die "unknown option '$1' (try --help)"
            ;;
    esac
    shift
done

# ---------------------------------------------------------------------------
# clean
# ---------------------------------------------------------------------------

if [ "$CLEAN" -eq 1 ]; then
    msg "Removing the build artifacts"
    rm -rf "${BUILD_DIR}" "${WORK_DIR}"
    rm -rf "${SRC_DIR:?}/${SOURCE_DIR_NAME}"
    rm -f "${SRC_DIR}"/*.dsc "${SRC_DIR}"/*.tar.xz
fi

mkdir -p "${SRC_DIR}" "${BUILD_DIR}" "${WORK_DIR}"

# ---------------------------------------------------------------------------
# 1. download the source package
# ---------------------------------------------------------------------------

download_source() {
    local dsc

    msg "Downloading the ${SOURCE_PACKAGE} ${SOURCE_VERSION} source package"

    dsc="${SRC_DIR}/${SOURCE_PACKAGE}_${UPSTREAM_VERSION}-0ubuntu1.dsc"
    if [ -f "${dsc}" ]; then
        info "using the already downloaded ${dsc##*/}"
        return 0
    fi

    if ! (cd "${SRC_DIR}" && apt-get source "${SOURCE_PACKAGE}=${SOURCE_VERSION}"); then
        info "could not download version ${SOURCE_VERSION}, falling back to the candidate version"
        (cd "${SRC_DIR}" && apt-get source "${SOURCE_PACKAGE}")
    fi
}

download_source

# ---------------------------------------------------------------------------
# 2. unpack the source package and apply the patches
# ---------------------------------------------------------------------------

unpack_source() {
    local dsc
    dsc="$(find "${SRC_DIR}" -maxdepth 1 -name "${SOURCE_PACKAGE}_*.dsc" | sort | head -n 1)"
    [ -n "${dsc}" ] || die "no source package (.dsc) found in ${SRC_DIR}"

    msg "Unpacking $(basename "${dsc}")"
    rm -rf "${SRC_DIR:?}/${SOURCE_DIR_NAME}"
    (cd "${SRC_DIR}" && dpkg-source -x --no-check "${dsc}" "${SOURCE_DIR_NAME}" >/dev/null)
}

apply_patches() {
    local patch applied=0

    msg "Applying the patches from ${PATCH_DIR##*/}/"
    shopt -s nullglob
    for patch in "${PATCH_DIR}"/*.patch; do
        # Skip the patches which are already applied
        if (cd "${SRC_DIR}/${SOURCE_DIR_NAME}" && patch --dry-run --reverse -p1 --silent <"${patch}") >/dev/null 2>&1; then
            info "$(basename "${patch}") is already applied, skipping"
            continue
        fi
        info "applying $(basename "${patch}")"
        (cd "${SRC_DIR}/${SOURCE_DIR_NAME}" && patch -p1 --forward --batch <"${patch}")
        applied=$((applied + 1))
    done
    shopt -u nullglob
    [ "${applied}" -gt 0 ] || info "no new patch to apply"
}

unpack_source
apply_patches

# ---------------------------------------------------------------------------
# 3. build dependencies
# ---------------------------------------------------------------------------

# The packages needed to compile Gwenview.  They are all listed in
# debian/control, this is only the list of the ones which are not always
# installed on a desktop system.
readonly BUILD_DEP_PACKAGES=(
    "libcfitsio-dev"
    "libexiv2-dev"
    "libkf5itemmodels-dev"
    "libkf5kdcraw-dev"
    "libkf5kipi-dev"
    "liblcms2-dev"
    "libqt5opengl5-dev"
    "libqt5x11extras5-dev"
)

missing_build_deps() {
    local pkg
    for pkg in "${BUILD_DEP_PACKAGES[@]}"; do
        if [ "$(dpkg-query -W -f='${Status}' "${pkg}" 2>/dev/null)" != "install ok installed" ]; then
            echo "${pkg}"
        fi
    done
}

install_build_deps() {
    local -a missing=("$@")

    if [ "${#missing[@]}" -eq 0 ]; then
        return 0
    fi

    if command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
        msg "Installing the missing build dependencies: ${missing[*]}"
        sudo apt-get install -y "${missing[@]}"
        return 0
    fi

    return 1
}

# Fallback for systems where the development packages cannot be installed:
# the packages are downloaded, unpacked into a local sysroot and CMake is
# pointed at it.
build_sysroot() {
    local -a missing=("$@")
    local pkg deb

    msg "Setting up a local sysroot with: ${missing[*]}"

    rm -rf "${SYSROOT_DIR}"
    mkdir -p "${SYSROOT_DIR}" "${WORK_DIR}/debs"

    (cd "${WORK_DIR}/debs" && apt-get download "${missing[@]}")

    for deb in "${WORK_DIR}/debs"/*.deb; do
        dpkg-deb -x "${deb}" "${SYSROOT_DIR}"
    done

    # The unpacked packages only contain the symlinks to the shared libraries,
    # the libraries themselves are provided by the runtime packages which are
    # installed system wide.  Point the symlinks to them.
    local lib
    for lib in "${SYSROOT_DIR}"/usr/lib/x86_64-linux-gnu/*.so; do
        [ -L "${lib}" ] || continue
        [ -e "${lib}" ] && continue
        local target
        target="$(readlink "${lib}")"
        if [ -e "/usr/lib/x86_64-linux-gnu/${target}" ]; then
            ln -sf "/usr/lib/x86_64-linux-gnu/${target}" "${lib}"
        fi
    done

    # The CMake config files refer to the versioned shared libraries, make
    # sure they exist as well.
    local name
    for name in $(grep -rhoE 'lib[A-Za-z0-9._+-]+\.so[0-9.]*' \
        "${SYSROOT_DIR}"/usr/lib/x86_64-linux-gnu/cmake 2>/dev/null | sort -u); do
        [ -e "${SYSROOT_DIR}/usr/lib/x86_64-linux-gnu/${name}" ] && continue
        if [ -e "/usr/lib/x86_64-linux-gnu/${name}" ]; then
            ln -sf "/usr/lib/x86_64-linux-gnu/${name}" \
                "${SYSROOT_DIR}/usr/lib/x86_64-linux-gnu/${name}"
        fi
    done

    # Same for the libraries referred to by an absolute path.
    local referenced
    referenced="$(grep -rhoE "${SYSROOT_DIR}/usr/lib/x86_64-linux-gnu/lib[A-Za-z0-9._+-]+" \
        "${SYSROOT_DIR}"/usr/lib/x86_64-linux-gnu/cmake 2>/dev/null | sort -u || true)"
    for lib in ${referenced}; do
        [ -e "${lib}" ] && continue
        name="$(basename "${lib}")"
        if [ -e "/usr/lib/x86_64-linux-gnu/${name}" ]; then
            ln -sf "/usr/lib/x86_64-linux-gnu/${name}" "${lib}"
        fi
    done

    # Qt5 only looks for its components below its own prefix, so the two Qt5
    # modules of the sysroot have to be pointed at explicitly.
    cat >"${WORK_DIR}/sysroot-toolchain.cmake" <<EOF
# Generated by build.sh: point CMake at the local sysroot.
set(GV_SYSROOT "${SYSROOT_DIR}" CACHE PATH "Local sysroot with the missing development files")
set(CMAKE_PREFIX_PATH "\${GV_SYSROOT}/usr" \$ENV{CMAKE_PREFIX_PATH})
set(CMAKE_INCLUDE_PATH "\${GV_SYSROOT}/usr/include" \$ENV{CMAKE_INCLUDE_PATH})
set(CMAKE_LIBRARY_PATH "\${GV_SYSROOT}/usr/lib/x86_64-linux-gnu" \$ENV{CMAKE_LIBRARY_PATH})
set(PKG_CONFIG_PATH "\${GV_SYSROOT}/usr/lib/x86_64-linux-gnu/pkgconfig" \$ENV{PKG_CONFIG_PATH})
set(Qt5X11Extras_DIR "\${GV_SYSROOT}/usr/lib/x86_64-linux-gnu/cmake/Qt5X11Extras" CACHE PATH "" FORCE)
set(Qt5OpenGL_DIR "\${GV_SYSROOT}/usr/lib/x86_64-linux-gnu/cmake/Qt5OpenGL" CACHE PATH "" FORCE)
# Do not add the sysroot to the RPATH of the built binaries, they have to
# stay independent of the build directory.
set(CMAKE_SKIP_RPATH ON CACHE BOOL "" FORCE)
EOF

    export GV_SYSROOT="${SYSROOT_DIR}"
    export CMAKE_TOOLCHAIN_FILE="${WORK_DIR}/sysroot-toolchain.cmake"
    export CMAKE_PREFIX_PATH="${SYSROOT_DIR}/usr${CMAKE_PREFIX_PATH:+:${CMAKE_PREFIX_PATH}}"
    export CMAKE_INCLUDE_PATH="${SYSROOT_DIR}/usr/include${CMAKE_INCLUDE_PATH:+:${CMAKE_INCLUDE_PATH}}"
    export CMAKE_LIBRARY_PATH="${SYSROOT_DIR}/usr/lib/x86_64-linux-gnu${CMAKE_LIBRARY_PATH:+:${CMAKE_LIBRARY_PATH}}"
    export PKG_CONFIG_PATH="${SYSROOT_DIR}/usr/lib/x86_64-linux-gnu/pkgconfig${PKG_CONFIG_PATH:+:${PKG_CONFIG_PATH}}"
}

SKIP_BUILD_DEPS_CHECK=0
if [ "${SKIP_BUILD_DEPS}" -eq 0 ]; then
    msg "Checking the build dependencies"
    mapfile -t MISSING_DEPS < <(missing_build_deps)
    if [ "${#MISSING_DEPS[@]}" -gt 0 ]; then
        info "missing: ${MISSING_DEPS[*]}"
        case "${GV_BUILD_DEPS:-auto}" in
            install)
                install_build_deps "${MISSING_DEPS[@]}" \
                    || die "the build dependencies are missing and cannot be installed"
                ;;
            sysroot)
                build_sysroot "${MISSING_DEPS[@]}"
                SKIP_BUILD_DEPS_CHECK=1
                ;;
            auto)
                if ! install_build_deps "${MISSING_DEPS[@]}"; then
                    info "cannot install them without root, using a local sysroot instead"
                    build_sysroot "${MISSING_DEPS[@]}"
                    SKIP_BUILD_DEPS_CHECK=1
                fi
                ;;
            *)
                die "unknown value '${GV_BUILD_DEPS}' for GV_BUILD_DEPS"
                ;;
        esac
    else
        info "all build dependencies are installed"
    fi
fi

# ---------------------------------------------------------------------------
# 4. build the packages
# ---------------------------------------------------------------------------

JOBS="${GV_JOBS:-$(nproc)}"

BUILD_OPTS=(-b -uc -us --no-sign)
if [ "${SKIP_BUILD_DEPS_CHECK}" -eq 1 ]; then
    # The build dependencies are provided by the local sysroot, dpkg cannot
    # know about them.
    BUILD_OPTS+=(-d)
fi

if [ "${FORCE}" -eq 0 ] && ls "${BUILD_DIR}"/*.deb >/dev/null 2>&1; then
    msg "The packages are already in ${BUILD_DIR##*/}/, use --force to rebuild them"
else
    msg "Building the packages (${JOBS} jobs)"
    (cd "${SRC_DIR}/${SOURCE_DIR_NAME}" && dpkg-buildpackage "${BUILD_OPTS[@]}" -j"${JOBS}")
fi

# ---------------------------------------------------------------------------
# 5. collect the packages
# ---------------------------------------------------------------------------

msg "Collecting the packages in ${BUILD_DIR##*/}/"
rm -f "${BUILD_DIR}"/*.deb "${BUILD_DIR}"/*.ddeb "${BUILD_DIR}"/*.changes "${BUILD_DIR}"/*.buildinfo

# Only the packages listed in keep.txt are kept (if it exists).
collect_package() {
    local package="$1"
    local file
    for file in "${SRC_DIR}/${package}_"*.deb "${SRC_DIR}/${package}_"*.ddeb; do
        [ -e "${file}" ] || continue
        info "keeping $(basename "${file}")"
        cp -f "${file}" "${BUILD_DIR}/"
    done
}

if [ -f "${SCRIPT_DIR}/keep.txt" ]; then
    while read -r package; do
        [ -n "${package}" ] || continue
        collect_package "${package}"
    done < <(sed -e 's/#.*//' -e 's/[[:space:]]//g' "${SCRIPT_DIR}/keep.txt")
else
    for package in "${SRC_DIR}"/*.deb "${SRC_DIR}"/*.ddeb; do
        [ -e "${package}" ] || continue
        cp -f "${package}" "${BUILD_DIR}/"
    done
fi

# The debug symbols and the source package artifacts are not kept.
rm -f "${SRC_DIR}"/*.changes "${SRC_DIR}"/*.buildinfo

echo
ls -l "${BUILD_DIR}"
