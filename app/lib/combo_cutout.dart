// Foreground extraction for Critical Ops item art. Work on a bounded straight-RGBA
// frame locally. Never send the marketplace or its list of buyers with an item.
import 'dart:math' as math;
import 'dart:typed_data';

typedef ComboPixels = ({int width, int height, Uint8List rgba});

typedef ComboTile = ({int x, int y, int width, int height});

/// Locate separate market tiles by the pale gutters between them. Don't guess
/// which item the user meant when a screenshot has several complete cards.
List<ComboTile> comboTiles(ComboPixels image) {
  final w = image.width, h = image.height, rgb = image.rgba;
  if (w < 100 || h < 80 || rgb.length != 4 * w * h) return [];
  final columns = Uint32List(w), rows = Uint32List(h);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final i = 4 * (y * w + x);
      if (rgb[i + 3] < 128 || rgb[i] > 86 || rgb[i + 1] > 95 || rgb[i + 2] > 108) continue;
      columns[x]++;
      rows[y]++;
    }
  }
  // Gutters have essentially no dark pixels. Count the body of the card,
  // tolerating bright text, colored tags and changes in screen resolution.
  List<(int, int)> runs(Uint32List counts, int other) {
    final ranges = <(int, int)>[];
    int start = 0;
    for (int i = 0; i <= counts.length; i++) {
      if (i < counts.length && counts[i] > .13 * other) continue;
      if (i - start >= math.max(40, math.min(w, h) * .1)) ranges.add((start, i - start));
      start = i + 1;
    }
    return ranges;
  }

  final xs = runs(columns, h), ys = runs(rows, w);
  if (xs.length * ys.length < 2) return [];
  final tiles = <ComboTile>[];
  for (final (y, dy) in ys) {
    for (final (x, dx) in xs) {
      if (dx / dy < .92 || dx / dy > 1.33) continue;
      int dark = 0;
      for (int row = y; row < y + dy; row += 3) {
        for (int col = x; col < x + dx; col += 3) {
          final i = 4 * (row * w + col);
          if (rgb[i] < 64 && rgb[i + 1] < 74 && rgb[i + 2] < 85 && rgb[i + 3] > 200) dark++;
        }
      }
      if (dark * 9 > .57 * dx * dy) tiles.add((x: x, y: y, width: dx, height: dy));
    }
  }
  return tiles.length > 1 ? tiles : [];
}

Uint8List? comboTileMask(ComboPixels image) => comboMask(image, marketTile: true);

