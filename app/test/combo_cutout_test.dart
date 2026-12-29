import 'dart:typed_data';

import 'package:destinova/combo_cutout.dart';
import 'package:flutter_test/flutter_test.dart';

/// Synthetic game layouts with known foreground and negative space. All coordinates
/// below are in screenshot space, including the panels we must never export.
class _Frame {
  _Frame(this.width, this.height, int color) : bytes = Uint8List(width * height * 4) {
    rect(0, 0, width, height, color);
  }
  final int width, height;
  final Uint8List bytes;
  ComboPixels get pixels => (width: width, height: height, rgba: bytes);
  void rect(int left, int top, int right, int bottom, int color, {int alpha = 255}) {
    for (int y = top; y < bottom; y++) {
      for (int x = left; x < right; x++) {
        final p = 4 * (y * width + x);
        bytes[p] = color >> 16;
        bytes[p + 1] = color >> 8;
        bytes[p + 2] = color;
        bytes[p + 3] = alpha;
      }
    }
  }

  void check(List<(int, int)> included, List<(int, int)> removed) {
    final mask = comboMask(pixels)!;
    for (final (x, y) in included) {
      expect(mask[y * width + x], 255, reason: 'lost subject at ($x, $y)');
    }
    for (final (x, y) in removed) {
      expect(mask[y * width + x], 0, reason: 'background at ($x, $y)');
    }
  }
}

void main() {
  test('a 4 by 3 marketplace grid offers each complete card, in reading order', () {
    final frame = _Frame(640, 384, 0x93a4b7);
    for (int y = 12; y < 350; y += 122) {
      for (int x = 18; x < 575; x += 142) {
        frame.rect(x, y, x + 134, y + 115, 0x1e2529);
        frame.rect(x + 10, y + 9, x + 74, y + 20, 0xff950a);
        frame.rect(x + 23, y + 45, x + 110, y + 57, 0x079aeb);
      }
    }
    final tiles = comboTiles(frame.pixels);
    expect(tiles.length, 12);
    expect(tiles[5], (x: 160, y: 134, width: 134, height: 115));
    final selected = _Frame(134, 115, 0x1e2529)
      ..rect(10, 9, 74, 20, 0xff950a)
      ..rect(23, 45, 110, 57, 0x079aeb);
    expect(comboTiles(selected.pixels), isEmpty);
    final mask = comboTileMask(selected.pixels)!;
    expect(mask[12 * 134 + 21], 0);
    expect(mask[51 * 134 + 51], 255);
  });
  test('a two-column market keeps the blade, dark grip and ring, excludes buyers and labels', () {
    final frame = _Frame(640, 360, 0x97a5b6)
      ..rect(10, 8, 183, 60, 0xffffff)
      ..rect(324, 50, 607, 280, 0x191c24)
      ..rect(70, 143, 173, 164, 0xff9011)
      ..rect(169, 137, 284, 174, 0x39362f)
      ..rect(177, 145, 204, 165, 0x97a5b6)
      ..rect(25, 314, 278, 340, 0xf2bc22);
    frame.check([(71, 145), (180, 140), (280, 153)], [(190, 157), (416, 145), (65, 18), (144, 325)]);
  });
  test('a marketplace tile removes dark dots and the price without swallowing the graphite handle', () {
    final frame = _Frame(250, 230, 0x98aabb)..rect(7, 6, 238, 215, 0x21282c);
    for (int x = 12; x < 235; x += 5) {
      for (int y = 16; y < 208; y += 4) {
        frame.rect(x, y, x + 1, y + 1, 0x36434a);
      }
    }
    frame.rect(19, 22, 123, 45, 0xf37502);
    frame.rect(94, 172, 156, 188, 0xffc300);
    for (int x = 33; x < 204; x++) {
      final y = 50 + x ~/ 2;
      frame.rect(x, y, x + 1, y + 18, x < 124 ? 0x027fca : 0x393632);
    }
    frame.check([(34, 69), (90, 110), (198, 159)], [(27, 33), (123, 175), (22, 160)]);
  });
  for (final dark in [false, true]) {
    test('a ${dark ? "dark inspection screen" : "gray reward card"} excludes the emblem between fingers', () {
      final bg = dark ? 0x171e27 : 0x7d8995, emblem = dark ? 0x444649 : 0x9ca7b0;
      final frame = _Frame(400, 430, bg)
        ..rect(45, 99, 349, 311, emblem)
        ..rect(150, 90, 248, 112, bg)
        ..rect(120, 196, 265, 321, 0x295339)
        ..rect(130, 123, 156, 210, 0xb56240)
        ..rect(174, 100, 196, 209, 0xc16847)
        ..rect(220, 142, 250, 242, 0x8be44e)
        ..rect(59, 12, 321, 37, 0xffb025)
        ..rect(48, 390, 368, 419, 0xf8a532);
      frame.check(
        [(132, 130), (188, 113), (232, 151), (175, 279)],
        [(165, 130), (213, 175), (53, 210), (252, 25), (162, 405)],
      );
    });
  }
  test('dark inspection with a reversed knife keeps near-black serrations and a neon handle', () {
    final frame = _Frame(462, 350, 0x161d27);
    for (int x = 62; x < 433; x++) {
      final y = 291 - x ~/ 2;
      frame.rect(x, y, x + 1, y + 31, x < 292 ? 0x03120b : 0x90ee0f);
    }
    frame.rect(259, 150, 276, 160, 0x020705);
    frame.check([(63, 265), (264, 153), (421, 85)], [(20, 201), (412, 198)]);
  });
  test('an equipped strip learns the gradient and preserves an orange blade and finger tips', () {
    final frame = _Frame(500, 290, 0x161d27);
    for (int x = 25; x < 458; x++) {
      for (int y = 20; y < 250; y++) {
        final r = 120 + x ~/ 5 - y ~/ 7, g = 66 + x ~/ 8 - y ~/ 11, b = 48 - x ~/ 28;
        frame.rect(x, y, x + 1, y + 1, (r << 16) + (g << 8) + b);
      }
    }
    frame.rect(70, 35, 380, 67, 0x371c11);
    frame.rect(96, 139, 220, 165, 0xff950a);
    frame.rect(190, 125, 325, 172, 0x293d99);
    frame.rect(321, 125, 373, 136, 0xba5946);
    frame.rect(150, 213, 330, 236, 0x0be586);
    frame.check([(98, 149), (228, 143), (356, 130)], [(201, 42), (236, 219), (77, 175), (378, 130)]);
  });
  test('an existing PNG keeps alpha and disconnected details. A blank upload has no subject', () {
    final frame = _Frame(128, 96, 0x172135);
    expect(comboMask(frame.pixels), isNull);
    frame.rect(0, 0, 128, 96, 0, alpha: 0);
    expect(comboMask(frame.pixels), isNull);
    frame.rect(12, 30, 71, 41, 0x0044fb);
    frame.rect(88, 36, 101, 41, 0xf3ee00, alpha: 113);
    final mask = comboMask(frame.pixels)!;
    expect(mask[37 * 128 + 92], 113);
    expect(mask[37 * 128 + 72], 0);
    expect(mask[37 * 128 + 62], 255);
  });
}
