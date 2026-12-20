import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketviz/ros/image_messages.dart';

RosImage img(String enc, int w, int h, List<int> bytes, {int step = 0, bool big = false}) =>
    RosImage.fromJson({
      'header': {'frame_id': 'cam'},
      'width': w,
      'height': h,
      'encoding': enc,
      'is_bigendian': big ? 1 : 0,
      'step': step,
      'data': base64Encode(bytes), // rosbridge sends uint8[] as base64
    });

List<int> px(Uint8List rgba, int i) => rgba.sublist(i * 4, i * 4 + 4);

void main() {
  test('rgb8 and bgr8 map channels', () {
    expect(px(rawImageToRgba(img('rgb8', 1, 1, [10, 20, 30])), 0), [10, 20, 30, 255]);
    expect(px(rawImageToRgba(img('bgr8', 1, 1, [10, 20, 30])), 0), [30, 20, 10, 255]);
    expect(px(rawImageToRgba(img('bgra8', 1, 1, [10, 20, 30, 40])), 0), [30, 20, 10, 40]);
  });

  test('row padding (step > width * bpp) is skipped', () {
    // 1x2 rgb8 with 2 padding bytes per row.
    final out = rawImageToRgba(img('rgb8', 1, 2, [1, 2, 3, 0, 0, 4, 5, 6, 0, 0], step: 5));
    expect(px(out, 0), [1, 2, 3, 255]);
    expect(px(out, 1), [4, 5, 6, 255]);
  });

  test('mono16 uses the high byte, honouring endianness', () {
    expect(px(rawImageToRgba(img('mono16', 1, 1, [0x00, 0xFF])), 0), [255, 255, 255, 255]);
    expect(px(rawImageToRgba(img('mono16', 1, 1, [0x00, 0xFF], big: true)), 0)[0], 0);
  });

  test('32FC1 depth is stretched min..max, invalid pixels are black', () {
    final b = ByteData(16)
      ..setFloat32(0, 1.0, Endian.little)
      ..setFloat32(4, 3.0, Endian.little)
      ..setFloat32(8, double.nan, Endian.little)
      ..setFloat32(12, 2.0, Endian.little);
    final out = rawImageToRgba(img('32FC1', 4, 1, b.buffer.asUint8List()));
    expect([for (var i = 0; i < 4; i++) px(out, i)[0]], [0, 255, 0, 128]);
  });

  test('16UC1 depth ignores zeros', () {
    final b = ByteData(6)
      ..setUint16(0, 0, Endian.little)
      ..setUint16(2, 1000, Endian.little)
      ..setUint16(4, 2000, Endian.little);
    final out = rawImageToRgba(img('16UC1', 3, 1, b.buffer.asUint8List()));
    expect([for (var i = 0; i < 3; i++) px(out, i)[0]], [0, 0, 255]);
  });

  test('unsupported encodings and short data throw', () {
    expect(() => rawImageToRgba(img('bayer_rggb8', 1, 1, [0])), throwsUnsupportedError);
    expect(() => rawImageToRgba(img('rgb8', 2, 2, [0, 0, 0])), throwsFormatException);
  });
}
