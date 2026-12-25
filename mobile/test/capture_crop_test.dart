import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:so_ky_niem/capture_crop.dart';

image.Image _stripedPhoto({int orientation = 1}) {
  final photo = image.Image(width: 120, height: 60);
  for (final pixel in photo) {
    final x = pixel.x;
    if (x < 30 || x >= 90) {
      pixel.setRgb(255, 0, 0);
    } else if (x < 60) {
      pixel.setRgb(0, 255, 0);
    } else {
      pixel.setRgb(0, 0, 255);
    }
  }
  photo.exif.imageIfd.orientation = orientation;
  return photo;
}

void main() {
  test('camera capture saves the centered square without its outer bands', () {
    final result = cropCameraFrame((
      bytes: image.encodeJpg(_stripedPhoto()),
      mirror: false,
    ));
    final square = image.decodeJpg(result)!;
    expect((square.width, square.height), (60, 60));
    expect(square.getPixel(8, 30).g, greaterThan(230));
    expect(square.getPixel(51, 30).b, greaterThan(230));
    expect(image.decodeJpgExif(result), isNull);
  });

  test('front camera saves the square in the mirrored preview orientation', () {
    final result = cropCameraFrame((
      bytes: image.encodeJpg(_stripedPhoto()),
      mirror: true,
    ));
    final square = image.decodeJpg(result)!;
    expect(square.getPixel(8, 30).b, greaterThan(230));
    expect(square.getPixel(51, 30).g, greaterThan(230));
  });

  test('portrait orientation is baked into the square before encoding', () {
    final result = cropCameraFrame((
      bytes: image.encodeJpg(_stripedPhoto(orientation: 6)),
      mirror: false,
    ));
    final square = image.decodeJpg(result)!;
    expect((square.width, square.height), (60, 60));
    expect(square.getPixel(30, 8).g, greaterThan(230));
    expect(square.getPixel(30, 51).b, greaterThan(230));
  });
}
