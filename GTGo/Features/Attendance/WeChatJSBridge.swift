import Foundation
import UIKit

/// 微信定位桥 + 页面底部导航上移注入。
/// 只为可见人资 WebView 服务：模拟 WeixinJSBridge 定位（固定坐标兜底），
/// 并把页面内 fixed 底部导航上移，避免被 App 底部选项卡遮挡。
enum WeChatJSBridge {
    static let handlerName = "gtLocation"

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

    /// 页面内底部导航上移：把贴底的 fixed 元素抬高 OFFSET 像素，
    /// 并给 body 增加底部留白，保证 App 浮动选项卡不遮挡可点击区域。
    static let bottomFixJS = """
    (function () {
      try {
        if (window.__gtgoBottomFix) { return; }
        window.__gtgoBottomFix = true;
        var OFFSET = 86;
        var fix = function () {
          try {
            var els = document.querySelectorAll('div,nav,footer,ul,section');
            for (var i = 0; i < els.length; i++) {
              var el = els[i];
              if (el.getAttribute('data-gtgo-lifted') === '1') { continue; }
              var cs = getComputedStyle(el);
              if (cs.position !== 'fixed') { continue; }
              var b = parseFloat(cs.bottom) || 0;
              if (b >= 0 && b < 8 && el.getBoundingClientRect().height < 140) {
                el.style.bottom = (b + OFFSET) + 'px';
                el.setAttribute('data-gtgo-lifted', '1');
              }
            }
            if (document.body && document.body.getAttribute('data-gtgo-pad') !== '1') {
              var pb = parseFloat(getComputedStyle(document.body).paddingBottom) || 0;
              document.body.style.paddingBottom = (pb + OFFSET) + 'px';
              document.body.setAttribute('data-gtgo-pad', '1');
            }
          } catch (e) {}
        };
        setTimeout(fix, 400);
        setInterval(fix, 1500);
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
