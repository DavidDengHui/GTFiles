import Foundation

/// Reads attendance data from the real web pages rendered in the hidden
/// engine, bypassing the API edge that blocks native business requests.
@MainActor
final class HCMDOMService {
    static let shared = HCMDOMService()
    private let engine = HCMSession.shared.engine

    static func hb5(_ s: String) -> String {
        "_HB5_" + Data(s.utf8).base64EncodedString()
            .replacingOccurrences(of: "a", with: "!")
            .replacingOccurrences(of: "5", with: "a")
    }

    private func listURL(model: String, metaState: String, advance: String = "{}") -> String {
        HCMClient.host + "/hcm/v/#/common_model_list?model=" + Self.hb5(model)
            + "&meta_state=" + Self.hb5(metaState)
            + "&page_index=" + Self.hb5("1")
            + "&page_size=" + Self.hb5("50")
            + "&advance_filter_dict=" + Self.hb5(advance)
            + "&show_fields_key=" + Self.hb5("[]")
    }

    func listRows(model: String, metaState: String, advance: String = "{}") async throws -> [[String]] {
        let js = """
        (function(){
          var rows = Array.from(document.querySelectorAll('.hc-list-item'));
          return JSON.stringify(rows.map(function(el){
            return (el.innerText || '').split('\\n').map(function(s){return s.trim();})
              .filter(function(s){return s && s !== '查看流程';});
          }));
        })()
        """
        let out = try await engine.extractDOM(url: listURL(model: model, metaState: metaState, advance: advance), waitTokens: ["查看流程", "暂无", "没有找到", "审批"], js: js)
        guard let rows = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [[String]] else { throw HCMError.badResponse }
        return rows
    }

    func calendar(date: String) async throws -> [String: Any] {
        let url = HCMClient.host + "/hcm/v/#/common_model_panel?model=" + Self.hb5("AttendCalendarStatistics")
            + "&meta_state=" + Self.hb5("daily_report")
            + "&custom_params=" + Self.hb5("{\"date\":\"\(date)\"}")
        let js = """
        (function(){
          var t = (document.body.innerText || '').split('\\n').map(function(s){return s.trim();}).filter(Boolean);
          function between(a, b){
            var i = t.indexOf(a), j = b ? t.indexOf(b) : t.length;
            if (i < 0) return [];
            if (j < 0 || j <= i) j = t.length;
            return t.slice(i+1, j).filter(function(s){ return s !== '没有找到相应的数据'; });
          }
          var days = [];
          var start = t.indexOf('六');
          var end = t.indexOf('今日考勤');
          if (start >= 0 && end > start) {
            var seg = t.slice(start+1, end);
            for (var i=0; i<seg.length; i++) {
              var d = seg[i];
              if (d === '今') { days.push({d:'today', s:seg[i+1]||''}); i++; }
              else if (/^\\d{1,2}$/.test(d)) {
                var n = seg[i+1];
                if (n && !/^\\d{1,2}$/.test(n) && n !== '今') { days.push({d:d, s:n}); i++; }
                else { days.push({d:d, s:''}); }
              }
            }
          }
          var punches = [];
          var pi = t.indexOf('打卡记录'), pe = t.indexOf('休假记录');
          if (pi >= 0 && pe > pi) {
            var ps = t.slice(pi+1, pe).filter(function(s){return s !== '补签申请';});
            for (var j=0; j+2<ps.length+1 && j+2<=ps.length-1+1; j+=3) {
              if (j+2 < ps.length+1 && ps[j+2]) punches.push({addr:ps[j], time:ps[j+1], type:ps[j+2]});
            }
          }
          return JSON.stringify({
            month: t[0] || '',
            days: days,
            today: between('今日考勤', '今日排班'),
            shift: between('今日排班', '打卡记录'),
            punches: punches,
            leave: between('休假记录', '出差记录').filter(function(s){return s !== '请假申请';}),
            trip: between('出差记录', '加班记录').filter(function(s){return s !== '出差申请';}),
            overtime: between('加班记录', '刷新')
          });
        })()
        """
        let out = try await engine.extractDOM(url: url, waitToken: "今日考勤", js: js)
        guard var obj = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else { throw HCMError.badResponse }
        // The panel's custom date drives both the today card and the month
        // grid; fetch the month grid from the first-of-month page and merge.
        let comps = Calendar.current.dateComponents([.year, .month], from: Date())
        let first = String(format: "%04d-%02d-01", comps.year!, comps.month!)
        if first != date {
            let monthURL = HCMClient.host + "/hcm/v/#/common_model_panel?model=" + Self.hb5("AttendCalendarStatistics")
                + "&meta_state=" + Self.hb5("daily_report")
                + "&custom_params=" + Self.hb5("{\"date\":\"\(first)\"}")
            if let mout = try? await engine.extractDOM(url: monthURL, waitToken: "今日考勤", js: js),
               let mobj = try? JSONSerialization.jsonObject(with: Data(mout.utf8)) as? [String: Any],
               let days = mobj["days"] as? [[String: Any]], !days.isEmpty {
                obj["days"] = days
            }
        }
        return obj
    }
}

