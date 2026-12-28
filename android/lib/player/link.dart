import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

import '../innertube/models.dart';
import '../screens/watch.dart';
import '../ui/overlay.dart';
import '../ui/shell.dart';

/// A command from the phone, checked by [Link.parse].
@immutable
class LinkCommand {
  const LinkCommand(this.cmd, {this.id, this.value = 0, this.token, this.title = '', this.channel = '', this.key});

  final String cmd;
  final String? id;

  /// `start` or `t` in seconds, or the volume from 0 to 1.
  final double value;
  final String? token;
  final String title;
  final String channel;
  final String? key;
}

/// YouPipe on a phone plays videos here and is the remote (docs/link.md): the Samsung app's `link.js`, with the same
/// messages. A Samsung TV runs the message server itself; here the app does, and announces itself on the Wi-Fi
/// (PhoneLink.kt), while it's on screen. Anyone on the Wi-Fi can connect, so a command can only play, control the
/// player and press the remote's buttons, and nothing about the account is ever sent.
class Link {
  Link._();

  static final instance = Link._();

  static const version = 1;
  static const path = '/api/v2/channels/com.youpipe.tv.link';
  static const _system = MethodChannel('youpipe/system');
  static const _keys = {'up', 'down', 'left', 'right', 'ok', 'back'};
  static const _maxPhones = 8;

  /// The phone says hello every 5 s; without a word for this long it's gone.
  static const _near = Duration(seconds: 15);

  HttpServer? _server;
  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  bool _visible = false;
  final _phones = <WebSocket>{};

  /// When a phone last sent something.
  DateTime heardAt = DateTime(0);

  /// The phone's id for its last play command, sent back so it can tell older status messages apart.
  String? _token;

  /// Whether a phone was heard from lately.
  bool get near => DateTime.now().difference(heardAt) < _near;

