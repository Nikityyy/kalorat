import 'dart:io';
import 'dart:typed_data';

import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

/// Needs a camera picture the benchmark controls; only the web run has one.
const canShowBarcode = false;
void showBarcode(String code) {}

double? sinceNavigation() => null;

Future<XFile> pickedFile(Uint8List bytes, String name) async {
  final file = File('${Directory.systemTemp.path}/$name');
  await file.writeAsBytes(bytes);
  return XFile(file.path);
}
