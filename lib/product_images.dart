import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// The products' pictures in the shared database
/// (workshops/molenstraat/productImages, saved by tool/product_images): one
/// document per picture, named like the file in a product's imageAsset, so
/// "assets/products/oxv8-13.png" finds the document "oxv8-13.png".
///
/// A picture is read once and kept until the app is closed or another
/// account signs in. Without a picture in the database (or without a
/// connection) the caller shows the picture bundled with the app.
class ProductImages {
  static CollectionReference<Map<String, dynamic>>? _source;
  static final _loaded = <String, Future<Uint8List?>>{};

  /// Whether pictures are read from the database (signed in to Firebase).
  static bool get enabled => _source != null;

  /// Sets where pictures are read from; null when signed out.
  static void use(CollectionReference<Map<String, dynamic>>? source) {
    _source = source;
    _loaded.clear();
  }

  /// The document name of [imageAsset]: its file name in lower case.
  static String nameOf(String imageAsset) =>
      imageAsset.split('/').last.trim().toLowerCase();

  /// A Firestore document holds at most 1 MiB; same limit as
  /// tool/product_images.
  static const maxBytes = 900 * 1024;

  /// The content type of a JPEG or PNG picture, or null for anything else.
  static String? contentTypeOf(Uint8List bytes) {
    if (bytes.length > 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length > 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    return null;
  }

  /// The document of a picture taken in the app, in the format of
  /// tool/product_images.
  static Map<String, dynamic> document(Uint8List bytes) => {
    'bytes': Blob(bytes),
    'contentType': contentTypeOf(bytes),
    'sha256': sha256.convert(bytes).toString(),
  };

  /// Keeps [bytes] as the picture of [imageAsset], so a picture just saved
  /// is shown without reading it back.
  static void remember(String imageAsset, Uint8List bytes) {
    final name = nameOf(imageAsset);
    if (name.isNotEmpty) _loaded[name] = SynchronousFuture(bytes);
  }

  /// The picture saved for [imageAsset], or null when there is none or it
  /// could not be read.
  static Future<Uint8List?> load(String imageAsset) {
    final source = _source;
    final name = nameOf(imageAsset);
    if (source == null || name.isEmpty) return SynchronousFuture(null);
    return _loaded[name] ??= _read(source, name);
  }

  static Future<Uint8List?> _read(
    CollectionReference<Map<String, dynamic>> source,
    String name,
  ) async {
    try {
      final bytes = (await source.doc(name).get()).data()?['bytes'];
      if (bytes is Blob && bytes.bytes.isNotEmpty) return bytes.bytes;
      if (bytes is Uint8List && bytes.isNotEmpty) return bytes;
    } on Exception catch (e) {
      debugPrint('Product picture $name: $e');
    }
    return null;
  }
}
