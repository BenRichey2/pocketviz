import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

enum RosConnectionState { disconnected, connecting, connected }

typedef RosMessageCallback = void Function(Map<String, dynamic> msg);

class _TopicSub {
  _TopicSub(this.type, this.throttleMs);
  final String type;
  int throttleMs;
  final List<RosMessageCallback> listeners = [];
}

/// Handle returned by [RosbridgeClient.subscribe]; call [cancel] to stop.
class RosSubscription {
  RosSubscription._(this._client, this.topic, this._cb);
  final RosbridgeClient _client;
  final String topic;
  final RosMessageCallback _cb;
  bool _cancelled = false;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _client._removeListener(topic, _cb);
  }
}

class TopicInfo {
  const TopicInfo(this.name, this.type);
  final String name;
  final String type;
}

/// Minimal rosbridge v2 protocol client with auto-reconnect.
///
/// Spec: https://github.com/RobotWebTools/rosbridge_suite/blob/ros2/ROSBRIDGE_PROTOCOL.md
class RosbridgeClient extends ChangeNotifier {
  WebSocketChannel? _channel;
  StreamSubscription? _wsSub;
  Uri? _uri;
  bool _wantConnected = false;
  int _retry = 0;
  Timer? _reconnectTimer;
  int _nextId = 0;

  RosConnectionState _state = RosConnectionState.disconnected;
  RosConnectionState get state => _state;
  String? lastError;
  Uri? get uri => _uri;

  final Map<String, _TopicSub> _subs = {};
  final Map<String, String> _advertised = {}; // topic -> type
  final Map<String, Completer<Map<String, dynamic>>> _pendingCalls = {};

  bool get isConnected => _state == RosConnectionState.connected;

  Future<void> connect(Uri uri) async {
    _uri = uri;
    _wantConnected = true;
    _retry = 0;
    await _open();
  }

  void disconnect() {
    _wantConnected = false;
    _reconnectTimer?.cancel();
    _closeSocket();
    _setState(RosConnectionState.disconnected);
  }

  Future<void> _open() async {
    final uri = _uri;
    if (uri == null) return;
    _closeSocket();
    _setState(RosConnectionState.connecting);
    try {
      final ch = WebSocketChannel.connect(uri);
      _channel = ch;
      await ch.ready.timeout(const Duration(seconds: 5));
      _wsSub = ch.stream.listen(
        _onData,
        onError: (Object e) => _onClosed(e.toString()),
        onDone: () => _onClosed(null),
        cancelOnError: true,
      );
      _retry = 0;
      lastError = null;
      _setState(RosConnectionState.connected);
      _resendState();
    } catch (e) {
      _onClosed(e.toString());
    }
  }

  void _closeSocket() {
    _wsSub?.cancel();
    _wsSub = null;
    _channel?.sink.close();
    _channel = null;
  }

  void _onClosed(String? error) {
    if (error != null) lastError = error;
    _closeSocket();
    for (final c in _pendingCalls.values) {
      if (!c.isCompleted) c.completeError(StateError('connection lost'));
    }
    _pendingCalls.clear();
    _setState(RosConnectionState.disconnected);
    if (_wantConnected) {
      final delayMs = math.min(10000, 500 * math.pow(2, _retry).toInt());
      _retry++;
      _reconnectTimer?.cancel();
      _reconnectTimer = Timer(Duration(milliseconds: delayMs), _open);
    }
  }

  void _setState(RosConnectionState s) {
    if (_state == s) return;
    _state = s;
    notifyListeners();
  }

  void _send(Map<String, dynamic> op) {
    final ch = _channel;
    if (ch == null || _state != RosConnectionState.connected) return;
    ch.sink.add(jsonEncode(op));
  }

  void _resendState() {
    _subs.forEach((topic, s) => _sendSubscribe(topic, s));
    _advertised.forEach((topic, type) =>
        _send({'op': 'advertise', 'topic': topic, 'type': type}));
  }

  void _sendSubscribe(String topic, _TopicSub s) {
    _send({
      'op': 'subscribe',
      'id': 'sub:$topic',
      'topic': topic,
      'type': s.type,
      'throttle_rate': s.throttleMs,
      'queue_length': 1,
    });
  }

  void _onData(dynamic data) {
    final Map<String, dynamic> m;
    try {
      m = jsonDecode(data as String) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (m['op']) {
      case 'publish':
        final s = _subs[m['topic']];
        final msg = m['msg'];
        if (s != null && msg is Map<String, dynamic>) {
          for (final l in List.of(s.listeners)) {
            l(msg);
          }
        }
      case 'service_response':
        final c = _pendingCalls.remove(m['id']);
        if (c == null) break;
        if (m['result'] == false) {
          c.completeError(StateError('service failed: ${m['values']}'));
        } else {
          c.complete((m['values'] as Map?)?.cast<String, dynamic>() ?? {});
        }
      case 'status':
        debugPrint('rosbridge status: ${m['level']} ${m['msg']}');
    }
  }

  /// Subscribe to [topic]. [type] like `sensor_msgs/msg/LaserScan`.
  /// [throttleMs] asks rosbridge to rate-limit on the robot side.
  RosSubscription subscribe(String topic, String type, RosMessageCallback cb,
      {int throttleMs = 0}) {
    var s = _subs[topic];
    if (s == null) {
      s = _TopicSub(type, throttleMs);
      _subs[topic] = s;
      _sendSubscribe(topic, s);
    }
    s.listeners.add(cb);
    return RosSubscription._(this, topic, cb);
  }

  void _removeListener(String topic, RosMessageCallback cb) {
    final s = _subs[topic];
    if (s == null) return;
    s.listeners.remove(cb);
    if (s.listeners.isEmpty) {
      _subs.remove(topic);
      _send({'op': 'unsubscribe', 'id': 'sub:$topic', 'topic': topic});
    }
  }

  void advertise(String topic, String type) {
    if (_advertised[topic] == type) return;
    if (_advertised.containsKey(topic)) unadvertise(topic);
    _advertised[topic] = type;
    _send({'op': 'advertise', 'topic': topic, 'type': type});
  }

  void unadvertise(String topic) {
    if (_advertised.remove(topic) != null) {
      _send({'op': 'unadvertise', 'topic': topic});
    }
  }

  void publish(String topic, Map<String, dynamic> msg) {
    _send({'op': 'publish', 'topic': topic, 'msg': msg});
  }

  Future<Map<String, dynamic>> callService(String service,
      [Map<String, dynamic> args = const {}]) {
    final id = 'call:${_nextId++}';
    final c = Completer<Map<String, dynamic>>();
    _pendingCalls[id] = c;
    _send({'op': 'call_service', 'id': id, 'service': service, 'args': args});
    return c.future.timeout(const Duration(seconds: 5), onTimeout: () {
      _pendingCalls.remove(id);
      throw TimeoutException('service $service timed out');
    });
  }

  /// Lists topics via rosapi (started by rosbridge_websocket_launch.xml).
  Future<List<TopicInfo>> listTopics() async {
    final v = await callService('/rosapi/topics');
    final names = (v['topics'] as List).cast<String>();
    final types = (v['types'] as List).cast<String>();
    return [
      for (var i = 0; i < names.length; i++)
        TopicInfo(names[i], i < types.length ? types[i] : ''),
    ];
  }

  @override
  void dispose() {
    disconnect();
    super.dispose();
  }
}
