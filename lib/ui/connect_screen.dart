import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../ros/rosbridge_client.dart';
import 'viz_screen.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  late final TextEditingController _url =
      TextEditingController(text: context.read<AppState>().url);
  bool _busy = false;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _connect([String? url]) async {
    if (url != null) _url.text = url;
    final app = context.read<AppState>();
    setState(() => _busy = true);
    await app.connect(_url.text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (app.ros.isConnected) {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VizScreen()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final ros = context.watch<RosbridgeClient>();
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(24),
            children: [
              Text('PocketViz', style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 4),
              const Text('Connect to a robot running rosbridge_server.'),
              const SizedBox(height: 24),
              TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'rosbridge URL',
                  hintText: 'ws://192.168.1.10:9090',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _connect(),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _busy ? null : _connect,
                icon: _busy
                    ? const SizedBox.square(
                        dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.link),
                label: Text(_busy ? 'Connecting…' : 'Connect'),
              ),
              if (ros.lastError != null && !ros.isConnected) ...[
                const SizedBox(height: 12),
                Text(ros.lastError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
              if (app.recentUrls.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text('Recent', style: Theme.of(context).textTheme.titleSmall),
                for (final u in app.recentUrls)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.history),
                    title: Text(u),
                    onTap: _busy ? null : () => _connect(u),
                  ),
              ],
              const SizedBox(height: 24),
              OutlinedButton(
                onPressed: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => const VizScreen())),
                child: const Text('Open viewer without connecting'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
