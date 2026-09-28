import Foundation

/// When a meeting is, for reading: `Monday 21 September 2026, 9:30 – 10:00 AM`.
///
/// English and fixed, never the Mac's locale, so the file comes out the same
/// on every run (§6.5); a 12-hour clock, as Slate's agenda shows it. A
/// meeting held in a zone other than `homeZone` says which, by its city
/// (`2:30 – 3:30 PM Budapest time`), on that zone's clock, as `start:` is.
public enum When {
    public static func text(_ timing: EventRecord.Timing, homeZone: String?) -> String {
        switch timing {
        case .allDay(let first, let last):
            return "\(days(first, max(first, last))), all day"
        case .timed(let start, let end, let zone):
            let end = max(start, end)
            var label = ""
            if let zone, !zone.isEmpty, let homeZone, zone != homeZone { label = " \(city(zone)) time" }
            if start.date == end.date {
                return "\(day(start.date)), \(clocks(start, end))\(label)"
            }
            return "\(day(start.date)), \(clock(start)) – \(day(end.date)), \(clock(end))\(label)"
        }
    }

    /// `Monday 21 September 2026`.
    static func day(_ d: CivilDate) -> String {
        "\(weekday(d)) \(d.day) \(PartialDate.months[d.month - 1]) \(d.year)"
    }

    /// A span of days, saying the month and year once where they are shared:
    /// `Monday 21 – Tuesday 22 September 2026`.
    static func days(_ a: CivilDate, _ b: CivilDate) -> String {
        if a == b { return day(a) }
        if a.year == b.year, a.month == b.month {
            return "\(weekday(a)) \(a.day) – \(day(b))"
        }
        if a.year == b.year {
            return "\(weekday(a)) \(a.day) \(PartialDate.months[a.month - 1]) – \(day(b))"
        }
        return "\(day(a)) – \(day(b))"
    }

    /// `9:30 – 10:00 AM`, or `11:30 AM – 12:30 PM` across noon, or one time
    /// for a meeting with no length.
    static func clocks(_ a: CivilDateTime, _ b: CivilDateTime) -> String {
        if (a.hour, a.minute) == (b.hour, b.minute) { return clock(a) }
        if (a.hour < 12) == (b.hour < 12) { return "\(bare(a)) – \(clock(b))" }
        return "\(clock(a)) – \(clock(b))"
    }

    static func clock(_ t: CivilDateTime) -> String { "\(bare(t)) \(t.hour < 12 ? "AM" : "PM")" }

    static func bare(_ t: CivilDateTime) -> String {
        let h = t.hour % 12 == 0 ? 12 : t.hour % 12
        return "\(h):\(pad(t.minute, 2))"
    }

    static func weekday(_ d: CivilDate) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let date = cal.date(from: DateComponents(year: d.year, month: d.month, day: d.day))!
        return ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][
            cal.component(.weekday, from: date) - 1]
    }

    /// `America/Los_Angeles` → `Los Angeles`.
    static func city(_ zone: String) -> String {
        (zone.split(separator: "/").last.map(String.init) ?? zone).replacingOccurrences(of: "_", with: " ")
    }
}
