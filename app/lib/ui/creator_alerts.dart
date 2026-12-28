import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../l10n/language.dart';
import 'dialogs.dart';
import 'theme.dart';

Future<void> showCreatorAlerts(BuildContext context, Api api, TextChannel channel) =>
    showAppDialog<void>(context: context, builder: (_) => _Alerts(api, channel));

String _failure(AppLocalizations l, Object error) => switch (error) {
  ApiException(status: 400) => l.creatorAlertsInvalid,
  ApiException(status: 403) => l.creatorAlertsNoAccess,
  ApiException(status: 404) => l.creatorAlertsGone,
  ApiException(status: 409) => l.creatorAlertsDuplicate,
  ApiException(status: 413) => l.creatorAlertsLimit,
  ApiException(status: 422) => l.creatorAlertsInvalidMessage,
  ApiException(connectionFailed: true) => l.connectionError,
  _ => l.creatorAlertsRetry,
};

String _platform(AppLocalizations l, String platform) =>
    platform == 'youtube' ? l.creatorAlertsYouTube : l.creatorAlertsTwitch;
String _label(AppLocalizations l, String kind) => switch (kind) {
  'live' => l.creatorAlertsLive,
  'videos' => l.creatorAlertsVideos,
  _ => l.creatorAlertsShorts,
};

class _Alerts extends StatefulWidget {
  const _Alerts(this.api, this.channel);
  final Api api;
  final TextChannel channel;

  @override
  State<_Alerts> createState() => _AlertsState();
}

class _AlertsState extends State<_Alerts> {
  List<CreatorAlert>? _alerts;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({String? remove}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final id = widget.channel.id;
      _alerts = remove == null ? await widget.api.creatorAlerts(id) : await widget.api.deleteCreatorAlert(id, remove);
    } catch (e) {
      _error = e;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([CreatorAlert? alert]) async {
    final updated = await showAppDialog<List<CreatorAlert>>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _Editor(widget.api, widget.channel.id, alert),
    );
    if (mounted && updated != null) {
      setState(() {
        _alerts = updated;
        _error = null;
      });
    }
  }

  Future<void> _remove(CreatorAlert alert) async {
    final l = context.l10n;
    final yes = await confirm(
      context,
      title: l.creatorAlertsRemove(alert.source),
      message: l.creatorAlertsRemoveHint,
      action: l.delete,
    );
    if (yes && mounted) await _load(remove: alert.id);
  }

  Widget _creator(CreatorAlert alert) {
    final l = context.l10n;
    final active = [
      for (final entry in alert.events.entries)
        if (entry.value.enabled) _label(l, entry.key),
    ];
    final summary = [_platform(l, alert.platform), if (active.isEmpty) l.off, ...active].join(' · ');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(alert.source, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(summary),
          if (alert.problem != null)
            Text(
              alert.problem == 'blocked' ? l.creatorAlertsBlocked : l.creatorAlertsUnavailable,
              style: const TextStyle(color: danger),
            ),
        ],
      ),
      onTap: _busy ? null : () => _edit(alert),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(icon: const Icon(Icons.edit_outlined), tooltip: l.edit, onPressed: _busy ? null : () => _edit(alert)),
          IconButton(
            icon: const Icon(Icons.delete_outline, color: danger),
            tooltip: l.delete,
            onPressed: _busy ? null : () => _remove(alert),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.all(16),
      title: Text(l.creatorAlertsIn(widget.channel.name)),
      content: SizedBox(
        width: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l.creatorAlertsInfo),
            const SizedBox(height: 16),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) ...[
              Text(_failure(l, _error!), style: const TextStyle(color: danger)),
              TextButton(onPressed: () => _load(), child: Text(l.retry)),
            ],
            if (_alerts?.isEmpty == true) Text(l.creatorAlertsEmpty, style: const TextStyle(color: mutedText)),
            for (final alert in _alerts ?? const <CreatorAlert>[]) _creator(alert),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l.close)),
        FilledButton.icon(
          onPressed: _busy || _alerts == null ? null : () => _edit(),
          icon: const Icon(Icons.add),
          label: Text(l.creatorAlertsAdd),
        ),
      ],
    );
  }
}

