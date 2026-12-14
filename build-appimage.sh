#!/usr/bin/env bash
#
# build-appimage.sh - Build a self-contained AppImage of the patched Gwenview.
#
# The script
#
#   1. makes sure the patched Debian package is built (calls build.sh),
#   2. unpacks it into an AppDir,
#   3. bundles the Qt/KF5 libraries and plugins the application needs,
#   4. packs the AppDir into an AppImage in the "build" directory.
#
# Usage:
#   ./build-appimage.sh [options]
#
# Options:
#   -h, --help          show this help
#   -f, --force         rebuild the AppImage even if it already exists
#   -c, --clean         remove the AppDir and the downloaded tools first
#
# Environment variables:
#   GV_APPIMAGE_OUTPUT  path of the resulting AppImage
#

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
readonly SCRIPT_DIR

readonly BUILD_DIR="${SCRIPT_DIR}/build"
readonly WORK_DIR="${SCRIPT_DIR}/.work/appimage"
readonly APPDIR="${WORK_DIR}/AppDir"
readonly TOOLS_DIR="${SCRIPT_DIR}/.work/tools"

readonly APP_NAME="gwenview"
readonly UPSTREAM_VERSION="21.12.3"
readonly APPIMAGE_NAME="Gwenview-${UPSTREAM_VERSION}-fixes-x86_64.AppImage"

# AppImage tools, downloaded on demand (they are not part of the project).
readonly LINUXDEPLOY_URL="https://github.com/linuxdeploy/linuxdeploy/releases/download/continuous/linuxdeploy-x86_64.AppImage"
readonly LINUXDEPLOY_QT_URL="https://github.com/linuxdeploy/linuxdeploy-plugin-qt/releases/download/continuous/linuxdeploy-plugin-qt-x86_64.AppImage"
readonly APPIMAGETOOL_URL="https://github.com/AppImage/AppImageKit/releases/download/continuous/appimagetool-x86_64.AppImage"

CLEAN=0
FORCE=0

# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

msg() {
    printf '\n==> %s\n' "$*"
}

info() {
    printf '    %s\n' "$*"
}

warn() {
    printf 'WARNING: %s\n' "$*" >&2
}

die() {
    printf '\nERROR: %s\n' "$*" >&2
    exit 1
}

usage() {
    sed -n '2,/^$/p' "${BASH_SOURCE[0]}" | sed -e 's/^# \{0,1\}//'
    exit 0
}

download() {
    local url="$1" target="$2"

    if [ -x "${target}" ]; then
        return 0
    fi
    msg "Downloading ${url##*/}"
    curl -fL --retry 2 -o "${target}.part" "${url}" || die "cannot download ${url}"
    chmod +x "${target}.part"
    mv -f "${target}.part" "${target}"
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
        *)
            die "unknown option '$1' (try --help)"
            ;;
    esac
    shift
done

OUTPUT="${GV_APPIMAGE_OUTPUT:-${BUILD_DIR}/${APPIMAGE_NAME}}"

if [ "${CLEAN}" -eq 1 ]; then
    msg "Removing the AppDir and the downloaded AppImage tools"
    rm -rf "${WORK_DIR}" "${TOOLS_DIR}"
fi

if [ "${FORCE}" -eq 0 ] && [ -f "${OUTPUT}" ]; then
    msg "The AppImage is already there: ${OUTPUT}"
    info "use --force to rebuild it"
    exit 0
fi

# ---------------------------------------------------------------------------
# 1. the Debian package (and with it the patched sources)
# ---------------------------------------------------------------------------

DEB="$(find "${BUILD_DIR}" -maxdepth 1 -name "${APP_NAME}_*_amd64.deb" | sort | head -n 1)"
if [ -z "${DEB}" ]; then
    msg "No Debian package found, building it first"
    "${SCRIPT_DIR}/build.sh"
    DEB="$(find "${BUILD_DIR}" -maxdepth 1 -name "${APP_NAME}_*_amd64.deb" | sort | head -n 1)"
fi
[ -n "${DEB}" ] || die "no ${APP_NAME} package in ${BUILD_DIR}"

# ---------------------------------------------------------------------------
# 2. the AppImage tools
# ---------------------------------------------------------------------------

