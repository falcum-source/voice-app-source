import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/widgets.dart';

// Flutter web draws on a canvas and loads Noto emoji subsets on demand.
// The native apps use the device's own colour font.
TextStyle get emojiStyle => kIsWeb
    ? _noto
    : switch (defaultTargetPlatform) {
        TargetPlatform.iOS || TargetPlatform.macOS => _apple,
        TargetPlatform.windows => _windows,
        _ => _noto,
      };

final _apple = _style('Apple Color Emoji');
final _windows = _style('Segoe UI Emoji');
final _noto = _style('Noto Color Emoji');

// A text font can have its own monochrome heart, arrows or other symbols.
// In emoji runs the colour fonts must be first, even with a custom app font.
TextStyle _style(String family) => TextStyle(
  fontFamily: family,
  fontFamilyFallback: const [],
  fontWeight: FontWeight.normal,
  fontStyle: FontStyle.normal,
  letterSpacing: 0,
);

Text standardEmoji(String code, double size, {double? height, Color? color}) => Text(
  code,
  style: emojiStyle.copyWith(fontSize: size, height: height, color: color),
);

// Default emoji, hearts pasted without a selector, explicit emoji presentation
// and keycaps. Plain digits, #, * and text-presentation symbols keep their font.
final _emoji = RegExp(
  // ignore: valid_regexps
  r'\p{Emoji_Presentation}|\u2764|\ufe0f|\u20e3',
  unicode: true,
);

/// Style whole graphemes, keeping flags, skin tones and joined emoji together.
/// Leave the original string and UTF-16 offsets intact for selection and copying.
TextSpan emojiSpan(String text, {TextStyle? style}) {
  List<InlineSpan>? spans;
  var at = 0;
  for (final match in _emoji.allMatches(text)) {
    if (match.start < at) continue;
    final glyph = CharacterRange.at(text, match.start, match.end);
    if (glyph.current.contains('\ufe0e')) continue;
    spans ??= [];
    final start = glyph.stringBeforeLength;
    if (at < start) spans.add(TextSpan(text: text.substring(at, start)));
    spans.add(TextSpan(text: glyph.current, style: emojiStyle));
    at = text.length - glyph.stringAfterLength;
  }
  if (spans == null) return TextSpan(text: text, style: style);
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  return TextSpan(style: style, children: spans);
}

/// Show the same emoji while typing. Let Flutter handle active IME composition.
class EmojiTextEditingController extends TextEditingController {
  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    if (withComposing && value.isComposingRangeValid) {
      return super.buildTextSpan(context: context, style: style, withComposing: true);
    }
    return emojiSpan(text, style: style);
  }
}
