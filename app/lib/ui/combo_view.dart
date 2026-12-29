import 'dart:async';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../chat.dart';
import '../l10n/language.dart';
import '../pictures.dart';
import 'combo_cutout_editor.dart';
import 'dialogs.dart';
import 'picture_full.dart';
import 'small_picture.dart';
import 'theme.dart';

typedef _Row = Map<String, dynamic>;

Map<String, String> _colors(AppLocalizations l) => {
  '#9f6bff': l.comboPurple,
  '#f45eae': l.comboPink,
  '#f25561': l.comboRed,
  '#fa8b37': l.comboOrange,
  '#e9b738': l.comboGold,
  '#77c942': l.comboGreen,
  '#27b8b2': l.comboTeal,
  '#4994f9': l.comboBlue,
  '#a0a9ba': l.comboSilver,
  '#232529': l.comboBlack,
  '#f8f8fc': l.comboWhite,
};
Color _tone(String? hex) => Color(int.tryParse('ff${hex?.substring(1)}', radix: 16) ?? accent.toARGB32());
Widget _dot(String? hex) => Container(
  width: 11,
  height: 11,
  decoration: BoxDecoration(
    borderRadius: BorderRadius.circular(4),
    color: _tone(hex),
    border: Border.all(color: Colors.white24),
  ),
);
String _title(_Row entry) => "${entry['model']} · ${entry['knife']}";
ChatPicture? _picture(_Row? e, String key) => e?[key] == null ? null : ChatPicture.fromJson(e![key]);

class ComboView extends StatefulWidget {
  const ComboView(this.api, this.chat, {super.key});
  final Api api;
  final ChannelChat chat;
  @override
  State<ComboView> createState() => _ComboViewState();
}

class _ComboViewState extends State<ComboView> {
  final search = TextEditingController();
  final scroll = ScrollController();
  Timer? debounce;
  int generation = 0, offset = 0;
  bool saved = false, pairs = false, shots = false;
  String section = '', sort = 'new', color = '';
  _Row? data;
  Object? error;
  String get channel => widget.chat.channelId;
  List<_Row> get sections => (data?['sections'] as List? ?? const []).cast<_Row>();
  _Row? get active => sections.where((s) => s['id'] == section).firstOrNull;
  bool get canPost => data?['canPost'] == true;
  bool get manager => data?['manager'] == true;

  @override
  void initState() {
    super.initState();
    widget.chat.addListener(_changed);
    load();
  }

  @override
  void dispose() {
    widget.chat.removeListener(_changed);
    search.dispose();
    scroll.dispose();
    debounce?.cancel();
    super.dispose();
  }

  void _changed() {
    debounce?.cancel();
    debounce = Timer(const Duration(milliseconds: 220), load);
  }

