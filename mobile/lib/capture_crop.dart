import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as image;

Uint8List cropCameraFrame(({Uint8List bytes, bool mirror}) capture) {
  final decoded = image.decodeImage(capture.bytes);
  if (decoded == null) throw const FormatException('Không đọc được ảnh chụp.');

  final upright = image.bakeOrientation(decoded);
  final side = math.min(upright.width, upright.height);
  final square = image.copyCrop(
    upright,
    x: (upright.width - side) ~/ 2,
    y: (upright.height - side) ~/ 2,
    width: side,
    height: side,
  );
  if (capture.mirror) image.flipHorizontal(square);
  // A source EXIF thumbnail can still contain pixels outside the viewfinder.
  square.exif = image.ExifData();
  return image.encodeJpg(square, quality: 94);
}
