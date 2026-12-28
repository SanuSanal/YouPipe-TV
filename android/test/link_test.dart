import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';
import 'package:youpipe_tv/innertube/models.dart';
import 'package:youpipe_tv/player/link.dart';

/// What a phone may ask for and what the TV answers: the same cases as the Samsung app's test/link.test.mjs.
void main() {
  const play = {'cmd': 'play', 'id': 'aqz-KE-bpKQ', 'start': 60, 'token': 'a1', 'title': 'T', 'channel': 'C'};

  test('a play command needs a video id; a bad start becomes 0', () {
    final c = Link.parse(play)!;
    expect((c.id, c.value, c.token, c.title, c.channel), ('aqz-KE-bpKQ', 60, 'a1', 'T', 'C'));
    expect(Link.parse({...play, 'start': -5})!.value, 0);
    expect(Link.parse({'cmd': 'play', 'id': 'x"><img>'}), isNull);
    expect(Link.parse({'cmd': 'play'}), isNull);
  });

  test('only known commands, keys and sane numbers get through', () {
    expect(Link.parse({'cmd': 'key', 'key': 'ok'})!.key, 'ok');
    expect(Link.parse({'cmd': 'key', 'key': 'power'}), isNull);
    expect(Link.parse({'cmd': 'eval', 'code': '1'}), isNull);
    expect(Link.parse({'cmd': 'seek', 't': 'NaN'}), isNull);
    expect(Link.parse({'cmd': 'volume', 'volume': 40}), isNull);
    expect(Link.parse(null), isNull);
    expect(Link.parse({'cmd': 'home'})!.cmd, 'home');
  });

  test('the status follows the player', () {
    const item = VideoItem(id: 'aqz-KE-bpKQ', title: 'T');
    const v = VideoPlayerValue(
      duration: Duration(seconds: 100),
      position: Duration(seconds: 12),
      isInitialized: true,
      isPlaying: true,
    );
    Object? state(VideoPlayerValue? value, {bool failed = false, bool handedOver = false}) =>
        Link.status(item: item, value: value, failed: failed, handedOver: handedOver)['state'];
    expect(Link.status()['state'], 'idle');
    expect(state(v), 'playing');
    expect(Link.status(item: item, value: v)['t'], 12);
    expect(state(v.copyWith(isPlaying: false)), 'paused');
    expect(state(v.copyWith(isBuffering: true)), 'loading');
    expect(state(null), 'loading');
    expect(Link.status(item: item, start: const Duration(seconds: 60))['t'], 60);
    expect(state(v, failed: true), 'error');
    expect(state(v.copyWith(isPlaying: false, isCompleted: true), handedOver: true), 'ended');
    expect(state(v, handedOver: true), 'playing');
    expect(
      Link.status(
        item: item,
        value: v.copyWith(duration: Duration.zero),
      ).containsKey('d'),
      isFalse,
    );
  });
}
