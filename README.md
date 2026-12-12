# Leihschein

A small SwiftUI app for creating firearm loan forms ("Leihschein") based on the
DJV template *Musterformular zur Waffenausleihe*. The user interface is German,
because the app is meant for German hunters. Code, comments and commits are in English.

## Features

- Manage persons (name, address, WBK number, hunting license, issuing authority,
  optional signature image) and any number of weapons per person.
- Create a loan form: choose a lender, one of the lender's weapons and a borrower.
  The handover date defaults to today, and remarks are optional.
- The filled form opens in a PDF preview and can be printed or saved.
- Stored signatures are placed above the signature lines. A light paper
  background is removed automatically when a signature is imported.

## Requirements

- Xcode 26 or newer (developed with Xcode 27.2)
- macOS 14+ (primary target). The same target also builds for iOS/iPadOS 17+.
- No third-party dependencies. SQLite and PDFKit ship with the OS.

## Build and run

Open `Leihschein.xcodeproj`, select the `Leihschein` scheme and *My Mac*, then run.

From the command line:

```sh
xcodebuild -project Leihschein.xcodeproj -scheme Leihschein -destination 'platform=macOS' build
xcodebuild -project Leihschein.xcodeproj -scheme Leihschein -destination 'platform=macOS' test
```

macOS builds are signed ad hoc ("Sign to Run Locally"). To run on an iPhone or
iPad, choose a development team under *Signing & Capabilities*.

## Data storage

All data is stored locally in one SQLite file:

```
~/Library/Application Support/de.leihschein.Leihschein/Leihschein.sqlite
```

The file is kept when the app is moved to the Trash. Uninstallers such as
AppCleaner find it through the bundle identifier and remove it. To back up
your data, copy this file. The menu item *Ablage → Datenbank im Finder zeigen*
opens its folder.

## Project structure

| Path | Contents |
| --- | --- |
| `Leihschein/App` | App entry point |
| `Leihschein/Models` | `Person`, `Weapon` |
| `Leihschein/Database` | SQLite wrapper, schema and migrations (`AppDatabase`), observable `PersonStore` |
| `Leihschein/PDF` | `LoanFormRenderer` (fills and flattens the template), preview, printing, export |
| `Leihschein/Views` | SwiftUI screens |
| `Leihschein/Support` | Signature image processing, date formatting |
| `Leihschein/Resources` | The DJV form template |
| `LeihscheinTests` | Unit tests (Swift Testing) |

The template is an AcroForm PDF with the fields `Textfeld 1` to `Textfeld 20`.
`LoanFormRenderer.Field` maps them to their meaning. The renderer uses the
field positions, but draws the values itself with Core Text at 8 pt, the size of
the template's labels. Each value sits on the baseline of its label, and the
values of one box share a left edge. Overlong values shrink down to 6 pt and
are then cut off with "…". The result is a static PDF without editable fields.

Schema changes go into the `migrations` array in `AppDatabase`. Each entry is
applied once and tracked via `PRAGMA user_version`.

## Template

`Leihschein/Resources/Waffenausleihe_Vorlage.pdf` is the form template published
by the Deutscher Jagdverband (DJV). Its rights remain with the DJV. Check before
publishing this repository.