  void start() {
    _lifecycle ??= AppLifecycleListener(onResume: _open, onPause: _close);
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused) unawaited(_open());
  }

  Future<void> _open() async {
    if (_visible) return;
    _visible = true;
    try {
      final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      // Left the screen meanwhile.
      if (!_visible) return unawaited(server.close(force: true));
      _server = server;
      server.listen((r) => unawaited(_onRequest(r)));
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => unawaited(_send()));
      await _system.invokeMethod<void>('announce', {'port': server.port});
    } catch (e) {
      debugPrint('YouPipe: link: $e');
    }
  }

  /// Behind another app it can't show a video, so it stops being offered.
  Future<void> _close() async {
    _visible = false;
    _timer?.cancel();
    final server = _server;
    _server = null;
    for (final p in _phones.toList()) {
      unawaited(p.close());
    }
    _phones.clear();
    heardAt = DateTime(0);
    unawaited(server?.close(force: true));
    await _system.invokeMethod<void>('unannounce').catchError((Object e) => debugPrint('YouPipe: link: $e'));
  }

  Future<void> _onRequest(HttpRequest request) async {
    try {
      // A browser always sends Origin: web pages don't get to control the TV.
      if (request.uri.path != path ||
          request.headers.value('origin') != null ||
          _phones.length >= _maxPhones ||
          !WebSocketTransformer.isUpgradeRequest(request)) {
        request.response.statusCode = HttpStatus.forbidden;
        await request.response.close();
        return;
      }
      final phone = await WebSocketTransformer.upgrade(request, compression: CompressionOptions.compressionOff);
      phone.pingInterval = const Duration(seconds: 10);
      _phones.add(phone);
      phone.listen(
        _onMessage,
        onDone: () => _phones.remove(phone),
        onError: (_) => _phones.remove(phone),
        cancelOnError: true,
      );
    } catch (e) {
      debugPrint('YouPipe: link: $e');
    }
  }

  void _onMessage(Object? message) {
    if (message is! String || message.length > 4096) return;
    LinkCommand? c;
    try {
      final params = (jsonDecode(message) as Map)['params'] as Map;
      if (params['event'] == 'cmd') c = parse(params['data']);
    } catch (_) {}
    if (c == null) return;
    if (!near) debugPrint('YouPipe: link: a phone is here');
    heardAt = DateTime.now();
    try {
      _run(c);
    } catch (e) {
      debugPrint('YouPipe: link: ${c.cmd} failed: $e');
    }
    unawaited(_send());
  }

  /// A message from the network as a safe command, or null.
  @visibleForTesting
  static LinkCommand? parse(Object? data) {
    if (data is! Map) return null;
    double? number(Object? v) => v is num && v.isFinite && v >= 0 ? v.toDouble() : null;
    String text(Object? v) => v is String ? (v.length > 300 ? v.substring(0, 300) : v) : '';
    switch (data['cmd']) {
      case final String cmd && ('hello' || 'resume' || 'pause' || 'stop' || 'home'):
        return LinkCommand(cmd);
      case 'play':
        final id = data['id'];
        if (id is! String || !RegExp(r'^[\w-]{11}$').hasMatch(id)) return null;
        return LinkCommand(
          'play',
          id: id,
          value: number(data['start']) ?? 0,
          token: text(data['token']),
          title: text(data['title']),
          channel: text(data['channel']),
        );
      case 'seek':
        final t = number(data['t']);
        return t == null ? null : LinkCommand('seek', value: t);
      case 'volume':
        final v = number(data['volume']);
        return v == null || v > 1 ? null : LinkCommand('volume', value: v);
      case 'key':
        final key = data['key'];
        return key is String && _keys.contains(key) ? LinkCommand('key', key: key) : null;
    }
    return null;
  }

  /// What the phone shows ([WatchScreen.linkStatus]). No [item] means the player is closed; no [value] that the video is still loading.
  static Map<String, Object?> status({
    String? token,
    VideoItem? item,
    VideoPlayerValue? value,
    Duration start = Duration.zero,
    bool failed = false,
    bool handedOver = false,
  }) {
    double seconds(Duration d) => d.inMilliseconds / 1000;
    final loaded = value != null && value.isInitialized;
    return {
      'v': version,
      'token': token,
      'state': switch (value) {
        _ when item == null => 'idle',
        _ when failed => 'error',
        final v? when loaded && v.isCompleted && handedOver => 'ended',
        final v? when loaded && !v.isPlaying => 'paused',
        final v? when loaded && !v.isBuffering => 'playing',
        _ => 'loading',
      },
      if (item != null) ...{
        'id': item.id,
        'title': item.title,
        'channel': item.channelName ?? '',
        't': seconds(loaded ? value.position : start),
        if (loaded && value.duration > Duration.zero) 'd': seconds(value.duration),
      },
    };
  }

  void _run(LinkCommand c) {
    final navigator = Toast.navigatorKey.currentState;
    if (navigator == null) return;
    final player = WatchScreen.player;
    switch (c.cmd) {
      case 'play':
        _token = c.token;
        // Close panels and dialogs first.
        navigator.popUntil((r) => r is! ModalRoute || r.opaque);
        WatchScreen.open(
          navigator.context,
          VideoItem(
            id: c.id!,
            title: c.title,
            channelName: c.channel.isEmpty ? null : c.channel,
            thumbnail: 'https://i.ytimg.com/vi/${c.id}/hqdefault.jpg',
          ),
          start: Duration(milliseconds: (c.value * 1000).round()),
        );
      case 'resume':
        unawaited(player?.play());
      case 'pause':
        unawaited(player?.pause());
      case 'seek':
        unawaited(player?.seekTo(Duration(milliseconds: (c.value * 1000).round())));
      case 'stop':
        WatchScreen.close();
      case 'home':
        navigator.popUntil((r) => r.isFirst);
        ShellState.current?.open('home');
      case 'volume':
        unawaited(_native('setVolume', {'volume': c.value}));
      case 'key':
        // Back as in main.dart's _KeyboardBack: Android may not turn a dispatched Back key into Flutter's.
        c.key == 'back' ? unawaited(navigator.maybePop()) : unawaited(_native('key', {'key': c.key}));
    }
  }

  Future<Object?> _native(String method, [Object? arguments]) async {
    try {
      return await _system.invokeMethod<Object?>(method, arguments);
    } catch (e) {
      debugPrint('YouPipe: link: $method: $e');
      return null;
    }
  }

  Future<void> _send() async {
    if (_phones.isEmpty || !near) return;
    final volume = await _native('volume');
    final message = jsonEncode({
      'event': 'status',
      'data': {...WatchScreen.linkStatus(_token), 'volume': ?volume},
    });
    for (final p in _phones) {
      if (p.readyState == WebSocket.open) p.add(message);
    }
  }
}
