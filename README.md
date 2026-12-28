<p align="center">
  <img src="docs/icon.png" width="112" alt="SpaceSweep icon">
</p>

<h1 align="center">SpaceSweep</h1>

<p align="center">
  See what is filling your Mac, and clear only what you choose.<br>
  Native SwiftUI · macOS 14 or later · No third-party code · No network access
</p>

<p align="center">
  <img src="docs/home.png" width="760" alt="SpaceSweep home screen: a headline, a Scan this Mac button and a dial showing available space">
</p>

SpaceSweep finds caches, build output, old installers, large files and virtual machines, and shows how much space each really uses. It is built with developers in mind: it knows the difference between a Flutter `build` folder you can recreate and a `build` folder that holds your app icons.

## Features

- **Smart Scan:** checks seven categories in one go and sorts everything by size.
- **Disk Map:** scans your home folder or the whole disk once, then lets you move through every folder instantly. A list sits beside a map where bigger tiles use more space, and large tiles show what is inside them. Point at anything and a wire joins its row to its tile, with a card of details beside it. **Go to** jumps straight to the folder where most of the space is.
- **Linked results:** point at the results bar to see what each colour is and light up its card, or the other way round.
- **Clear labels:** every item says what it is and how to get it back.
- **Clear one type at a time:** each category has its own Clear button that leaves your choices in the others alone. You can also clear everything selected at once.
- **Review before removing:** you see the full list, get a warning about open apps that use those files, and choose Trash or permanent deletion.
- **Lively, not distracting:** animations stop when Reduce Motion is on in System Settings.
- **Real sizes:** measures space used on disk, so sparse files such as Docker's disk image and hard links are not overcounted.

<p align="center">
  <img src="docs/results.png" width="760" alt="Smart Scan results: a coloured bar split by category, totals for safe, check first and guided items, and a card for each category">
</p>

## What it finds

Items marked **Safe** are selected for you. **Check first** items never are. **Guided** items are only shown, with a button to open the right app.

| Category | Includes | Label |
|---|---|---|
| App Caches | Third-party caches in `~/Library/Caches` | Safe |
| Project Builds | `node_modules`, Flutter, Gradle, Maven, Rust, Swift and Next.js output, CocoaPods, Python environments | Safe, or Check first if it holds a finished app or can't easily be recreated |
| Developer Tools | Gradle, npm, Cargo and Bun downloads, Xcode build data, replaced editor extensions | Safe |
| | Maven, NuGet and Dart packages, Xcode archives, iPhone debugging files | Check first |
| | Go modules, iOS simulators | Guided |
| Logs | Third-party logs in `~/Library/Logs` | Safe |
| Installers | `.dmg`, `.pkg`, `.mpkg`, `.xip`, `.iso` | Check first |
| Large Files | Files of 250 MB or more in your own folders | Check first |
| VMs & Models | VMware, UTM, Parallels, VirtualBox, Docker, Android emulators, Ollama, LM Studio, Hugging Face | Guided |

## Install

You need a Mac with macOS 14 or later, and Xcode or its Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/MMWARRIOR03/SpaceSweep.git
cd SpaceSweep
bash build.sh install
```

This builds the app, copies it to Applications and opens it. To build without installing, run `bash build.sh`. To work on the code, open `Package.swift` in Xcode.

### Full Disk Access

macOS hides some folders from apps by default. For complete results, turn on **System Settings › Privacy & Security › Full Disk Access** for SpaceSweep, then reopen it.

The app is signed only for the Mac it was built on, so macOS may ask for this again after a rebuild.

## Safety

Deleting files deserves care. Just before removing anything, SpaceSweep checks it again on disk and refuses if it:

- is outside your home folder
- is a link, or is reached through one
- is in a protected place, such as SSH and cloud keys, Keychains, Mail, Messages, iCloud Drive, Application Support or Preferences
- no longer matches the reason it was listed

Build folders are recognised by the project file next to them (`pubspec.yaml`, `package.json`, `Cargo.toml` and so on), never by name alone. If one contains a finished app (`.ipa`, `.aab`, release `.apk`, `.xcarchive`, `.dmg` or `.pkg`), it is never selected for you.

In the Disk Map you can pick your own files and folders, and these always go to the Trash. App data, settings, hidden files, photo and music libraries, virtual machines and anything outside your home folder show a lock instead.

For Smart Scan, Move to Trash is the default, so you can undo it. Permanent deletion can't be undone. The software comes with no warranty, so keep backups of anything important.

## Tests

```bash
bash build.sh test
```

The tests need the full Xcode app. They run in a temporary folder and never touch your files. They cover scanning, measuring and removal, along with attempts to trick the app into deleting protected files through links, odd paths and changes made after a scan.

## Project layout

```
Sources/SweepCore      Scanning, safety checks and removal. No interface code.
  Scanner.swift          Finds and measures items in each category
  Rules.swift            Decides what counts as build output, a cache or an old extension
  Cleaner.swift          Safety checks and removal
  FolderTree.swift       One-pass disk scan and tile layout for the Disk Map
  Disk.swift             Measures real disk usage and free space
Sources/SpaceSweep     The SwiftUI app
Tests/SweepCoreTests   Tests for SweepCore
Packaging              App icon and Info.plist
build.sh               Builds, signs and installs the app
```

To support another kind of project, add a case to `projectArtifact` in `Rules.swift` and a test for it.

## Limits

- It doesn't find leftovers from uninstalled apps, clean macOS system files or scan for malware.
- It doesn't look for large files in Movies, Music or Pictures. The Disk Map still shows their sizes.
- Smart Scan leaves out entries smaller than 1 MB. The Disk Map adds them up and lists them when you ask.
- The Disk Map keeps its results until you quit or scan again. It doesn't notice changes made in other apps.
- There is no ready-made download yet. You build it yourself.