  void reset({bool filters = false}) {
    if (filters) {
      search.clear();
      saved = false;
      shots = false;
      pairs = false;
      sort = 'new';
      color = '';
      section = '';
    }
    offset = 0;
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() {});
    load();
  }

  Future<void> load() async {
    final turn = ++generation;
    try {
      final fresh = await widget.api.combos(channel, {
        'offset': '$offset',
        'sort': sort,
        if (section.isNotEmpty) 'section': section,
        if (color.isNotEmpty) 'color': color,
        if (pairs) 'pairs': '1',
        if (shots) 'shots': '1',
        if (saved) 'saved': '1',
        if (search.text.trim().isNotEmpty) 'q': search.text.trim(),
      });
      if (!mounted || turn != generation) return;
      if (offset > 0 && offset >= (fresh['count'] as int)) {
        reset();
        return;
      }
      setState(() {
        data = fresh;
        error = null;
      });
    } catch (e) {
      if (!mounted || turn != generation) return;
      if (section.isNotEmpty && e is ApiException && e.status == 404) {
        section = '';
        reset();
        return;
      }
      setState(() {
        error = e;
        data = null;
      });
    }
  }

  Future<void> jump(int total) async {
    final l = context.l10n, pages = (total + 23) ~/ 24;
    final page = await showAppDialog<int>(
      context: context,
      builder: (ctx) {
        int? value;
        return StatefulBuilder(
          builder: (ctx, update) => AlertDialog(
            title: Text(l.comboPage),
            content: TextField(
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: l.comboPageCount(offset ~/ 24 + 1, pages)),
              onChanged: (v) {
                final n = int.tryParse(v);
                update(() => value = n != null && n > 0 && n <= pages ? n : null);
              },
              onSubmitted: (_) {
                if (value != null) Navigator.pop(ctx, value);
              },
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.cancel)),
              FilledButton(onPressed: value == null ? null : () => Navigator.pop(ctx, value), child: Text(l.done)),
            ],
          ),
        );
      },
    );
    if (!mounted || page == null) return;
    offset = (page - 1) * 24;
    if (scroll.hasClients) scroll.jumpTo(0);
    await load();
  }

  Future<void> open([_Row? row]) async {
    final current = active;
    final changed = await showAppDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ComboEditor(widget.api, channel, row, canPost, current),
    );
    if (changed == true && mounted) {
      if (row?['id'] == null) {
        reset(filters: true);
      } else {
        await load();
      }
    }
  }

  Future<void> favorite(_Row row) async {
    try {
      await widget.api.saveComboFavorite(channel, row['id'], row['saved'] != true);
      if (mounted) await load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> createSection() async {
    final id = await showAppDialog<String>(context: context, builder: (_) => _NewSection(widget.api, channel));
    if (id == null || !mounted) return;
    section = id;
    reset();
  }

  Future<void> deleteSection() async {
    final l = context.l10n, id = section;
    if (!await confirm(context, title: l.comboDeleteSection, message: l.comboSectionWarning, action: l.delete) ||
        !mounted) {
      return;
    }
    try {
      await widget.api.deleteComboSection(channel, id);
      if (mounted) {
        section = '';
        reset();
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void filters() {
    final l = context.l10n;
    showAppDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          void change(VoidCallback fn) {
            update(fn);
            reset();
          }

          return AlertDialog(
            title: Text(l.comboDisplay),
            content: SizedBox(
              width: 360,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(l.comboPairs),
                      subtitle: Text(l.comboPairsHelp),
                      value: pairs,
                      onChanged: (v) => change(() => pairs = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(l.comboShotsOnly),
                      value: shots,
                      onChanged: (v) => change(() => shots = v),
                    ),
                    _select(l.comboColor, {'': l.comboAllColors, ..._colors(l)}, color, (v) => change(() => color = v)),
                    const SizedBox(height: 12),
                    _select(
                      l.comboSort,
                      {'new': l.comboRecent, 'low': l.comboLower, 'high': l.comboHigher},
                      sort,
                      (v) => change(() => sort = v),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  reset(filters: true);
                  Navigator.pop(ctx);
                },
                child: Text(l.comboClearFilters),
              ),
              FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(l.done)),
            ],
          );
        },
      ),
    );
  }

  Widget navigation(bool wide) {
    final l = context.l10n;
    final options = <_Row>[
      {'id': '', 'name': l.comboLibrary},
      ...sections,
    ];
    Widget link(_Row s) {
      final selected = s['id'] == section;
      void choose() {
        section = s['id'];
        reset();
      }

      final icon = s['id'] == '' ? const Icon(Icons.grid_view_rounded, size: 17) : _dot(s['color']);
      if (!wide) {
        return Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ChoiceChip(
            avatar: icon,
            label: Text(s['name']),
            selected: selected,
            showCheckmark: false,
            onSelected: (_) => choose(),
          ),
        );
      }
      return ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        selected: selected,
        selectedTileColor: accent.withValues(alpha: .12),
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10),
        minLeadingWidth: 16,
        leading: icon,
        title: Text(s['name'], maxLines: 2, overflow: TextOverflow.ellipsis),
        onTap: choose,
      );
    }

    final add = TextButton.icon(
      onPressed: createSection,
      icon: const Icon(Icons.add, size: 18),
      label: Text(l.comboNewSection),
    );
    if (!wide) {
      return SizedBox(
        height: 52,
        child: ListView.builder(
          scrollDirection: Axis.horizontal,
          itemCount: options.length + (manager ? 1 : 0),
          itemBuilder: (_, i) => manager && i == 0 ? add : link(options[i - (manager ? 1 : 0)]),
        ),
      );
    }
    return Material(
      color: panelColor.withValues(alpha: .55),
      child: Container(
        width: 190,
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 0, 10),
              child: Text(
                l.comboSections,
                style: const TextStyle(color: mutedText, fontWeight: FontWeight.w600),
              ),
            ),
            Expanded(
              child: ListView.builder(itemCount: options.length, itemBuilder: (_, i) => link(options[i])),
            ),
            if (manager) add,
          ],
        ),
      ),
    );
  }

  Widget tile(_Row row) {
    final l = context.l10n;
    final existing = row['id'] != null;
    return Material(
      color: surfaceColor,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: Colors.white10),
        borderRadius: BorderRadius.circular(14),
      ),
      child: InkWell(
        onTap: () => open(row),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _Art(widget.api, row),
                  if (existing)
                    Positioned(
                      top: 4,
                      right: 4,
                      child: IconButton.filledTonal(
                        style: IconButton.styleFrom(backgroundColor: Colors.black54),
                        icon: Icon(
                          row['saved'] == true ? Icons.favorite : Icons.favorite_border,
                          color: row['saved'] == true ? accent : Colors.white,
                          size: 19,
                        ),
                        tooltip: row['saved'] == true ? l.comboUnsave : l.comboSaveFavorite,
                        onPressed: () => favorite(row),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _title(row),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      if (existing) _dot(row['color']),
                    ],
                  ),
                  Text(
                    row['glove'],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: mutedText),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    !existing
                        ? l.comboNewPair
                        : row['price'] == null
                        ? l.comboPriceMissing
                        : l.comboCredits(row['price']),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: row['price'] == null ? mutedText : const Color(0xffffcc69),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    if (error != null) {
      return Center(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            Text('$error'),
            TextButton(onPressed: load, child: Text(l.retry)),
          ],
        ),
      );
    }
    if (data == null) return const Center(child: CircularProgressIndicator());
    final entries = (data!['entries'] as List).cast<_Row>();
    final total = data!['count'] as int, current = active;
    final filtered = color.isNotEmpty || shots || saved || section.isNotEmpty || search.text.isNotEmpty;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 790;
        final narrow = box.maxWidth < 460;
        return Row(
          children: [
            if (wide) navigation(true),
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: narrow ? 10 : 18),
                child: Column(
                  children: [
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: load,
                        child: CustomScrollView(
                          controller: scroll,
                          physics: const AlwaysScrollableScrollPhysics(),
                          slivers: [
                            SliverToBoxAdapter(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (!wide) navigation(false),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          current?['name'] ?? l.comboLibrary,
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 19),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (current != null) ...[
                                        IconButton(
                                          onPressed: () =>
                                              _discussion(context, widget.api, channel, current['id'], canPost),
                                          tooltip: l.comboDiscussion,
                                          icon: const Icon(Icons.forum_outlined),
                                        ),
                                        if (manager)
                                          IconButton(
                                            onPressed: deleteSection,
                                            tooltip: l.comboDeleteSection,
                                            icon: const Icon(Icons.delete_outline),
                                          ),
                                      ],
                                      if (canPost)
                                        if (narrow)
                                          IconButton.filled(
                                            onPressed: () => open(),
                                            tooltip: l.comboNew,
                                            icon: const Icon(Icons.add),
                                          )
                                        else
                                          FilledButton.icon(
                                            onPressed: () => open(),
                                            icon: const Icon(Icons.add),
                                            label: Text(l.comboNew),
                                          ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: TextField(
                                          controller: search,
                                          onChanged: (_) {
                                            offset = 0;
                                            _changed();
                                          },
                                          decoration: InputDecoration(
                                            isDense: true,
                                            hintText: l.comboFind,
                                            prefixIcon: const Icon(Icons.search, size: 19),
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: l.comboSaved,
                                        onPressed: () {
                                          saved = !saved;
                                          reset();
                                        },
                                        icon: Icon(
                                          saved ? Icons.favorite : Icons.favorite_border,
                                          color: saved ? accent : null,
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: l.comboDisplay,
                                        onPressed: filters,
                                        icon: Icon(
                                          Icons.tune,
                                          color: color.isNotEmpty || sort != 'new' || pairs || shots ? accent : null,
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (pairs || color.isNotEmpty || shots || sort != 'new')
                                    Wrap(
                                      spacing: 6,
                                      children: [
                                        if (pairs)
                                          InputChip(
                                            label: Text(l.comboPairs),
                                            onDeleted: () {
                                              pairs = false;
                                              reset();
                                            },
                                          ),
                                        if (color.isNotEmpty)
                                          InputChip(
                                            avatar: _dot(color),
                                            label: Text(_colors(l)[color]!),
                                            onDeleted: () {
                                              color = '';
                                              reset();
                                            },
                                          ),
                                        if (shots)
                                          InputChip(
                                            label: Text(l.comboShotsOnly),
                                            onDeleted: () {
                                              shots = false;
                                              reset();
                                            },
                                          ),
                                        if (sort != 'new')
                                          InputChip(
                                            label: Text(sort == 'low' ? l.comboLower : l.comboHigher),
                                            onDeleted: () {
                                              sort = 'new';
                                              reset();
                                            },
                                          ),
                                      ],
                                    ),
                                  const SizedBox(height: 14),
                                ],
                              ),
                            ),
                            if (entries.isEmpty)
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 24),
                                  child: Column(
                                    children: [
                                      Icon(Icons.collections_outlined, size: 40, color: accent),
                                      const SizedBox(height: 10),
                                      Text(
                                        filtered ? l.comboNoMatches : l.comboNoItems,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(fontWeight: FontWeight.w600),
                                      ),
                                      if (filtered)
                                        TextButton(
                                          onPressed: () => reset(filters: true),
                                          child: Text(l.comboClearFilters),
                                        )
                                      else if (canPost) ...[
                                        const SizedBox(height: 8),
                                        Text(
                                          l.comboFirst,
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(color: mutedText),
                                        ),
                                        TextButton(onPressed: () => open(), child: Text(l.comboNew)),
                                      ],
                                    ],
                                  ),
                                ),
                              )
                            else
                              SliverLayoutBuilder(
                                builder: (_, c) {
                                  final columns = (c.crossAxisExtent / (narrow ? 158 : 204)).floor().clamp(1, 6);
                                  return SliverGrid.builder(
                                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: columns,
                                      mainAxisSpacing: 12,
                                      crossAxisSpacing: 12,
                                      mainAxisExtent:
                                          (c.crossAxisExtent / columns * .58).clamp(108, 210) + 35 + 62 * scale,
                                    ),
                                    itemCount: entries.length,
                                    itemBuilder: (_, i) => tile(entries[i]),
                                  );
                                },
                              ),
                            const SliverToBoxAdapter(child: SizedBox(height: 12)),
                          ],
                        ),
                      ),
                    ),
                    if (total > 0)
                      SafeArea(
                        top: false,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Expanded(
                              child: Text(
                                l.comboResults(offset + 1, offset + entries.length, total),
                                style: const TextStyle(color: mutedText, fontSize: 12),
                              ),
                            ),
                            if (total > 24)
                              IconButton(
                                tooltip: l.comboPage,
                                onPressed: () => jump(total),
                                icon: const Icon(Icons.numbers),
                              ),
                            IconButton(
                              tooltip: l.comboPrevious,
                              onPressed: offset == 0
                                  ? null
                                  : () {
                                      offset -= 24;
                                      scroll.jumpTo(0);
                                      load();
                                    },
                              icon: const Icon(Icons.chevron_left),
                            ),
                            IconButton(
                              tooltip: l.next,
                              onPressed: offset + entries.length >= total
                                  ? null
                                  : () {
                                      offset += 24;
                                      scroll.jumpTo(0);
                                      load();
                                    },
                              icon: const Icon(Icons.chevron_right),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

Widget _select(String label, Map<String, String> choices, String value, ValueChanged<String> changed) {
  return DropdownButtonFormField<String>(
    key: ValueKey((label, value)),
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final entry in choices.entries)
        DropdownMenuItem(
          value: entry.key,
          child: Text(entry.value, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: (v) {
      if (v != null) changed(v);
    },
  );
}

class _Image extends StatelessWidget {
  const _Image(this.api, this.picture, {this.cover = false, this.full = false});
  final Api api;
  final ChatPicture? picture;
  final bool cover, full;
  @override
  Widget build(BuildContext context) {
    final pic = picture;
    if (pic == null) return Icon(Icons.image_outlined, color: Colors.white38, semanticLabel: context.l10n.comboNoArt);
    return FutureBuilder<Uint8List?>(
      key: ValueKey(pic.id),
      future: full ? Pictures.instance.load(api, pic) : Pictures.instance.preview(api, pic, cover ? 640 : 320),
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) {
          return Icon(
            snapshot.connectionState == ConnectionState.done ? Icons.broken_image_outlined : Icons.image_outlined,
            color: Colors.white24,
          );
        }
        final img = Image(
          image: smallPicture(context, bytes, full ? 900 : 320, cover: cover),
          fit: cover ? BoxFit.cover : BoxFit.contain,
        );
        return full
            ? GestureDetector(
                onTap: () => showPictureFull(context, bytes, pictureId: pic.id, api: api),
                child: img,
              )
            : img;
      },
    );
  }
}

class _Art extends StatelessWidget {
  const _Art(this.api, this.row);
  final Api api;
  final _Row row;
  @override
  Widget build(BuildContext context) {
    final shot = _picture(row, 'screenshot');
    if (shot != null) return _Image(api, shot, cover: true);
    final color = _tone(row['color']);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(radius: .89, colors: [Color.lerp(panelColor, color, .32)!, panelColor]),
      ),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            Expanded(child: _Image(api, _picture(row, 'gloveArt'))),
            const Icon(Icons.add, size: 16, color: Colors.white38),
            Expanded(child: _Image(api, _picture(row, 'knifeArt'))),
          ],
        ),
      ),
    );
  }
}

