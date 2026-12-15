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

    /// 固定兜底坐标：与「位置」页当前选中的模拟坐标联动（GCJ-02 → WGS-84），
    /// 未选过时用默认的中国铁路广州局集团有限公司。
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
          // 同源 iframe 共享 localStorage：主 frame 探针可读全量日志。
          var key = '__gtgoLogsShared';
          var all = JSON.parse(localStorage.getItem(key) || '[]');
          all.push((location.pathname.indexOf('iframe') >= 0 ? '[if]' : '') + message);
          if (all.length > 60) { all = all.slice(-60); }
          localStorage.setItem(key, JSON.stringify(all));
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
        // 固定坐标兜底：原生不可用/超时也保证出位置。
        setTimeout(function () { if (!settled) { deliver(id, null); } }, 2500);
      }
      function err(api, ok) { return api + ':' + (ok ? 'ok' : 'fail'); }
      var Bridge = {
        __gtgo: true,
        _handlers: {},
        invoke: function (api, params, callback) {
          log('invoke:' + api);
          var cb = (typeof callback === 'function') ? callback : null;
          // 部分 SDK 版本以「回调函数名字符串」形式传第三参。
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
        // watchPosition：立即回固定坐标并每 3 秒刷新，杜绝页面无限等待。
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
