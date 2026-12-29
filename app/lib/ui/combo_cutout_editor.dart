import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../combo_cutout.dart';
import '../image_resources.dart';
import '../l10n/language.dart';
import 'theme.dart';
import 'media_download.dart';

/// Keep a 2048 × 1152 marketplace screen at source resolution. Limit both the
/// long side and the pixel count to bound the editor's working buffers.
/// The caller owns the returned image.
@visibleForTesting
Future<ui.Image> decodeComboImage(Uint8List bytes) async {
  // Encoded image descriptors have no width or height on Flutter web.
  // Let the decoder supply the dimensions and own the input buffer.
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(bytes),
    getTargetSize: (width, height) {
      final scale = math.min(1.0, math.min(2048 / math.max(width, height), math.sqrt(2048 * 1152 / (width * height))));
      return ui.TargetImageSize(
        width: math.max(1, (scale * width).round()),
        height: math.max(1, (scale * height).round()),
      );
    },
  );
  return takeFirstFrame(codec);
}

/// Only the reviewed, trimmed PNG goes to the server.
Future<OutgoingPicture?> cutoutEditor(BuildContext context, Uint8List bytes) async {
  var original = await decodeComboImage(bytes);
  ui.Image? isolated;
  Rect? bounds;
  try {
    var rgba = (await original.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!.buffer.asUint8List();
    final tiles = comboTiles((width: original.width, height: original.height, rgba: rgba));
    if (tiles.isNotEmpty) {
      if (!context.mounted) return null;
      final page = MaterialPageRoute<ComboTile>(builder: (_) => _PickCard(original, tiles));
      final tile = await Navigator.push(context, page);
      await page.completed;
      if (tile == null || !context.mounted) return null;
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawImage(original, Offset(-tile.x.toDouble(), -tile.y.toDouble()), Paint());
      final drawing = recorder.endRecording();
      try {
        final cropped = await drawing.toImage(tile.width, tile.height);
        original.dispose();
        original = cropped;
      } finally {
        drawing.dispose();
      }
      rgba = (await original.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!.buffer.asUint8List();
    }
    final pixels = (width: original.width, height: original.height, rgba: rgba);
    final mask = await compute(tiles.isEmpty ? comboMask : comboTileMask, pixels);
    if (mask != null) {
      cleanComboEdges(pixels, mask);
      var x0 = original.width, y0 = original.height, x1 = 0, y1 = 0;
      for (int p = 0; p < mask.length; p++) {
        if (mask[p] > 0) {
          final x = p % original.width, y = p ~/ original.width;
          x0 = math.min(x0, x);
          y0 = math.min(y0, y);
          x1 = math.max(x1, x);
          y1 = math.max(y1, y);
        }
        rgba[4 * p + 3] = mask[p];
        // Native raw descriptors use premultiplied RGBA. Flutter web wraps
        // the pixels in a BMP, which expects straight color at soft edges.
        if (!kIsWeb && mask[p] != 255) {
          for (int c = 0; c < 3; c++) {
            final i = p * 4 + c;
            rgba[i] = (rgba[i] * mask[p] + 127) ~/ 255;
          }
        }
      }
      bounds = Rect.fromLTRB(x0.toDouble(), y0.toDouble(), x1 + 1.0, y1 + 1.0);
      final data = await ui.ImmutableBuffer.fromUint8List(rgba);
      final desc = ui.ImageDescriptor.raw(
        data,
        width: original.width,
        height: original.height,
        pixelFormat: ui.PixelFormat.rgba8888,
      );
      try {
        isolated = await takeFirstFrame(await desc.instantiateCodec());
      } finally {
        desc.dispose();
        data.dispose();
      }
    }
    if (!context.mounted) return null;
    final page = MaterialPageRoute<OutgoingPicture>(builder: (_) => _Review(original, isolated, bounds));
    final answer = await Navigator.push(context, page);
    await page.completed;
    return answer;
  } finally {
    original.dispose();
    isolated?.dispose();
  }
}

class _PickCard extends StatelessWidget {
  const _PickCard(this.image, this.tiles);
  final ui.Image image;
  final List<ComboTile> tiles;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l.comboPickTile)),
      body: SafeArea(
        child: InteractiveViewer(
          maxScale: 6,
          child: Center(
            child: AspectRatio(
              aspectRatio: image.width / image.height,
              child: LayoutBuilder(
                builder: (_, box) {
                  final scale = box.maxWidth / image.width;
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      RawImage(image: image, fit: BoxFit.fill),
                      for (final (index, tile) in tiles.indexed)
                        Positioned(
                          left: tile.x * scale,
                          top: tile.y * scale,
                          width: tile.width * scale,
                          height: tile.height * scale,
                          child: Semantics(
                            button: true,
                            label: l.comboTile(index + 1),
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => Navigator.pop(context, tile),
                              child: DecoratedBox(
                                decoration: BoxDecoration(border: Border.all(color: accent, width: 2)),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Review extends StatefulWidget {
  const _Review(this.original, this.isolated, this.bounds);
  final Rect? bounds;
  final ui.Image original;
  final ui.Image? isolated;
  @override
  State<_Review> createState() => _ReviewState();
}

typedef _Stroke = ({bool restore, Path path, double width});

class _ReviewState extends State<_Review> {
  bool restore = false, blank = false, busy = false;
  double brush = 22;
  bool pan = false;
  final transform = TransformationController();
  Size? viewSize;

  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  // Start close enough to inspect the item even when it occupies a small
  // corner of a wide market screenshot. All brush paths remain in source pixels.
  void fit(Size size) {
    if (viewSize == size) return;
    viewSize = size;
    final bounds = widget.bounds;
    if (bounds == null) return;
    final w = widget.original.width, h = widget.original.height;
    final scale = (.88 * math.min(w / bounds.width, h / bounds.height)).clamp(1.0, 4.0);
    final tx = (size.width * (.5 - scale * bounds.center.dx / w)).clamp((1 - scale) * size.width, 0.0);
    final ty = (size.height * (.5 - scale * bounds.center.dy / h)).clamp((1 - scale) * size.height, 0.0);
    transform.value = Matrix4.identity()
      ..translateByDouble(tx, ty, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  bool get canExport => !busy && (strokes.isNotEmpty || (widget.isolated != null && !blank));
  final strokes = <_Stroke>[];

  @override
  Widget build(BuildContext context) {
    final l = context.l10n, original = widget.original;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.comboCutout),
        actions: [
          IconButton(
            onPressed: canExport ? () => save(download: true) : null,
            icon: const Icon(Icons.download_outlined),
            tooltip: l.comboSavePng,
          ),
          IconButton(
            onPressed: strokes.isEmpty || busy ? null : () => setState(strokes.removeLast),
            icon: const Icon(Icons.undo),
            tooltip: l.comboUndo,
          ),
          IconButton(
            onPressed: busy
                ? null
                : () => setState(() {
                    strokes.clear();
                    blank = false;
                    restore = pan = false;
                    viewSize = null;
                  }),
            icon: const Icon(Icons.refresh),
            tooltip: l.comboReset,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Center(
                  child: AspectRatio(
                    aspectRatio: original.width / original.height,
                    child: LayoutBuilder(
                      builder: (context, box) {
                        fit(box.biggest);
                        final ratio = original.width / box.maxWidth;
                        void start(Offset p) {
                          if (busy) return;
                          final point = p * ratio;
                          setState(
                            () => strokes.add((
                              restore: restore,
                              path: Path()
                                ..moveTo(point.dx, point.dy)
                                ..relativeLineTo(.01, 0),
                              width: brush * ratio / transform.value.getMaxScaleOnAxis(),
                            )),
                          );
                        }

                        return InteractiveViewer(
                          transformationController: transform,
                          maxScale: 10,
                          panEnabled: pan,
                          scaleEnabled: pan,
                          child: IgnorePointer(
                            ignoring: pan,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onPanDown: (d) => start(d.localPosition),
                              onPanUpdate: (d) {
                                if (busy || strokes.isEmpty) return;
                                final p = d.localPosition * ratio;
                                setState(() => strokes.last.path.lineTo(p.dx, p.dy));
                              },
                              child: CustomPaint(
                                painter: _Preview(original, widget.isolated, strokes, blank, guide: restore),
                                size: box.biggest,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
            Flexible(
              fit: FlexFit.loose,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      pan
                          ? l.comboZoomHelp
                          : widget.isolated == null
                          ? l.comboNoCutout
                          : l.comboCutoutHint,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: mutedText),
                    ),
                    Wrap(
                      spacing: 8,
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ChoiceChip(
                          label: Text(l.comboPan),
                          selected: pan,
                          onSelected: (_) => setState(() => pan = true),
                        ),
                        ChoiceChip(
                          label: Text(l.comboErase),
                          selected: !pan && !restore,
                          onSelected: (_) => setState(() {
                            pan = false;
                            restore = false;
                          }),
                        ),
                        ChoiceChip(
                          label: Text(l.comboRestore),
                          selected: !pan && restore,
                          onSelected: (_) => setState(() {
                            pan = false;
                            restore = true;
                          }),
                        ),
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => setState(() {
                                  blank = true;
                                  pan = false;
                                  strokes.clear();
                                  restore = true;
                                }),
                          child: Text(l.comboClear),
                        ),
                      ],
                    ),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
                      child: Row(
                        children: [
                          Text(l.comboBrush),
                          Expanded(
                            child: Slider(value: brush, min: 3, max: 90, onChanged: (v) => setState(() => brush = v)),
                          ),
                          Container(
                            width: 24,
                            height: 24,
                            alignment: Alignment.center,
                            child: Icon(Icons.circle, size: brush / 4 + 1, color: accent),
                          ),
                        ],
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: canExport ? save : null,
                      icon: const Icon(Icons.check),
                      label: Text(l.comboUsePng),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> save({bool download = false}) async {
    setState(() => busy = true);
    try {
      final src = widget.original;
      final rec = ui.PictureRecorder();
      _Preview(src, widget.isolated, strokes, blank).draw(Canvas(rec));
      final drawing = rec.endRecording();
      final image = await drawing.toImage(src.width, src.height);
      drawing.dispose();
      try {
        final data = (await image.toByteData())!.buffer.asUint8List();
        var left = src.width, top = src.height, right = -1, bottom = -1;
        for (var y = 0; y < src.height; y++) {
          for (var x = 0; x < src.width; x++) {
            if (data[4 * (y * src.width + x) + 3] == 0) continue;
            left = math.min(left, x);
            top = math.min(top, y);
            right = math.max(right, x);
            bottom = math.max(bottom, y);
          }
        }
        if (!mounted) return;
        if (right < left) {
          showMessage(context, context.l10n.comboEmptyCut);
          return;
        }
        final trim = ui.PictureRecorder();
        Canvas(trim).drawImage(image, Offset(2.0 - left, 2.0 - top), Paint());
        final pic = trim.endRecording();
        final cropped = await pic.toImage(right - left + 5, bottom - top + 5);
        pic.dispose();
        try {
          final png = (await cropped.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
          if (!mounted) return;
          if (download) {
            await downloadPicture(context, png);
          } else {
            Navigator.pop(context, OutgoingPicture(png, 'image/png', cropped.width, cropped.height));
          }
        } finally {
          cropped.dispose();
        }
      } finally {
        image.dispose();
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

class _Preview extends CustomPainter {
  _Preview(this.original, this.isolated, this.strokes, this.blank, {this.guide = false});
  final bool guide;
  final ui.Image original;
  final ui.Image? isolated;
  final List<_Stroke> strokes;
  final bool blank;

  void draw(Canvas canvas) {
    if (!blank) canvas.drawImage(isolated ?? original, Offset.zero, Paint()..filterQuality = FilterQuality.low);
    for (final s in strokes) {
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = s.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      if (s.restore) {
        paint.shader = ui.ImageShader(original, TileMode.clamp, TileMode.clamp, Matrix4.identity().storage);
      } else {
        paint.blendMode = BlendMode.clear;
      }
      canvas.drawPath(s.path, paint);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawColor(const Color(0xff23242d), BlendMode.src);
    final square = Paint()..color = const Color(0xff383a45);
    for (double y = 0; y < size.height; y += 16) {
      for (double x = y % 32; x < size.width; x += 32) {
        canvas.drawRect(Rect.fromLTWH(x, y, 16, 16), square);
      }
    }
    if (guide) {
      canvas.drawImageRect(
        original,
        Rect.fromLTWH(0, 0, original.width.toDouble(), original.height.toDouble()),
        Offset.zero & size,
        Paint()
          ..color = const Color(0x55ffffff)
          ..filterQuality = FilterQuality.low,
      );
    }
    canvas.saveLayer(Offset.zero & size, Paint());
    canvas.scale(size.width / original.width);
    draw(canvas);
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Preview old) => true;
}