extension HCMDOMService {
    struct PunchState {
        var address: String = ""
        var banner: String = ""
        var canSubmit: Bool = false
        var raw: String = ""
    }

    func punchState(fieldwork: Bool, preJS: String? = nil) async throws -> PunchState {
        let metaState = fieldwork ? "fieldwork_vue" : "punch_vue"
        let caption = fieldwork ? "外勤" : "打卡"
        let key = fieldwork ? "time_field_in" : "time_punch_in"
        let url = HCMClient.host + "/hcm/v/#/common_model_nav/info?model=" + Self.hb5("TimeSignIn")
            + "&nav_state=" + Self.hb5("vue") + "&c_model=" + Self.hb5("TimeSignIn")
            + "&meta_state=" + Self.hb5(metaState) + "&caption=" + Self.hb5(caption)
            + "&key=" + Self.hb5(key) + "&base_object_str=" + Self.hb5("time.sign.in")
        let tabJS = fieldwork ? nil : """
        (function(){
          var els = Array.from(document.querySelectorAll('div,span,li,a,button'));
          var tab = els.find(function(el){ return el.children.length === 0 && (el.innerText || '').trim() === '打卡'; });
          if (tab) { tab.click(); return 'clicked'; }
          return 'notab';
        })()
        """
        let combinedPre: String? = {
            switch (preJS, tabJS) {
            case let (p?, t?): return p + "\n" + t
            case let (p?, nil): return p
            case let (nil, t?): return t
            default: return nil
            }
        }()
        let js = """
        (function(){
          var t = (document.body.innerText || '').split('\\n').map(function(s){return s.trim();}).filter(Boolean);
          var addr = '';
          for (var i=0;i<t.length;i++) {
            if (/省|市|区|县|街道|路|号/.test(t[i]) && t[i].length > 6 && t[i].indexOf('邓晖') < 0) { addr = t[i]; break; }
          }
          var banner = '';
          var al = document.querySelector('.el-alert__title, .el-alert, [class*=tips]');
          if (al) banner = (al.innerText || '').trim();
          var btn = document.querySelector('.punch-button') || document.querySelector('.el-button--primary');
          var can = false;
          if (btn) can = !/cannotsubmit|is-disabled/.test(btn.className || '');
          return JSON.stringify({addr:addr, banner:banner, can:can, head:t.slice(0,6).join(' | ')});
        })()
        """
        var out = try await engine.extractDOM(url: url, waitTokens: ["市"], js: js, timeout: 18, preJS: combinedPre)
        if let obj = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any],
           (obj["addr"] as? String ?? "").isEmpty {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            out = (try? await engine.eval(js)) as? String ?? out
        }
        guard let obj = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else { throw HCMError.badResponse }
        var st = PunchState()
        st.address = obj["addr"] as? String ?? ""
        st.banner = obj["banner"] as? String ?? ""
        st.canSubmit = obj["can"] as? Bool ?? false
        st.raw = obj["head"] as? String ?? ""
        return st
    }

    func submitPunch(fieldwork: Bool, reason: String, latitude: Double? = nil, longitude: Double? = nil) async throws -> String {
        // Inject the chosen coordinates at document start so the site
        // resolves and submits exactly that place. 覆盖保留到提交完成——
        // 页面可能在点击后才重新取定位，提前清掉会卡「正在获取地理信息」。
        await engine.setGeolocationOverride(latitude: latitude, longitude: longitude)
        _ = try? await punchState(fieldwork: fieldwork)
        if fieldwork {
            let js = """
            (function(){
              var ta = document.querySelector('textarea.el-textarea__inner');
              if (ta) {
                ta.value = \(HCMSession.jsStringPublic(reason));
                ta.dispatchEvent(new Event('input', {bubbles:true}));
              }
              var btn = document.querySelector('.el-button--primary');
              if (!btn) return 'nobutton';
              btn.click();
              return 'clicked';
            })()
            """
            _ = try await engine.eval(js)
        } else {
            _ = try await engine.eval("(function(){var b=document.querySelector('.el-button--primary');if(!b)return 'nobutton';b.click();return 'clicked';})()")
        }
        // The page may still be resolving the address through its own
        // (edge-flaky) geocode call — give it up to ~18s to finish before
        // reading the outcome.
        let deadline = Date().addingTimeInterval(18)
        var out = ""
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            out = ((try? await engine.eval("(document.body.innerText || '').slice(0, 400)")) as? String) ?? ""
            if out.contains("正在获取地理信息") || out.contains("请稍候") {
                if let again = try? await engine.eval("(function(){var b=document.querySelector('.el-button--primary');if(b&&!/is-disabled/.test(b.className)){b.click();return 'reclicked';}return 'waiting';})()") as? String, again == "reclicked" {
                    continue
                }
                continue
            }
            if out.contains("成功") || out.contains("已提交") || out.contains("失败") || out.contains("错误") || out.contains("不在") {
                break
            }
        }
        await engine.setGeolocationOverride(latitude: nil, longitude: nil)
        return out
    }
}

