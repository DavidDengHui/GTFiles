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
        let out = try await engine.extractDOM(url: listURL(model: model, metaState: metaState, advance: advance), waitToken: model, js: js)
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
          function after(key, n){ var i = t.indexOf(key); return i < 0 ? [] : t.slice(i+1, i+1+n); }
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
            today: after('今日考勤', 2),
            shift: after('今日排班', 2),
            punches: punches,
            leave: after('休假记录', 3).filter(function(s){return s !== '请假申请';}),
            trip: after('出差记录', 3).filter(function(s){return s !== '出差申请';}),
            overtime: after('加班记录', 2)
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