/// The returned mask is aligned with the source so an editor can restore original pixels.
Uint8List? comboMask(ComboPixels image, {bool marketTile = false}) {
  final w = image.width, h = image.height, rgb = image.rgba;
  if (w < 20 || h < 20 || rgb.length != 4 * w * h) return null;
  final mask = Uint8List(w * h);
  int at(double x, double y) => 4 * ((h * y).floor() * w + (w * x).floor());
  bool grayPanel(int i) {
    final r = rgb[i], g = rgb[i + 1], b = rgb[i + 2];
    return r > 112 && r < 195 && g >= r - 6 && b >= r - 9 && b - r < 49;
  }

  // Existing transparent assets keep even detached details and translucent edges.
  var clear = 0, opaque = 0;
  for (var i = 0; i < mask.length; i++) {
    mask[i] = rgb[4 * i + 3];
    if (mask[i] == 0) clear++;
    if (mask[i] > 64) opaque++;
  }
  if (clear > mask.length ~/ 15) return opaque > 8 ? mask : null;
  mask.fillRange(0, mask.length, 0);

  // Distinguish the two-column market from a wide equipped strip and an
  // inspection screen. Sample multiple rows instead of relying on resolution.
  int samples(bool Function(int i) test, List<double> xs, List<double> ys) {
    var count = 0;
    for (final y in ys) {
      for (final x in xs) {
        if (test(at(x, y))) count++;
      }
    }
    return count;
  }

  const rows = [.24, .31, .43, .57, .72, .81];
  final market =
      w > 1.35 * h &&
      samples(grayPanel, [.115, .43, .47], rows) >= 12 &&
      samples(grayPanel, [.54, .6, .84, .96], rows) >= 5;
  bool dark(int i) => rgb[i] < 58 && rgb[i + 1] < 67 && rgb[i + 2] < 78;
  bool amber(int i) => rgb[i] > 80 && rgb[i] > rgb[i + 1] * 1.3 && rgb[i + 1] > rgb[i + 2] * 1.28;
  final strip = !market && w > h * 1.35 && samples(amber, [.15, .42, .73, .85], [.29, .35, .64]) >= 6;
  final tile =
      marketTile ||
      !market &&
          !strip &&
          w / h > .88 &&
          w / h < 1.35 &&
          samples(dark, [.09, .86], [.27, .44, .58, .79]) >= 6 &&
          samples(grayPanel, [.007, .992], rows) >= 3;
  // Gloves can reach into the title and quantity rows. Find the outside of
  // the actual panel and let connectivity separate the item from UI.
  int inset({required bool vertical, required bool reverse}) {
    final length = vertical ? h : w;
    for (var n = 0; n < length ~/ 4; n++) {
      final edge = reverse ? length - 1 - n : n;
      var hits = 0;
      for (var j = 1; j <= 15; j++) {
        final x = vertical ? j * w ~/ 16 : edge;
        final y = vertical ? edge : j * h ~/ 16;
        final i = 4 * (y * w + x);
        if (strip ? rgb[i] > 64 && rgb[i] - rgb[i + 1] > 25 && rgb[i + 1] >= rgb[i + 2] - 12 : dark(i)) {
          hits++;
        }
      }
      if (hits >= 6) return n;
    }
    return 0;
  }

  final (left, top, right, bottom) = market
      ? ((.077 * w).floor(), (.205 * h).floor(), (.485 * w).ceil(), (.845 * h).ceil())
      : tile || strip
      ? (
          inset(vertical: false, reverse: false),
          inset(vertical: true, reverse: false),
          w - inset(vertical: false, reverse: true),
          h - inset(vertical: true, reverse: true),
        )
      : (0, 0, w, h);
  final dx = right - left, dy = bottom - top;
  final area = dx * dy;

  // Quantized modes covering several parts of the frame learn both surfaces
  // of a watermark, but ignore local colors on the item. Distance in chroma
  // as well as lightness keeps graphite handles against a dark blue backdrop.
  final hist = <int, _Mode>{};
  final step = math.max(1, math.min(dx, dy) ~/ 180);
  for (var y = top; y < bottom; y += step) {
    for (var x = left; x < right; x += step) {
      final i = 4 * (y * w + x);
      final key = (rgb[i] >> 4) * 256 + (rgb[i + 1] >> 4) * 16 + (rgb[i + 2] >> 4);
      final m = hist.putIfAbsent(key, _Mode.new);
      m.r += rgb[i];
      m.g += rgb[i + 1];
      m.b += rgb[i + 2];
      m.n++;
      final col = (x - left) * 6 ~/ dx, row = (y - top) * 5 ~/ dy;
      m.tiles |= 1 << (row * 6 + col);
      if (x - left < dx ~/ 16 || right - x <= dx ~/ 16 || y - top < dy ~/ 16 || bottom - y <= dy ~/ 16) {
        m.border++;
      }
      if (col == 0) m.sides |= 1;
      if (col == 5) m.sides |= 2;
      if (row == 0) m.sides |= 4;
      if (row == 4) m.sides |= 8;
    }
  }
  // A single finger can span many cells but reach just one side of the panel.
  final palette = hist.values.where((m) => m.spread >= 5 && m.sides != 0 && m.n * step * step > area * .003).toList()
    ..sort((a, b) => b.n.compareTo(a.n));
  if (palette.isEmpty) return null;
  for (final m in palette) {
    m.finish();
  }
  final darkScene = !strip && palette.first.r < 90;
  final neutral = !darkScene && !strip && (palette.first.b - palette.first.r).abs() < 50;
  // A long diagonal blade or a large hand can also reach the outer cells.
  // Never learn its paint, skin tones or charcoal grip as part of the background.
  final modes = palette
      .where((m) {
        if (strip) return m.r - m.g > 27 && m.g - m.b > 5;
        if (darkScene) {
          if (tile && !m.multipleSides) return false;
          return m.r < 88 && m.b - m.r >= 3 && m.b - m.r < 30 && m.g >= m.r && m.b >= m.g;
        }
        if (neutral) {
          // A glove can reach two outer cells. Look for actual border
          // samples, or a broad central watermark on the reward screen.
          if (m.border * step * step < area * .001 && (market || !m.multipleSides || m.spread < 10)) return false;
          return m.r > 92 && m.r < 190 && m.b - m.r >= -4 && m.b - m.r <= 48 && (2 * m.g - m.r - m.b).abs() < 15;
        }
        return m.spread >= 12;
      })
      .take(strip ? 16 : 9)
      .toList();
  if (modes.isEmpty) modes.add(palette.first);
  // The equipped card has an amber gradient. Estimate it locally so orange
  // knife paint and reddish fingertips aren't removed just for being warm.
  List<int> corner(double x, double y) {
    final colors = <int>[];
    for (var v = -3; v <= 3; v++) {
      for (var u = -3; u <= 3; u++) {
        final i = at(x + u * .008, y + v * .01);
        if (rgb[i] - rgb[i + 1] > 24 && rgb[i + 1] - rgb[i + 2] > -16) colors.add(i);
      }
    }
    if (colors.isEmpty) return [modes.first.r, modes.first.g, modes.first.b];
    colors.sort((a, b) => rgb[a].compareTo(rgb[b]));
    final i = colors[colors.length ~/ 2];
    return [rgb[i], rgb[i + 1], rgb[i + 2]];
  }

  final gradient = strip ? [corner(.12, .31), corner(.85, .31), corner(.12, .72), corner(.85, .72)] : null;
  bool onGradient(int x, int y, int i) {
    final a = (x / w - .12) / .73, b = (y / h - .31) / .41;
    final corners = gradient!;
    double delta(int c) {
      final upper = (1 - a) * corners[0][c] + a * corners[1][c];
      final lower = (1 - a) * corners[2][c] + a * corners[3][c];
      return rgb[i + c] - ((1 - b) * upper + b * lower);
    }

    final dr = delta(0), dg = delta(1), db = delta(2);
    // Shadows dim all three channels together. A dark fabric panel or
    // orange fingertip changes their proportions as well.
    if (dr < 0 && rgb[i] > 45) {
      final shade = rgb[i] / (rgb[i] - dr);
      if (shade > .43 &&
          (rgb[i + 1] - (rgb[i + 1] - dg) * shade).abs() < 8 &&
          (rgb[i + 2] - (rgb[i + 2] - db) * shade).abs() < 8) {
        return true;
      }
    }
    return dr.abs() < 38 && dg.abs() < 32 && db.abs() < 26 && (dr - dg).abs() < 18 && (dg - db).abs() < 19;
  }

  // Keep the panel visible through rings and finger gaps, even when enclosed.
  // For gray panels, distinguish good matches from uncertain ones. Gray cloth
  // and steel can be close to the backdrop without actually being part of it.
  final queue = Int32List(area);
  const nearPanel = 1, shadow = 2;
  final backgroundLimit = neutral ? 58 : (darkScene ? 82 : 208);
  final rewardShadows = neutral && !market && palette.first.b - palette.first.r <= 24;
  var end = 0;
  for (var y = top; y < bottom; y++) {
    for (var x = left; x < right; x++) {
      final p = y * w + x, i = p * 4;
      final r = rgb[i], g = rgb[i + 1], b = rgb[i + 2];
      if (strip) {
        if (!onGradient(x, y, i)) mask[p] = 255;
        continue;
      }
      var nearest = 999999;
      for (final m in modes) {
        if (tile &&
            r < m.r &&
            r > .42 * m.r &&
            (g * m.r - r * m.g).abs() < 1.6 * m.r &&
            (b * m.r - r * m.b).abs() < 1.6 * m.r) {
          nearest = 0;
          break;
        }
        final dr = r - m.r, dg = g - m.g, db = b - m.b;
        final d = dr * dr + dg * dg + db * db + (dr - db) * (dr - db) + (dg - db) * (dg - db);
        if (d < nearest) nearest = d;
      }
      if (nearest < backgroundLimit) {
        if (neutral) queue[end++] = p;
        continue;
      }
      mask[p] = 255;
      if (neutral && nearest < 208) {
        mask[p] = nearPanel;
      } else if (rewardShadows && r >= 80 && r <= 182 && b - r >= -2 && b - r <= 30 && (g * 2 - b - r).abs() < 12) {
        mask[p] = shadow;
      }
    }
  }
  if (neutral) {
    // Follow gentle color changes away from known panel pixels. A sharp edge
    // stops the flood before it eats into a glove or the side of a blade.
    void visit(int p, int q) {
      if (mask[q] == 0 || mask[q] == 255) return;
      final limit = mask[q] == nearPanel ? 10 : 3;
      for (var c = 0; c < 3; c++) {
        if ((rgb[4 * p + c] - rgb[4 * q + c]).abs() > limit) return;
      }
      mask[q] = 0;
      queue[end++] = q;
    }

    for (var head = 0; head < end; head++) {
      final p = queue[head], x = p % w;
      if (x > left) visit(p, p - 1);
      if (x + 1 < right) visit(p, p + 1);
      if (p >= (top + 1) * w) visit(p, p - w);
      if (p < (bottom - 1) * w) visit(p, p + w);
    }
  }
  if (strip) _removeEquippedLabel(image, mask, left, right, bottom);
  final labels = Int32List(mask.length);
  var label = 0, best = 0;
  double score = 0;
  // Tiny dots, borders, prices and text are separate components. Score large,
  // central connected objects. Use 8-connectivity for tips and thin edges.
  for (var y = top; y < bottom; y++) {
    for (var x = left; x < right; x++) {
      final start = y * w + x;
      if (mask[start] == 0 || labels[start] != 0) continue;
      label++;
      queue[0] = start;
      labels[start] = label;
      var n = 1, x0 = x, x1 = x, y1 = y;
      for (var head = 0; head < n; head++) {
        final p = queue[head], cx = p % w, cy = p ~/ w;
        x0 = math.min(x0, cx);
        x1 = math.max(x1, cx);
        y1 = math.max(y1, cy);
        for (var yy = math.max(top, cy - 1); yy <= math.min(bottom - 1, cy + 1); yy++) {
          for (var xx = math.max(left, cx - 1); xx <= math.min(right - 1, cx + 1); xx++) {
            final j = yy * w + xx;
            if (mask[j] == 0 || labels[j] != 0) continue;
            labels[j] = label;
            queue[n++] = j;
          }
        }
      }
      if (n < area * .004 || x1 - x0 < dx * .09 || y1 - y < dy * .035) continue;
      if (y1 < top + dy * .18 || y > top + dy * .84) continue;
      final cx = (x0 + x1 - left - right) / dx, cy = (y + y1 - top - bottom) / dy;
      final value = n / (1 + 7 * (cx * cx + cy * cy));
      if (value > score) {
        best = label;
        score = value;
      }
    }
  }
  if (best == 0 || score > area * .86) return null;
  for (var p = 0; p < mask.length; p++) {
    mask[p] = labels[p] == best ? 255 : 0;
  }
  // Fill tiny pinholes in shiny surfaces. Larger holes stay transparent.
  final filled = Uint8List.fromList(mask);
  for (var y = math.max(1, top); y < math.min(bottom, h - 1); y++) {
    for (var x = math.max(1, left); x < math.min(right, w - 1); x++) {
      final p = y * w + x;
      if (mask[p] != 0) {
        filled[p] = _edgeAlpha(mask, rgb, p, w);
        continue;
      }
      final neighbors =
          mask[p - 1] +
          mask[p + 1] +
          mask[p - w] +
          mask[p + w] +
          mask[p - w - 1] +
          mask[p - w + 1] +
          mask[p + w - 1] +
          mask[p + w + 1];
      if (neighbors >= 6 * 255) filled[p] = 255;
    }
  }
  return filled;
}

