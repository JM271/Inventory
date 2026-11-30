import 'dart:convert';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventory/cloud_inventory.dart';
import 'package:inventory/product_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late CloudInventory cloud;
  setUp(() async {
    cloud = CloudInventory(FakeFirebaseFirestore(), 'alice');
    await cloud.products.doc(CloudInventory.productId('MS-SP-3009')).set({
      'sku': 'MS-SP-3009',
      'name': '3 in 1 switch',
      'category': 'Spare Parts',
      'supplierSku': 'OXV8-05',
    });
    await cloud.products.doc(CloudInventory.productId('LOCTITE-243')).set({
      'sku': 'LOCTITE-243',
      'name': 'Loctite 243',
      'category': 'Consumables',
    });
  });

  Future<void> openCatalog(WidgetTester tester, {required bool admin}) async {
    // Tall enough for both products with their 320 px pictures.
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      CloudInventoryScope(
        store: cloud,
        admin: admin,
        child: const MaterialApp(home: ProductCatalogPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('deleting a product also takes it off the order list', () async {
    await cloud.setOrderQuantity('MS-SP-3009', 2);
    await cloud.setOrderQuantity('LOCTITE-243', 1);
    // Added in an earlier version under the same number.
    await cloud.catalog.doc(CloudInventory.documentId('ms-sp-3009')).set({
      'sku': 'MS-SP-3009',
      'name': 'Old switch',
    });

    await cloud.deleteProduct('ms-sp-3009');

    expect((await cloud.products.get()).docs.map((d) => d['sku']), [
      'LOCTITE-243',
    ]);
    expect((await cloud.catalog.get()).docs, isEmpty);
    expect((await cloud.orderList.get()).docs.map((d) => d['sku']), [
      'LOCTITE-243',
    ]);
  });

  testWidgets('an admin deletes a product after confirming', (tester) async {
    await openCatalog(tester, admin: true);
    expect(find.text('Loctite 243'), findsOneWidget);

    // Sorted by number: Loctite comes first.
    await tester.tap(find.byTooltip('More').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete from catalogue'));
    await tester.pumpAndSettle();
    expect(find.text('Delete from the catalogue?'), findsOneWidget);

    // Cancel keeps it.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect((await cloud.products.get()).docs, hasLength(2));

    await tester.tap(find.byTooltip('More').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete from catalogue'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect((await cloud.products.get()).docs.map((d) => d['sku']), [
      'MS-SP-3009',
    ]);
    expect(find.text('Loctite 243 was deleted.'), findsOneWidget);
    expect(find.text('Loctite 243'), findsNothing);
  });

  testWidgets('a bexio product warns that the import adds it again', (
    tester,
  ) async {
    await openCatalog(tester, admin: true);
    await tester.tap(find.byTooltip('More').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete from catalogue'));
    await tester.pumpAndSettle();
    expect(find.textContaining('next bexio import'), findsOneWidget);
  });

  testWidgets('an editor cannot delete products', (tester) async {
    await openCatalog(tester, admin: false);
    expect(find.text('Loctite 243'), findsOneWidget);
    expect(find.byTooltip('More'), findsNothing);
  });

  testWidgets('without Firebase a product of this device is deleted', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'custom_product_catalog_v1': jsonEncode([
        {
          'id': 'custom-1',
          'name': 'Gear grease',
          'category': 'Consumables',
          'sku': 'GEAR-GREASE',
          'imageAsset': '',
          'location': '',
          'quantity': 0,
          'minimum': 0,
        },
      ]),
    });
    await tester.pumpWidget(const MaterialApp(home: ProductCatalogPage()));
    await tester.pumpAndSettle();
    expect(find.text('Gear grease'), findsOneWidget);

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete from catalogue'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(find.text('Gear grease'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString('custom_product_catalog_v1')!), isEmpty);
  });
}
