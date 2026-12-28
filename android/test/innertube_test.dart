import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:youpipe_tv/innertube/innertube.dart';

/// Answers each request with [reply] and keeps what was sent.
class _Fake implements HttpClientAdapter {
  _Fake(this.reply);

  final (int, String) Function(RequestOptions) reply;
  final sent = <RequestOptions>[];

  Iterable<String> get endpoints => sent.map((r) => r.uri.pathSegments.last);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? body, Future<void>? cancel) async {
    sent.add(options);
    final (status, text) = reply(options);
    return ResponseBody.fromString(
      text,
      status,
      headers: {
        'content-type': [text.startsWith('<') ? 'text/html' : 'application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

const _sorry = '<html><head><title>Sorry...</title></head><body>may be sending automated queries</body></html>';
final _visitor = jsonEncode({
  'responseContext': {'visitorData': 'new'},
});

(InnerTube, _Fake) _tube((int, String) Function(RequestOptions) reply, {String? cookie}) {
  final fake = _Fake(reply);
  final yt = InnerTube(dio: Dio()..httpClientAdapter = fake, visitorData: 'old')..cookie = cookie;
  return (yt, fake);
}

bool _isVisitor(RequestOptions r) => r.uri.path.endsWith('visitor_id');

void main() {
  test('a 403 is retried with a new visitorData, which is reported for storing', () async {
    final (yt, fake) = _tube(
      (r) => _isVisitor(r)
          ? (200, _visitor)
          : r.headers['X-Goog-Visitor-Id'] == 'new'
          ? (200, '{}')
          : (403, '{}'),
    );
    String? stored;
    yt.onVisitorData = (v) => stored = v;
    await yt.search('cat');
    expect(fake.endpoints, ['search', 'visitor_id', 'search']);
    expect(fake.sent[1].headers.containsKey('X-Goog-Visitor-Id'), isFalse);
    expect(stored, 'new');
  });

  test('signed in, a search refused twice is sent without the sign-in', () async {
    final (yt, fake) = _tube(
      (r) => _isVisitor(r)
          ? (200, _visitor)
          : r.headers.containsKey('Cookie')
          ? (403, '{}')
          : (200, '{}'),
      cookie: 'SAPISID=x/y',
    );
    await yt.search('cat');
    expect(fake.endpoints, ['search', 'visitor_id', 'search', 'search']);
    expect(fake.sent.last.headers.containsKey('Authorization'), isFalse);
    expect(yt.signedIn, isTrue);
  });

  test('changes to the account are never sent signed out', () async {
    final (yt, fake) = _tube((r) => _isVisitor(r) ? (200, _visitor) : (403, '{}'), cookie: 'SAPISID=x/y');
    await expectLater(yt.like('v'), throwsA(isA<InnerTubeException>()));
    expect(fake.sent.where((r) => !_isVisitor(r)).every((r) => r.headers.containsKey('Cookie')), isTrue);
  });

  test('a blocked TV asks for one visitorData, and the message says so', () async {
    final (yt, fake) = _tube((_) => (403, _sorry));
    for (var i = 0; i < 2; i++) {
      await expectLater(
        yt.search('cat'),
        throwsA(
          isA<InnerTubeException>()
              .having((e) => e.blocked, 'blocked', isTrue)
              .having((e) => e.message, 'message', 'Sorry...')
              .having((e) => e.userMessage, 'userMessage', contains('blocking requests')),
        ),
      );
    }
    expect(fake.endpoints, ['search', 'visitor_id', 'search']);
  });

  test('the account: named by the menu, else by the accounts list; a logged-out answer means it expired', () async {
    const list = '{"contents":[{"accountItem":{"accountName":{"simpleText":"Me"},"isSelected":true}}]}';
    final (yt, fake) = _tube((r) => (200, r.uri.path.endsWith('accounts_list') ? list : '{}'));
    expect((await yt.accountInfo())?.name, 'Me');
    expect(fake.endpoints, ['account_menu', 'accounts_list']);

    final (out, _) = _tube((_) => (200, '{"responseContext":{"mainAppWebResponseContext":{"loggedOut":true}}}'));
    await expectLater(out.accountInfo(), throwsA(isA<SessionExpired>()));
  });

  test('other errors are not retried', () async {
    final (yt, fake) = _tube((_) => (500, '{"error":{"message":"Backend"}}'));
    await expectLater(
      yt.search('cat'),
      throwsA(isA<InnerTubeException>().having((e) => e.message, 'message', 'Backend')),
    );
    expect(fake.endpoints, ['search']);
  });
}