// Initial antialiasing of the silhouette. Even when the colors don't line
// up, soften stair steps but keep straight edges.
int _edgeAlpha(Uint8List mask, Uint8List rgb, int p, int w) {
  final left = mask[p - 1], right = mask[p + 1], up = mask[p - w], down = mask[p + w];
  if (left + right + up + down == 4 * 255) return 255;
  final step = (right - left).sign + w * (down - up).sign;
  final fallback = left + right + up + down <= 2 * 255 ? 192 : 255;
  if (step == 0 || mask[p + step] == 0 || mask[p - step] != 0) return fallback;
  final alpha = _coverage(rgb, p, p - step, p + step);
  return alpha == null ? fallback : math.min(alpha, fallback);
}

// Project a screenshot pixel onto the line between the panel and the item.
// A large residual indicates a different color (for example a painted stripe).
int? _coverage(Uint8List rgb, int p, int background, int foreground) {
  final inside = 4 * foreground, outside = 4 * background;
  int contrast = 0, projection = 0, distance = 0;
  for (int c = 0; c < 3; c++) {
    final delta = rgb[inside + c] - rgb[outside + c], value = rgb[4 * p + c] - rgb[outside + c];
    contrast += delta * delta;
    projection += delta * value;
    distance += value * value;
  }
  if (contrast < 900 ||
      projection < 0 ||
      projection >= contrast ||
      distance - projection * projection / contrast > 400) {
    return null;
  }
  return (255 * projection / contrast).round().clamp(16, 255);
}