class _Editor extends StatefulWidget {
  const _Editor(this.api, this.channelId, this.alert);
  final Api api;
  final String channelId;
  final CreatorAlert? alert;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late String _site = widget.alert?.platform ?? 'youtube';
  late final _source = TextEditingController(text: widget.alert?.source);
  final _messages = <String, TextEditingController>{};
  final _enabled = <String, bool>{};
  bool _saving = false;

  Iterable<String> get _kinds => _site == 'youtube' ? const ['live', 'videos', 'shorts'] : const ['live'];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_messages.isNotEmpty) return;
    final l = context.l10n;
    final defaults = {
      'live': l.creatorAlertsLiveMessage('{channel}', '{platform}', '{title}', '{url}'),
      'videos': l.creatorAlertsVideoMessage('{channel}', '{title}', '{url}'),
      'shorts': l.creatorAlertsShortMessage('{channel}', '{title}', '{url}'),
    };
    for (final entry in defaults.entries) {
      final field = widget.alert?.events[entry.key];
      _messages[entry.key] = TextEditingController(text: field?.message ?? entry.value);
      _enabled[entry.key] = field?.enabled ?? true;
    }
  }

  @override
  void dispose() {
    _source.dispose();
    for (final field in _messages.values) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final alert = CreatorAlert(
        id: widget.alert?.id,
        platform: _site,
        source: _source.text.trim(),
        events: {for (final k in _kinds) k: (enabled: _enabled[k]!, message: _messages[k]!.text.trim())},
      );
      final updated = await widget.api.saveCreatorAlert(widget.channelId, alert);
      if (mounted) Navigator.pop(context, updated);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showError(context, _failure(context.l10n, e));
      }
    }
  }

  // Keep the keyboard and selection when inserting a placeholder on a phone.
  void _insert(TextEditingController field, String token) {
    final selection = field.selection;
    final start = selection.isValid ? selection.start : field.text.length;
    final end = selection.isValid ? selection.end : start;
    final text = field.text.replaceRange(start, end, token);
    if (text.characters.length > 1000) return;
    field.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: start + token.length),
    );
  }

  Widget _message(String kind) {
    final field = _messages[kind]!;
    return Focus(
      key: ValueKey('template-$kind'),
      canRequestFocus: false,
      child: Builder(
        builder: (context) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: ValueKey(kind),
              enabled: !_saving,
              controller: field,
              minLines: 2,
              maxLines: 5,
              maxLength: 1000,
              decoration: InputDecoration(labelText: context.l10n.message, counterText: ''),
            ),
            if (Focus.of(context).hasFocus)
              TextFieldTapRegion(
                child: Wrap(
                  spacing: 6,
                  children: [
                    for (final token in const ['{channel}', '{platform}', '{title}', '{url}'])
                      ActionChip(
                        label: Text(token),
                        tooltip: context.l10n.creatorAlertsInsert(token),
                        onPressed: _saving ? null : () => _insert(field, token),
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
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.all(16),
      title: Text(widget.alert == null ? l.creatorAlertsAdd : l.creatorAlertsEdit),
      content: SizedBox(
        width: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final site in const ['youtube', 'twitch'])
                  ChoiceChip(
                    label: Text(_platform(l, site)),
                    selected: _site == site,
                    onSelected: _saving ? null : (_) => setState(() => _site = site),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _source,
              enabled: !_saving,
              autocorrect: false,
              keyboardType: TextInputType.url,
              maxLength: 512,
              decoration: InputDecoration(
                counterText: '',
                labelText: _site == 'youtube' ? l.creatorAlertsYouTubeInput : l.creatorAlertsTwitchInput,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              l.creatorAlertsTokens('{channel}', '{platform}', '{title}', '{url}'),
              style: const TextStyle(color: mutedText, fontSize: 13),
            ),
            for (final kind in _kinds) ...[
              AppSwitchTile(
                contentPadding: EdgeInsets.zero,
                value: _enabled[kind]!,
                title: Text(_label(l, kind)),
                onChanged: _saving ? null : (value) => setState(() => _enabled[kind] = value),
              ),
              if (_enabled[kind]!) _message(kind),
            ],
            if (_saving) const LinearProgressIndicator(),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(l.cancel)),
        FilledButton(onPressed: _saving ? null : _save, child: Text(l.save)),
      ],
    );
  }
}