Widget _swatches(BuildContext context, String title, String chosen, ValueChanged<String> change) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      Wrap(
        children: [
          for (final entry in _colors(context.l10n).entries)
            IconButton(
              tooltip: entry.value,
              onPressed: () => change(entry.key),
              isSelected: chosen == entry.key,
              icon: Container(
                width: 23,
                height: 23,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _tone(entry.key),
                  border: Border.all(
                    color: chosen == entry.key ? accent : Colors.white24,
                    width: chosen == entry.key ? 2 : 1,
                  ),
                ),
                child: chosen == entry.key
                    ? Icon(
                        Icons.check,
                        color: ThemeData.estimateBrightnessForColor(_tone(entry.key)) == Brightness.light
                            ? Colors.black
                            : Colors.white,
                        size: 16,
                      )
                    : null,
              ),
            ),
        ],
      ),
    ],
  );
}

class _ComboEditor extends StatefulWidget {
  const _ComboEditor(this.api, this.channel, this.row, this.canPost, this.section);
  final Api api;
  final String channel;
  final _Row? row, section;
  final bool canPost;
  @override
  State<_ComboEditor> createState() => _ComboEditorState();
}

class _ComboEditorState extends State<_ComboEditor> {
  final fields = <String, TextEditingController>{};
  final changes = <String, OutgoingPicture?>{};
  final uploads = <String, String>{};
  late String color;
  bool busy = false;
  String? get id => widget.row?['id'];
  bool get editable => widget.canPost && (id == null || widget.row?['canEdit'] == true);

