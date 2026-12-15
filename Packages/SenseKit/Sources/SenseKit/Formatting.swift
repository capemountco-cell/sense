import Foundation

public enum Format {
    /// "35s", "13m 20s", "1h 03m".
    public static func duration(_ t: TimeInterval) -> String {
        let s = max(0, Int(t.rounded()))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return s % 60 == 0 ? "\(s / 60)m" : "\(s / 60)m \(s % 60)s" }
        return String(format: "%dh %02dm", s / 3600, (s % 3600) / 60)
    }

    /// "1:03:30" style clock for a running session.
    public static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    public static func bpm(_ v: Double?) -> String {
        guard let v, v.isFinite else { return "--" }
        return String(Int(v.rounded()))
    }

    public static func signed(_ v: Double?) -> String {
        guard let v, v.isFinite else { return "--" }
        let r = (v * 10).rounded() / 10
        return r > 0 ? String(format: "+%.1f", r) : String(format: "%.1f", r)
    }

    public static func percent(_ f: Double?) -> String {
        guard let f else { return "--" }
        return "\(Int((f * 100).rounded()))%"
    }
}

/// CSV export of sessions and readings.
public enum CSVExporter {
    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    public static func escape(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    public static func sessions(_ list: [SessionRecord], thresholds: Thresholds) -> String {
        var rows = ["session_id,start,end,source,device,duration_s,avg_bpm,min_bpm,max_bpm,events,stand_rise_bpm,activities,symptoms,notes"]
        for s in list where !s.deleted {
            let st = s.stats
            let symptoms = s.symptoms.map { "\($0.name) (\(Symptom.severityLabel($0.severity)))" }.joined(separator: "; ")
            let rise = s.orthostatic().map { String(Int($0.rise.rounded())) } ?? ""
            rows.append([
                s.id.uuidString, iso.string(from: s.start), s.end.map { iso.string(from: $0) } ?? "",
                s.source.rawValue, escape(s.deviceName ?? ""), String(Int(s.duration.rounded())),
                st.map { String(format: "%.1f", $0.average) } ?? "", st.map { String(Int($0.minimum)) } ?? "",
                st.map { String(Int($0.maximum)) } ?? "", String(s.events(thresholds).count), rise,
                escape(s.activities.joined(separator: "; ")), escape(symptoms), escape(s.notes),
            ].joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }

    public static func samples(_ s: SessionRecord) -> String {
        var rows = ["time,seconds_from_start,bpm"]
        for x in s.samples {
            rows.append("\(iso.string(from: x.time)),\(String(format: "%.1f", x.time.timeIntervalSince(s.start))),\(Int(x.bpm.rounded()))")
        }
        return rows.joined(separator: "\n") + "\n"
    }
}