/// A resized screenshot can blend the panel into several rows of pixels.
/// Follow that transition inward, correcting the mask and RGB in place.
void cleanComboEdges(ComboPixels image, Uint8List mask) {
  final w = image.width, h = image.height, rgb = image.rgba;
  const depth = 5;
  final coverage = Uint8List(depth);
  final colors = <int, int>{};
  var removed = false;
  void trace(int background, int step, int available) {
    // Leave original transparent PNGs untouched.
    if (rgb[4 * background + 3] != 255) return;
    removed = true;
    var length = 0;
    while (length < depth && length < available) {
      final p = background + (length + 1) * step;
      if (mask[p] == 0 || rgb[4 * p + 3] != 255) break;
      length++;
    }
    if (length < 2) return;
    // At a pale panel's edge, compression can leave isolated opaque specks
    // almost identical to the panel. Keep them faint without clipping tips.
    if (rgb[4 * background] > 110) {
      final first = background + step;
      int distance = 0;
      for (int c = 0; c < 3; c++) {
        final delta = rgb[4 * first + c] - rgb[4 * background + c];
        distance += delta * delta;
      }
      const tolerance = 24 * 24;
      if (distance < tolerance) mask[first] = math.min(mask[first], math.max(16, distance * 255 ~/ tolerance));
    }

    // Try the longest smooth transition first. A plateau, color change
    // or reversal stops us from borrowing across a seam or a thin blade.
    candidates:
    for (var n = length; n >= 2; n--) {
      final inside = background + n * step;
      for (int j = 1; j < n; j++) {
        final alpha = _coverage(rgb, background + j * step, background, inside);
        if (alpha == null || alpha < coverage[j - 1] + 5 || alpha > 250) continue candidates;
        coverage[j] = alpha;
      }
      for (int j = 1; j < n; j++) {
        final p = background + j * step;
        if (colors.containsKey(p) && coverage[j] >= mask[p]) continue;
        mask[p] = math.min(mask[p], coverage[j]);
        colors[p] = rgb[inside * 4] << 16 | rgb[inside * 4 + 1] << 8 | rgb[inside * 4 + 2];
      }
      return;
    }
  }

  // Only begin a trace at an actual border. Include diagonal crossings so
  // a sloping cuff gets the same treatment as a horizontal blade.
  for (int p = 0; p < mask.length; p++) {
    if (mask[p] == 0) continue;
    final x = p % w, y = p ~/ w;
    for (int dy = -1; dy <= 1; dy++) {
      if (y - dy < 0 || y - dy >= h) continue;
      for (int dx = -1; dx <= 1; dx++) {
        final step = dy * w + dx;
        if (x - dx < 0 || x - dx >= w || mask[p - step] != 0) continue;
        final across = dx == 0 ? depth : (dx < 0 ? x + 1 : w - x);
        final down = dy == 0 ? depth : (dy < 0 ? y + 1 : h - y);
        trace(p - step, step, math.min(across, down));
      }
    }
  }
  // Sample only the original pixels, even where two directions overlap.
  colors.forEach((p, color) {
    rgb[4 * p] = color >> 16;
    rgb[4 * p + 1] = color >> 8;
    rgb[4 * p + 2] = color;
  });
  if (removed) _smoothContour(image, mask);
}

