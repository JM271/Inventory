import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:inventory/cloud_inventory.dart';
import 'package:inventory/main.dart';
import 'package:inventory/product_catalog.dart';
import 'package:inventory/product_images.dart';

/// A 1×1 PNG.
final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

void main() {
  late CloudInventory cloud;
  setUp(() {
    cloud = CloudInventory(FakeFirebaseFirestore(), 'alice');
    ProductImages.use(cloud.productImages);
  });
  tearDown(() => ProductImages.use(null));

  /// Opens [page] from a button and returns what it pops with.
  Future<Part? Function()> open(WidgetTester tester, Widget page) async {
    Part? result;
    await tester.pumpWidget(
      CloudInventoryScope(
        store: cloud,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await Navigator.of(context)
                      .push<Part>(MaterialPageRoute(builder: (_) => page));
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return () => result;
  }

  Future<void> save(WidgetTester tester, String label) async {
    await tester.scrollUntilVisible(
      find.text(label),
      100,
      // The form's list, not a text field's own scrolling.
      scrollable: find
          .descendant(
            of: find.byType(NewProductPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.runAsync(() async {
      await tester.tap(find.text(label));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
  }

  testWidgets('a new product is saved with its photo', (tester) async {
    final sources = <ImageSource>[];
    final result = await open(
      tester,
      NewProductPage(
        products: const [],
        pickPhoto: (source) async {
          sources.add(source);
          return Uint8List.fromList(png);
        },
      ),
    );
    await tester.tap(find.text('Take photo'));
    await tester.pumpAndSettle();
    expect(sources, [ImageSource.camera]);
    expect(find.text('Retake'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Product name'),
      'Loctite 243',
    );
    await save(tester, 'Save product');

    final product = result()!;
    expect(product.sku, 'LOCTITE-243');
    expect(
      product.imageAsset,
      matches(RegExp(r'^assets/products/loctite-243-\d+\.png$')),
    );
    final saved = await cloud.products
        .doc(CloudInventory.productId('LOCTITE-243'))
        .get();
    expect(saved.data()!['imageAsset'], product.imageAsset);
    final picture = await cloud.productImages
        .doc(ProductImages.nameOf(product.imageAsset))
        .get();
    expect((picture.data()!['bytes'] as Blob).bytes, png);
    expect(picture.data()!['contentType'], 'image/png');
    expect(picture.data()!['sha256'], hasLength(64));
    expect(await ProductImages.load(product.imageAsset), png);
  });

  testWidgets('a picture that is not a JPEG or PNG is refused', (tester) async {
    await open(
      tester,
      NewProductPage(
        products: const [],
        pickPhoto: (_) async => Uint8List.fromList(utf8.encode('GIF89a....')),
      ),
    );
    await tester.tap(find.byTooltip('Choose from photos'));
    await tester.pumpAndSettle();
    expect(find.textContaining('not supported'), findsOneWidget);
    expect(find.text('Take photo'), findsOneWidget);
  });

  testWidgets('a photo too large for the database is refused', (tester) async {
    final big = Uint8List(ProductImages.maxBytes + 1)
      ..setAll(0, [0xFF, 0xD8, 0xFF]);
    await open(
      tester,
      NewProductPage(products: const [], pickPhoto: (_) async => big),
    );
    await tester.tap(find.text('Take photo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('at most 900 KB'), findsOneWidget);
    expect(find.text('Take photo'), findsOneWidget);
  });

  testWidgets('without Firebase there is no photo', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: NewProductPage(products: [])),
    );
    expect(find.text('Take photo'), findsNothing);
  });

  test('photo file names are readable, unique and safe', () {
    final time = DateTime.fromMillisecondsSinceEpoch(1764400000000);
    expect(
      newProductPhotoAsset('MS-SP/9001 ä', time),
      'assets/products/ms-sp-9001-1764400000000.jpg',
    );
    expect(
      newProductPhotoAsset('ÖL', time, png: true),
      'assets/products/l-1764400000000.png',
    );
    expect(
      newProductPhotoAsset('ß', time),
      'assets/products/product-1764400000000.jpg',
    );
  });

  testWidgets('a part not in the catalogue is added there from the editor', (
    tester,
  ) async {
    final result = await open(tester, const Scaffold(body: PartEditor()));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Part name'),
      'Plastic gear grease',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Supplier order number'),
      'PG-100',
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('Nicht im Katalog? Neues Produkt mit Foto'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    // Prefilled with what was typed.
    expect(find.text('Plastic gear grease'), findsOneWidget);
    expect(find.text('PG-100'), findsOneWidget);
    expect(find.text('Take photo'), findsOneWidget);
    await save(tester, 'Save product');

    expect(find.text('New product'), findsNothing);
    expect(find.text('Nicht im Katalog? Neues Produkt mit Foto'), findsNothing);
    await tester.ensureVisible(find.text('Save part'));
    await tester.tap(find.text('Save part'));
    await tester.pumpAndSettle();
    final part = result()!;
    expect(part.sku, 'PG-100');
    expect(part.name, 'Plastic gear grease');
    expect(part.orderNumber, 'PG-100');
    expect(
      (await cloud.products.doc(CloudInventory.productId('PG-100')).get())
          .exists,
      isTrue,
    );
  });
}
