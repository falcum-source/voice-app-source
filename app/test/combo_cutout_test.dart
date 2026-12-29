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
  test('gray glove fabric and shaded fingertips survive a blue-gray marketplace panel', () {
    const panel = 0x97a5b6;
    final frame = _Frame(640, 360, panel)
      ..rect(352, 88, 448, 250, 0x323336)
      ..rect(96, 142, 194, 242, 0x94d112)
      ..rect(102, 150, 164, 221, 0x888a8c)
      ..rect(125, 178, 152, 195, panel)
      // The same slightly off-panel color occurs on fabric and as a
      // highlight running across the background between the fingers.
      ..rect(115, 199, 144, 209, 0x9aa5b2)
      ..rect(206, 145, 276, 155, 0x9aa5b2)
      ..rect(166, 115, 194, 182, 0x888a8c)
      ..rect(178, 115, 261, 140, 0xa2a3a4)
      ..rect(191, 157, 268, 181, 0x6e7377)
      ..rect(215, 164, 256, 169, 0x8e9193);
    final mask = comboMask(frame.pixels)!;
    for (final (x, y) in [(108, 160), (131, 203), (176, 119), (251, 129), (211, 176), (229, 167)]) {
      expect(mask[y * 640 + x], 255, reason: 'cut through fabric at ($x, $y)');
    }
    for (final (x, y) in [(130, 182), (230, 151), (394, 145)]) {
      expect(mask[y * 640 + x], 0, reason: 'filled glove gap or included buyers at ($x, $y)');
    }
  });
  test('soften blended silhouette pixels without blurring the glove or filling a ring', () {
    const panel = 0x96a6b6;
    final frame = _Frame(240, 240, panel)
      ..rect(50, 70, 180, 162, 0x22da46)
      ..rect(49, 80, 50, 146, 0x5cc07e)
      ..rect(97, 90, 110, 108, panel);
    final mask = comboMask(frame.pixels)!;
    expect(mask[120 * 240 + 48], 0);
    expect(mask[120 * 240 + 49], inInclusiveRange(115, 140));
    expect(mask[120 * 240 + 50], 255);
    expect(mask[100 * 240 + 102], 0);
    expect(mask[120 * 240 + 179], 255);
    expect(mask[70 * 240 + 50], inExclusiveRange(128, 255));
  });
  test('a multi-pixel fringe takes the color of the cuff without losing its white trim', () {
    // Four edge pixels contain 20%, 40%, 60% and 80% of the dark cuff.
    const panel = 0x96a0b4, cuff = 0x192337;
    final frame = _Frame(144, 128, panel)
      ..rect(30, 30, 114, 94, cuff)
      ..rect(30, 30, 31, 94, 0x7d879b)
      ..rect(31, 30, 32, 94, 0x646e82)
      ..rect(32, 30, 33, 94, 0x4b5569)
      ..rect(33, 30, 34, 94, 0x323c50)
      ..rect(112, 30, 114, 94, 0xffffff)
      ..rect(60, 44, 80, 68, panel);
    final mask = comboMask(frame.pixels)!;
    cleanComboEdges(frame.pixels, mask);
    final start = 60 * frame.width + 30;
    expect(mask.sublist(start - 1, start + 5), [0, 51, 102, 153, 204, 255]);
    for (int p = start; p < start + 4; p++) {
      expect(frame.bytes.sublist(p * 4, p * 4 + 3), [25, 35, 55]);
    }
    expect(mask[start + 36], 0);
    expect(mask[start + 83], 255);
    expect(frame.bytes.sublist(4 * (start + 83), 4 * (start + 84)), [255, 255, 255, 255]);
  });
  test('a diagonal blade edge sheds the panel color on either slope', () {
    for (final slope in [-1, 1]) {
      final frame = _Frame(128, 128, 0x96a0b4);
      for (int x = 25; x < 102; x++) {
        final y = 52 + slope * (x - 64);
        frame
          ..rect(x, y, x + 1, y + 24, 0x192337)
          ..rect(x, y, x + 1, y + 2, 0x7d879b)
          ..rect(x, y + 2, x + 1, y + 4, 0x646e82)
          ..rect(x, y + 4, x + 1, y + 6, 0x4b5569)
          ..rect(x, y + 6, x + 1, y + 8, 0x323c50);
      }
      final mask = comboMask(frame.pixels)!;
      cleanComboEdges(frame.pixels, mask);
      for (int y = 52; y < 60; y++) {
        final p = y * frame.width + 64;
        expect(frame.bytes.sublist(4 * p, 4 * p + 3), [25, 35, 55]);
        expect(mask[p], 51 * (1 + (y - 52) ~/ 2));
      }
    }
  });
  test('pale fingertips lose the single-pixel teeth but keep the space between them', () {
    const panel = 0x97a5b6, fabric = 0xdcd9c8;
    final frame = _Frame(144, 128, panel)
      ..rect(30, 34, 119, 52, fabric)
      ..rect(30, 56, 125, 74, fabric)
      ..rect(30, 42, 52, 86, 0x8db614)
      ..rect(74, 34, 75, 35, panel)
      ..rect(92, 33, 93, 34, fabric);
    final mask = comboMask(frame.pixels)!;
    int at(int x, int y) => y * frame.width + x;
    cleanComboEdges(frame.pixels, mask);
    expect(mask[at(74, 34)], greaterThan(175), reason: 'one-pixel notch');
    expect(frame.bytes[4 * at(74, 34)], 220, reason: 'borrowed the fabric color, not the panel');
    expect(mask[at(92, 33)], lessThan(50), reason: 'one-pixel spike');
    expect(mask[at(86, 40)], 255);
    for (int y = 52; y < 56; y++) {
      expect(mask[at(85, y)], 0);
    }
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
  for (final fromGrid in [false, true]) {
    test('a ${fromGrid ? "grid" : "standalone"} card keeps high fingertips, dark panels and the whole cuff', () {
      const background = 0x20262b;
      final frame = _Frame(410, 398, fromGrid ? background : 0x98a5b8);
      if (!fromGrid) frame.rect(10, 10, 400, 388, background);
      // The top finger reaches the same rows as the title. The wrist extends
      // under the quantity's usual position. Neither is part of the UI.
      frame
        ..rect(23, 33, 155, 74, 0xff950a)
        ..rect(96, 142, 240, 289, 0x9acc1b)
        ..rect(152, 100, 232, 198, 0xabc919)
        ..rect(195, 66, 286, 118, 0xa2c517)
        ..rect(275, 62, 341, 91, 0xdad7c1)
        ..rect(229, 145, 365, 174, 0x3c4651)
        ..rect(132, 168, 182, 199, 0x13181f)
        ..rect(45, 271, 191, 320, 0x547b0a)
        ..rect(79, 313, 122, 346, 0x99cc22)
        ..rect(176, 333, 254, 354, 0xffc300);
      final mask = fromGrid ? comboTileMask(frame.pixels)! : comboMask(frame.pixels)!;
      for (final (x, y) in [(336, 62), (345, 160), (150, 178), (181, 318), (105, 345)]) {
        expect(mask[y * 410 + x], 255, reason: 'cut through glove at ($x, $y)');
      }
      for (final (x, y) in [(60, 53), (306, 120), (181, 340), (5, 394)]) {
        expect(mask[y * 410 + x], 0, reason: 'kept UI or filled finger gap at ($x, $y)');
      }
    });
  }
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
  test('inventory cuffs extend below the badge line when no label covers them', () {
    final frame = _Frame(500, 300, 0x161d27)
      ..rect(25, 16, 455, 268, 0xc47b39)
      ..rect(64, 34, 400, 62, 0x422817)
      ..rect(175, 105, 278, 226, 0x3c4651)
      ..rect(268, 115, 368, 134, 0xb75436)
      ..rect(128, 198, 215, 255, 0x7bbc23);
    frame.check([(182, 249), (200, 220), (361, 122)], [(82, 45), (460, 151), (177, 261)]);
    // The badge actually touches the glove. Keep the exposed cuff at the
    // left and below it, dropping only the opaque overlay.
    frame.rect(150, 214, 333, 244, 0x3b261b);
    for (int x = 181; x < 309; x += 16) {
      frame.rect(x, 221, x + 7, 237, 0x06d198);
    }
    frame.check([(131, 220), (154, 250), (200, 213)], [(182, 225), (155, 218), (322, 240)]);
  });
  test('an existing PNG keeps alpha and disconnected details. A blank upload has no subject', () {
    final frame = _Frame(128, 96, 0x172135);
    expect(comboMask(frame.pixels), isNull);
    frame.rect(0, 0, 128, 96, 0, alpha: 0);
    expect(comboMask(frame.pixels), isNull);
    frame.rect(12, 30, 71, 41, 0x0044fb);
    frame.rect(88, 36, 101, 41, 0xf3ee00, alpha: 113);
    final original = Uint8List.fromList(frame.bytes);
    final mask = comboMask(frame.pixels)!;
    cleanComboEdges(frame.pixels, mask);
    expect(frame.bytes, original);
    expect(mask[37 * 128 + 92], 113);
    expect(mask[37 * 128 + 72], 0);
    expect(mask[37 * 128 + 62], 255);
  });
}
