import 'package:destinova/emoji_names.dart';
import 'package:destinova/ui/custom_emoji.dart';
import 'package:destinova/ui/emoji_picker.dart';
import 'package:destinova/ui/emoji_text.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('each standard emoji stays intact in the colour font in messages', () {
    for (final (name, code) in emojiNames) {
      final span = emojiSpan(code).children?.single as TextSpan?;
      expect(span?.text, code, reason: name);
      expect(span?.style, emojiStyle, reason: name);
    }
  });

  test('ordinary text keeps its font and custom emoji stay pictures', () {
    const plain = 'Score #1 * © ▶ ❤︎';
    const text = '$plain ❤ ❤️ 🤍 👍🏽 👩🏾‍💻 🇧🇪 1️⃣ ▶️ done';
    expect(emojiSpan(plain).text, plain);
    final mixed = emojiSpan(text, style: const TextStyle(fontFamily: 'My font'));
    expect(mixed.toPlainText(), text);
    expect(mixed.style?.fontFamily, 'My font');
    expect(mixed.children!.whereType<TextSpan>().where((s) => s.style == emojiStyle).map((s) => s.text), [
      '❤',
      '❤️',
      '🤍',
      '👍🏽',
      '👩🏾‍💻',
      '🇧🇪',
      '1️⃣',
      '▶️',
    ]);
    final parts = withCustomEmojis('❤️<:wave:12345678-abcd>😂', null, 22);
    expect(parts[1], isA<WidgetSpan>());
    expect(parts.first.toPlainText(), '❤️');
    expect(parts.last.toPlainText(), '😂');
  });

  const platforms = {
    TargetPlatform.iOS: 'Apple Color Emoji',
    TargetPlatform.macOS: 'Apple Color Emoji',
    TargetPlatform.windows: 'Segoe UI Emoji',
    TargetPlatform.android: 'Noto Color Emoji',
  };
  testWidgets(
    'the theme, picker, reactions and composer use the platform colour font',
    (tester) async {
      final family = kIsWeb ? 'Noto Color Emoji' : platforms[defaultTargetPlatform]!;
      final controller = EmojiTextEditingController()..text = '❤️ hi';
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Row(children: [emojiFace('❤️', null)!, const EmojiGlyph('❤️')]),
        ),
      );
      final hearts = tester.widgetList<Text>(find.text('❤️'));
      expect(hearts, hasLength(2));
      for (final heart in hearts) {
        expect(heart.style?.fontFamily, family);
      }
      expect(buildTheme().textTheme.bodyMedium!.fontFamilyFallback, [family]);
      final context = tester.element(find.byType(Row));
      TextSpan draft() => controller.buildTextSpan(context: context, withComposing: true);
      expect(draft().children!.first.style, emojiStyle);
      controller.value = controller.value.copyWith(composing: const TextRange(start: 3, end: 5));
      expect(draft().toPlainText(), controller.text);
      expect(draft().children![1].style?.decoration, TextDecoration.underline);
    },
    variant: TargetPlatformVariant(platforms.keys.toSet()),
  );
}
