import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'part.dart';
import 'product_images.dart';

class InventoryConflict implements Exception {
  const InventoryConflict(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Checks the version displayed when an editor/delete dialog was opened.
void checkUnchanged(Part? current, Part? expected) {
  if ((current == null) != (expected == null) ||
      (current != null && !mapEquals(current.toJson(), expected!.toJson()))) {
    throw const InventoryConflict(
      'Der Artikel wurde inzwischen geändert. Bitte erneut öffnen.',
    );
  }
}

class CloudInventory {
  CloudInventory(this.db, this.uid, {this.email = ''});
  final FirebaseFirestore db;
  final String uid;

  /// The signed-in user's email, saved with each stock change so the
  /// history shows who made it.
  final String email;
  static const workshopId = 'molenstraat';
  DocumentReference<Map<String, dynamic>> get workshop =>
      db.collection('workshops').doc(workshopId);
  CollectionReference<Map<String, dynamic>> get parts =>
      workshop.collection('parts');
  CollectionReference<Map<String, dynamic>> get catalog =>
      workshop.collection('catalog');

  /// The shared product catalogue, also used by the offers app.
  CollectionReference<Map<String, dynamic>> get products =>
      workshop.collection('products');

  /// Sales prices saved in the offers app for numbers without a catalogue
  /// price (imported or remembered from an offer); the app only reads them.
  CollectionReference<Map<String, dynamic>> get partPrices =>
      workshop.collection('partPrices');

  /// The products' pictures, one document per file name of an imageAsset.
  /// Saved by tool/product_images, and by the app for a new product's photo.
  CollectionReference<Map<String, dynamic>> get productImages =>
      workshop.collection('productImages');
  CollectionReference<Map<String, dynamic>> get members =>
      workshop.collection('members');

  CollectionReference<Map<String, dynamic>> get changes =>
      workshop.collection('stockChanges');

  void recordChange(Transaction tx, Part? before, Part? after, String action) {
    if (before != null &&
        after != null &&
        before.quantity == after.quantity &&
        before.carQuantity == after.carQuantity &&
        before.garageQuantity == after.garageQuantity) {
      return;
    }
    final part = after ?? before!;
    tx.set(changes.doc(), {
      'partId': part.id,
      'name': part.name,
      'productNumber': part.productIdentification,
      'action': action,
      'beforeWorkshop': before?.quantity ?? 0,
      'afterWorkshop': after?.quantity ?? 0,
      'beforeCar': before?.carQuantity ?? 0,
      'afterCar': after?.carQuantity ?? 0,
      'beforeGarage': before?.garageQuantity ?? 0,
      'afterGarage': after?.garageQuantity ?? 0,
      'uid': uid,
      if (email.isNotEmpty) 'email': email,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  // Encoding keeps legacy IDs (including SKU slashes) safe as document IDs.
  static String documentId(String id) =>
      base64Url.encode(utf8.encode(id)).replaceAll('=', '');

  Stream<DocumentSnapshot<Map<String, dynamic>>> get membership =>
      members.doc(uid).snapshots(includeMetadataChanges: true);

  Future<void> savePart(Part next, {Part? expected}) async {
    final ref = parts.doc(documentId(next.id));
    await db.runTransaction((tx) async {
      final snapshot = await tx.get(ref);
      final state = await tx.get(workshop);
      checkUnchanged(
        snapshot.exists ? Part.fromJson(snapshot.data()!) : null,
        expected,
      );
      recordChange(tx, expected, next, expected == null ? 'Added' : 'Edited');
      tx.set(ref, next.toJson());
      if (state.data()?['initialized'] != true) {
        tx.set(workshop, {'initialized': true});
      }
    });
  }

  Future<void> adjust(String id, StockSite site, int delta) =>
      _change(id, (part) => part.adjustAt(site, delta), 'Adjusted');

  Future<void> transfer(String id, StockSite from, StockSite to, int amount) =>
      _change(id, (part) => part.transfer(from, to, amount), 'Transferred');

  Future<void> _change(
    String id,
    void Function(Part) apply,
    String action,
  ) async {
    final ref = parts.doc(documentId(id));
    await db.runTransaction((tx) async {
      final snapshot = await tx.get(ref);
      if (!snapshot.exists) {
        throw const InventoryConflict('Der Artikel wurde inzwischen gelöscht.');
      }
      final current = Part.fromJson(snapshot.data()!);
      final before = Part.fromJson(current.toJson());
      apply(current);
      recordChange(tx, before, current, action);
      tx.set(ref, current.toJson());
    });
  }

  Future<void> deletePart(Part expected) async {
    final ref = parts.doc(documentId(expected.id));
    await db.runTransaction((tx) async {
      final snapshot = await tx.get(ref);
      checkUnchanged(
        snapshot.exists ? Part.fromJson(snapshot.data()!) : null,
        expected,
      );
      recordChange(tx, expected, null, 'Deleted');
      tx.delete(ref);
    });
  }

  /// First-use import only; the same workspace marker is written by all creates.
  /// A competing first edit/import therefore retries and cannot overwrite stock.
  Future<void> importLocal(
    List<Part> local, {
    List<Part> custom = const [],
  }) async {
    if (local.length + custom.length == 0 ||
        local.length * 2 + custom.length > 400) {
      throw const InventoryConflict(
        'Import benötigt mindestens einen Artikel und erlaubt maximal 400 Schreibvorgänge (zwei pro Lagerartikel inklusive Verlauf, einen pro Katalogartikel). Bei größeren Lagern bitte zuerst die Datenübernahme vorbereiten.',
      );
    }
    if (local.map((p) => p.id).toSet().length != local.length) {
      throw const InventoryConflict(
        'Die lokalen Daten enthalten doppelte IDs.',
      );
    }
    await db.runTransaction((tx) async {
      final state = await tx.get(workshop);
      if (state.data()?['initialized'] == true) {
        throw const InventoryConflict(
          'Das gemeinsame Lager wurde bereits verwendet. Import abgebrochen; kein Bestand wurde überschrieben.',
        );
      }
      final existingCustom = <String, bool>{};
      for (final product in custom) {
        final key = documentId(product.sku.trim().toLowerCase());
        if (existingCustom.containsKey(key)) {
          throw const InventoryConflict('Doppelte SKU im lokalen Katalog.');
        }
        final existing = await tx.get(catalog.doc(key));
        if (existing.exists &&
            !mapEquals(
              Part.fromJson(existing.data()!).toJson(),
              product.toJson(),
            )) {
          throw const InventoryConflict(
            'Ein Katalogprodukt mit dieser SKU existiert bereits. Import abgebrochen.',
          );
        }
        existingCustom[key] = existing.exists;
      }
      for (final part in local) {
        recordChange(tx, null, part, 'Imported');
        tx.set(parts.doc(documentId(part.id)), part.toJson());
      }
      for (final product in custom) {
        final key = documentId(product.sku.trim().toLowerCase());
        if (!existingCustom[key]!) tx.set(catalog.doc(key), product.toJson());
      }
      tx.set(workshop, {'initialized': true});
    });
  }

  /// Writes the switch to the shared catalogue in one transaction. Fails
  /// without writing anything if a part changed since the preview.
  Future<void> applyPartChanges(
    List<({Part before, Part? after})> changes,
  ) async {
    if (changes.length * 2 > 500) {
      throw const InventoryConflict(
        'Zu viele Artikel für eine Umstellung. Bitte in mehreren Schritten.',
      );
    }
    await db.runTransaction((tx) async {
      final refs = [
        for (final c in changes) parts.doc(documentId(c.before.id)),
      ];
      final snapshots = [for (final ref in refs) await tx.get(ref)];
      for (var i = 0; i < changes.length; i++) {
        checkUnchanged(
          snapshots[i].exists ? Part.fromJson(snapshots[i].data()!) : null,
          changes[i].before,
        );
      }
      for (var i = 0; i < changes.length; i++) {
        final (:before, :after) = changes[i];
        recordChange(tx, before, after, after == null ? 'Deleted' : 'Edited');
        if (after == null) {
          tx.delete(refs[i]);
        } else {
          tx.set(refs[i], after.toJson());
        }
      }
    });
  }

  /// Document ID of a product: its upper-case SKU, encoded.
  static String productId(String sku) => documentId(sku.trim().toUpperCase());

  /// Adds a product to the shared catalogue; its SKU must be new. With a
  /// [picture] (JPEG or PNG) it is saved under [row]'s imageAsset in the
  /// same transaction, so there is never a product without its picture.
  Future<void> saveProduct(
    Map<String, dynamic> row, {
    Uint8List? picture,
  }) async {
    final ref = products.doc(productId(row['sku'] as String));
    final image = picture == null
        ? null
        : productImages.doc(ProductImages.nameOf(row['imageAsset'] as String));
    await db.runTransaction((tx) async {
      if ((await tx.get(ref)).exists) {
        throw const InventoryConflict(
          'Diese Produktnummer ist bereits im Katalog.',
        );
      }
      if (image != null) {
        if ((await tx.get(image)).exists) {
          throw const InventoryConflict('Dieses Foto ist bereits gespeichert.');
        }
        tx.set(image, ProductImages.document(picture!));
      }
      tx.set(ref, row);
    });
    if (picture != null) {
      ProductImages.remember(row['imageAsset'] as String, picture);
    }
  }

  /// Deletes a product from the shared catalogue (admins only), also when it
  /// was added in an earlier version (catalog), and takes it off the order
  /// list. Its picture stays in productImages; stock parts made from it are
  /// not changed.
  Future<void> deleteProduct(String sku) async {
    final product = products.doc(productId(sku));
    final earlier = catalog.doc(documentId(sku.trim().toLowerCase()));
    await db.runTransaction((tx) async {
      // Deleted only when it exists, so a product of the shared catalogue
      // needs no rule for the earlier collection.
      final old = await tx.get(earlier);
      tx.delete(product);
      if (old.exists) tx.delete(earlier);
      tx.delete(orderList.doc(productId(sku)));
    });
  }

  /// The order list: one document per catalogue product to order, with the
  /// quantity. Shared by all members.
  CollectionReference<Map<String, dynamic>> get orderList =>
      workshop.collection('orderList');

  /// Puts [quantity] of a product on the order list; 0 takes it off.
  Future<void> setOrderQuantity(String sku, int quantity) {
    final ref = orderList.doc(productId(sku));
    return quantity <= 0
        ? ref.delete()
        : ref.set({'sku': sku.trim().toUpperCase(), 'quantity': quantity});
  }

  /// Empties the order list, e.g. after the order was sent.
  Future<void> clearOrderList() async {
    final docs = (await orderList.get()).docs;
    for (var i = 0; i < docs.length; i += 400) {
      final batch = db.batch();
      for (final doc in docs.skip(i).take(400)) {
        batch.delete(doc.reference);
      }
      await batch.commit();
    }
  }

  Future<void> saveCatalogProduct(Part part) async {
    // A normalized SKU is the key so simultaneous creates cannot duplicate it.
    final ref = catalog.doc(documentId(part.sku.trim().toLowerCase()));
    await db.runTransaction((tx) async {
      if ((await tx.get(ref)).exists) {
        throw const InventoryConflict('Diese SKU ist bereits im Katalog.');
      }
      tx.set(ref, part.toJson());
    });
  }
}

class CloudInventoryScope extends InheritedWidget {
  const CloudInventoryScope({
    super.key,
    required this.store,
    this.admin = false,
    required super.child,
  });
  final CloudInventory store;

  /// Whether the signed-in member is an admin, e.g. may delete products.
  final bool admin;
  static CloudInventory? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CloudInventoryScope>()?.store;
  static bool isAdmin(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<CloudInventoryScope>()
          ?.admin ??
      false;
  @override
  bool updateShouldNotify(CloudInventoryScope oldWidget) =>
      store != oldWidget.store || admin != oldWidget.admin;
}