  @override
  void initState() {
    super.initState();
    String? initial(String key) =>
        widget.row?[key]?.toString() ?? (widget.section?['field'] == key ? widget.section!['value'] : null);
    for (final key in ['glove', 'model', 'knife', 'price']) {
      fields[key] = TextEditingController(text: initial(key));
    }
    color = initial('color') ?? '#9f6bff';
  }

  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  final libraryArt = <String, ChatPicture?>{};

  Future<void> select(String key) async {
    final item = await showAppDialog<_Row>(
      context: context,
      builder: (_) => _Inventory(widget.api, widget.channel, key),
    );
    if (item == null || !mounted) return;
    final artKey = '${key}Art';
    setState(() {
      fields[key]!.text = item['skin'];
      if (key == 'knife') fields['model']!.text = item['model'];
      libraryArt[artKey] = _picture(item, 'art');
      uploads.remove(artKey);
      changes.remove(artKey);
    });
  }

  Future<void> removeArt(String key) async {
    if (!changes.containsKey(key) && key != 'screenshot') {
      final l = context.l10n;
      if (!await confirm(context, title: l.comboRemoveSharedTitle, message: l.comboRemoveShared, action: l.delete) ||
          !mounted) {
        return;
      }
    }
    setState(() {
      uploads.remove(key);
      if (changes.containsKey(key)) {
        changes.remove(key);
      } else {
        changes[key] = null;
      }
    });
  }

