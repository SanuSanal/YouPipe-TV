import 'dart:convert';

import 'package:dio/dio.dart';

import 'auth.dart';
import 'clients.dart';
import 'json_nav.dart';
import 'models.dart';
import 'parsers.dart';

export 'models.dart';

class InnerTubeException implements Exception {
  InnerTubeException(this.message, {this.statusCode, this.blocked = false});

  /// A failed request: YouTube's own reason when it sent one, not Dio's generic text.
  factory InnerTubeException.fromDio(DioException e) {
    final body = e.response?.data;
    final text = body is String ? body : '';
    final reason =
        nav<String>(body, ['error', 'message']) ??
        RegExp(r'<title>([^<]*)</title>', caseSensitive: false).firstMatch(text)?.group(1)?.trim();
    return InnerTubeException(
      reason == null || reason.isEmpty ? e.type.name : reason,
      statusCode: e.response?.statusCode,
      blocked: text.contains('automated queries'),
    );
  }

  final String message;
  final int? statusCode;

  /// Google's "Sorry…" page: it takes the request for an automated one.
  final bool blocked;

  /// What to tell the user (docs/ui.md); the Samsung app's `InnerTube.explain` says the same.
  String get userMessage => switch (statusCode) {
    null => "Couldn't reach YouTube. Check the TV's internet connection, then try again.",
    403 || 429 when blocked || statusCode == 429 =>
      'YouTube is blocking requests from this TV or network. Turn off any VPN, or try again later.',
    403 => "YouTube refused the request (403). Check the TV's date and time, turn off any VPN, then try again.",
    final code => 'YouTube returned an error ($code). Try again later.',
  };

  /// [userMessage] for any error a screen caught.
  static String explain(Object? e) => e is InnerTubeException ? e.userMessage : 'Something went wrong. Try again.';

  @override
  String toString() => 'InnerTubeException($statusCode): $message';
}

/// Search filters, as the `params` blobs youtube.com sends for its filter chips.
enum SearchFilter {
  videos('Videos', 'EgIQAQ%3D%3D'),
  shorts('Shorts', 'EgIQCQ%3D%3D'),
  channels('Channels', 'EgIQAg%3D%3D'),
  playlists('Playlists', 'EgIQAw%3D%3D'),
  live('Live', 'EgJAAQ%3D%3D');

  const SearchFilter(this.label, this.params);
  final String label;
  final String params;
}

/// YouTube (www.youtube.com) InnerTube client for browse/search/next/reel. Pure Dart, no Flutter imports.
class InnerTube {
  InnerTube({Dio? dio, this.hl = 'en', this.gl = 'US', this.visitorData})
    : _dio =
          dio ??
          Dio(BaseOptions(connectTimeout: const Duration(seconds: 15), receiveTimeout: const Duration(seconds: 20)));

  final Dio _dio;
  String hl;
  String gl;

  /// Anonymous session id. Without it YouTube serves degraded/generic responses.
  String? visitorData;

  /// A newer WEB client version from the remote config (docs/remote_config.md); null uses the built-in one.
  String? clientVersion;

  /// Google session cookie (from the sign-in WebView). When set, requests are authenticated (docs/account.md).
  String? cookie;

  bool get signedIn => isSignedInCookie(cookie);

  Map<String, String> _headers({bool anonymous = false}) {
    final headers = _client.headers(visitorData: visitorData, version: clientVersion);
    final c = anonymous ? null : cookie;
    if (c != null && isSignedInCookie(c)) {
      headers['Cookie'] = c;
      headers['Authorization'] = sapisidHashHeader(c)!;
      headers['X-Goog-AuthUser'] = '0';
      headers['X-Origin'] = 'https://www.youtube.com';
    }
    return headers;
  }

  /// Debug builds save raw responses through this, for re-recording fixtures from the device (docs/testing.md).
  void Function(String endpoint, Json data)? debugDump;

  /// Called with a [visitorData] that replaced a refused one, so the app stores it.
  void Function(String visitorData)? onVisitorData;

  /// Diagnostics: what YouTube refused, and why.
  void Function(String message)? log;

  /// One replacement visitorData per this long, so a blocked TV doesn't ask for one with every request.
  static const _visitorCooldown = Duration(minutes: 5);
  DateTime? _visitorRenewedAt;
  Future<bool>? _renewing;

  static const _client = YouTubeClient.web;
  static const _base = 'https://www.youtube.com/youtubei/v1/';

