// The left menu, like YouTube on TV: a rail of icons that opens with labels while it has focus. The account sits at
// its top, level with the top bar, and stays there while the page scrolls.
var Sidenav = (function () {
  var ITEMS = [
    ['account', 'Account', 'account'],
    ['search', 'Search', 'search'],
    ['home', 'Home', 'home'],
    ['subscriptions', 'Subscriptions', 'subscriptions'],
    ['library', 'Library', 'library'],
    ['settings', 'Settings', 'settings'],
  ];
  var el = null;
  var buttons = {};
  var roots = {};
  var factories = {};

  function build(container) {
    el = container;
    var h = Dom.h;
    var list = h('div.nav-items.vlist', { 'data-group': 'nav' });
    ITEMS.forEach((it) => {
      var b = h('div.nav-item.focusable', { data: { nav: it[0] } }, [Dom.icon(it[2]), h('span.nav-label', { text: it[1] })]);
      b._activate = () => go(it[0]);
      b.addEventListener('click', () => go(it[0]));
      buttons[it[0]] = b;
      list.appendChild(b);
    });
    // The account sits apart at the top and Settings at the bottom, like YouTube's.
    buttons.account.classList.add('nav-account');
    list.lastChild.classList.add('nav-bottom');
    Dom.append(el, [h('div.nav-panel'), list]);
    showAccount();
    Account.onChange(showAccount);
    // Only the menu, its shade and the top bar change when it opens, not the whole app, so the TV restyles little.
    var shade = document.getElementById('nav-shade');
    var topbar = document.getElementById('topbar');
    Focus.onChange((now) => {
      var open = !!now && el.contains(now);
      if (open === el.classList.contains('open')) return;
      el.classList.toggle('open', open);
      shade.classList.toggle('open', open);
      topbar.classList.toggle('nav-open', open);
    });
  }

  /** The account's photo and name once signed in; the person icon before. */
  function showAccount() {
    var photo = Account.signedIn() && Account.photo();
    var b = buttons.account;
    b.replaceChild(photo ? Dom.img(photo, 'nav-avatar') : Dom.icon('account'), b.firstChild);
    b.lastChild.textContent = (Account.signedIn() && Account.name()) || 'Account';
  }

  /** Registers the factory for a section's root screen. */
  function register(key, factory) {
    factories[key] = factory;
  }

  /** Opens a section. Home and Subscriptions keep their screen between visits. */
  function go(key, opts) {
    var s = roots[key];
    if (!s || (opts && opts.fresh)) {
      if (s && s.destroy) s.destroy();
      if (s && s.el.parentNode) s.el.parentNode.removeChild(s.el);
      s = factories[key]();
      s.nav = key;
      if (s.keep) roots[key] = s;
    }
    Router.root(s);
    Topbar.update();
  }

  /** Forgets a kept section, so the next visit builds it again. */
  function reset(key) {
    var s = roots[key];
    if (!s || Router.top() === s) return;
    if (s.destroy) s.destroy();
    if (s.el.parentNode) s.el.parentNode.removeChild(s.el);
    delete roots[key];
  }

  function setActive(key) {
    Object.keys(buttons).forEach((k) => buttons[k].classList.toggle('active', k === key));
    if (buttons[key]) buttons[key].parentNode._last = buttons[key];
  }

  /** Focuses the menu on the active section. */
  function enter() {
    // Right returns to where focus was (Router.focusScreen goes to lastFocus).
    var top = Router.top();
    if (top && Focus.current && top.el.contains(Focus.current)) top.lastFocus = Focus.current;
    var active = el.querySelector('.nav-item.active') || el.querySelector('.nav-item');
    Focus.set(active);
  }

  function contains(node) {
    return !!el && !!node && el.contains(node);
  }

  return { build: build, register: register, go: go, reset: reset, setActive: setActive, enter: enter, contains: contains };
})();