  Future<void> choose(String key) async {
    setState(() => busy = true);
    try {
      final file = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null || !mounted) return;
      final bytes = await readPicture(file) ?? (throw pictureTooBig());
      if (!mounted) return;
      final picture = key == 'screenshot' ? await preparePicture(bytes) : await cutoutEditor(context, bytes);
      if (picture != null && mounted) {
        changes[key] = picture;
        uploads.remove(key);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    final values = fields.map((key, c) => MapEntry(key, c.text.trim()));
    final raw = values.remove('price')!, amount = int.tryParse(raw, radix: 10);
    if (values.values.any((s) => s.isEmpty) || raw.isNotEmpty && (amount == null || amount < 0 || amount > 999999999)) {
      showMessage(context, context.l10n.comboInvalid);
      return;
    }
    setState(() => busy = true);
    try {
      final body = <String, dynamic>{...values, 'color': color, 'price': amount};
      for (final change in changes.entries) {
        final image = change.value;
        if (image != null) {
          uploads[change.key] ??= (await widget.api.uploadPicture(widget.channel, image)).id;
          if (!mounted) return;
        }
        body[change.key] = uploads[change.key];
      }
      await widget.api.saveCombo(widget.channel, id, body);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => busy = false);
        showError(context, e);
      }
    }
  }

  Future<void> remove() async {
    final l = context.l10n;
    if (!await confirm(context, title: l.comboRemove, message: l.comboRemoveBody, action: l.delete) || !mounted) return;
    setState(() => busy = true);
    try {
      await widget.api.deleteCombo(widget.channel, id!);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => busy = false);
        showError(context, e);
      }
    }
  }

  Widget art(String key, String title) {
    final existing = _picture(widget.row, key) ?? libraryArt[key];
    final image = changes[key];
    final has = image != null || (!changes.containsKey(key) && existing != null);
    if (!has && !editable) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              if (editable)
                IconButton(
                  tooltip: title,
                  onPressed: busy ? null : () => choose(key),
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                ),
              if (editable && has)
                IconButton(
                  tooltip: context.l10n.comboRemoveImage,
                  onPressed: busy ? null : () => removeArt(key),
                  icon: const Icon(Icons.close),
                ),
            ],
          ),
          if (has)
            SizedBox(
              height: key == 'screenshot' ? 210 : 130,
              width: double.infinity,
              child: image == null
                  ? _Image(widget.api, existing, full: true)
                  : Image.memory(image.bytes, fit: BoxFit.contain),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: Text(
          id == null && editable
              ? l.comboNew
              : editable
              ? l.comboEdit
              : l.comboDetails,
        ),
        content: SizedBox(
          width: 510,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.row == null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Text(l.comboReuseHint, style: const TextStyle(fontSize: 13, color: mutedText)),
                  ),
                if (widget.row == null)
                  for (final pair in {'glove': l.comboGloves, 'model': l.comboModel, 'knife': l.comboKnife}.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextField(
                        controller: fields[pair.key],
                        enabled: !busy,
                        maxLength: 60,
                        textInputAction: TextInputAction.next,
                        onChanged: (_) {
                          final key = pair.key == 'glove' ? 'gloveArt' : 'knifeArt';
                          if (libraryArt.containsKey(key)) {
                            setState(() {
                              libraryArt.remove(key);
                              if (changes[key] == null) changes.remove(key);
                            });
                          }
                        },
                        decoration: InputDecoration(
                          labelText: pair.value,
                          counterText: '',
                          suffixIcon: pair.key == 'model'
                              ? null
                              : IconButton(
                                  tooltip: l.comboSelectItem,
                                  icon: const Icon(Icons.search),
                                  onPressed: busy ? null : () => select(pair.key),
                                ),
                        ),
                      ),
                    )
                else ...[
                  Text(widget.row!['glove'], style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
                  Text(_title(widget.row!), style: const TextStyle(color: mutedText)),
                  const SizedBox(height: 12),
                ],
                if (editable) ...[
                  TextField(
                    controller: fields['price'],
                    keyboardType: TextInputType.number,
                    enabled: !busy,
                    decoration: InputDecoration(labelText: l.comboPrice),
                  ),
                  const SizedBox(height: 14),
                  _swatches(context, l.comboColor, color, (v) {
                    if (!busy) setState(() => color = v);
                  }),
                  Text(l.comboItemHint, style: const TextStyle(color: mutedText, fontSize: 13)),
                ] else if (id != null)
                  Row(
                    children: [
                      _dot(color),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          widget.row!['price'] == null ? l.comboPriceMissing : l.comboCredits(widget.row!['price']),
                        ),
                      ),
                    ],
                  )
                else
                  Text(l.comboNewPair),
                art('gloveArt', l.comboAddGloves),
                art('knifeArt', l.comboAddKnife),
                const Divider(),
                art('screenshot', l.comboShot),
                if (editable) Text(l.comboCoverHint, style: const TextStyle(color: mutedText, fontSize: 13)),
                if (id != null)
                  TextButton.icon(
                    onPressed: busy
                        ? null
                        : () => _discussion(context, widget.api, widget.channel, id!, widget.canPost),
                    icon: const Icon(Icons.forum_outlined),
                    label: Text(l.comboDiscussion),
                  ),
                if (busy) const LinearProgressIndicator(),
              ],
            ),
          ),
        ),
        actions: [
          if (id != null && widget.row?['canEdit'] == true)
            IconButton(
              onPressed: busy ? null : remove,
              tooltip: l.delete,
              icon: const Icon(Icons.delete_outline, color: danger),
            ),
          TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: Text(editable ? l.cancel : l.close)),
          if (editable) FilledButton(onPressed: busy ? null : save, child: Text(l.save)),
        ],
      ),
    );
  }
}