  /// Posts to InnerTube. A 403 is retried once with a new visitorData, then without the sign-in when
  /// [anonymousOk]: the endpoint must mean the same signed out (docs/apis.md).
  Future<Json> _post(String endpoint, Json body, {bool anonymousOk = false}) async {
    final usedVisitor = visitorData;
    try {
      return await _send(endpoint, body);
    } on InnerTubeException catch (e) {
      if (e.statusCode != 403) rethrow;
      var refused = e;
      if (await _renewVisitorData(usedVisitor)) {
        try {
          return await _send(endpoint, body);
        } on InnerTubeException catch (e) {
          if (e.statusCode != 403) rethrow;
          refused = e;
        }
      }
      if (!anonymousOk || !signedIn) throw refused;
      log?.call('$endpoint: retrying without the sign-in');
      return _send(endpoint, body, anonymous: true);
    }
  }

  /// Replaces the refused visitorData [used]; false when there's no other one to try.
  Future<bool> _renewVisitorData(String? used) async {
    if (visitorData != null && visitorData != used) return true; // another request already replaced it
    final running = _renewing;
    if (running != null) return running;
    final last = _visitorRenewedAt;
    if (last != null && DateTime.now().difference(last) < _visitorCooldown) return false;
    _visitorRenewedAt = DateTime.now();
    return _renewing = _fetchVisitorData().whenComplete(() => _renewing = null);
  }

  Future<bool> _fetchVisitorData() async {
    try {
      final data = await _send('visitor_id', const {}, anonymous: true, visitor: false);
      final fresh = nav<String>(data, ['responseContext', 'visitorData']);
      if (fresh == null) return false;
      visitorData = fresh;
      onVisitorData?.call(fresh);
      return true;
    } on InnerTubeException {
      return false; // already logged; the caller reports the first refusal
    }
  }

  Future<Json> _send(String endpoint, Json body, {bool anonymous = false, bool visitor = true}) async {
    final visitorData = visitor ? this.visitorData : null;
    final headers = _headers(anonymous: anonymous);
    if (!visitor) headers.remove('X-Goog-Visitor-Id');
    try {
      final res = await _dio.post<Json>(
        '$_base$endpoint',
        queryParameters: {'prettyPrint': 'false'},
        data: {
          'context': _client.context(hl: hl, gl: gl, visitorData: visitorData, version: clientVersion),
          ...body,
        },
        options: Options(headers: headers, contentType: Headers.jsonContentType, responseType: ResponseType.json),
      );
      final data = res.data ?? const {};
      debugDump?.call(endpoint, data);
      if (visitor) this.visitorData ??= nav<String>(data, ['responseContext', 'visitorData']);
      return data;
    } on DioException catch (e) {
      final error = InnerTubeException.fromDio(e);
      log?.call('$endpoint failed: $error${error.blocked ? ' (blocked as automated)' : ''}');
      throw error;
    }
  }

  /// Fetches a fresh anonymous visitorData if we don't have one yet.
  Future<String?> ensureVisitorData() async {
    if (visitorData != null) return visitorData;
    final data = await _post('visitor_id', const {});
    return visitorData = nav<String>(data, ['responseContext', 'visitorData']);
  }

  /// Home. Signed out, YouTube returns no videos until there's watch history (see [HomeFeed.nudge]).
  Future<HomeFeed> home() async => parseHome(await _post('browse', {'browseId': 'FEwhat_to_watch'}));

  /// Search. [params] is a filter option's params (from [SearchPage.filters]) or a [SearchFilter].
  Future<SearchPage> search(String query, {String? params}) async =>
      parseSearch(await _post('search', {'query': query, 'params': ?params}, anonymousOk: true));

  Future<SearchPage> searchContinuation(String token) async =>
      parseSearch(await _post('search', {'continuation': token}, anonymousOk: true));

  /// Autocomplete, from Google's suggest service (the same one youtube.com uses).
  Future<List<String>> suggestions(String input) async {
    try {
      final res = await _dio.get<List<int>>(
        'https://suggestqueries.google.com/complete/search',
        queryParameters: {'client': 'firefox', 'ds': 'yt', 'hl': hl, 'gl': gl, 'q': input},
        options: Options(responseType: ResponseType.bytes),
      );
      final data = jsonDecode(utf8.decode(res.data ?? const [], allowMalformed: true));
      return (data is List && data.length > 1 && data[1] is List) ? (data[1] as List).whereType<String>().toList() : [];
    } on DioException catch (e) {
      throw InnerTubeException.fromDio(e);
    }
  }

