# Leihschein

A small SwiftUI app for creating firearm loan forms ("Leihschein") based on the
DJV template *Musterformular zur Waffenausleihe*. The user interface is German,
because the app is meant for German hunters.

> **Inoffizielles Projekt.** Diese App ist nicht vom Deutschen Jagdverband (DJV)
> erstellt, geprüft oder unterstützt. Sie füllt lediglich das öffentlich
> angebotene Musterformular des DJV aus.
>
> **Keine Rechtsberatung, keine Gewähr.** Die App wird ohne jede Gewährleistung
> bereitgestellt. Prüfe jeden erstellten Leihschein selbst auf Richtigkeit und
> darauf, ob er den aktuellen waffenrechtlichen Vorgaben (u. a. § 12 und § 38
> WaffG) und den Anforderungen deiner Behörde genügt. Die Verantwortung für den
> Verleih und die Angaben liegt bei Leihgeber und Leihnehmer.

## Features

- On first launch, the app downloads the DJV form template from the DJV website
  (or lets you choose the PDF yourself) and stores it locally. See *Template*.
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
| `Leihschein/PDF` | `FormTemplate` (download, check and storage of the template), `LoanFormRenderer` (fills it), `FormFieldWriter` (writes the form fields), preview, printing, export |
| `Leihschein/Views` | SwiftUI screens |
| `Leihschein/Support` | Signature image processing, date formatting |
| `LeihscheinTests` | Unit tests (Swift Testing) |

The template is an AcroForm PDF with the fields `Textfeld 1` to `Textfeld 20`.
`LoanFormRenderer.Field` maps them to their meaning. The renderer draws the
template page and the signatures with Core Graphics, then `FormFieldWriter`
appends new text fields with the values as an incremental update (PDFKit writes
form fields that Acrobat does not read correctly). The saved PDF can therefore
still be edited in Preview, Acrobat or any other PDF viewer.

Values are set in Helvetica at 8 pt, the size of the template's labels. Each
value sits on the baseline of its label, and the values of one box share a left
edge. Overlong values shrink in whole points down to 6 pt and are then cut off
with "…" in the field's appearance; the field itself keeps the whole text.
PDFKit ignores field appearances and lays out values itself, so the field
rectangles are placed to make its layout match (see `LoanFormRenderer.textField`).

Schema changes go into the `migrations` array in `AppDatabase`. Each entry is
applied once and tracked via `PRAGMA user_version`.

## Template

The form template *Musterformular zur Waffenausleihe* belongs to the Deutscher
Jagdverband (DJV) and is **not part of this repository**. The app downloads it
once from the DJV website:

```
https://www.jagdverband.de/sites/default/files/2018-11_Vordruck_Musterformular_Waffenausleihe.pdf
```

If the download fails, the PDF can be downloaded by hand from the
[DJV downloads page](https://www.jagdverband.de/downloads/jagdpraxis-downloads)
and chosen in the app (*Ablage → Formularvorlage …*). The file is stored next to
the database as `Waffenausleihe_Vorlage.pdf`.

Before storing it, the app checks that the PDF contains all form fields
`Textfeld 1` to `Textfeld 20`. It also compares the file's SHA-256 checksum with
the versions listed in `FormTemplate.knownChecksums`. If the DJV publishes a
changed form, the app still accepts it when all fields are present, but warns
that the layout has not been checked. After checking a new version, add its
checksum to that list.

### Tests

Tests that render the form need the template. Download it and save it as
`LeihscheinTests/Fixtures/Waffenausleihe_Vorlage.pdf` (ignored by git). Without
it, these tests are skipped.

## License

The code is released under the MIT License, see [LICENSE](LICENSE). The license
does not cover the DJV form template, whose rights remain with the DJV.
