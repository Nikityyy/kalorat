import 'dart:js_interop';
import 'dart:typed_data';

import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

@JS('benchBarcode')
external void _showBarcode(String code);

@JS('performance.now')
external double _now();

const canShowBarcode = true;

/// Puts [code] in front of the camera, or takes it away when empty.
void showBarcode(String code) => _showBarcode(code);

/// Milliseconds since the page was opened.
double? sinceNavigation() => _now();

Future<XFile> pickedFile(Uint8List bytes, String name) async =>
    XFile.fromData(bytes, name: name, mimeType: 'image/jpeg');
