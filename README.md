# MS ERP — Workshop inventory

A phone-first Flutter inventory app for bike parts, tools and workshop supplies.

**Version 2:** Firebase Authentication and shared Firestore stock for mobile and web.
Setup, first administrator and migration: [FIREBASE_SETUP.md](FIREBASE_SETUP.md).

- Add, edit and delete parts with category, SKU and storage location.
- Open the book icon in the app bar or choose **Aus Katalog wählen** in **Add a part** for the product catalog, searchable by our product ID, supplier number, name and category. Select a product, enter its actual quantity and save. Selecting an existing SKU opens its current stock instead of adding a duplicate.
- **One catalog for MS ERP and the offers app**: the Molenstraat product list from bexio (`MS-…` product IDs, supplier number, name, category, picture, sales price) lives in Firestore under `workshops/molenstraat/products`. Both apps read it only from there; nothing is bundled in the apps, so catalogue changes need no app release. **New product** adds to it (only the name is required, so workshop supplies without any number such as Loctite or gear grease can be added and ordered too: without our product ID the product is kept under its supplier order number, else under its name, e.g. `LOCTITE-243`), and `tool/bexio_sync` brings in a new bexio export (new products, prices; see below). Products added in earlier versions (`catalog` collection) still appear. Admins delete a product with **⋮ → Delete from catalogue**; it is also taken off the order list, while stock parts made from it and its picture stay (a product that is still in bexio comes back with the next `--write` import). Deleting a product of the earlier `catalog` collection needs the updated `firestore.rules` deployed.
- **Supplier products without an `MS-` number** (225 of the 243 in the supplier catalogue V.202605, e.g. `V20EB-…`, `OXGT-…`) are in the same catalogue under their supplier number: product ID and supplier number are the same there, the app shows no product ID of ours for them and they have no price. The other 18 are not listed a second time: an `MS-` product carries their supplier number, which finds it.
- **Order list**: in the product catalog, tap **Order** on every product you need; − / + change the quantity and tapping the number lets you type it. The cart icon in the catalog's app bar shows how many products are marked and opens the order list: change or remove products, copy the list as text (number, quantity and name separated by tabs, for a mail or Excel), open it as a PDF, or empty it after ordering. Products are listed under the number they are ordered by: the supplier number, else our product ID. The list is shared in Firestore (`workshops/molenstraat/orderList`), so everyone adds to the same one; it does not change stock. Deploy the updated `firestore.rules` before using it.
- **Lager auf Katalog umstellen** (account menu, admins): switches stock saved under the old supplier catalog (`OXV8-…`) to the catalog products. A preview lists every stock part with the suggested product: by our product ID, else by a supplier number that belongs to exactly one product. Change or clear any suggestion; `OXV8-02` (two controllers) needs a choice. Switched parts get the product's number, name, category and picture; quantities, minimums and location stay. Several parts for one product are merged (quantities added). Parts without a product stay as they are. Everything is written in one transaction with history entries; if a part changed meanwhile, nothing is written.
- Catalog photos are preserved when editing and saving stock; pictures of the former supplier catalog stay in the app for parts that were not switched.
- **Product pictures** are in Firestore too (`workshops/molenstraat/productImages`), so a new or changed picture shows up without an app release (see below). The pictures bundled with the app are only the fallback: for a picture the database does not have, and without a connection.
- Receive or use stock with the + / − controls.
- Search by name, SKU or location and filter by category or low stock.
- Minimum stock levels flag parts that need restocking (quantity ≤ minimum).
- Version 2 saves shared inventory in Firestore. Legacy local stock remains in shared_preferences until explicitly imported; the shared inventory does not receive automatic test stock.

## Run

```sh
flutter pub get
flutter run
```

## Im Browser nutzen

Die App unterstützt Android, iOS und Browser aus demselben Projekt.

```sh
flutter run -d chrome --web-hostname localhost --web-port 8080
```

Für eine lokale Vorschau des fertigen Web-Builds:

```sh
flutter build web
python3 -m http.server 8080 --directory build/web
```

Dann **http://localhost:8080** öffnen. Den Server im Terminal laufen lassen.
Für eine öffentliche Webadresse den Inhalt von `build/web` auf einem statischen
HTTPS-Webserver veröffentlichen. Bei Hosting in einem Unterordner zuerst mit
`flutter build web --base-href /unterordner/` bauen.