extension HCMDOMService {
    struct ApplyField: Identifiable {
        let id: Int
        let label: String
        let placeholder: String
        let tag: String
    }

    struct ApplyForm {
        var fields: [ApplyField] = []
        var submitText: String = "提交"
        var title: String = ""
    }

    /// Open the site's apply form by clicking the day-detail link, then read
    /// its fields so we can render a native form.
    func openApply(kind: String) async throws -> ApplyForm {
        let link = kind == "leave" ? "请假申请" : (kind == "trip" ? "出差申请" : "补签申请")
        let js = """
        (function(){
          var items = Array.from(document.querySelectorAll('input,textarea,select'));
          var fields = items.map(function(el, i){
            var wrap = el.closest('.el-form-item') || el.parentElement;
            var lab = wrap ? (wrap.querySelector('.el-form-item__label') || {}).innerText : '';
            return { id: i, label: (lab || '').trim(), ph: el.placeholder || '', tag: el.tagName.toLowerCase() };
          }).filter(function(f){ return f.tag !== 'hidden'; });
          var btn = Array.from(document.querySelectorAll('button')).find(function(b){ return /提交|保存|确定/.test(b.innerText || ''); });
          return JSON.stringify({ fields: fields, submit: btn ? (btn.innerText || '').trim() : '提交', title: document.title || '' });
        })()
        """
        let out = try await engine.clickAndExtract(clickText: link, waitTokens: ["提交", "保存", "确定"], js: js)
        guard let obj = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any],
              let raw = obj["fields"] as? [[String: Any]] else { throw HCMError.badResponse }
        var form = ApplyForm()
        form.submitText = obj["submit"] as? String ?? "提交"
        form.title = obj["title"] as? String ?? ""
        form.fields = raw.compactMap { f in
            guard let id = f["id"] as? Int else { return nil }
            return ApplyField(id: id, label: f["label"] as? String ?? "", placeholder: f["ph"] as? String ?? "", tag: f["tag"] as? String ?? "input")
        }
        return form
    }

    func submitApply(values: [String], submitText: String) async throws -> String {
        let js = """
        (function(){
          var items = Array.from(document.querySelectorAll('input,textarea,select'));
          var vals = \(HCMSession.jsStringPublic(values.joined(separator: "\\u{1}")));
          var parts = vals.split('\\u{1}');
          for (var i=0; i<items.length && i<parts.length; i++) {
            var el = items[i];
            if (el.type === 'hidden' || el.type === 'file') continue;
            el.value = parts[i];
            el.dispatchEvent(new Event('input', {bubbles:true}));
            el.dispatchEvent(new Event('change', {bubbles:true}));
          }
          var btn = Array.from(document.querySelectorAll('button')).find(function(b){ return (b.innerText || '').trim() === \(HCMSession.jsStringPublic(submitText)); });
          if (!btn) btn = Array.from(document.querySelectorAll('button')).find(function(b){ return /提交|保存|确定/.test(b.innerText || ''); });
          if (!btn) return 'nobutton';
          btn.click();
          return 'clicked';
        })()
        """
        _ = try await engine.eval(js)
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        return ((try? await engine.eval("(document.body.innerText || '').slice(0, 300)")) as? String) ?? ""
    }

    /// Upload avatar through the site's own profile page file input.
    func uploadAvatar(fileURL: URL) async throws -> String {
        let b64 = (try? Data(contentsOf: fileURL))?.base64EncodedString() ?? ""
        guard !b64.isEmpty else { throw HCMError.badResponse }
        let url = HCMClient.host + "/hcm/v/#/common_model_nav/info?model=" + Self.hb5("Employee")
            + "&nav_state=" + Self.hb5("vue") + "&c_model=" + Self.hb5("Employee")
            + "&meta_state=" + Self.hb5("info_vue") + "&caption=" + Self.hb5("我的资料")
        let preJS = """
        (function(){
          var b64 = \(Self.hb5JSString(b64));
          var bin = atob(b64);
          var arr = new Uint8Array(bin.length);
          for (var i=0;i<bin.length;i++) arr[i] = bin.charCodeAt(i);
          var file = new File([arr], 'avatar.jpg', {type:'image/jpeg'});
          var f = document.querySelector('input[type=file]');
          if (!f) {
            var els = Array.from(document.querySelectorAll('div,span,img,button'));
            var t = els.find(function(el){ return /头像|修改头像/.test((el.innerText || '').trim()) && el.children.length <= 2; });
            if (t) t.click();
            f = document.querySelector('input[type=file]');
          }
          if (!f) return 'noinput';
          var dt = new DataTransfer();
          dt.items.add(file);
          f.files = dt.files;
          f.dispatchEvent(new Event('change', {bubbles:true}));
          return 'injected';
        })()
        """
        _ = try await engine.extractDOM(url: url, waitTokens: ["保存", "提交", "我的资料"], js: "document.title || ''", timeout: 30, preJS: preJS)
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        _ = try? await engine.eval("(function(){var b=Array.from(document.querySelectorAll('button')).find(function(x){return /保存|提交|确定/.test(x.innerText||'');});if(b){b.click();return 'saved';}return 'nobutton';})()")
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        return ((try? await engine.eval("(document.body.innerText || '').slice(0, 200)")) as? String) ?? ""
    }
}

extension HCMDOMService {
    static func hb5JSString(_ s: String) -> String { HCMWebEngine.jsString(s) }
}
