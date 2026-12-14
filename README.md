# Gwenview 21.12.3 — with fixes

Gwenview 21.12.3 for Ubuntu 22.04 (Kubuntu Jammy), rebuilt with a few local
changes.  This repository contains the source code of the Ubuntu source
package, a set of numbered patches that change the behaviour of the
application, and the scripts that build the Debian package and a portable
AppImage from those sources.

The source code is in the `gwenview-21.12.3/` folder, in the same state as
the original Ubuntu source package (the patches of the distribution and the
patches of this repository are applied during the build).  The patches of
this project are kept separately in `patches/`, so they stay easy to review
and apply on top of the original package.

The packages keep the original name and version: `gwenview 4:21.12.3-0ubuntu1`.

## The changes

### 1. Configurable behaviour when reaching the last/first image

Until now Gwenview displayed a HUD message (*"You reached the last document,
what do you want to do?"*) offering three choices — *Stay There*, *Go to the
First/Last Document* and *Go Back to the Document List* — every time the last
or the first image was reached.

That message is gone.  Instead the behaviour is configurable in
**"Configure Gwenview" → General**:

| Option | Values | Meaning |
| --- | --- | --- |
| `When reaching last/first image in scrolling` | *Stay there* / *Loop* | What happens while browsing the images |
| `When reaching last/first image in slideshow` | *Stay there* / *Loop* | What happens while a slideshow is running |

* **Stay there** keeps the current image displayed (the *Next*/*Previous*
  actions are greyed out at the end of the list).  Trying to go past the
  last image or before the first one shows a brief *"Last item reached"* or
  *"First item reached"* overlay message.
* **Loop** also shows the overlay message, waits for it to disappear and
  then continues with the first/last image.

The duration of the overlay message is configurable in the same page
(*Overlay message duration*, from 1 to 5 seconds, 1 second by default), and
the *Loop* check box of the fullscreen slideshow options drives the
slideshow setting.

The old option *"Notify after reaching the last image"* and the
`ImageView/NavigationEndNotification` configuration key have been replaced
by the new keys `ImageView/NavigationEndBehavior`,
`ImageView/SlideshowNavigationEndBehavior` and
`ImageView/NavigationEndMessageDuration`.

### 2. Version in "About Gwenview"

The application version reports `21.12.3 (With fixes)`, both in the "About
Gwenview" dialog and in `gwenview --version`.

### 3. The local user interface as the default

A fresh installation starts with the user interface of the author's
desktop: the same main toolbar (with the zoom, delete/trash, rotate and
image editing actions), icons only, a fixed toolbar, a hidden menu bar, a
maximized window, the *Neutral* background color mode, the *Operations*
sidebar page and the *Browse* mouse-wheel behaviour.  Existing
configuration files are not touched; the new defaults only apply where no
value has been chosen yet.

See [Info.txt](Info.txt) for the description of every patch.

## Repository layout

```
build.sh           download, patch and build the Debian package
build-appimage.sh  build the AppImage from that package
patches/           the patches applied to the source package
gwenview-21.12.3/  the source code (the Ubuntu 22.04 source package)
Info.txt           a description of each patch
keep.txt           the packages build.sh keeps in build/
reinstall.sh       reinstall the rebuilt package
build/             the packages and the AppImage produced by the scripts
```

## Building

```sh
./build.sh              # build the Debian package
./build.sh --force      # rebuild it
./build.sh --clean      # remove the downloaded sources and the artifacts
./build.sh --help       # more options

./build-appimage.sh     # build the AppImage (builds/uses the package above)
```

`build.sh`

1. downloads the `gwenview` source package from the Ubuntu archive
   (`apt-get source gwenview`),
2. unpacks it into `src/gwenview-21.12.3` and applies every patch of the
   `patches` directory in alphabetical order,
3. builds the binary packages with `dpkg-buildpackage` and
4. copies `gwenview_21.12.3-0ubuntu1_amd64.deb` into `build/`.

The build works on its own copy of the source package in `src/` (which is
not tracked by git), so the source code in `gwenview-21.12.3/` stays in its
original state.

`build-appimage.sh` unpacks that package into an AppDir, bundles the Qt/KF5
libraries, plugins and KIO helpers with `linuxdeploy` and packs the result
with `appimagetool`.  Both tools are downloaded into `.work/tools` on the
first run.

### Build dependencies

The build needs the development packages listed in `debian/control`.  If
some of them are missing, `build.sh` tries to install them with `sudo`; when
that is not possible it downloads them, unpacks them into a local sysroot
(`.work/sysroot`) and points CMake at it, so that the build also works
without root privileges.

## Installing

```sh
sudo apt install ./build/gwenview_21.12.3-0ubuntu1_amd64.deb
```

or, as the only package which changed is `gwenview`:

```sh
./reinstall.sh
```

The AppImage does not need to be installed:

```sh
chmod +x ./build/Gwenview-21.12.3-fixes-x86_64.AppImage
./build/Gwenview-21.12.3-fixes-x86_64.AppImage
```

## Reinstalling

The patches only change Gwenview itself, and everything they touch is
shipped in a single binary package:

| Package | Version | Architecture |
| --- | --- | --- |
| `gwenview` | `4:21.12.3-0ubuntu1` | `amd64` |

The files of that package which are rebuilt because of the patches are:

* `/usr/bin/gwenview` — the application (`app/mainwindow.cpp`,
  `app/configdialog.cpp`, `app/generalconfigpage.ui`, `app/gwenviewui.rc`)
* `/usr/lib/x86_64-linux-gnu/libgwenviewlib.so.4.97.0` — the library
  (`lib/slideshow.cpp`, `lib/gwenviewconfig.kcfg`, `lib/navigationendbehavior.h`)
* `/usr/lib/x86_64-linux-gnu/qt5/plugins/kf5/parts/gvpart.so` and
  `/usr/lib/x86_64-linux-gnu/qt5/plugins/kf5/kfileitemaction/slideshowfileitemaction.so`
  — the plugins linked against the library
* `/usr/bin/gwenview_importer` — rebuilt, but its behaviour is unchanged

The build also produces `gwenview-dbgsym_21.12.3-0ubuntu1_amd64.ddeb`, which
only holds the debug symbols.  It is not kept in `build/` (see `keep.txt`);
it does not have to be reinstalled for the new behaviour to be used.

## Downloads

Prebuilt packages and the AppImage are attached to the releases on GitHub.
