import Foundation
import UIKit

/// 微信定位桥 + 页面底部导航上移注入。
/// 只为可见人资 WebView 服务：模拟 WeixinJSBridge 定位（固定坐标兜底），
/// 并把页面内 fixed 底部导航上移，避免被 App 底部选项卡遮挡。
enum WeChatJSBridge {
    static let handlerName = "gtLocation"
    static let pullHandlerName = "gtPull"

    static var fixedCoordinate: Coordinate {
        if let data = UserDefaults.standard.data(forKey: "fakeLocation.lastCoordinate"),
           let gcj = try? JSONDecoder().decode(Coordinate.self, from: data),
           gcj.isValid {
            return CoordinateTransform.gcj02ToWgs84(gcj)
        }
        return CoordinateTransform.gcj02ToWgs84(.guangzhouRailway)
    }

    static var shimJS: String {
        let fixed = fixedCoordinate
        return shimTemplate
            .replacingOccurrences(of: "$FIXED_LAT", with: String(format: "%.6f", fixed.latitude))
            .replacingOccurrences(of: "$FIXED_LNG", with: String(format: "%.6f", fixed.longitude))
    }

    /// 页面内底部导航上移 + 内容底部留白：
    /// 抬高像素取 App 标签栏的真实遮挡高度（`window.__gtgoTabInset`，
    /// 由原生在人资页 didFinish 时测量注入），只让页面底部导航刚好越过标签栏；
    /// 原生测量缺失时回退 86。内容留白只按「页面自身底部导航高度 + 间隙」计算，
    /// 不再叠加标签栏高度——让内容可以一直滚到屏幕底，透过底部标签栏的
    /// 液态玻璃看到页面；留白只加在实际可滚动的容器上，避免 html/body
    /// 双写与 SPA 内层滚动区叠加出过大空白。
    static let bottomFixJS = """
    (function () {
      try {
        if (window.__gtgoBottomFix) { return; }
        window.__gtgoBottomFix = true;
        var GAP = 6;
        var navH = 0;
        var tabInset = function () {
          var v = Number(window.__gtgoTabInset) || 0;
          return v > 0 ? v : 86;
        };
        var lift = function (offset) {
          var els = document.querySelectorAll('div,nav,footer,ul,section');
          navH = 0;
          for (var i = 0; i < els.length; i++) {
            var el = els[i];
            var cs = getComputedStyle(el);
            if (cs.position !== 'fixed') { continue; }
            var b = parseFloat(cs.bottom) || 0;
            if (b >= 0 && b < 8 && el.getBoundingClientRect().height < 140) {
              if (el.getAttribute('data-gtgo-lifted') !== '1') {
                el.setAttribute('data-gtgo-basebottom', String(b));
                el.setAttribute('data-gtgo-lifted', '1');
              }
              var base = parseFloat(el.getAttribute('data-gtgo-basebottom')) || 0;
              el.style.bottom = (base + offset) + 'px';
              navH = Math.max(navH, el.getBoundingClientRect().height);
            }
          }
        };
        var padNode = function (node, target) {
          if (!node || !node.style) { return; }
          var prev = parseFloat(node.getAttribute('data-gtgo-pad')) || 0;
          if (Math.abs(prev - target) < 1) { return; }
          if (prev === 0) {
            node.setAttribute('data-gtgo-pad0',
              String(parseFloat(getComputedStyle(node).paddingBottom) || 0));
          }
          var base = parseFloat(node.getAttribute('data-gtgo-pad0')) || 0;
          node.style.paddingBottom = Math.max(base, target) + 'px';
          node.setAttribute('data-gtgo-pad', String(target));
        };
        var pad = function () {
          var target = navH + GAP;
          var se = document.scrollingElement || document.body;
          if (se && se.scrollHeight > window.innerHeight + 80) {
            padNode(se, target);
          }
          var candidates = document.querySelectorAll('div,main,section,article');
          for (var i = 0; i < candidates.length && i < 600; i++) {
            var el = candidates[i];
            if (el === se) { continue; }
            var cs = getComputedStyle(el);
            if (cs.position === 'fixed' || cs.position === 'sticky') { continue; }
            if (cs.overflowY !== 'auto' && cs.overflowY !== 'scroll') { continue; }
            if (el.scrollHeight <= el.clientHeight + 80) { continue; }
            if (el.clientHeight < 200) { continue; }
            padNode(el, target);
          }
        };
        var run = function () { try { lift(tabInset()); pad(); } catch (e) {} };
        setTimeout(run, 400);
        setInterval(run, 1500);
      } catch (e) {}
    })();
    """

