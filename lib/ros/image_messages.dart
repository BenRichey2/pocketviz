// sensor_msgs/Image and sensor_msgs/CompressedImage decoding.
import 'dart:typed_data';

import 'messages.dart';

class RosImage {
  RosImage({
    required this.frameId,
    required this.width,
    required this.height,
    required this.encoding,
    required this.bigEndian,
    required this.step,
    required this.data,
  });

  final String frameId;
  final int width, height, step;
  final String encoding;
  final bool bigEndian;
  final Uint8List data;

  factory RosImage.fromJson(Map<String, dynamic> m) => RosImage(
        frameId: frameIdOf(m),
        width: (m['width'] as num?)?.toInt() ?? 0,
        height: (m['height'] as num?)?.toInt() ?? 0,
        encoding: ((m['encoding'] as String?) ?? '').toLowerCase(),
        bigEndian: (m['is_bigendian'] as num?)?.toInt() == 1 || m['is_bigendian'] == true,
        step: (m['step'] as num?)?.toInt() ?? 0,
        data: decodeBytes(m['data']),
      );
}

class RosCompressedImage {
  RosCompressedImage(this.frameId, this.format, this.data);
  final String frameId;
  final String format; // e.g. "jpeg", "png", "rgb8; jpeg compressed bgr8"
  final Uint8List data;

  factory RosCompressedImage.fromJson(Map<String, dynamic> m) => RosCompressedImage(
        frameIdOf(m),
        (m['format'] as String?) ?? '',
        decodeBytes(m['data']),
      );
}

/// Encodings [rawImageToRgba] understands.
const supportedImageEncodings = {
  'rgb8', 'bgr8', 'rgba8', 'bgra8', 'mono8', 'mono16', //
  '8uc1', '8uc3', '8uc4', '16uc1', '32fc1',
};

/// Converts a raw sensor_msgs/Image to tightly packed RGBA8888 pixels.
///
/// Colour encodings are copied. Single-channel images are shown as
/// greyscale: `mono8`/`8UC1` as-is, `mono16` by its high byte, and depth
/// images (`16UC1` in mm, `32FC1` in m) stretched between their smallest and
/// largest valid value, as RViz does. Invalid depth (0, NaN, inf) is black.
///
/// Throws [UnsupportedError] for other encodings (Bayer, YUV, ...).
Uint8List rawImageToRgba(RosImage img) {
  final w = img.width, h = img.height;
  final out = Uint8List(w * h * 4);
  if (w == 0 || h == 0) return out;

  final enc = img.encoding;
  final bpp = switch (enc) {
    'rgb8' || 'bgr8' || '8uc3' => 3,
    'rgba8' || 'bgra8' || '8uc4' => 4,
    'mono8' || '8uc1' => 1,
    'mono16' || '16uc1' => 2,
    '32fc1' => 4,
    _ => throw UnsupportedError('Unsupported image encoding "${img.encoding}"'),
  };
  final step = img.step == 0 ? w * bpp : img.step;
  if (step < w * bpp || img.data.length < step * (h - 1) + w * bpp) {
    throw const FormatException('Image data is shorter than width x height');
  }
  final src = img.data;
  final endian = img.bigEndian ? Endian.big : Endian.little;
  final bd = ByteData.sublistView(src);

  // Colour: (r, g, b, a) byte offsets within a pixel.
  final (int, int, int, int)? order = switch (enc) {
    'rgb8' => (0, 1, 2, -1),
    'bgr8' || '8uc3' => (2, 1, 0, -1), // OpenCV's default channel order is BGR
    'rgba8' => (0, 1, 2, 3),
    'bgra8' || '8uc4' => (2, 1, 0, 3),
    _ => null,
  };
  if (order != null) {
    final (r, g, b, a) = order;
    for (var y = 0; y < h; y++) {
      var s = y * step, o = y * w * 4;
      for (var x = 0; x < w; x++, s += bpp, o += 4) {
        out[o] = src[s + r];
        out[o + 1] = src[s + g];
        out[o + 2] = src[s + b];
        out[o + 3] = a < 0 ? 255 : src[s + a];
      }
    }
    return out;
  }

  // Single channel: read every pixel as a double, then map to 0..255.
  double read(int s) => switch (enc) {
        'mono8' || '8uc1' => src[s].toDouble(),
        'mono16' || '16uc1' => bd.getUint16(s, endian).toDouble(),
        _ => bd.getFloat32(s, endian),
      };
  final isDepth = enc == '16uc1' || enc == '32fc1';
  bool valid(double v) => v.isFinite && (!isDepth || v > 0);

  var lo = 0.0, hi = 255.0;
  if (isDepth) {
    lo = double.infinity;
    hi = double.negativeInfinity;
    for (var y = 0; y < h; y++) {
      for (var x = 0, s = y * step; x < w; x++, s += bpp) {
        final v = read(s);
        if (!valid(v)) continue;
        if (v < lo) lo = v;
        if (v > hi) hi = v;
      }
    }
    if (!lo.isFinite) lo = hi = 0; // no valid pixels
  }
  final scale = hi > lo ? 255 / (hi - lo) : 0.0;

  for (var y = 0; y < h; y++) {
    var s = y * step, o = y * w * 4;
    for (var x = 0; x < w; x++, s += bpp, o += 4) {
      final v = read(s);
      final g = enc == 'mono16'
          ? v.toInt() >> 8
          : valid(v)
              ? ((v - lo) * scale).round().clamp(0, 255)
              : 0;
      out[o] = out[o + 1] = out[o + 2] = g;
      out[o + 3] = 255;
    }
  }
  return out;
}