mkdir -p "${TOOLS_DIR}"
download "${LINUXDEPLOY_URL}" "${TOOLS_DIR}/linuxdeploy"
download "${LINUXDEPLOY_QT_URL}" "${TOOLS_DIR}/linuxdeploy-plugin-qt"
download "${APPIMAGETOOL_URL}" "${TOOLS_DIR}/appimagetool"

# The tools are themselves AppImages: run them without FUSE when it is not
# available.
export APPIMAGE_EXTRACT_AND_RUN=1
export PATH="${TOOLS_DIR}:${PATH}"

# ---------------------------------------------------------------------------
# 3. unpack the package into an AppDir
# ---------------------------------------------------------------------------

msg "Unpacking $(basename "${DEB}") into the AppDir"
rm -rf "${APPDIR}"
mkdir -p "${APPDIR}"
dpkg-deb -x "${DEB}" "${APPDIR}"

# ---------------------------------------------------------------------------
# 4. bundle the libraries
# ---------------------------------------------------------------------------

msg "Bundling the application libraries"
"${TOOLS_DIR}/linuxdeploy" \
    --appdir "${APPDIR}" \
    --executable "${APPDIR}/usr/bin/${APP_NAME}" \
    --desktop-file "${APPDIR}/usr/share/applications/org.kde.gwenview.desktop" \
    --icon-file "${APPDIR}/usr/share/icons/hicolor/128x128/apps/gwenview.png" \
    --plugin qt

# ---------------------------------------------------------------------------
# 5. bundle the KF5 runtime pieces which are not found through the
#    libraries alone: the KIO workers and the helper binaries.
# ---------------------------------------------------------------------------

KF5_PLUGIN_DIR="/usr/lib/x86_64-linux-gnu/qt5/plugins/kf5"
KF5_LIBEXEC_DIR="/usr/lib/x86_64-linux-gnu/libexec/kf5"

msg "Bundling the KF5 plugins and helpers"
mkdir -p "${APPDIR}/usr/plugins/kf5"
for plugin in kio kiod kfileitemaction parts; do
    if [ -d "${KF5_PLUGIN_DIR}/${plugin}" ]; then
        cp -a "${KF5_PLUGIN_DIR}/${plugin}" "${APPDIR}/usr/plugins/kf5/"
    else
        warn "KF5 plugin directory ${plugin} not found, skipping it"
    fi
done

if [ -d "${KF5_LIBEXEC_DIR}" ]; then
    mkdir -p "${APPDIR}/usr/libexec"
    cp -a "${KF5_LIBEXEC_DIR}" "${APPDIR}/usr/libexec/kf5"
else
    warn "${KF5_LIBEXEC_DIR} not found, skipping the KF5 helper binaries"
fi

# ---------------------------------------------------------------------------
# 6. AppRun environment
# ---------------------------------------------------------------------------

msg "Installing the AppRun hook"
cat >"${APPDIR}/apprun-hooks/90-gwenview-hook.sh" <<'EOF'
# generated by build-appimage.sh: point the application at the bundled runtime
APPDIR="${APPDIR:-$this_dir}"

export LD_LIBRARY_PATH="$APPDIR/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export QT_PLUGIN_PATH="$APPDIR/usr/plugins:$APPDIR/usr/lib/x86_64-linux-gnu/qt5/plugins${QT_PLUGIN_PATH:+:$QT_PLUGIN_PATH}"
export XDG_DATA_DIRS="$APPDIR/usr/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
export XDG_CONFIG_DIRS="$APPDIR/etc/xdg:${XDG_CONFIG_DIRS:-/etc/xdg}"
EOF

# linuxdeploy only set the rpath of the files it deployed itself.  The KF5
# plugins and helpers added above find the bundled libraries through
# LD_LIBRARY_PATH, which the hook sets before the application starts.

# ---------------------------------------------------------------------------
# 7. pack the AppImage
# ---------------------------------------------------------------------------

msg "Building the AppImage"
mkdir -p "$(dirname "${OUTPUT}")"
ARCH="$(uname -m)" "${TOOLS_DIR}/appimagetool" --no-appstream "${APPDIR}" "${OUTPUT}"

echo
ls -l "${OUTPUT}"