    /// 顶部下拉手势检测：仅在整条触摸链都处于顶端时上报。
    /// touchmove 上报 {pull: 距离}（跟随手指，往回走会归零），
    /// touchend 上报 {pullEnd: 松手时距离}；是否刷新/唤起由原生按阈值判定。
    static let pullDetectJS = """
    (function () {
      try {
        if (window.__gtgoPullDetect) { return; }
        window.__gtgoPullDetect = true;
        var send = function (msg) {
          try { window.webkit.messageHandlers.gtPull.postMessage(msg); } catch (e) {}
        };
        var doc = document.scrollingElement || document.body;
        var chainAtTop = function (node) {
          for (var i = 0; node && i < 12; i++) {
            if (node.nodeType === 1) {
              var cs = getComputedStyle(node);
              if (cs.overflowY === 'auto' || cs.overflowY === 'scroll') {
                if (node.scrollTop > 2) { return false; }
              }
            }
            node = node.parentNode;
          }
          return !doc || doc.scrollTop <= 0;
        };
        var start = null;
        var lastSent = 0;
        document.addEventListener('touchstart', function (e) {
          if (e.touches && e.touches.length > 1) { start = null; return; }
          var t = e.touches && e.touches[0];
          if (!t) { start = null; return; }
          start = { x: t.clientX, y: t.clientY, ok: chainAtTop(e.target), active: false };
        }, true);
        document.addEventListener('touchmove', function (e) {
          if (!start) { return; }
          var t = e.touches && e.touches[0];
          if (!t) { return; }
          var dy = t.clientY - start.y;
          var dx = Math.abs(t.clientX - start.x);
          if (dy > 6 && dx < dy && start.ok) {
            start.active = true;
            var now = Date.now();
            if (now - lastSent > 16) { lastSent = now; send({ pull: Math.round(dy) }); }
          } else if (start.active && dy <= 6) {
            start.active = false;
            send({ pull: 0 });
          }
        }, true);
        var end = function (e) {
          if (!start) { return; }
          var t = e.changedTouches && e.changedTouches[0];
          var dy = start.active && t ? Math.max(0, t.clientY - start.y) : 0;
          if (start.active) { send({ pullEnd: Math.round(dy) }); }
          start = null;
        };
        document.addEventListener('touchend', end, true);
        document.addEventListener('touchcancel', end, true);
      } catch (e) {}
    })();
    """

