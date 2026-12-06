import 'dart:convert';
import 'dart:typed_data';

import 'package:arcshelf/core/image_integrity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('known image containers reject truncated payloads', () {
    final completeJpeg = Uint8List.fromList([
      0xFF,
      0xD8,
      ...List<int>.filled(80, 0x11),
      0xFF,
      0xD9,
    ]);
    final truncatedJpeg = Uint8List.fromList([
      0xFF,
      0xD8,
      ...List<int>.filled(82, 0x11),
    ]);

    expect(isKnownImageContainerComplete(completeJpeg), isTrue);
    expect(isKnownImageContainerComplete(truncatedJpeg), isFalse);

    final webp = Uint8List.fromList([
      0x52,
      0x49,
      0x46,
      0x46,
      0x0C,
      0,
      0,
      0,
      0x57,
      0x45,
      0x42,
      0x50,
    ]);
    expect(isKnownImageContainerComplete(webp), isFalse);
  });

  test('a complete decodable PNG passes the integrity inspection', () async {
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
      '+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );

    final result = await inspectComicImageBytes(png);

    expect(result.isComplete, isTrue);
    expect(result.aspectRatio, 1);
  });

  test('an abnormally long uniform blank band is detected', () {
    const width = 16;
    const height = 100;
    final pixels = Uint8List(width * height * 4);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final offset = (y * width + x) * 4;
        final blank = y < 75;
        pixels[offset] = blank ? 246 : (x * 13) % 255;
        pixels[offset + 1] = blank ? 240 : (y * 7) % 255;
        pixels[offset + 2] = blank ? 232 : 80;
        pixels[offset + 3] = 255;
      }
    }

    expect(hasSuspiciousBlankBand(pixels, width, height), isTrue);
    expect(
      hasSuspiciousBlankBand(pixels.sublist(75 * width * 4), width, 25),
      isFalse,
    );
  });

  test('very tall comic decode width respects the RGBA memory budget', () {
    final width = comicDecodeCacheWidth(
      aspectRatio: 0.02,
      desiredWidth: 2560,
      maxWidth: 2560,
      maxDecodedBytes: 16 * 1024 * 1024,
    );

    final decodedHeight = (width / 0.02).ceil();
    expect(width * decodedHeight * 4, lessThanOrEqualTo(16 * 1024 * 1024));
    expect(width, lessThan(400));
  });
}
