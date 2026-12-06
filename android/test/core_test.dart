import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youpipe_tv/core/format.dart';
import 'package:youpipe_tv/core/library.dart';
import 'package:youpipe_tv/core/store.dart';
import 'package:youpipe_tv/core/updates.dart';
import 'package:youpipe_tv/innertube/models.dart';
import 'package:youpipe_tv/player/captions.dart';

void main() {
  group('library items', () {
    test('round-trip through the Samsung app JSON shape', () {
      const video = VideoItem(
        id: 'abc',
        title: 'A video',
        channelName: 'Chan',
        channelId: 'UCx',
        thumbnail: 'https://i.ytimg.com/vi/abc/hqdefault.jpg',
        durationText: '3:07',
        isLive: false,
      );
      final json = itemToJson(video);
      expect(json['type'], 'video');
      expect(json['channel'], 'Chan');
      final back = itemFromJson(json) as VideoItem;
      expect(back.id, 'abc');
      expect(back.channelId, 'UCx');
      expect(back.durationText, '3:07');

      const channel = ChannelItem(id: 'UCy', name: 'Other', avatar: 'a.jpg');
      expect((itemFromJson(itemToJson(channel)) as ChannelItem).name, 'Other');
      const playlist = PlaylistItem(id: 'PL1', title: 'List', countText: '16 videos');
      expect((itemFromJson(itemToJson(playlist)) as PlaylistItem).countText, '16 videos');
    });

    test('history entries keep progress', () {
      final e = HistoryEntry(const VideoItem(id: 'v', title: 't'), 120, 600, 1);
      final back = HistoryEntry.fromJson(e.toJson())!;
      expect(back.progress, closeTo(0.2, 1e-9));
      expect(HistoryEntry.fromJson({'video': 'nope'}), isNull);
    });

    test('a stored video keeps its upload date, so its age stays true', () {
      final now = DateTime.now();
      final watchedAt = now.subtract(const Duration(days: 9));
      // A video saved with its card's "6 hours ago" gets the date that text meant.
      final saved = itemToJson(const VideoItem(id: 'v', title: 't', publishedText: '6 hours ago'));
      final at = DateTime.fromMillisecondsSinceEpoch(saved['publishedAt']! as int);
      expect(now.subtract(const Duration(hours: 6)).difference(at).inSeconds.abs(), lessThan(5));
      expect((itemFromJson(saved) as VideoItem).publishedAt, at);
      // An entry saved before `publishedAt` existed: its text was said when it was watched.
      final old = HistoryEntry.fromJson({
        'video': {'type': 'video', 'id': 'v', 'title': 't', 'published': '6 hours ago'},
        'position': 100,
        'duration': 600,
        'at': watchedAt.millisecondsSinceEpoch,
      })!;
      expect(
        old.video.publishedAt!.millisecondsSinceEpoch,
        watchedAt.subtract(const Duration(hours: 6)).millisecondsSinceEpoch,
      );
      expect(videoAge(old.video.publishedText, old.video.publishedAt), '1 week ago');
      expect(videoAge('6 hours ago', null), '6 hours ago');
      expect(approxDate('vor 3 Tagen'), isNull);
    });
  });

  group('account import', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Store.init();
    });

    test("history goes after the TV's own, without duplicates or progress", () {
      final lib = Library.instance;
      lib.saveProgress(const VideoItem(id: 'a', title: 'A'), 100, 600);
      final added = lib.importHistory(const [
        VideoItem(id: 'a', title: 'A'),
        VideoItem(id: 'b', title: 'B', durationText: '1:02:03'),
        VideoItem(id: 'c', title: 'C'),
      ]);
      expect(added, 2);
      final h = lib.history();
      expect(h.map((e) => e.video.id), ['a', 'b', 'c']);
      expect(h[0].position, 100);
      expect(h[1].position, 0);
      expect(h[1].duration, 3723);
      expect(h[1].at, greaterThan(h[2].at));
      expect(lib.continueWatching().map((e) => e.video.id), ['a']);
    });

    test('subscriptions merge without sending them back', () {
      final lib = Library.instance;
      final synced = <String>[];
      lib.remoteSync = (key, id, on) => synced.add('$key $id $on');
      lib.toggleSubscription(const ChannelItem(id: 'UC1', name: 'One'));
      final added = lib.importSubscriptions(const [
        ChannelItem(id: 'UC1', name: 'One'),
        ChannelItem(id: 'UC2', name: 'Two'),
      ]);
      expect(added, 1);
      expect(lib.subscriptions().map((c) => c.id), ['UC1', 'UC2']);
      expect(synced, ['subs UC1 true']);
      lib.remove('subs', 'UC2');
      expect(synced.last, 'subs UC2 false');
      lib.remoteSync = null;
    });

    test('parseDuration', () {
      expect(parseDuration('3:07'), 187);
      expect(parseDuration('1:02:03'), 3723);
      expect(parseDuration('LIVE'), 0);
      expect(parseDuration(null), 0);
    });
  });

  group('captions', () {
    const vtt = '''WEBVTT
Kind: captions
Language: en

00:00:00.199 --> 00:00:02.510 align:start position:0%
hi<00:00:00.439><c> everyone</c>

00:00:02.510 --> 00:00:02.520 align:start position:0%
hi everyone

00:00:02.520 --> 00:00:05.000 align:start position:0%
hi everyone
so &amp; on
''';

    test('parses cues, strips tags and drops the 10 ms repeats', () {
      final cues = Captions.parseVtt(vtt);
      expect(cues, hasLength(2));
      expect(cues.first.text, 'hi everyone');
      expect(cues.last.text, 'hi everyone\nso & on');
      expect(cues.last.start, const Duration(milliseconds: 2520));
    });

    test('shows the last active cue', () {
      final cues = Captions.parseVtt(vtt);
      expect(Captions.at(cues, const Duration(seconds: 1)), 'hi everyone');
      expect(Captions.at(cues, const Duration(seconds: 3)), 'hi everyone\nso & on');
      expect(Captions.at(cues, const Duration(seconds: 6)), '');
    });
  });

  group('updates', () {
    test('a higher MAJOR.MINOR.PATCH is newer, numerically; dev is older than any release', () {
      expect(Updates.isNewer('1.0.4', '1.0.3'), isTrue);
      expect(Updates.isNewer('1.0.10', '1.0.9'), isTrue);
      expect(Updates.isNewer('2.0.0', '1.9.9'), isTrue);
      expect(Updates.isNewer('1.0.3', '1.0.3'), isFalse);
      expect(Updates.isNewer('1.0.2', '1.0.3'), isFalse);
      expect(Updates.isNewer('1.0.3', 'dev'), isTrue);
      expect(Updates.isNewer('beta', '1.0.3'), isFalse);
    });

    test('the APK for the TV: its ABI when the release has one, else every ABI', () {
      const base = 'https://github.com/SanuSanal/YouPipe-TV/releases/download/v1.0.4/YouPipe-TV-v1.0.4';
      expect(Updates.apkUrl('1.0.4', 'arm64-v8a'), '$base-arm64-v8a.apk');
      expect(Updates.apkUrl('1.0.4', 'armeabi-v7a'), '$base-armeabi-v7a.apk');
      expect(Updates.apkUrl('1.0.4', 'x86_64'), '$base-android.apk');
    });
  });
}
