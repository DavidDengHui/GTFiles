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

    func punchState(fieldwork: Bool) async throws -> PunchState {
        let url = HCMClient.host + "/hcm/v/#/common_model_nav/info?model=" + Self.hb5("TimeSignIn")
            + "&nav_state=" + Self.hb5("vue") + "&c_model=" + Self.hb5("TimeSignIn")
            + "&meta_state=" + Self.hb5("fieldwork_vue") + "&caption=" + Self.hb5("外勤")
            + "&key=" + Self.hb5("time_field_in") + "&base_object_str=" + Self.hb5("time.sign.in")
        let preJS = fieldwork ? nil : """
        (function(){
          var els = Array.from(document.querySelectorAll('div,span,li,a,button'));
          var tab = els.find(function(el){ return el.children.length === 0 && (el.innerText || '').trim() === '打卡'; });
          if (tab) { tab.click(); return 'clicked'; }
          return 'notab';
        })()
        """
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
        var out = try await engine.extractDOM(url: url, waitTokens: ["市"], js: js, timeout: 18, preJS: preJS)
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

    func submitPunch(fieldwork: Bool, reason: String) async throws -> String {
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
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        let out = try await engine.eval("(document.body.innerText || '').slice(0, 400)")
        return (out as? String) ?? ""
    }
}
