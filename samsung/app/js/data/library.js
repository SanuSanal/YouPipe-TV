// The user's library, kept on the TV (docs/data.md): watch history with progress, subscriptions, Watch later, liked
// videos, saved playlists and search history. Nothing leaves the TV (the account's lists are only read: account.js).
var Library = (function () {
  var LIMITS = { history: 500, watchLater: 500, liked: 1000, playlists: 200, searches: 30 };
  var listeners = [];

  function changed(what) {
    listeners.forEach((fn) => fn(what));
  }

  function onChange(fn) {
    listeners.push(fn);
  }

  /**
   * Only what the cards need, so stored items stay small. A video keeps its upload date as `publishedAt` (ms): the
   * "6 hours ago" text alone would stay frozen in the store. Without one, it's worked out from that text, said now.
   */
  function slim(item) {
    var keys =
      item.type === 'channel'
        ? ['type', 'id', 'name', 'avatar', 'subs']
        : item.type === 'playlist'
          ? ['type', 'id', 'title', 'thumb', 'channel', 'count']
          : ['type', 'id', 'title', 'channel', 'channelId', 'avatar', 'thumb', 'duration', 'views', 'published', 'publishedAt', 'live', 'short'];
    var out = {};
    keys.forEach((k) => {
      if (item[k] != null) out[k] = item[k];
    });
    if (out.type === 'video' && !out.publishedAt && !out.live) {
      var at = Format.approxDate(out.published);
      if (at) out.publishedAt = at;
    }
    return out;
  }

  function listOf(key) {
    return Store.get(key, []);
  }

  function has(key, id) {
    return listOf(key).some((x) => (x.id || (x.video && x.video.id)) === id);
  }

  function toggle(key, item) {
    var l = listOf(key);
    var i = l.findIndex((x) => x.id === item.id);
    if (i >= 0) l.splice(i, 1);
    else l.unshift(slim(item));
    Store.set(key, l.slice(0, LIMITS[key] || 500));
    changed(key);
    return i < 0;
  }

  function remove(key, id) {
    Store.set(
      key,
      listOf(key).filter((x) => (x.id || (x.video && x.video.id)) !== id),
    );
    changed(key);
  }

  // History: [{video, position, duration, at}], newest first ------------------------------------------------------

  function history() {
    var l = listOf('history');
    // Entries saved before `publishedAt` existed: their age text was said when they were watched (`at`).
    var dated = false;
    l.forEach((h) => {
      if (h.video.publishedAt || h.video.live || !h.at) return;
      var t = Format.approxDate(h.video.published, h.at);
      if (t) dated = h.video.publishedAt = t;
    });
    if (dated) Store.set('history', l);
    return l;
  }

  function progress(videoId) {
    return history().filter((h) => h.video.id === videoId)[0] || null;
  }

  function saveProgress(video, position, duration) {
    if (!video || !video.id) return;
    var l = history().filter((h) => h.video.id !== video.id);
    l.unshift({ video: slim(Object.assign({ type: 'video' }, video)), position: Math.floor(position || 0), duration: Math.floor(duration || 0), at: Date.now() });
    Store.set('history', l.slice(0, LIMITS.history));
    changed('history');
  }

  /** Videos started but not finished, newest first. */
  function continueWatching() {
    return history()
      .filter((h) => !h.video.live && h.duration > 60 && h.position > 15 && h.position < h.duration * 0.9)
      .map((h) => Object.assign({}, h.video, { progress: h.position / h.duration }));
  }

  // Subscriptions -------------------------------------------------------------------------------------------------

  function subscriptions() {
    return listOf('subs');
  }

  function isSubscribed(channelId) {
    return has('subs', channelId);
  }

  /** Subscribes or unsubscribes; returns true when now subscribed. */
  function toggleSubscription(channel) {
    var now = toggle('subs', { type: 'channel', id: channel.id, name: channel.name, avatar: channel.avatar });
    if (now) SubsFeed.refreshChannel(channel);
    else SubsFeed.dropChannel(channel.id);
    return now;
  }

  /** Adds the account's subscriptions to the TV's; returns how many were new. */
  function importSubscriptions(channels) {
    var l = subscriptions();
    var known = {};
    l.forEach((c) => (known[c.id] = 1));
    var added = channels.filter((c) => !known[c.id] && (known[c.id] = 1)).map(slim);
    if (added.length) {
      Store.set('subs', l.concat(added));
      changed('subs');
    }
    return added.length;
  }

  /** Adds videos from the account's YouTube history after the TV's own, without progress; returns how many were new. */
  function importHistory(videos) {
    var l = history();
    var known = {};
    l.forEach((h) => (known[h.video.id] = 1));
    var at = l.reduce((min, h) => Math.min(min, h.at || min), Date.now());
    var added = videos
      .filter((v) => !known[v.id] && (known[v.id] = 1))
      .map((v) => ({ video: slim(Object.assign({ type: 'video' }, v)), position: 0, duration: Format.parseTime(v.duration) || 0, at: --at }));
    if (added.length) {
      Store.set('history', l.concat(added).slice(0, LIMITS.history));
      changed('history');
    }
    return added.length;
  }

  // Search history --------------------------------------------------------------------------------------------------

  function searches() {
    return listOf('searches');
  }

  function addSearch(q) {
    q = q.trim();
    if (!q) return;
    var l = searches().filter((s) => s.toLowerCase() !== q.toLowerCase());
    l.unshift(q);
    Store.set('searches', l.slice(0, LIMITS.searches));
  }

  function clear(key) {
    Store.set(key, []);
    changed(key);
  }

  return {
    onChange: onChange,
    slim: slim,
    listOf: listOf,
    has: has,
    toggle: toggle,
    remove: remove,
    history: history,
    progress: progress,
    saveProgress: saveProgress,
    continueWatching: continueWatching,
    subscriptions: subscriptions,
    isSubscribed: isSubscribed,
    toggleSubscription: toggleSubscription,
    importSubscriptions: importSubscriptions,
    importHistory: importHistory,
    searches: searches,
    addSearch: addSearch,
    clear: clear,
  };
})();