class _Inventory extends StatefulWidget {
  const _Inventory(this.api, this.channel, this.field);
  final Api api;
  final String channel, field;
  @override
  State<_Inventory> createState() => _InventoryState();
}

class _InventoryState extends State<_Inventory> {
  late Future<List<_Row>> items;
  Timer? debounce;
  @override
  void initState() {
    super.initState();
    items = widget.api.comboItems(widget.channel, widget.field, '');
  }

  @override
  void dispose() {
    debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      title: Text(widget.field == 'glove' ? l.comboGloves : l.comboKnife),
      content: SizedBox(
        width: 410,
        height: 440,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: InputDecoration(hintText: l.comboFindItem, prefixIcon: const Icon(Icons.search)),
              onChanged: (q) {
                debounce?.cancel();
                debounce = Timer(
                  const Duration(milliseconds: 220),
                  () => setState(() => items = widget.api.comboItems(widget.channel, widget.field, q)),
                );
              },
            ),
            Expanded(
              child: FutureBuilder<List<_Row>>(
                future: items,
                builder: (_, snapshot) {
                  if (snapshot.hasError) return Center(child: Text(snapshot.error.toString()));
                  if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
                  final rows = snapshot.data!;
                  if (rows.isEmpty) return Center(child: Text(l.comboNoResults));
                  return ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (_, index) {
                      final row = rows[index];
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: SizedBox(width: 62, child: _Image(widget.api, _picture(row, 'art'))),
                        title: Text(row['skin']),
                        subtitle: widget.field == 'knife' ? Text(row['model']) : null,
                        onTap: () => Navigator.pop(context, row),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(l.cancel))],
    );
  }
}

class _NewSection extends StatefulWidget {
  const _NewSection(this.api, this.channel);
  final Api api;
  final String channel;
  @override
  State<_NewSection> createState() => _NewSectionState();
}

class _NewSectionState extends State<_NewSection> {
  final name = TextEditingController(), value = TextEditingController();
  String field = 'model', color = '#9f6bff', match = '#9f6bff';
  bool busy = false;
  @override
  void dispose() {
    name.dispose();
    value.dispose();
    super.dispose();
  }