// Average coverage along the silhouette, across small bumps and notches.
// The difference between opposite sides of a local square gives the inward
// normal. A weak normal means a tip, narrow gap or flat region: leave it be.
void _smoothContour(ComboPixels image, Uint8List mask) {
  final w = image.width, h = image.height, rgb = image.rgba;
  final source = Uint8List.fromList(mask);
  const radius = 4;
  for (int y = radius; y < h - radius; y++) {
    for (int x = radius; x < w - radius; x++) {
      final p = y * w + x, a = source[p];
      if (a == source[p - 1] && a == source[p + 1] && a == source[p - w] && a == source[p + w]) continue;
      // Only repair a missing pixel when the item borders it on both
      // axes. Don't grow the bounds or bleed across a straight finger gap.
      if (a == 0 && (source[p - 1] + source[p + 1] == 0 || source[p - w] + source[p + w] == 0)) continue;
      int gx = 0, gy = 0;
      for (int j = -radius; j <= radius; j++) {
        gx += source[p + w * j + radius] - source[p + w * j - radius];
        gy += source[p + j + w * radius] - source[p + j - w * radius];
      }
      final length = math.max(gx.abs(), gy.abs());
      if (length < radius * 255) continue;
      final alongX = gy.abs() >= gx.abs();
      final major = alongX ? 1 : w, minor = alongX ? w : 1;
      final slope = alongX ? -gx / gy : -gy / gx;
      double sum = a.toDouble();
      for (int k = 1; k <= radius; k++) {
        final shift = k * slope, whole = shift.truncate();
        final fraction = (shift - whole).abs();
        final d = k * major + whole * minor;
        sum += (source[p + d] + source[p - d]) * (1 - fraction);
        if (fraction > 0) {
          final next = d + (shift < 0 ? -minor : minor);
          sum += (source[p + next] + source[p - next]) * fraction;
        }
      }
      final alpha = (sum / (radius * 2 + 1)).round();
      if (a == 0 && alpha > 0) {
        // Never expose the discarded panel when repairing a notch.
        final inside = p + gx.sign + gy.sign * w;
        if (source[inside] == 0) continue;
        rgb.setRange(p * 4, p * 4 + 3, rgb, inside * 4);
      }
      mask[p] = alpha;
    }
  }
}

