import 'dart:async';

import 'cloud_inventory.dart';

import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart' show FirebaseException;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'order_list.dart';
import 'part.dart';
import 'product_images.dart';

import 'package:shared_preferences/shared_preferences.dart';

const categories = [
  'Fatbikes',
  'Spare Parts',
  'Accessoires',
  'Drivetrain',
  'Brakes',
  'Wheels & tyres',
  'Cockpit',
  'Tools',
  'Consumables',
  'Electrics',
  'Suspension',
  'Other',
];

const _customCatalogKey = 'custom_product_catalog_v1';

/// A product of the shared catalogue as a template for a stock part: our
/// product ID is the SKU, the supplier number the order number. A supplier
/// product without a product ID of ours is stored under its supplier number
/// (SKU and supplier number are the same) and has no product ID.
Part productPart(Map<String, dynamic> row) {
  final sku = (row['sku'] as String? ?? '').trim().toUpperCase();
  final supplier = (row['supplierSku'] as String? ?? '').trim();
  return Part(
    id: 'catalog-$sku',
    name: (row['name'] as String? ?? '').trim(),
    category: (row['category'] as String? ?? '').trim(),
    sku: sku,
    productNumber: supplier.toUpperCase() == sku ? '' : sku,
    orderNumber: supplier,
    imageAsset: (row['imageAsset'] as String? ?? '').trim(),
  );
}

/// The shared product catalogue: the products in the database (kept in sync
/// with bexio by tool/bexio_sync) plus products added in earlier versions.
/// Without Firebase only the products added on this device.
Future<List<Part>> loadProductCatalog({CloudInventory? cloud}) async {
  if (cloud != null) {
    final shared = await cloud.products.get();
    final products = shared.docs.map((doc) => productPart(doc.data())).toList()
      ..sort((a, b) => a.sku.compareTo(b.sku));
    final known = {for (final p in products) p.sku.toUpperCase()};
    final custom = await cloud.catalog.get();
    return [
      ...products,
      for (final doc in custom.docs)
        if (Part.fromJson(doc.data()) case final p
            when !known.contains(p.sku.toUpperCase()))
          p,
    ];
  }
  final prefs = await SharedPreferences.getInstance();
  final custom = jsonDecode(prefs.getString(_customCatalogKey) ?? '[]') as List;
  return [for (final row in custom) Part.fromJson(row)];
}

class ProductPhoto extends StatelessWidget {
  const ProductPhoto({
    super.key,
    required this.part,
    this.size = 64,
    this.height,
  });
  final Part part;
  final double size;
  final double? height;

  /// The picture bundled with the app: shown without Firebase and for a
  /// picture the database does not have.
  Widget get _bundled => Image.asset(
    part.imageAsset,
    fit: BoxFit.contain,
    errorBuilder: (_, error, stack) => const Icon(Icons.broken_image_outlined),
  );

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: height ?? size,
    child: part.imageAsset.isEmpty
        ? const Icon(Icons.inventory_2_outlined)
        : !ProductImages.enabled
        ? _bundled
        : FutureBuilder<Uint8List?>(
            // Keyed by the picture, so a row reused for another product
            // does not show the previous one while loading.
            key: ValueKey(ProductImages.nameOf(part.imageAsset)),
            future: ProductImages.load(part.imageAsset),
            builder: (context, picture) {
              if (picture.connectionState != ConnectionState.done) {
                return const SizedBox.shrink();
              }
              final bytes = picture.data;
              if (bytes == null) return _bundled;
              return Image.memory(
                bytes,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                errorBuilder: (_, error, stack) => _bundled,
              );
            },
          ),
  );
}

class ProductCatalogPage extends StatefulWidget {
  const ProductCatalogPage({super.key});
  @override
  State<ProductCatalogPage> createState() => _ProductCatalogPageState();
}

class _ProductCatalogPageState extends State<ProductCatalogPage> {
  late Future<List<Part>> catalog;
  CloudInventory? cloud;

  /// Products are deleted by admins; without Firebase on this device.
  bool get canDelete => cloud == null || CloudInventoryScope.isAdmin(context);