  Future<void> create() async {
    setState(() => busy = true);
    try {
      final id = await widget.api.createComboSection(widget.channel, {
        'field': field,
        'name': name.text.trim(),
        'color': color,
        'value': field == 'color' ? match : value.text.trim(),
      });
      if (mounted) Navigator.pop(context, id);
    } catch (e) {
      if (mounted) {
        setState(() => busy = false);
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final options = {'model': l.comboModel, 'glove': l.comboGloves, 'knife': l.comboKnife, 'color': l.comboColor};
    return AlertDialog(
      title: Text(l.comboNewSection),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l.comboSectionHelp, style: const TextStyle(color: mutedText)),
              const SizedBox(height: 12),
              TextField(
                controller: name,
                maxLength: 36,
                decoration: InputDecoration(labelText: l.comboSectionName),
              ),
              _select(
                l.comboSectionRule,
                options,
                field,
                (v) => setState(() {
                  field = v;
                  value.clear();
                }),
              ),
              const SizedBox(height: 12),
              if (field == 'color')
                _select(
                  l.comboColor,
                  _colors(l),
                  match,
                  (v) => setState(() {
                    match = v;
                    color = v;
                  }),
                )
              else
                TextField(
                  controller: value,
                  maxLength: 60,
                  decoration: InputDecoration(labelText: options[field]),
                ),
              const SizedBox(height: 12),
              _swatches(context, l.comboSectionColor, color, (v) => setState(() => color = v)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: Text(l.cancel)),
        FilledButton(onPressed: busy ? null : create, child: Text(l.create)),
      ],
    );
  }
}

void _discussion(BuildContext context, Api api, String channel, String target, bool canPost) {
  showAppDialog<void>(context: context, builder: (_) => _Discussion(api, channel, target, canPost));
}

class _Discussion extends StatefulWidget {
  const _Discussion(this.api, this.channel, this.target, this.canPost);
  final Api api;
  final String channel, target;
  final bool canPost;
  @override
  State<_Discussion> createState() => _DiscussionState();
}

class _DiscussionState extends State<_Discussion> {
  final body = TextEditingController();
  bool busy = false, more = false;
  int offset = 0;
  List<_Row> replies = [];
  @override
  void initState() {
    super.initState();
    load(0);
  }