    /// 水印清除：隐藏页面上的平铺水印层（常见的 data:image 平铺背景、
    /// canvas 覆盖层、watermark/shuiyin 命名元素），并持续巡检防止页面重建。
    /// 判据收紧为「fixed/absolute + pointer-events:none + 大面积」，避免误伤。
    static let watermarkRemovalJS = """
    (function () {
      try {
        if (window.__gtgoNoWatermark) { return; }
        window.__gtgoNoWatermark = true;
        var style = document.createElement('style');
        style.textContent = '[data-gtgo-wm="1"]{display:none!important}' +
          '.watermark,[class*="watermark"],[id*="watermark"],' +
          '[class*="shuiyin"],[id*="shuiyin"]{display:none!important}';
        (document.head || document.documentElement).appendChild(style);
        var looksLikeWatermark = function (el) {
          var cs;
          try { cs = getComputedStyle(el); } catch (e) { return false; }
          if (!cs || cs.display === 'none' || cs.visibility === 'hidden') { return false; }
          if (cs.pointerEvents !== 'none') { return false; }
          if (cs.position !== 'fixed' && cs.position !== 'absolute') { return false; }
          var r = el.getBoundingClientRect();
          if (r.width < 120 || r.height < 120) { return false; }
          var bg = cs.backgroundImage || '';
          if (bg.indexOf('data:image') !== -1) { return true; }
          if (el.tagName === 'CANVAS') { return true; }
          return false;
        };
        var cleaning = false;
        var clean = function () {
          if (cleaning) { return; }
          cleaning = true;
          try {
            var els = document.querySelectorAll('body *');
            for (var i = 0; i < els.length; i++) {
              var el = els[i];
              if (el.getAttribute('data-gtgo-wm') === '1') { continue; }
              if (looksLikeWatermark(el)) {
                el.style.display = 'none';
                el.setAttribute('data-gtgo-wm', '1');
              }
            }
          } catch (e) {}
          cleaning = false;
        };
        setTimeout(clean, 600);
        setInterval(clean, 2000);
        if (window.MutationObserver) {
          var pending = null;
          var mo = new MutationObserver(function () {
            if (pending) { return; }
            pending = setTimeout(function () { pending = null; clean(); }, 300);
          });
          mo.observe(document.documentElement, { childList: true, subtree: true });
        }
      } catch (e) {}
    })();
    """

