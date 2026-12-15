import Foundation

/// 微信 JSSDK 原生桥（WeixinJSBridge）的模拟注入。
///
/// HCM 打卡页（/hcmservice#/time_punch）在微信分支下的定位链路是：
/// wx.config → wx.ready → wx.getLocation({type:"wgs84"}) → 经 WeixinJSBridge
/// invoke('geoLocation') 取坐标。WKWebView 里没有这个桥，wx.ready 永不触发，
/// 页面卡在「位置定位中」。
///
/// 这里在文档开始前注入桥，并把定位做成**双通道 + 固定坐标兜底**：
/// 1. geoLocation 先请求原生 CoreLocation；
/// 2. 原生 2.5 秒未回（或失败/页面未走到桥）时返回固定的 WGS-84 坐标，
///    保证打卡页永远能拿到位置、不再卡死；
/// 3. navigator.geolocation 同样被包装：真实定位失败/超时也回固定坐标，
///    覆盖浏览器 UA 模式下页面的普通定位分支。
enum WeChatJSBridge {
    static let handlerName = "gtLocation"

    /// 固定兜底坐标（广州南站，WGS-84）。
    static let fallbackLatitude = 23.1291
    static let fallbackLongitude = 113.2644

    static let shimJS = """
    (function () {
      if (window.WeixinJSBridge && window.WeixinJSBridge.__gtgo) { return; }
      var FIXED = { latitude: \(fallbackLatitude), longitude: \(fallbackLongitude), accuracy: 60, speed: 0 };
      window.__gtgoSetFixedLocation = function (lat, lng, acc) {
        FIXED = { latitude: +lat, longitude: +lng, accuracy: +acc || 60, speed: 0 };
      };
      var pending = {};
      var seq = 0;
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
        // 固定坐标兜底：原生不可用/超时也保证出位置。
        setTimeout(function () { if (!settled) { deliver(id, null); } }, 2500);
      }
      function err(api, ok) { return api + ':' + (ok ? 'ok' : 'fail'); }
      var Bridge = {
        __gtgo: true,
        _handlers: {},
        invoke: function (api, params, callback) {
          var cb = (typeof callback === 'function') ? callback : null;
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
              requestLocation(type, function (loc) {
                if (!loc) { loc = FIXED; }
                respond({
                  err_msg: 'geoLocation:ok',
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

      // navigator.geolocation 包装：浏览器 UA 模式下页面走这条分支，
      // 真实定位失败/超时同样回固定坐标，保证「位置定位中」不再出现。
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
