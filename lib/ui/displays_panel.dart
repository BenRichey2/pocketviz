import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../ros/rosbridge_client.dart';
import '../viz/display.dart';
import '../viz/display_registry.dart';

/// RViz-style "Displays" list: toggle, retarget topic, add/remove.
class DisplaysPanel extends StatelessWidget {
  const DisplaysPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return SafeArea(
      child: Column(children: [
        ListTile(
          title: Text('Displays', style: Theme.of(context).textTheme.titleMedium),
          trailing: IconButton.filledTonal(
            tooltip: 'Add display',
            icon: const Icon(Icons.add),
            onPressed: () => showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              builder: (_) => const _AddDisplaySheet(),
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(children: [
            for (final d in app.displays) _DisplayTile(display: d),
          ]),
        ),
        const Divider(height: 1),
        ListTile(
          dense: true,
          leading: const Icon(Icons.link_off),
          title: const Text('Disconnect'),
          onTap: () {
            app.disconnect();
            Navigator.of(context).popUntil((r) => r.isFirst);
          },
        ),
      ]),
    );
  }
}

class _DisplayTile extends StatelessWidget {
  const _DisplayTile({required this.display});
  final Display display;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final hasTopic = display.rosType != null;
    final status = display.status;
    return ListTile(
      leading: Switch(
        value: display.enabled,
        onChanged: (v) => app.setDisplayEnabled(display, v),
      ),
      title: Text(display.kind),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (hasTopic) Text(display.topic.isEmpty ? '(no topic)' : display.topic),
        if (status != null)
          Text(status,
              style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
      ]),
      isThreeLine: status != null && hasTopic,
      onTap: hasTopic ? () => _editTopic(context, app) : null,
      trailing: IconButton(
        icon: const Icon(Icons.delete_outline),
        onPressed: () => app.removeDisplay(display),
      ),
    );
  }

  Future<void> _editTopic(BuildContext context, AppState app) async {
    final topics = await _fetchTopics(context);
    if (!context.mounted) return;
    final matching = topics.where((t) => displayTypeFor(t.type)?.kind == display.kind).toList();
    final ctrl = TextEditingController(text: display.topic);
    final result = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('${display.kind} topic'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: ctrl, decoration: const InputDecoration(labelText: 'Topic')),
          for (final t in matching)
            ListTile(dense: true, title: Text(t.name), onTap: () => Navigator.pop(c, t.name)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: const Text('OK')),
        ],
      ),
    );
    ctrl.dispose();
    if (result != null && result.isNotEmpty) app.setDisplayTopic(display, result);
  }
}

Future<List<TopicInfo>> _fetchTopics(BuildContext context) async {
  final ros = context.read<RosbridgeClient>();
  if (!ros.isConnected) return [];
  try {
    return await ros.listTopics();
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text('Topic list unavailable (is rosapi running?): $e')));
    }
    return [];
  }
}

/// Add a display either "by topic" (from rosapi) or "by display type".
class _AddDisplaySheet extends StatefulWidget {
  const _AddDisplaySheet();

  @override
  State<_AddDisplaySheet> createState() => _AddDisplaySheetState();
}

class _AddDisplaySheetState extends State<_AddDisplaySheet> {
  List<TopicInfo>? _topics;

  @override
  void initState() {
    super.initState();
    _fetchTopics(context).then((t) {
      if (mounted) setState(() => _topics = t);
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final supported = (_topics ?? [])
        .where((t) => displayTypeFor(t.type) != null)
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));

    void add(DisplayType type, String topic) {
      app.addDisplayFor(type, topic);
      Navigator.pop(context);
    }

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      builder: (_, scroll) => ListView(controller: scroll, children: [
        const ListTile(title: Text('By topic')),
        if (_topics == null) const Center(child: Padding(
          padding: EdgeInsets.all(16), child: CircularProgressIndicator())),
        if (_topics != null && supported.isEmpty)
          const ListTile(dense: true, title: Text('No supported topics found.')),
        for (final t in supported)
          ListTile(
            dense: true,
            leading: const Icon(Icons.rss_feed),
            title: Text(t.name),
            subtitle: Text(t.type),
            onTap: () => add(displayTypeFor(t.type)!, t.name),
          ),
        const Divider(),
        const ListTile(title: Text('By display type')),
        for (final d in displayTypes)
          ListTile(
            dense: true,
            leading: const Icon(Icons.layers_outlined),
            title: Text(d.kind),
            subtitle: d.rosTypes.isEmpty ? null : Text(d.rosTypes.first),
            onTap: () => add(d, ''),
          ),
      ]),
    );
  }
}