  /// The watch page's related videos.
  Future<Paged<YtItem>> related(String videoId) async =>
      parseNextRelated(await _post('next', {'videoId': videoId}, anonymousOk: true));

  Future<Paged<YtItem>> nextContinuation(String token) async =>
      parseList(await _post('next', {'continuation': token}, anonymousOk: true));

  /// The first page of a video's comments (Top comments).
  Future<CommentsPage> comments(String videoId) async {
    final token = findCommentsToken(await _post('next', {'videoId': videoId}, anonymousOk: true));
    if (token == null) return const CommentsPage([], null);
    return commentsContinuation(token);
  }

  /// More comments, a reply thread, or the list re-sorted by a sort chip's token.
  Future<CommentsPage> commentsContinuation(String token) async =>
      parseComments(await _post('next', {'continuation': token}, anonymousOk: true));

  /// A channel page; [params] picks a tab (from [ChannelPage.tabs]), Home when null.
  Future<ChannelPage> channel(String channelId, {String? params}) async =>
      parseChannel(await _post('browse', {'browseId': channelId, 'params': ?params}, anonymousOk: true), channelId);

  /// More of a browse list (channel tab, playlist), or a channel tab re-sorted by a [SortChip.token].
  Future<FeedPage> browseContinuation(String token) async =>
      parseFeedPage(await _post('browse', {'continuation': token}));

  Future<PlaylistPage> playlist(String playlistId) async =>
      parsePlaylist(await _post('browse', {'browseId': 'VL$playlistId'}), playlistId);

  // Signed in -----------------------------------------------------------------------------------------------------

  /// Who's signed in; null when YouTube doesn't say. Throws [SessionExpired] when it no longer accepts the cookie.
  Future<AccountInfo?> accountInfo() async {
    final menu = await _post('account/account_menu', const {});
    if (isLoggedOut(menu)) throw const SessionExpired();
    return parseAccountMenu(menu) ?? parseAccountMenu(await _post('account/accounts_list', const {}));
  }

  /// An account feed as entries: `FEhistory`, `FElibrary`, `FEchannels` (subscriptions list), `FEsubscriptions`…
  Future<FeedPage> accountFeed(String browseId) async => parseFeedPage(await _post('browse', {'browseId': browseId}));

  /// The account's subscribed channels (`FEchannels`: a shelf of `channelRenderer`s). When it has none, the page
  /// holds only its sort menu, so the web sidebar (`guide`) is checked as well before reporting none.
  Future<FeedPage> subscribedChannels() async {
    final page = parseFeedPage(await _post('browse', {'browseId': 'FEchannels'}));
    if (page.entries.allItems.whereType<ChannelItem>().isNotEmpty) return page;
    return FeedPage([for (final c in parseGuideSubscriptions(await _post('guide', const {}))) ItemEntry(c)], null);
  }

  Future<void> like(String videoId, {bool liked = true}) => _post(liked ? 'like/like' : 'like/removelike', {
    'target': {'videoId': videoId},
  });

  Future<void> subscribe(String channelId, {bool subscribe = true}) =>
      _post(subscribe ? 'subscription/subscribe' : 'subscription/unsubscribe', {
        'channelIds': [channelId],
      });

  /// Adds to or removes from an account playlist (`WL` is Watch later).
  Future<void> editPlaylist(String playlistId, String videoId, {bool add = true}) => _post('browse/edit_playlist', {
    'playlistId': playlistId,
    'actions': [
      add
          ? {'action': 'ACTION_ADD_VIDEO', 'addedVideoId': videoId}
          : {'action': 'ACTION_REMOVE_VIDEO_BY_VIDEO_ID', 'removedVideoId': videoId},
    ],
  });

  /// The Shorts feed. Without a token it starts a fresh sequence.
  Future<ShortsPage> shorts([String? continuation]) async {
    final page = parseShortsSequence(
      await _post('reel/reel_watch_sequence', {'sequenceParams': continuation ?? 'CA8%3D'}),
    );
    // A fresh sequence holds a single Short; the real feed starts at its continuation.
    final next = page.continuation;
    if (continuation != null || page.videoIds.length > 3 || next == null) return page;
    final more = await shorts(next);
    return ShortsPage([
      ...page.videoIds,
      ...more.videoIds.where((id) => !page.videoIds.contains(id)),
    ], more.continuation);
  }
}

/// The stored Google session no longer works (it expired, or was ended from the Google account).
class SessionExpired implements Exception {
  const SessionExpired();
}