Version 2 verwendet das Firebase-Projekt `inventory-molenstraat`. Freigegebene
Nutzer teilen Lagerbestand und eigene Katalogprodukte zwischen Geräten und
Browsern. Anmeldung und Buchungen benötigen eine Internetverbindung.
Die bisherigen lokalen Daten bleiben erhalten und können einmalig in das noch
unbenutzte gemeinsame Lager übernommen werden. Einrichtung und Nutzerverwaltung:
[FIREBASE_SETUP.md](FIREBASE_SETUP.md).

Katalog, Lagerbearbeitung und PDF-Berichte sind im Browser verfügbar.
Für die PDF-Vorschau ist eine Internetverbindung zum Laden der PDF-Komponente
nötig; Drucken und Speichern erfolgen über die Browserfunktionen.
Microsoft-Anmeldung und OneDrive-Upload sind derzeit nur mobil unterstützt.

## Catalogue from bexio

The product catalogue is only in Firestore (`workshops/molenstraat/products`); neither app bundles it. To bring in a new bexio product export (Produkte → Export, Excel):

```bash
cd tool/bexio_sync && npm install   # once
node tool/bexio_sync/sync.cjs ~/Downloads/bexio_export_….xlsx           # dry run: shows the differences
node tool/bexio_sync/sync.cjs ~/Downloads/bexio_export_….xlsx --write   # adds new products, updates prices
```

Only `MS-` products are read; supplier products without an `MS-` number are left alone. `--write` adds new products (a product with the same supplier number lends its photo) and updates prices. Names, categories and supplier numbers were partly tidied in the catalogue (e.g. the two Mini MS models), so the dry run lists those differences and only `--write --all` overwrites them. Nothing is deleted. Always use the newest export: an older one would put old prices back. The tool uses the login of the Firebase CLI (`firebase login`).

## Product pictures

**A part that is not in the catalogue** gets a photo while it is added: in **Add a part** tap **Nicht im Katalog? Neues Produkt mit Foto** (or **New product** in the catalog), take a photo or choose one, fill in the name and save. The product and its photo are saved to the catalogue together (the photo at low resolution, at most 400 px and typically 15–30 KB, in `productImages`, e.g. `loctite-243-1764400000000.jpg`), and the part form continues with the new product. Members can only add new pictures this way, never replace one; deploy the updated `firestore.rules` first.

The app reads a product's picture from Firestore (`workshops/molenstraat/productImages`): one document per picture, named like the file in the product's `imageAsset` (`assets/products/oxv8-13.png` → document `oxv8-13.png`). Products that share a picture share the document. To add or replace pictures, put the files (PNG or JPEG, at most 900 KB each) in `assets/products` and run:

```bash
node tool/product_images/upload.cjs           # dry run: new, changed and unchanged pictures
node tool/product_images/upload.cjs --write   # saves the new and changed ones
```

Nothing is deleted. The tool uses the login of the Firebase CLI and the `firebase-tools` installed for `tool/bexio_sync`. Only the tool writes pictures; members read them (deploy the updated `firestore.rules` once, otherwise the app keeps showing its bundled pictures). A picture is read once per app start, so a changed one appears after the app is reopened. The offers app reads the same pictures.

## Verify

```sh
flutter analyze
flutter test
flutter build web
```

Android, iOS and web projects are included. Mobile builds require their platform SDKs; iOS also requires signing for a physical device.

## iPhone (TestFlight)

The iPhone app is **Molenstraat Inventory** in App Store Connect (bundle ID `ch.jonas.inventory`, team `3SDUN5C699`, iPhone only) and is handed out through **TestFlight** to internal testers: people invited in App Store Connect → Users and Access and added under TestFlight → Internal Testing. They install the TestFlight app and then Molenstraat Inventory; internal builds need no Apple review but expire after 90 days. In Firebase the app is registered as **Inventory iOS**.

To upload a new build, raise the build number in `pubspec.yaml` (`version: 1.0.0+2`, `+3`, …; App Store Connect refuses a number it already has) and run:

```sh
tool/ios_testflight.sh              # build, sign, upload
tool/ios_testflight.sh --no-upload  # only build the signed .ipa in build/ios_release/ipa
```