  /// The products marked to be ordered; shown and changed on every row.
  late OrderList orders;
  final catalogSubscriptions = <StreamSubscription<dynamic>>[];
  bool initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = CloudInventoryScope.of(context);
    if (!initialized || next != cloud) {
      if (initialized) orders.dispose();
      initialized = true;
      cloud = next;
      orders = OrderList(cloud);
      for (final s in catalogSubscriptions) {
        s.cancel();
      }
      catalogSubscriptions.clear();
      catalog = loadProductCatalog(cloud: cloud);
      for (final source in [?cloud?.products, ?cloud?.catalog]) {
        catalogSubscriptions.add(
          source
              .snapshots()
              .skip(1)
              .listen(
                (_) {
                  if (mounted) {
                    setState(() {
                      catalog = loadProductCatalog(cloud: cloud);
                    });
                  }
                },
                onError: (Object error) {
                  if (mounted) {
                    setState(() {
                      catalog = Future<List<Part>>.error(error);
                    });
                  }
                },
              ),
        );
      }
    }
  }

  @override
  void dispose() {
    for (final s in catalogSubscriptions) {
      s.cancel();
    }
    orders.dispose();
    super.dispose();
  }

  String query = '';

  Future<void> openOrderList() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => OrderListPage(orders: orders, catalog: catalog),
    ),
  );

  Future<void> createProduct() async {
    final products = await catalog;
    if (!mounted) return;
    final created = await Navigator.of(context).push<Part>(
      MaterialPageRoute(builder: (_) => NewProductPage(products: products)),
    );
    if (created == null || !mounted) return;
    // Chosen right away, like tapping it in the list: the stock part is
    // added next.
    if (Navigator.canPop(context)) {
      Navigator.pop(context, created);
    } else {
      setState(() {
        catalog = loadProductCatalog(cloud: cloud);
      });
    }
  }

  Future<void> deleteProduct(Part product) async {
    final number = product.productIdentification.isEmpty
        ? product.supplierOrderNumber
        : product.productIdentification;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete from the catalogue?'),
        content: Text(
          [
            [number, product.name].where((s) => s.isNotEmpty).join(' · '),
            'Stock parts made from it stay in the inventory.',
            if (cloud != null && product.sku.toUpperCase().startsWith('MS-')) 'It is added again by the next bexio import while it is in bexio.',
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final cloud = this.cloud;
      if (cloud != null) {
        // The catalogue reloads from its listeners.
        await cloud.deleteProduct(product.sku);
      } else {
        await deleteLocalProduct(product.id);
        if (mounted) {
          setState(() {
            catalog = loadProductCatalog();
          });
        }
      }
      messenger.showSnackBar(
        SnackBar(content: Text('${product.name} was deleted.')),
      );
    } catch (e, stack) {
      debugPrint('Could not delete product: $e\n$stack');
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e is FirebaseException && e.code == 'permission-denied'
                ? 'Only an admin can delete products.'
                : 'Could not delete the product. Please try again.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Product catalog'),
      actions: [
        ListenableBuilder(
          listenable: orders,
          builder: (context, _) => IconButton(
            tooltip: 'Order list',
            onPressed: openOrderList,
            icon: Badge(
              isLabelVisible: orders.length > 0,
              label: Text('${orders.length}'),
              child: const Icon(Icons.shopping_cart_outlined),
            ),
          ),
        ),
      ],
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: createProduct,
      icon: const Icon(Icons.add),
      label: const Text('New product'),
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            decoration: const InputDecoration(
              labelText: 'Search product or either number',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (value) => setState(() => query = value.toLowerCase()),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<Part>>(
            future: catalog,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Center(
                  child: Text(
                    'Could not load the product catalog. Close and reopen it to retry.',
                  ),
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final products = snapshot.data!
                  .where(
                    (p) =>
                        '${p.name} ${p.productIdentification} ${p.supplierOrderNumber} ${p.category}'
                            .toLowerCase()
                            .contains(query),
                  )
                  .toList();
              if (products.isEmpty) {
                return const Center(child: Text('No matching products'));
              }
              return ListView.builder(
                padding: const EdgeInsets.only(bottom: 88),
                itemCount: products.length,
                itemBuilder: (context, index) {
                  final p = products[index];
                  return InkWell(
                    onTap: () => Navigator.pop(context, p),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ProductPhoto(
                            part: p,
                            size: double.infinity,
                            height: 320,
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      p.productIdentification.isEmpty
                                          ? p.supplierOrderNumber
                                          : p.productIdentification,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      [
                                        p.name,
                                        // Without a product ID of ours the
                                        // order number is the title above.
                                        if (p
                                                .productIdentification
                                                .isNotEmpty &&
                                            p.supplierOrderNumber.isNotEmpty)
                                          'Order no.: ${p.supplierOrderNumber}',
                                      ].join('\n'),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              OrderQuantityControl(orders: orders, sku: p.sku),
                              if (canDelete)
                                PopupMenuButton<void>(
                                  tooltip: 'More',
                                  itemBuilder: (_) => [
                                    PopupMenuItem(
                                      onTap: () => deleteProduct(p),
                                      child: const ListTile(
                                        leading: Icon(Icons.delete_outline),
                                        title: Text('Delete from catalogue'),
                                      ),
                                    ),
                                  ],
                                )
                              else
                                const Icon(Icons.chevron_right),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}

/// Deletes a product added on this device (without Firebase).
Future<void> deleteLocalProduct(String id) async {
  final prefs = await SharedPreferences.getInstance();
  final custom = jsonDecode(prefs.getString(_customCatalogKey) ?? '[]') as List;
  final saved = await prefs.setString(
    _customCatalogKey,
    jsonEncode([
      for (final row in custom)
        if ((row as Map)['id'] != id) row,
    ]),
  );
  if (!saved) throw StateError('Could not delete product');
}

/// The number a new product is kept under: our product ID, else the
/// supplier order number (as for the supplier's catalogue products), else
/// the name in upper case with dashes ("Loctite 243" → "LOCTITE-243"), for
/// supplies that have no number at all.
String newProductSku({
  required String productId,
  required String supplierNumber,
  required String name,
}) {
  if (productId.trim().isNotEmpty) return productId.trim();
  if (supplierNumber.trim().isNotEmpty) return supplierNumber.trim();
  return name
      .trim()
      .toUpperCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
}

/// Takes a product photo; replaced in tests.
typedef PhotoPicker = Future<Uint8List?> Function(ImageSource source);

Future<Uint8List?> _pickPhoto(ImageSource source) async {
  // Low resolution: enough to recognise the part in the catalogue, small
  // to save and quick to load (typically 15–30 KB).
  final file = await ImagePicker().pickImage(
    source: source,
    maxWidth: 400,
    maxHeight: 400,
    imageQuality: 60,
  );
  return file?.readAsBytes();
}

/// The file name a new product's photo is saved under: its SKU, readable,
/// and the time, so a photo never replaces another one.
String newProductPhotoAsset(String sku, DateTime time, {bool png = false}) {
  var slug = sku
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (slug.length > 60) slug = slug.substring(0, 60);
  return 'assets/products/${slug.isEmpty ? 'product' : slug}-'
      '${time.millisecondsSinceEpoch}.${png ? 'png' : 'jpg'}';
}

/// Adds a product to the catalogue, with a photo taken on the spot when
/// signed in to Firebase. [name], [productId], [orderNumber] and [category]
/// prefill the form, e.g. with what was typed in "Add a part".
class NewProductPage extends StatefulWidget {
  const NewProductPage({
    super.key,
    this.products,
    this.name = '',
    this.productId = '',
    this.orderNumber = '',
    this.category,
    this.pickPhoto = _pickPhoto,
  });

  /// The catalogue, to refuse a number that is already in it; loaded here
  /// when not given.
  final List<Part>? products;
  final String name, productId, orderNumber;
  final String? category;
  final PhotoPicker pickPhoto;

  @override
  State<NewProductPage> createState() => _NewProductPageState();
}

class _NewProductPageState extends State<NewProductPage> {
  final form = GlobalKey<FormState>();
  late final name = TextEditingController(text: widget.name);
  late final productNumber = TextEditingController(text: widget.productId);
  late final orderNumber = TextEditingController(text: widget.orderNumber);
  late String category = categories.contains(widget.category)
      ? widget.category!
      : categories.first;
  late List<Part> products = widget.products ?? const [];
  CloudInventory? cloud;
  Uint8List? photo;
  bool saving = false;
  bool initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (initialized) return;
    initialized = true;
    cloud = CloudInventoryScope.of(context);
    if (widget.products == null) {
      loadProductCatalog(cloud: cloud).then(
        (loaded) {
          if (mounted) setState(() => products = loaded);
        },
        // The transaction still refuses a number that exists.
        onError: (Object _) {},
      );
    }
  }

  @override
  void dispose() {
    name.dispose();
    productNumber.dispose();
    orderNumber.dispose();
    super.dispose();
  }

  String get sku => newProductSku(
    productId: productNumber.text,
    supplierNumber: orderNumber.text,
    name: name.text,
  );

  void tell(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> takePhoto(ImageSource source) async {
    FocusScope.of(context).unfocus();
    Uint8List? bytes;
    try {
      bytes = await widget.pickPhoto(source);
    } catch (e) {
      if (mounted) {
        tell(
          source == ImageSource.camera
              ? 'Could not open the camera. Allow camera access in the settings.'
              : 'Could not open the photos.',
        );
      }
      return;
    }
    if (bytes == null || !mounted) return;
    if (ProductImages.contentTypeOf(bytes) == null) {
      tell('This picture format is not supported. Use a JPEG or PNG.');
      return;
    }
    if (bytes.length > ProductImages.maxBytes) {
      tell(
        'The photo is ${bytes.length ~/ 1024} KB; it may be at most '
        '${ProductImages.maxBytes ~/ 1024} KB.',
      );
      return;
    }
    setState(() => photo = bytes);
  }

  Widget photoSection() {
    final picture = photo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (picture != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.memory(picture, height: 240, fit: BoxFit.contain),
            ),
          ),
        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: saving ? null : () => takePhoto(ImageSource.camera),
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(picture == null ? 'Take photo' : 'Retake'),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.outlined(
              tooltip: 'Choose from photos',
              onPressed: saving ? null : () => takePhoto(ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined),
            ),
            if (picture != null) ...[
              const SizedBox(width: 8),
              IconButton.outlined(
                tooltip: 'Remove photo',
                onPressed: saving ? null : () => setState(() => photo = null),
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    setState(() => saving = true);
    try {
      final cloud = this.cloud;
      if (cloud != null) {
        final picture = photo;
        final row = {
          'sku': sku.toUpperCase(),
          'name': name.text.trim(),
          'category': category,
          'supplierSku': orderNumber.text.trim(),
          'imageAsset': picture == null
              ? ''
              : newProductPhotoAsset(
                  sku,
                  DateTime.now(),
                  png: ProductImages.contentTypeOf(picture) == 'image/png',
                ),
          'priceCents': 0,
        };
        await cloud.saveProduct(row, picture: picture);
        if (mounted) Navigator.pop(context, productPart(row));
        return;
      }
      final product = Part(
        id: 'custom-${DateTime.now().microsecondsSinceEpoch}',
        name: name.text.trim(),
        sku: sku,
        // Kept under its supplier number, a product has no ID of ours.
        productNumber: sku == orderNumber.text.trim() ? '' : sku,
        orderNumber: orderNumber.text.trim(),
        category: category,
      );
      final prefs = await SharedPreferences.getInstance();
      final custom =
          jsonDecode(prefs.getString(_customCatalogKey) ?? '[]') as List;
      final saved = await prefs.setString(
        _customCatalogKey,
        jsonEncode([...custom, product.toJson()]),
      );
      if (!saved) throw StateError('Could not save product');
      if (mounted) Navigator.pop(context, product);
    } catch (e, stack) {
      debugPrint('Could not save product: $e\n$stack');
      if (mounted) {
        setState(() => saving = false);
        tell(switch (e) {
          InventoryConflict() => e.message,
          FirebaseException(code: 'permission-denied') =>
            'Could not save product: the database refused it '
                '(permission denied). Are the Firestore rules deployed?',
          FirebaseException() =>
            'Could not save product (${e.code}). Please try again.',
          _ => 'Could not save product. Please try again.',
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('New product')),
    body: Form(
      key: form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // A picture needs the shared database; without it the product is
          // only saved on this device.
          if (cloud != null) photoSection(),
          TextFormField(
            controller: name,
            decoration: const InputDecoration(labelText: 'Product name'),
            textCapitalization: TextCapitalization.sentences,
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Enter a product name'
                : null,
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: productNumber,
            decoration: const InputDecoration(
              labelText: 'Our product ID',
              helperText:
                  'Optional. Without one the supplier order number is used, '
                  'else the name.',
              helperMaxLines: 2,
            ),
            validator: (value) {
              final code = sku.toLowerCase();
              // Without a name there is nothing to check yet.
              if (code.isEmpty) return null;
              if (products.any(
                (p) =>
                    p.productIdentification.toLowerCase() == code ||
                    p.sku.toLowerCase() == code,
              )) {
                return (value?.trim() ?? '').isNotEmpty
                    ? 'This product ID is already in the catalog'
                    : orderNumber.text.trim().isNotEmpty
                    ? 'This supplier order number is already in the catalog'
                    : 'A product with this name is already in the catalog';
              }
              return null;
            },
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: orderNumber,
            decoration: const InputDecoration(
              labelText: 'Supplier order number',
            ),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: category,
            decoration: const InputDecoration(labelText: 'Category'),
            items: categories
                .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                .toList(),
            onChanged: (value) => setState(() => category = value!),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: saving ? null : save,
            icon: const Icon(Icons.save_outlined),
            label: Text(saving ? 'Saving…' : 'Save product'),
          ),
        ],
      ),
    ),
  );
}
