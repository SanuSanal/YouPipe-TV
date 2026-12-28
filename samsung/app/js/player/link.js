// YouPipe on a phone plays videos here and is the remote (docs/link.md). The TV itself runs the message server
// (port 8001): this app and the phone join one channel on it. Anyone on the Wi-Fi can join too, so a command can only
// play, control the player and press the remote's buttons, and nothing about the account is ever sent.
var Link = (function () {
  var VERSION = 1;
  var URL = 'ws://127.0.0.1:8001/api/v2/channels/com.youpipe.tv.link?name=' + btoa('YouPipe TV');
  var RETRY_AFTER = 5000;
  /** The phone says hello every 5 s; without a word for this long it's gone. */
  var NEAR = 15000;
  var KEYS = { left: 'LEFT', right: 'RIGHT', up: 'UP', down: 'DOWN', ok: 'ENTER', back: 'BACK' };

  var socket = null;
  var heardAt = 0;
  /** The phone's id for its last play command, sent back so it can tell older status messages apart. */
  var token = null;

  function text(v) {
    return typeof v === 'string' ? v.slice(0, 300) : '';
  }

  /** A message from the network as a safe command, or null. */
  function parse(d) {
    if (!d || typeof d !== 'object') return null;
    var number = (v) => typeof v === 'number' && isFinite(v) && v >= 0;
    switch (d.cmd) {
      case 'hello':
      case 'resume':
      case 'pause':
      case 'stop':
      case 'home':
        return { cmd: d.cmd };
      case 'play':
        if (!/^[\w-]{11}$/.test(d.id)) return null;
        return { cmd: 'play', id: d.id, start: number(d.start) ? d.start : 0, token: text(d.token), title: text(d.title), channel: text(d.channel) };
      case 'seek':
        return number(d.t) ? { cmd: 'seek', t: d.t } : null;
      case 'volume':
        return number(d.volume) && d.volume <= 1 ? { cmd: 'volume', volume: d.volume } : null;
      case 'key':
        return Object.prototype.hasOwnProperty.call(KEYS, d.key) ? { cmd: 'key', key: KEYS[d.key] } : null;
    }
    return null;
  }

  /** What the phone shows: the player's [state] (Watch.state) and its video element. */
  function status(state, video) {
    var s = { v: VERSION, token: token, state: 'idle' };
    if (!state) return s;
    s.id = state.item.id;
    s.title = state.item.title || '';
    s.channel = state.item.channel || '';
    if (state.failed) s.state = 'error';
    else if (state.handedOver && video.ended) s.state = 'ended';
    else if (!state.loaded) s.state = 'loading';
    else if (video.paused) s.state = 'paused';
    else s.state = video.readyState < 3 ? 'loading' : 'playing';
    if (state.loaded) {
      s.t = video.currentTime;
      if (isFinite(video.duration)) s.d = video.duration;
    } else if (state.start) s.t = state.start;
    return s;
  }

  function run(c) {
    var v = Player.video;
    if (c.cmd === 'play') {
      token = c.token;
      for (var i = 0; i < 5 && Overlay.isOpen(); i++) Overlay.close();
      var item = { type: 'video', id: c.id, title: c.title, channel: c.channel, thumb: 'https://i.ytimg.com/vi/' + c.id + '/hqdefault.jpg' };
      Watch.open(item, { start: c.start });
    } else if (c.cmd === 'key') App.key(Platform.KEY[c.key]);
    else if (c.cmd === 'home') Sidenav.go('home');
    else if (c.cmd === 'volume') Platform.setVolume(c.volume);
    else if (!Watch.state) return;
    else if (c.cmd === 'resume') v.play().catch(() => {});
    else if (c.cmd === 'pause') v.pause();
    else if (c.cmd === 'seek') v.currentTime = c.t;
    else if (c.cmd === 'stop') Watch.close();
  }

  function send() {
    if (!socket || socket.readyState !== 1 || !near()) return;
    var s = status(Watch.state, Player.video);
    var volume = Platform.volume();
    if (volume != null) s.volume = volume;
    socket.send(JSON.stringify({ method: 'ms.channel.emit', params: { event: 'status', to: 'broadcast', data: s } }));
  }

  function onMessage(e) {
    var m;
    try {
      m = JSON.parse(e.data);
    } catch (x) {
      return;
    }
    if (m.event !== 'cmd') return;
    var c = parse(m.data);
    if (!c) return;
    if (!near()) Log.add('link: a phone is here');
    heardAt = Date.now();
    try {
      run(c);
    } catch (x) {
      Log.add('link: ' + c.cmd + ' failed: ' + x.message);
    }
    send();
  }

  function connect() {
    var w = (socket = new WebSocket(URL));
    w.onmessage = onMessage;
    w.onclose = () => {
      if (socket === w) setTimeout(connect, RETRY_AFTER);
    };
  }

  /** Whether a phone is connected and was heard from lately. */
  function near() {
    return Date.now() - heardAt < NEAR;
  }

  function start() {
    if (!Platform.isTizen) return;
    connect();
    setInterval(send, 1000);
  }

  return {
    start: start,
    parse: parse,
    status: status,
    near: near,
    get heardAt() {
      return heardAt;
    },
  };
})();