The build appears under TestFlight after Apple's processing (10–30 minutes). The script needs Xcode with the iOS platform (Xcode → Settings → Components), Xcode signed in to the Apple account of the team, and CocoaPods for the `printing` plugin. The team has no registered devices, so the archive is built unsigned and signed for distribution on export; the script explains the details. CocoaPods is installed for the user with the Ruby of macOS; on a new Mac (Ruby 2.6, no Homebrew):

```sh
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk DEVELOPER_DIR=/Library/Developer/CommandLineTools
for g in nap:1.1.1 ffi:1.16.3 concurrent-ruby:1.3.4 zeitwerk:2.6.18 i18n:1.14.7 minitest:5.15.0 activesupport:6.1.7.10; do
  gem install --user-install --no-document "${g%%:*}" -v "${g##*:}"
done
gem install --user-install --no-document cocoapods -v 1.16.2
```

`firebase_core` (5.0.0) and `firebase_auth` (7.0.0) are pinned to match `cloud_firestore` 7.0.0: all three must use the same Firebase iOS SDK (13.0.0), or Xcode cannot resolve the packages.

Shared inventory is synchronized through Firestore after sign-in and administrator approval. The OneDrive button exports reports separately; it does not synchronize inventory. Legacy local data is device/browser-specific and is removed if that local storage is cleared.

## Reports

Products have separate **Our product ID** and **Supplier order number** fields in the part editor and new-product form. Both are searchable. Excel shows them in adjacent columns; PDF shows both labelled numbers beneath each product name. Numbers stay text, including leading zeros. Existing catalogue keys and stock remain unchanged. Confirmed Bexio mappings supply internal numbers for 18 catalogue products; other internal numbers can be entered manually. Supplier code `OXV8-02` has two possible internal numbers in the export, so its internal number is left blank for manual selection. Deploy the updated `firestore.rules` before saving the new fields to shared inventory.

Tap **Report** in the app bar to open the current inventory as a PDF preview immediately, without Microsoft sign-in. Use the preview actions to print or share/save the PDF. The PDF preview shows its generation time including seconds; use **PDF aktualisieren** to regenerate it from the current stock without closing the preview. Every export includes all inventory regardless of active filters. The cloud button remains available for direct OneDrive uploads.

Tap the cloud button to sign in with your personal Microsoft account, using the same device-code approach as Bike Dispatch and upload a dated Excel inventory report. Enter the Application (client) ID from a Microsoft app registration named **Inventory**. The sign-in name comes from that registration. The **workshop inventory** shared folder is prefilled and can be changed. Its setting is saved separately from the previous report destination. Your account needs edit access to that folder. The Microsoft connection is retained between report uploads and app restarts. Refresh tokens are stored in Android secure storage / iOS Keychain; access tokens stay in memory. Inventory requests offline_access and renews access automatically. Use **Abmelden / Konto wechseln** to remove the saved connection. A renewed Microsoft sign-in is only needed if the saved authorization expires or is revoked. Reports contain a snapshot of all stock, independent of filters. This exports reports; it does not synchronize or restore inventory.

The Inventory client ID (`7398cfd4-950c-4aa3-91ea-2e092163dc78`) is prefilled and saved separately from the old inspection-app setting. You can override the default with `--dart-define=INVENTORY_MICROSOFT_CLIENT_ID=<client-id>`.

Sign-in uses Microsoft’s `/consumers` endpoint, as in Bike Dispatch, while retaining Inventory’s own client ID. In Entra, change Inventory’s **Supported account types** from organization-only to an option that includes **personal Microsoft accounts**, then save. Sign in with a personal account that has edit access to the destination folder. The Microsoft registration must support personal accounts, allow public client flows and grant delegated Files.ReadWrite access. No client secret is used. Mobile sign-in is supported; the browser build displays guidance instead. Live sign-in and uploads require verification with your Microsoft account.

## Poya, Auto und Garage

Each product has separate quantities and minimum stock for Poya, Auto and Garage. Existing saved quantities and minimums remain in Poya; Auto and Garage start at zero. Choose Alle / Poya / Auto / Garage above the search. The stock counters and low-stock filter follow the selection. Use Umlagern to move a positive quantity from one location to another (Von / Nach) without changing the total. A minimum of zero for Auto or Garage disables restocking warnings there until a minimum is configured. PDF and Excel reports always include all three locations and total stock, regardless of the selected filter. The free-text location remains a shelf/bin description.