// Only mask an equipped badge when there is a broad, dark, straight band
// with teal lettering. On a plain inventory card the cuff uses the same rows.
void _removeEquippedLabel(ComboPixels image, Uint8List mask, int left, int right, int bottom) {
  final w = image.width, h = image.height, rgb = image.rgba;
  final starts = <int>[], ends = <int>[];
  int letters = 0, first = h, last = 0;
  for (int y = (h * .60).floor(); y < bottom; y++) {
    int start = left, teal = 0, brown = 0;
    for (int x = left; x <= right; x++) {
      if (x < right) {
        final i = 4 * (y * w + x);
        final r = rgb[i], g = rgb[i + 1], b = rgb[i + 2];
        if (r < 90 && g < 85 && b < 85) {
          if (r > g + 6 && g >= b) brown++;
          continue;
        }
        if (r < 90 && g > 65 && b > 45 && r < g * .75) {
          if (g > 115) teal++;
          continue;
        }
      }
      if (brown > w * .04 && x - start > w * .26 && start < w * .43 && x > w * .57) {
        starts.add(start);
        ends.add(x);
        letters += teal;
        first = math.min(first, y);
        last = y;
      }
      start = x + 1;
      teal = 0;
      brown = 0;
    }
  }
  if (letters < w * .06 || starts.length < h * .035 || last - first > h * .17) return;
  // A dark glove touching the badge on one row shouldn't extend the cut.
  starts.sort();
  ends.sort();
  final x0 = starts[starts.length ~/ 2], x1 = ends[ends.length ~/ 2];
  for (int y = first; y <= last; y++) {
    mask.fillRange(y * w + x0, y * w + x1, 0);
  }
}

class _Mode {
  int n = 0, r = 0, g = 0, b = 0, tiles = 0, sides = 0, border = 0;
  bool get multipleSides => (sides & (sides - 1)) != 0;
  int get spread {
    var bits = tiles, count = 0;
    while (bits != 0) {
      bits &= bits - 1;
      count++;
    }
    return count;
  }

  void finish() {
    r ~/= n;
    g ~/= n;
    b ~/= n;
  }
}
