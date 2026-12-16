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

    /// 打卡接口诊断：捕获页面自身 XHR/fetch 的失败请求（状态码 + 方法 + URL），
    /// 写入 localStorage['__gtgoXhrFails']，由原生每 2.5s 拉取显示。
    /// 同时嗅探页面从 get_auth 响应里解出的会话密钥 dk（服务端只认最近一次
    /// get_auth 签发的密钥，页面实例自己就是最新调用方），写入共享
    /// localStorage['__gtgoPageDk']，原生通道取用同一把密钥即可与页面共存。
    static let xhrCaptureJS = """
    (function () {
      try {
        if (window.__gtgoXhrCapture) { return; }
        window.__gtgoXhrCapture = true;
        try { localStorage.removeItem('__gtgoXhrFails'); } catch (e) {}
        var saveDk = function (obj) {
          try {
            if (!obj || typeof obj !== 'object') { return; }
            var dk = obj.dk || obj.dynamicKey || obj.dkey;
            if (typeof dk === 'string' && dk.length >= 16 && dk.length <= 128) {
              localStorage.setItem('__gtgoPageDk', dk);
            }
          } catch (e) {}
        };
        var sniffDk = function (text) {
          try {
            if (!text || text.length < 8 || text.length > 200000) { return; }
            var j = JSON.parse(text);
            if (!j || typeof j !== 'object') { return; }
            if (typeof j.hcm_param !== 'string') { saveDk(j); return; }
            var st = String(j.hcm_transfer_strategy || '').toLowerCase();
            var b64 = null;
            if (st === 'base64' || st === '') { b64 = j.hcm_param.slice(3); }
            else if (st === 'hb5') { b64 = j.hcm_param.slice(3).replace(/a/g, '5').replace(/!/g, 'a'); }
            if (!b64) { return; }
            saveDk(JSON.parse(atob(b64)));
          } catch (e) {}
        };
        var push = function (entry) {
          try {
            var key = '__gtgoXhrFails';
            var arr = JSON.parse(localStorage.getItem(key) || '[]');
            arr.push(entry);
            if (arr.length > 12) { arr = arr.slice(-12); }
            localStorage.setItem(key, JSON.stringify(arr));
          } catch (e) {}
        };
        var OrigXHR = window.XMLHttpRequest;
        var origOpen = OrigXHR.prototype.open;
        var origSend = OrigXHR.prototype.send;
        OrigXHR.prototype.open = function (method, url) {
          try { this.__gtgoMeta = { method: method, url: String(url || '') }; } catch (e) {}
          return origOpen.apply(this, arguments);
        };
        OrigXHR.prototype.send = function (body) {
          var xhr = this;
          try {
            var payload = body == null ? '' : String(body);
            xhr.__gtgoBody = payload.slice(0, 100);
          } catch (e) {}
          try {
            xhr.addEventListener('loadend', function () {
              try {
                var meta = xhr.__gtgoMeta || {};
                var url = meta.url || '';
                var status = xhr.status;
                if (status >= 200 && status < 300) { sniffDk(xhr.responseText || ''); }
                var geoish = /geo|location|sign[._-]?in|time\\.sign/i.test(url);
                if (status >= 400 || (status !== 200 && geoish)) {
                  push(status + ' ' + (meta.method || '?') + ' ' + url.slice(0, 220));
                }
              } catch (e) {}
            });
          } catch (e) {}
          return origSend.apply(this, arguments);
        };
        if (window.fetch) {
          var origFetch = window.fetch;
          window.fetch = function (input, init) {
            var url = typeof input === 'string' ? input : (input && input.url) || '';
            var method = (init && init.method) || (input && input.method) || 'GET';
            return origFetch.apply(this, arguments).then(function (res) {
              try {
                if (res.status >= 400) {
                  push(res.status + ' ' + method + ' ' + String(url).split('?')[0].slice(0, 150));
                } else if (res.status >= 200 && res.status < 300) {
                  res.clone().text().then(sniffDk);
                }
              } catch (e) {}
              return res;
            });
          };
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
      try {
        localStorage.removeItem('__gtgoXhrFails');
        localStorage.removeItem('__gtgoLogsShared');
      } catch (e) {}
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
      try {
        window.addEventListener('error', function (e) {
          try { log('err:' + String((e && e.message) || '').slice(0, 90)); } catch (_) {}
        });
        window.addEventListener('unhandledrejection', function (e) {
          try {
            var r = e && e.reason;
            log('rej:' + String((r && (r.message || r.msg)) || r || '').slice(0, 90));
          } catch (_) {}
        });
      } catch (e) {}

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

      // 页面接口代理：/hcm/api/ 请求经原生隐藏引擎（同步 XHR + JSL 签名）发出，
      // 规避 WebView 内页面直连时的 404/405/501 网关拒绝。
      try {
        var pendingApi = {};
        var seqApi = 0;
        window.__gtgoApi = {
          deliver: function (id, payload) {
            var xhr = pendingApi[id];
            if (!xhr) { return; }
            delete pendingApi[id];
            try { xhr._finish(payload); } catch (e) {}
          }
        };
        var NativeXHR = window.XMLHttpRequest;
        function ProxyXHR() {
          this.readyState = 0;
          this.status = 0;
          this.statusText = '';
          this.responseText = '';
          this.response = '';
          this.responseType = '';
          this.withCredentials = false;
          this.timeout = 0;
          this.upload = { addEventListener: function () {}, removeEventListener: function () {} };
          this.onreadystatechange = null;
          this.onload = null;
          this.onloadend = null;
          this.onerror = null;
          this.ontimeout = null;
          this._headers = {};
          this._listeners = {};
        }
        ProxyXHR.prototype.addEventListener = function (name, fn) {
          (this._listeners[name] = this._listeners[name] || []).push(fn);
        };
        ProxyXHR.prototype.removeEventListener = function (name, fn) {
          var arr = this._listeners[name] || [];
          var i = arr.indexOf(fn);
          if (i >= 0) { arr.splice(i, 1); }
        };
        ProxyXHR.prototype._emit = function (name) {
          try {
            var ev = document.createEvent('Event');
            ev.initEvent(name, false, false);
            var self = this;
            var direct = self['on' + name];
            if (typeof direct === 'function') { direct.call(self, ev); }
            (self._listeners[name] || []).slice().forEach(function (fn) { try { fn.call(self, ev); } catch (e) {} });
          } catch (e) {}
        };
        ProxyXHR.prototype.open = function (method, url) {
          this._method = method;
          this._url = String(url || '');
          this.readyState = 1;
          this._emit('readystatechange');
        };
        ProxyXHR.prototype.setRequestHeader = function (name, value) {
          this._headers[String(name)] = String(value);
        };
        ProxyXHR.prototype.getAllResponseHeaders = function () { return ''; };
        ProxyXHR.prototype.getResponseHeader = function () { return null; };
        ProxyXHR.prototype.abort = function () {};
        ProxyXHR.prototype._sendNative = function () {
          var self = this;
          var real = new NativeXHR();
          real.onreadystatechange = function () {
            self.status = real.status;
            self.readyState = real.readyState;
            self.responseText = real.responseText;
            self.response = real.response;
            self._emit('readystatechange');
            if (real.readyState === 4) { self._emit('load'); self._emit('loadend'); }
          };
          real.open(this._method, this._url, true);
          Object.keys(this._headers).forEach(function (k) { try { real.setRequestHeader(k, self._headers[k]); } catch (e) {} });
          real.send(this._body == null ? null : this._body);
        };
        ProxyXHR.prototype.send = function (body) {
          var self = this;
          this._body = body == null ? null : String(body);
          if (!/\\/hcm\\/api\\//.test(this._url) || !window.__gtgoProxyOn) {
            this._sendNative();
            return;
          }
          var id = ++seqApi;
          pendingApi[id] = this;
          var path = __gtgoCleanApiPath(this._url);
          try {
            window.webkit.messageHandlers.gtAPI.postMessage({
              id: id,
              path: path,
              method: this._method || 'GET',
              body: this._body
            });
          } catch (e) {
            setTimeout(function () { window.__gtgoApi.deliver(id, { status: 0, body: '' }); }, 30);
          }
          setTimeout(function () {
            if (pendingApi[id]) {
              delete pendingApi[id];
              window.__gtgoApi.deliver.__fallback = true;
              self._fallbackUsed = true;
              self._sendNative();
            }
          }, 30000);
        };
        ProxyXHR.prototype._finish = function (payload) {
          try {
            if (payload && payload.status >= 400) {
              var key = '__gtgoXhrFails';
              var arr = JSON.parse(localStorage.getItem(key) || '[]');
              arr.push('PX ' + payload.status + ' ' + String(this._url || '').slice(0, 220));
              if (arr.length > 12) { arr = arr.slice(-12); }
              localStorage.setItem(key, JSON.stringify(arr));
            }
          } catch (e) {}
          try {
            if ((!payload || payload.status === 0 || payload.status >= 500) && !this._fallbackUsed) {
              this._fallbackUsed = true;
              this.status = 0;
              this.readyState = 1;
              this._sendNative();
              return;
            }
          } catch (e) {}
          this.status = (payload && payload.status) || 0;
          this.statusText = '';
          this.responseText = (payload && payload.body) || '';
          if (this.responseType === 'json') {
            try { this.response = JSON.parse(this.responseText); } catch (e) { this.response = null; }
          } else {
            this.response = this.responseText;
          }
          this.readyState = 4;
          this._emit('readystatechange');
          this._emit('load');
          this._emit('loadend');
        };
        // 代理路径清洗：去掉页面的瑞数 token 参数（HKPQZIqe 形如
        // 8-14 位参数名 + 长 token 值），保留业务参数。页面 token 与页面
        // 实例/时刻绑定，原样交给引擎重放会被 WAF 判重拒绝（400）；引擎
        // 页面里的 JSL 钩子会为同一条 XHR 重新签名、附带自己的新 token。
        function __gtgoCleanApiPath(u) {
          try {
            var s = String(u || '');
            var m = s.match(/^(?:https?:\\/\\/[^\\/]+)?([^?#]*)(\\?[^#]*)?/);
            var p = (m && m[1]) ? m[1] : s;
            var q = (m && m[2]) ? m[2].slice(1) : '';
            if (!q) { return p; }
            var kept = [];
            var parts = q.split('&');
            for (var i = 0; i < parts.length; i++) {
              var kv = parts[i];
              if (!kv) { continue; }
              var eq = kv.indexOf('=');
              var k = eq >= 0 ? kv.slice(0, eq) : kv;
              var v = eq >= 0 ? kv.slice(eq + 1) : '';
              var tokenLike = /^[A-Za-z0-9]{8,14}$/.test(k) && v.length > 30 && /^[A-Za-z0-9_\\-]+$/.test(v);
              if (k === 'HKPQZIqe' || tokenLike) { continue; }
              kept.push(kv);
            }
            return kept.length ? p + '?' + kept.join('&') : p;
          } catch (e) {
            return String(u || '').replace(/^https?:\\/\\/[^\\/]+/, '');
          }
        }
        window.XMLHttpRequest = ProxyXHR;
        // fetch 适配：axios 的 fetch 适配器同样走引擎代理。
        if (window.fetch) {
          var origFetch = window.fetch;
          window.fetch = function (input, init) {
            try {
              var url = typeof input === 'string' ? input : (input && input.url) || '';
              if (/\\/hcm\\/api\\//.test(url) && window.__gtgoProxyOn) {
                var method = (init && init.method) || (input && input.method) || 'GET';
                var body = init && init.body;
                return new Promise(function (resolve, reject) {
                  var id = ++seqApi;
                  pendingApi[id] = {
                    _finish: function (payload) {
                      delete pendingApi[id];
                      var status = (payload && payload.status) || 0;
                      if (status === 0 || status >= 500) { reject(new Error('Request failed with status code ' + status)); return; }
                      resolve(new Response((payload && payload.body) || '', {
                        status: status,
                        headers: { 'Content-Type': 'application/json' }
                      }));
                    }
                  };
                  try {
                    window.webkit.messageHandlers.gtAPI.postMessage({
                      id: id,
                      path: __gtgoCleanApiPath(url),
                      method: method,
                      body: body == null ? null : String(body)
                    });
                  } catch (e) {
                    reject(e);
                  }
                });
              }
            } catch (e) {}
            return origFetch(input, init);
          };
        }
      } catch (e) {}
    })();
    """
}
