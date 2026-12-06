import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

enum ComicImageIntegrityIssue {
  tooSmall,
  truncatedContainer,
  decodeFailed,
  suspiciousBlankBand,
}

class ComicImageInspection {
  const ComicImageInspection({required this.aspectRatio, this.issue});

  final double aspectRatio;
  final ComicImageIntegrityIssue? issue;

  bool get isComplete => issue == null;
}

/// Chooses a decode width that respects both the device/profile width and a
/// total RGBA pixel budget. Limiting width alone is unsafe for very tall strip
/// images because their decoded height can still allocate hundreds of MB.
int comicDecodeCacheWidth({
  required double aspectRatio,
  required int desiredWidth,
  required int maxWidth,
  required int maxDecodedBytes,
}) {
  final ratio = aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 3 / 5;
  final pixelBudget = math.max(4096, maxDecodedBytes ~/ 4);
  final pixelBound = math.sqrt(pixelBudget * ratio).floor();
  return math.max(64, math.min(math.min(desiredWidth, maxWidth), pixelBound));
}

/// Performs inexpensive container checks followed by a small decode. This
/// rejects cached HTML/error bodies, truncated JPEG/PNG/WebP/GIF files and
/// images dominated by one abnormally long blank band before the reader lays
/// them out as a full comic page.
Future<ComicImageInspection> inspectComicImageBytes(Uint8List bytes) async {
  if (bytes.length < 64) {
    return const ComicImageInspection(
      aspectRatio: 3 / 5,
      issue: ComicImageIntegrityIssue.tooSmall,
    );
  }
  if (!isKnownImageContainerComplete(bytes)) {
    return const ComicImageInspection(
      aspectRatio: 3 / 5,
      issue: ComicImageIntegrityIssue.truncatedContainer,
    );
  }

  ui.Codec? codec;
  ui.Image? image;
  try {
    codec = await ui.instantiateImageCodec(bytes, targetWidth: 32);
    final frame = await codec.getNextFrame();
    image = frame.image;
    final width = image.width;
    final height = image.height;
    if (width <= 0 || height <= 0) {
      throw const FormatException('invalid image dimensions');
    }
    final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (pixels != null &&
        hasSuspiciousBlankBand(
          pixels.buffer.asUint8List(pixels.offsetInBytes, pixels.lengthInBytes),
          width,
          height,
        )) {
      return ComicImageInspection(
        aspectRatio: width / height,
        issue: ComicImageIntegrityIssue.suspiciousBlankBand,
      );
    }
    return ComicImageInspection(aspectRatio: width / height);
  } catch (_) {
    return const ComicImageInspection(
      aspectRatio: 3 / 5,
      issue: ComicImageIntegrityIssue.decodeFailed,
    );
  } finally {
    image?.dispose();
    codec?.dispose();
  }
}

/// Reads only the image container through an [ImmutableBuffer] and decodes a
/// tiny sample. This is used for offline pages to discover their aspect ratio
/// without first decoding a full-resolution comic page on the raster thread.
Future<ComicImageInspection> inspectComicImageFile(String path) async {
  ui.ImmutableBuffer? buffer;
  ui.Codec? codec;
  ui.Image? image;
  try {
    buffer = await ui.ImmutableBuffer.fromFilePath(path);
    codec = await ui.instantiateImageCodecFromBuffer(buffer, targetWidth: 32);
    final frame = await codec.getNextFrame();
    image = frame.image;
    final width = image.width;
    final height = image.height;
    if (width <= 0 || height <= 0) {
      throw const FormatException('invalid image dimensions');
    }
    return ComicImageInspection(aspectRatio: width / height);
  } catch (_) {
    return const ComicImageInspection(
      aspectRatio: 3 / 5,
      issue: ComicImageIntegrityIssue.decodeFailed,
    );
  } finally {
    image?.dispose();
    codec?.dispose();
    buffer?.dispose();
  }
}

