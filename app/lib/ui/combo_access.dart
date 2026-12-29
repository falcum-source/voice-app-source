import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';
import '../state.dart';
import 'dialogs.dart';
import 'theme.dart';

/// Site owner only. A server owner or administrator cannot grant their own server access.
class ComboAccessScreen extends StatefulWidget {
  const ComboAccessScreen(this.state, {super.key});
  final AppState state;

  @override
  State<ComboAccessScreen> createState() => _ComboAccessScreenState();
}

class _ComboAccessScreenState extends State<ComboAccessScreen> {
  final search = TextEditingController();
  List<Map<String, dynamic>> servers = [];
  Timer? timer;
  int offset = 0, generation = 0;
  bool more = false, busy = false, changing = false;
  Object? error;

  @override
  void initState() {
    super.initState();
    load(0);
  }

  @override
  void dispose() {
    timer?.cancel();
    search.dispose();
    super.dispose();
  }

  Future<void> load(int next) async {
    final turn = ++generation;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final data = await widget.state.api.comboServers(search.text.trim(), next);
      if (!mounted || turn != generation) return;
      setState(() {
        servers = (data['servers'] as List).cast<Map<String, dynamic>>();
        offset = next;
        more = data['more'] == true;
      });
    } catch (e) {
      if (mounted && turn == generation) setState(() => error = e);
    } finally {
      if (mounted && turn == generation) setState(() => busy = false);
    }
  }

  Future<void> change(Map<String, dynamic> server, bool enabled) async {
    final l = context.l10n;
    final action = enabled ? l.comboAllow : l.comboRevoke;
    final name = server['name'] as String;
    if (!await confirm(
          context,
          title: action,
          message: enabled ? l.comboGrantConfirm(name) : l.comboRevokeConfirm(name),
          action: action,
        ) ||
        !mounted) {
      return;
    }
    setState(() => changing = true);
    try {
      await widget.state.api.setComboAccess(server['id'], enabled);
      if (widget.state.group?.id == server['id']) await widget.state.reloadGroup(quiet: true);
      if (mounted) await load(0);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => changing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l.comboChannels)),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(l.comboOwnerHelp, style: const TextStyle(color: mutedText)),
                const SizedBox(height: 14),
                TextField(
                  controller: search,
                  decoration: InputDecoration(prefixIcon: const Icon(Icons.search), labelText: l.comboFindServer),
                  onChanged: (_) {
                    timer?.cancel();
                    timer = Timer(const Duration(milliseconds: 300), () => load(0));
                  },
                ),
                if (busy || changing) const LinearProgressIndicator(),
                if (error != null) ...[
                  Text('$error'),
                  TextButton(onPressed: () => load(offset), child: Text(l.retry)),
                ] else if (!busy && servers.isEmpty)
                  Padding(padding: const EdgeInsets.all(24), child: Text(l.comboNoServers))
                else
                  for (final g in servers)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(g['name']),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (g['owner'] != null) Text(l.comboServerOwner(g['owner'])),
                          SelectableText(g['id'], style: const TextStyle(color: mutedText, fontSize: 11)),
                        ],
                      ),
                      value: g['grantedAt'] != null,
                      onChanged: busy || changing ? null : (v) => change(g, v),
                    ),
                if (more || offset > 0)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      IconButton(
                        onPressed: busy || offset == 0 ? null : () => load(offset - 50),
                        tooltip: l.comboPrevious,
                        icon: const Icon(Icons.chevron_left),
                      ),
                      IconButton(
                        onPressed: busy || !more ? null : () => load(offset + 50),
                        tooltip: l.next,
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