    private static let shimTemplate = """
    (function () {
      if (window.WeixinJSBridge && window.WeixinJSBridge.__gtgo) { return; }
      var FIXED = { latitude: $FIXED_LAT, longitude: $FIXED_LNG, accuracy: 60, speed: 0 };
      window.__gtgoSetFixedLocation = function (lat, lng, acc) {
        FIXED = { latitude: +lat, longitude: +lng, accuracy: +acc || 60, speed: 0 };
      };
      var pending = {};
      var seq = 0;
      window.__gtgoLogs = window.__gtgoLogs || [];
      function log(message) {
        try {
          window.__gtgoLogs.push(message);
          if (window.__gtgoLogs.length > 40) { window.__gtgoLogs.shift(); }
        } catch (e) {}
      }
      function deliver(id, data) {
        var cb = pending[id];
        if (!cb) { return; }
        delete pending[id];
        cb(data);
      }
      window.__gtgoGeo = { deliver: deliver };
      function requestLocation(type, cb) {
        var id = ++seq;
        var settled = false;
        var done = function (loc) { if (settled) { return; } settled = true; cb(loc); };
        pending[id] = done;
        try {
          window.webkit.messageHandlers.gtLocation.postMessage({ id: id, type: type || 'wgs84' });
        } catch (e) {}
        setTimeout(function () { if (!settled) { deliver(id, null); } }, 2500);
      }
      function err(api, ok) { return api + ':' + (ok ? 'ok' : 'fail'); }
      var Bridge = {
        __gtgo: true,
        _handlers: {},
        invoke: function (api, params, callback) {
          log('invoke:' + api);
          var cb = (typeof callback === 'function') ? callback : null;
          if (!cb && typeof callback === 'string') {
            cb = function (obj) {
              try {
                var fn = window[callback];
                if (typeof fn === 'function') { fn(obj); }
              } catch (e) {}
            };
          }
          var respond = function (obj) {
            if (!cb) { return; }
            setTimeout(function () { cb(obj); }, 0);
          };
          var type = 'wgs84';
          try { if (params) { type = (JSON.parse(params).type) || type; } } catch (e) {}
          switch (api) {
            case 'config':
            case 'preVerifyJSAPI':
              respond({ err_msg: err(api, true) });
              break;
            case 'checkJsApi':
              respond({ err_msg: err(api, true), checkResult: '{"getLocation":true,"getNetworkType":true}' });
              break;
            case 'geoLocation':
            case 'getLocation':
              requestLocation(type, function (loc) {
                if (!loc) { loc = FIXED; }
                respond({
                  err_msg: api + ':ok',
                  latitude: loc.latitude,
                  longitude: loc.longitude,
                  speed: loc.speed || 0,
                  accuracy: loc.accuracy || 60
                });
              });
              break;
            case 'getNetworkType':
              respond({ err_msg: err(api, true), networkType: 'wifi', subtype: '' });
              break;
            case 'getSystemInfo':
              respond({ err_msg: err(api, true), model: 'iPhone', system: 'iOS', platform: 'ios' });
              break;
            case 'chooseImage':
            case 'uploadImage':
            case 'getBrandWCPayRequest':
              respond({ err_msg: err(api, false) });
              break;
            default:
              respond({ err_msg: err(api, true) });
          }
        },
        call: function (api, params, callback) {
          if (api === 'getLocation' || api === 'geoLocation') {
            Bridge.invoke(api, params, callback);
            return;
          }
          var cb = (typeof callback === 'function') ? callback : null;
          if (cb) { setTimeout(function () { cb({ err_msg: api + ':ok' }); }, 0); }
        },
        on: function (event, handler) {
          (Bridge._handlers[event] = Bridge._handlers[event] || []).push(handler);
        },
        emit: function (event, data) {
          (Bridge._handlers[event] || []).forEach(function (h) {
            try { h(data); } catch (e) {}
          });
        }
      };
      window.WeixinJSBridge = Bridge;
      window.__wxjs_is_wkwebview = true;
      try {
        window.addEventListener('error', function (e) {
          try { log('err:' + String((e && e.message) || '').slice(0, 90)); } catch (_) {}
        });
      } catch (e) {}

      // navigator.geolocation 包装：真实定位失败/超时回固定坐标。
      try {
        var geo = navigator.geolocation;
        var pos = function (fixed) {
          return {
            coords: {
              latitude: fixed.latitude,
              longitude: fixed.longitude,
              accuracy: fixed.accuracy,
              altitude: null,
              altitudeAccuracy: null,
              heading: null,
              speed: null
            },
            timestamp: Date.now()
          };
        };
        var originalGet = geo.getCurrentPosition.bind(geo);
        geo.getCurrentPosition = function (success, failure, options) {
          log('nav:getCurrentPosition');
          var settled = false;
          var timer = setTimeout(function () {
            if (settled) { return; }
            settled = true;
            if (success) { success(pos(FIXED)); }
          }, 2500);
          try {
            originalGet(function (p) {
              if (settled) { return; }
              settled = true;
              clearTimeout(timer);
              if (success) { success(p); }
            }, function (e) {
              if (settled) { return; }
              settled = true;
              clearTimeout(timer);
              if (success) { success(pos(FIXED)); }
              else if (failure) { failure(e); }
            }, options);
          } catch (e) {
            if (!settled) {
              settled = true;
              clearTimeout(timer);
              if (success) { success(pos(FIXED)); }
            }
          }
        };
        geo.watchPosition = function (success, failure, options) {
          log('nav:watchPosition');
          var fire = function (p) {
            try { if (success) { success(p || pos(FIXED)); } } catch (e) {}
          };
          fire();
          try {
            originalGet(function (p) { fire(p); }, function () {}, options);
          } catch (e) {}
          var id = setInterval(function () { fire(); }, 3000);
          return id;
        };
        geo.clearWatch = function (id) { clearInterval(id); };
      } catch (e) {}

      try {
        var evt = document.createEvent('Event');
        evt.initEvent('WeixinJSBridgeReady', true, true);
        document.dispatchEvent(evt);
        window.dispatchEvent(evt);
      } catch (e) {}
      try {
        if (typeof window.onWeixinJSBridgeReady === 'function') { window.onWeixinJSBridgeReady(); }
      } catch (e) {}
    })();
    """
}