  @override
  void dispose() {
    body.dispose();
    super.dispose();
  }

  Future<void> load(int page, {String? send, String? remove}) async {
    setState(() => busy = true);
    final api = widget.api, channel = widget.channel, target = widget.target;
    try {
      if (send != null) {
        await api.replyToCombo(channel, target, send);
        if (mounted) body.clear();
      }
      if (remove != null) await api.removeComboReply(channel, target, remove);
      final data = await api.comboReplies(channel, target, page);
      if (mounted) {
        replies = (data['replies'] as List).cast<_Row>();
        more = data['more'] == true;
        offset = page;
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> remove(String id) async {
    final l = context.l10n;
    if (await confirm(context, title: l.delete, message: l.comboDeleteReply, action: l.delete) && mounted) {
      await load(replies.length == 1 && offset > 0 ? offset - 50 : offset, remove: id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      title: Text(l.comboDiscussion),
      content: SizedBox(
        width: 460,
        height: 440,
        child: Column(
          children: [
            if (busy) const LinearProgressIndicator(),
            if (widget.canPost)
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: body,
                      enabled: !busy,
                      maxLength: 1200,
                      maxLines: 2,
                      minLines: 1,
                      decoration: InputDecoration(hintText: l.comboReply, counterText: ''),
                    ),
                  ),
                  IconButton(
                    onPressed: busy
                        ? null
                        : () {
                            if (body.text.trim().isNotEmpty) load(0, send: body.text.trim());
                          },
                    tooltip: l.send,
                    icon: const Icon(Icons.send),
                  ),
                ],
              ),
            Expanded(
              child: replies.isEmpty
                  ? Center(child: Text(busy ? '' : l.comboNoReplies))
                  : ListView.builder(
                      key: ValueKey(offset),
                      itemCount: replies.length,
                      itemBuilder: (_, index) {
                        final reply = replies[index];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(reply['username']),
                          subtitle: Text(reply['body']),
                          trailing: reply['canDelete'] == true
                              ? IconButton(
                                  tooltip: l.delete,
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: busy ? null : () => remove(reply['id']),
                                )
                              : null,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        IconButton(
          tooltip: l.comboPrevious,
          onPressed: busy || offset == 0 ? null : () => load(offset - 50),
          icon: const Icon(Icons.chevron_left),
        ),
        IconButton(
          tooltip: l.next,
          onPressed: busy || !more ? null : () => load(offset + 50),
          icon: const Icon(Icons.chevron_right),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l.close)),
      ],
    );
  }
}
