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
    /// 页内底栏处理：人资 SPA 自带一个贴底的「首页/我的」footer，
    /// 它不透明时会在 App 标签栏后面形成一条实心白带、挡住页面透视。
    /// 这里直接隐藏该页内底栏（App 自身已有底部 Tab），让内容自然延伸到底部，
    /// 底部标签栏的液态玻璃即可完整透出页面；不再做上移/补白。
    static let bottomFixJS = """
    (function () {
      try {
        if (window.__gtgoBottomFix) { return; }
        window.__gtgoBottomFix = true;
        var st = document.createElement('style');
        st.textContent = 'html,body,#app,.el-container,.el-main{background:#ffffff!important}';
        (document.head || document.documentElement).appendChild(st);
        var apply = function () {
          var offset = Number(window.__gtgoTabInset) || 0;
          if (offset <= 0) { offset = 83; }
          // 页脚容器移出布局流，内容区延伸到屏幕底部
          var footers = document.querySelectorAll('.el-footer');
          for (var i = 0; i < footers.length; i++) {
            footers[i].style.setProperty('display', 'contents', 'important');
          }
          // 通用固定底栏 / 底部按钮：保持原样式，抬到 App 标签栏上方
          var els = document.querySelectorAll('div,nav,footer,section,button');
          var maxBarH = 0;
          for (var j = 0; j < els.length && j < 1500; j++) {
            var el = els[j];
            var cs = getComputedStyle(el);
            if (cs.position !== 'fixed') { continue; }
            var b = parseFloat(cs.bottom) || 0;
            var lifted = el.getAttribute('data-gtgo-liftbase') != null;
            if (!lifted && !(b >= 0 && b < 8)) { continue; }
            var r = el.getBoundingClientRect();
            if (r.height < 12 || r.height > 240) { continue; }
            if (r.width < Math.min(innerWidth * 0.5, 120)) { continue; }
            if (r.height > innerHeight * 0.6) { continue; }
            if (!lifted) {
              el.setAttribute('data-gtgo-liftbase', String(b));
            }
            var base = parseFloat(el.getAttribute('data-gtgo-liftbase')) || 0;
            el.style.setProperty('bottom', (base + offset) + 'px', 'important');
            maxBarH = Math.max(maxBarH, r.height);
          }
          // 贴底弹窗 / 底部抽屉：抬到 App 标签栏上方，避免底部按钮被标签栏遮挡
          var dlgs = document.querySelectorAll('.el-dialog, .el-message-box, .van-dialog, .el-drawer');
          for (var q = 0; q < dlgs.length; q++) {
            var dg = dlgs[q];
            if (dg.getAttribute('data-gtgo-dlglift') === '1') { continue; }
            var dgcs = getComputedStyle(dg);
            if (dgcs.position !== 'absolute' && dgcs.position !== 'fixed') { continue; }
            var dgr = dg.getBoundingClientRect();
            if (dgr.width < 100 || dgr.height < 40) { continue; }
            if (dgr.height > innerHeight - offset - 20) {
              // 全屏 / 大尺寸弹窗：底部收缩到标签栏上方，页脚操作栏完整可见
              if (dgr.height >= innerHeight * 0.7 && dgr.bottom >= innerHeight - 4) {
                dg.setAttribute('data-gtgo-dlglift', '1');
                dg.style.setProperty('bottom', offset + 'px', 'important');
              }
              continue;
            }
            if (dgr.bottom < innerHeight - 4) { continue; }
            dg.setAttribute('data-gtgo-dlglift', '1');
            dg.style.setProperty('translate', '0 -' + offset + 'px', 'important');
          }
          // 内容区底部留白：有页内底栏/底部按钮时留出「标签栏 + 底栏 + 间隙」，
          // 让最后一屏内容（如首页应用列表最后一行）能完整滚到页内底栏上方；
          // 没有底栏的页面只留 6px，让内容透到标签栏后面。
          var padTarget = maxBarH > 0 ? Math.round(offset + maxBarH + 8) : 6;
          var padOne = function (node) {
            if (!node || !node.style) { return; }
            if (node.getAttribute('data-gtgo-padbase') == null) {
              node.setAttribute('data-gtgo-padbase', String(parseFloat(getComputedStyle(node).paddingBottom) || 0));
            }
            var pbase = parseFloat(node.getAttribute('data-gtgo-padbase')) || 0;
            node.style.setProperty('padding-bottom', Math.max(pbase, padTarget) + 'px', 'important');
          };
          var scrollers = document.querySelectorAll('.plugin-scroll-content, .el-main, .flow-plugin');
          for (var k = 0; k < scrollers.length; k++) { padOne(scrollers[k]); }
          var divs = document.querySelectorAll('div,main,section');
          for (var d = 0; d < divs.length && d < 2500; d++) {
            var dv = divs[d];
            var dcs = getComputedStyle(dv);
            if (dcs.overflowY !== 'auto' && dcs.overflowY !== 'scroll' && dcs.overflowY !== 'overlay') { continue; }
            if (dv.clientHeight < 150 || dv.scrollHeight <= dv.clientHeight + 20) { continue; }
            if (dv.getBoundingClientRect().width < innerWidth * 0.6) { continue; }
            padOne(dv);
          }
          // 工作流/表单页底部的 返回/提交/查看审批人 操作栏位于滚动容器内，
          // 给其滚动容器追加底部留白，使操作栏完整落在 App 标签栏上方
          var wfoots = document.querySelectorAll('.hc-workflow-info-footer, [class*="workflow-info-footer"]');
          for (var wf = 0; wf < wfoots.length; wf++) {
            var wfe = wfoots[wf];
            var wfr = wfe.getBoundingClientRect();
            if (wfr.width < 100 || wfr.height < 10) { continue; }
            if (wfr.left >= innerWidth - 2 || wfr.right <= 2) { continue; }
            var wsp = wfe.parentElement;
            for (var wd = 0; wd < 8 && wsp; wd++) {
              var wcs = getComputedStyle(wsp);
              if (wcs.overflowY === 'auto' || wcs.overflowY === 'scroll' || wcs.overflowY === 'overlay') { break; }
              wsp = wsp.parentElement;
            }
            if (!wsp) { continue; }
            if (wsp.getAttribute('data-gtgo-wfbase') == null) {
              wsp.setAttribute('data-gtgo-wfbase', String(parseFloat(getComputedStyle(wsp).paddingBottom) || 0));
            }
            var wbase = parseFloat(wsp.getAttribute('data-gtgo-wfbase')) || 0;
            wsp.style.setProperty('padding-bottom', Math.max(wbase, Math.round(offset + 8)) + 'px', 'important');
          }
        };
        apply();
        setTimeout(apply, 400);
        setTimeout(apply, 1500);
        setInterval(apply, 2000);
      } catch (e) {}
    })();
    """

    /// 顶部状态栏适配：WebView 全屏延伸到状态栏后，把页头内容整体下移
    /// 状态栏高度；蓝色背景图（absolute 的 top-background）保持贴顶，
    /// 这样背景填满状态栏区域而搜索框等元素不被灵动岛遮挡。
    static let topFixJS = """
    (function () {
      try {
        if (window.__gtgoTopFix) { return; }
        window.__gtgoTopFix = true;
        var applyRoot = function (root, inset, route) {
          var rr0 = root.getBoundingClientRect();
          if (rr0.height < 80 || rr0.width < 80) { return; }
          var cs0 = getComputedStyle(root);
          if (cs0.display === 'none' || cs0.visibility === 'hidden' || parseFloat(cs0.opacity) === 0) { return; }
          var key = route + "|" + Math.round(rr0.left) + "," + Math.round(rr0.width);
          if (root.getAttribute('data-gtgo-toproute') !== key) {
            root.setAttribute('data-gtgo-toproute', key);
            root.removeAttribute('data-gtgo-topbase');
          }
          var base = parseFloat(root.getAttribute('data-gtgo-topbase') || '');
          if (!isFinite(base)) {
            var minTop = Infinity;
            var visibleRect = function (el) {
              var cs = getComputedStyle(el);
              if (cs.display === 'none' || cs.visibility === 'hidden') { return null; }
              if (parseFloat(cs.opacity) === 0) { return null; }
              if (cs.position === 'absolute' || cs.position === 'fixed') { return null; }
              var r = el.getBoundingClientRect();
              if (r.height <= 6 || r.width <= 10) { return null; }
              if (r.top < 0 || r.top > 400) { return null; }
              return r;
            };
            var picked = root.querySelectorAll('input, [class*="search"], [contenteditable]');
            for (var i = 0; i < picked.length && i < 30; i++) {
              var r = visibleRect(picked[i]);
              if (r) { minTop = Math.min(minTop, r.top); }
            }
            if (!isFinite(minTop)) {
              var nodes = root.querySelectorAll('*');
              var hasOwnText = function (node) {
                for (var n = 0; n < node.childNodes.length; n++) {
                  var child = node.childNodes[n];
                  if (child.nodeType === 3 && (child.textContent || '').trim().length) { return true; }
                }
                return false;
              };
              for (var j = 0; j < nodes.length && j < 400; j++) {
                var el = nodes[j];
                if (!hasOwnText(el)) { continue; }
                var rr = visibleRect(el);
                if (rr) { minTop = Math.min(minTop, rr.top); }
              }
            }
            if (!isFinite(minTop)) { minTop = root.getBoundingClientRect().top; }
            if (!isFinite(minTop)) { minTop = 0; }
            base = minTop;
            root.setAttribute('data-gtgo-topbase', String(base));
          }
          var needed = Math.max(0, Math.round(inset - base));
          if (needed === 0) {
            root.style.removeProperty('padding-top');
          } else {
            root.style.setProperty('padding-top', needed + 'px', 'important');
          }
        };
        var apply = function () {
          var inset = Number(window.__gtgoTopInset) || 0;
          if (inset <= 0) { return; }
          var route = location.href;
          // SPA 会保留多个页面容器，必须对每个可见滚动根分别适配，不能只取第一个
          var roots = document.querySelectorAll('.plugin-scroll-content, .el-main');
          for (var r = 0; r < roots.length; r++) {
            applyRoot(roots[r], inset, route);
          }
          // 兜底：顶部内容不在滚动根内（SPA teleport 面板等）时，给其顶层容器补顶部留白
          var tlNodes = window.__gtgoTopLevelNodes || [];
          var tlRoute = window.__gtgoTopLevelRoute || "";
          if (tlRoute !== route) {
            for (var q = 0; q < tlNodes.length; q++) {
              tlNodes[q].style.removeProperty('padding-top');
              tlNodes[q].removeAttribute('data-gtgo-tlbase');
            }
            tlNodes = [];
            window.__gtgoTopLevelNodes = tlNodes;
            window.__gtgoTopLevelRoute = route;
          }
          var minTopAll = Infinity;
          var topEl = null;
          var allEls = document.querySelectorAll('input,textarea,[contenteditable],span,p,div,button,a,li,h1,h2,strong');
          for (var g = 0; g < allEls.length && g < 2500; g++) {
            var ge = allEls[g];
            var gcs = getComputedStyle(ge);
            if (gcs.position === 'absolute' || gcs.position === 'fixed') { continue; }
            if (gcs.display === 'none' || gcs.visibility === 'hidden' || parseFloat(gcs.opacity) === 0) { continue; }
            var gIsInput = (ge.tagName === 'INPUT' || ge.tagName === 'TEXTAREA' || ge.getAttribute('contenteditable') === 'true');
            var gOwn = false;
            if (!gIsInput) {
              for (var gn = 0; gn < ge.childNodes.length; gn++) {
                var gc = ge.childNodes[gn];
                if (gc.nodeType === 3 && (gc.textContent || '').trim().length) { gOwn = true; break; }
              }
            }
            if (!gIsInput && !gOwn) { continue; }
            var gr = ge.getBoundingClientRect();
            if (gr.height < 8 || gr.width < 20 || gr.top < -2 || gr.top > 250) { continue; }
            if (gr.left >= innerWidth - 2 || gr.right <= 2) { continue; }
            if (gr.top < minTopAll) { minTopAll = gr.top; topEl = ge; }
          }
          if (topEl && minTopAll < inset - 1) {
            var node = topEl;
            while (node.parentElement && node.parentElement !== document.body
                   && node.parentElement !== document.documentElement
                   && node.parentElement.id !== 'app') {
              node = node.parentElement;
            }
            if (node && node !== document.body && node.id !== 'app') {
              var nodeKey = route + "|" + Math.round(minTopAll);
              if (node.getAttribute('data-gtgo-tlroute') !== nodeKey) {
                node.style.removeProperty('padding-top');
                node.setAttribute('data-gtgo-tlroute', nodeKey);
                node.setAttribute('data-gtgo-tlbase', String(minTopAll));
                if (tlNodes.indexOf(node) < 0) { tlNodes.push(node); }
              }
              var tlBase = parseFloat(node.getAttribute('data-gtgo-tlbase') || '');
              if (!isFinite(tlBase)) { tlBase = minTopAll; }
              var tlNeeded = Math.max(0, Math.round(inset - tlBase));
              if (tlNeeded > 0) {
                node.style.setProperty('padding-top', tlNeeded + 'px', 'important');
              }
            }
          }
          // 旧版 Angular 页面的绝对定位顶栏 .operates：下移到状态栏下方，
          // 并给配套内容滚动区追加同样的顶部留白（原留白刚好等于顶栏高度）
          var auiBars = document.querySelectorAll('.operates');
          var auiHeaderH = 0;
          for (var a = 0; a < auiBars.length; a++) {
            var ab = auiBars[a];
            var abcs = getComputedStyle(ab);
            if (abcs.position !== 'absolute' && abcs.position !== 'fixed') { continue; }
            var abr = ab.getBoundingClientRect();
            if (abr.width < innerWidth * 0.5 || abr.height < 20 || abr.height > 200) { continue; }
            if (abr.left >= innerWidth - 2 || abr.right <= 2) { continue; }
            auiHeaderH = Math.max(auiHeaderH, abr.height);
            if (abr.top >= inset - 1) { continue; }
            ab.setAttribute('data-gtgo-auibar', '1');
            ab.style.setProperty('top', inset + 'px', 'important');
          }
          if (auiHeaderH > 0) {
            // 内容区原顶部留白即顶栏高度；顶栏下移 inset 后同步加高
            var auiContents = document.querySelectorAll('.content.for-calc-scroll');
            for (var ac = 0; ac < auiContents.length; ac++) {
              var ce = auiContents[ac];
              var cer = ce.getBoundingClientRect();
              if (cer.width < innerWidth * 0.5 || cer.height < 100) { continue; }
              if (cer.left >= innerWidth - 2 || cer.right <= 2) { continue; }
              ce.style.setProperty('padding-top', Math.round(auiHeaderH + inset) + 'px', 'important');
            }
          }
          // 顶部固定/吸顶栏（搜索框、日历头）同样需要避开状态栏
          var bars = document.querySelectorAll('div,header,nav,section');
          for (var k = 0; k < bars.length && k < 1500; k++) {
            var bar = bars[k];
            var cs2 = getComputedStyle(bar);
            if (cs2.position !== 'fixed' && cs2.position !== 'sticky') { continue; }
            var br = bar.getBoundingClientRect();
            if (br.height < 16 || br.height > 240) { continue; }
            if (br.width < innerWidth * 0.5) { continue; }
            if (br.height > innerHeight * 0.5) { continue; }
            if (br.top >= inset - 1) { continue; }
            if (!bar.getAttribute('data-gtgo-topbar')) {
              bar.setAttribute('data-gtgo-topbar', '1');
            }
            bar.style.setProperty('top', inset + 'px', 'important');
          }
        };
        window.__gtgoApplyTopInset = apply;
        apply();
        setTimeout(apply, 300);
        setTimeout(apply, 1200);
        setInterval(apply, 1500);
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
        // 回顶：滚动窗口与页面内所有可滚动容器（SPA 主滚动区在 div 内）
        if (!window.__gtgoScrollTop) {
          window.__gtgoScrollTop = function () {
            try {
              window.scrollTo(0, 0);
              var se = document.scrollingElement;
              if (se) { se.scrollTop = 0; }
              if (document.body) { document.body.scrollTop = 0; }
              var els = document.querySelectorAll('div,main,section,article');
              for (var i = 0; i < els.length; i++) {
                var e = els[i];
                if (e.scrollTop > 0) { e.scrollTop = 0; }
              }
            } catch (e) {}
          };
        }
        var send = function (msg) {
          try { window.webkit.messageHandlers.gtPull.postMessage(msg); } catch (e) {}
        };
        var doc = document.scrollingElement || document.body;
        var chainAtTop = function (node) {
          for (var i = 0; node && i < 12; i++) {
            if (node.nodeType === 1) {
              var cs = getComputedStyle(node);
              if (cs.overflowY === 'auto' || cs.overflowY === 'scroll') {
                if (node.scrollTop > 6) { return false; }
              }
            }
            node = node.parentNode;
          }
          return !doc || doc.scrollTop <= 6;
        };
        var start = null;
        var lastSent = 0;
        document.addEventListener('touchstart', function (e) {
          if (e.touches && e.touches.length > 1) { start = null; return; }
          var t = e.touches && e.touches[0];
          if (!t) { start = null; return; }
          start = { x: t.clientX, y: t.clientY, ok: chainAtTop(e.target), active: false, max: 0 };
        }, true);
        document.addEventListener('touchmove', function (e) {
          if (!start) { return; }
          var t = e.touches && e.touches[0];
          if (!t) { return; }
          var dy = t.clientY - start.y;
          var dx = Math.abs(t.clientX - start.x);
          if (dy > 6 && dx < dy && start.ok) {
            start.active = true;
            if (dy > start.max) { start.max = dy; }
            var now = Date.now();
            if (now - lastSent > 16) { lastSent = now; send({ pull: Math.round(dy), pullMax: Math.round(start.max) }); }
          } else if (start.active && dy <= 6) {
            start.active = false;
            send({ pull: 0, pullMax: 0 });
          }
        }, true);
        var end = function (e) {
          if (!start) { return; }
          var t = e.changedTouches && e.changedTouches[0];
          var dy = start.active && t ? Math.max(0, t.clientY - start.y) : 0;
          if (start.active) { send({ pullEnd: Math.round(dy), pullMax: Math.round(start.max) }); }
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
          '[class*="shuiyin"],[id*="shuiyin"],[class*="mask_div"],[class*="maskDiv"]{display:none!important}';
        (document.head || document.documentElement).appendChild(style);
        var looksLikeWatermark = function (el) {
          var cs;
          try { cs = getComputedStyle(el); } catch (e) { return false; }
          if (!cs || cs.display === 'none' || cs.visibility === 'hidden') { return false; }
          if (cs.pointerEvents !== 'none') { return false; }
          if (cs.position !== 'fixed' && cs.position !== 'absolute') { return false; }
          var r = el.getBoundingClientRect();
          if (r.width < 40 || r.height < 40) { return false; }
          var cls = (el.className && el.className.toString()) || '';
          if (/mask_div|maskDiv|watermark|shuiyin/i.test(cls)) { return true; }
          var bg = cs.backgroundImage || '';
          if (bg.indexOf('data:image') !== -1) { return true; }
          if (bg !== 'none' && cs.opacity !== '1') { return true; }
          if (el.tagName === 'CANVAS') { return true; }
          if (parseFloat(cs.opacity) > 0 && parseFloat(cs.opacity) < 0.5 && (cs.position === 'absolute' || cs.position === 'fixed')) { return true; }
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