/// Unknown containers are left to Flutter's decoder. Known formats must have
/// their required terminator/declared payload so a partially cached response
/// can never be accepted as a complete page.
bool isKnownImageContainerComplete(Uint8List bytes) {
  if (bytes.length < 12) return false;
  if (_startsWith(bytes, const [0xFF, 0xD8])) {
    return _containsNearEnd(bytes, const [0xFF, 0xD9], 96);
  }
  if (_startsWith(bytes, const [
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
  ])) {
    return _containsNearEnd(bytes, const [
      0x49,
      0x45,
      0x4E,
      0x44,
      0xAE,
      0x42,
      0x60,
      0x82,
    ], 40);
  }
  if (_asciiAt(bytes, 0, 'RIFF') && _asciiAt(bytes, 8, 'WEBP')) {
    final declared =
        bytes[4] | (bytes[5] << 8) | (bytes[6] << 16) | (bytes[7] << 24);
    return declared >= 4 && declared + 8 <= bytes.length;
  }
  if (_asciiAt(bytes, 0, 'GIF87a') || _asciiAt(bytes, 0, 'GIF89a')) {
    var end = bytes.length - 1;
    while (end >= 0 &&
        (bytes[end] == 0 || bytes[end] == 0x0A || bytes[end] == 0x0D)) {
      end--;
    }
    return end >= 0 && bytes[end] == 0x3B;
  }
  return true;
}

/// Detects the failure pattern shown by source pages that return a mostly
/// empty page: a continuous near-white, near-uniform horizontal band taking
/// at least 72% of a reasonably tall sampled image.
bool hasSuspiciousBlankBand(Uint8List rgba, int width, int height) {
  if (width < 8 || height < 48 || rgba.length < width * height * 4) {
    return false;
  }
  var longest = 0;
  var current = 0;
  for (var y = 0; y < height; y++) {
    var minR = 255;
    var minG = 255;
    var minB = 255;
    var maxR = 0;
    var maxG = 0;
    var maxB = 0;
    var opaque = true;
    for (var x = 0; x < width; x++) {
      final offset = (y * width + x) * 4;
      final r = rgba[offset];
      final g = rgba[offset + 1];
      final b = rgba[offset + 2];
      final a = rgba[offset + 3];
      if (a < 245) opaque = false;
      if (r < minR) minR = r;
      if (g < minG) minG = g;
      if (b < minB) minB = b;
      if (r > maxR) maxR = r;
      if (g > maxG) maxG = g;
      if (b > maxB) maxB = b;
    }
    final nearWhite = minR >= 218 && minG >= 218 && minB >= 208;
    final uniform = maxR - minR <= 14 && maxG - minG <= 14 && maxB - minB <= 14;
    if (opaque && nearWhite && uniform) {
      current++;
      if (current > longest) longest = current;
    } else {
      current = 0;
    }
  }
  return longest >= (height * 0.72).ceil();
}

bool _startsWith(Uint8List bytes, List<int> signature) {
  if (bytes.length < signature.length) return false;
  for (var index = 0; index < signature.length; index++) {
    if (bytes[index] != signature[index]) return false;
  }
  return true;
}

bool _asciiAt(Uint8List bytes, int offset, String value) {
  if (offset < 0 || offset + value.length > bytes.length) return false;
  for (var index = 0; index < value.length; index++) {
    if (bytes[offset + index] != value.codeUnitAt(index)) return false;
  }
  return true;
}

bool _containsNearEnd(Uint8List bytes, List<int> marker, int searchWindow) {
  final start = (bytes.length - searchWindow).clamp(0, bytes.length);
  for (var index = bytes.length - marker.length; index >= start; index--) {
    var matches = true;
    for (var markerIndex = 0; markerIndex < marker.length; markerIndex++) {
      if (bytes[index + markerIndex] != marker[markerIndex]) {
        matches = false;
        break;
      }
    }
    if (matches) return true;
  }
  return false;
}
