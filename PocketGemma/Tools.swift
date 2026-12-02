import Foundation
import EventKit
import UserNotifications
import UIKit

/// Phone-only tools. No internet tool on purpose: the model stays fully offline.
/// Everything stays inside the iOS app sandbox, plus Reminders/Calendar when allowed.
enum Tools {
    static let descriptions = """
    calculate {"expression": "..."}  - exact math (+ - * / ^ % and parentheses). ALWAYS use this for math, never guess.
    now {}  - current date, time and weekday.
    save_note {"text": "..."}  - save a note.
    list_notes {}  - show saved notes with their numbers.
    delete_note {"number": 1}  - delete a note by number.
    add_reminder {"title": "...", "due": "YYYY-MM-DD HH:MM"}  - add to the Reminders app ("due" optional).
    add_event {"title": "...", "start": "YYYY-MM-DD HH:MM", "minutes": 60}  - add to the Calendar app.
    set_timer {"minutes": 5, "label": "..."}  - notification after that many minutes.
    copy {"text": "..."}  - copy text to the clipboard.
    """

    static func run(name: String, args: [String: Any]) async -> String {
        switch name {
        case "calculate":
            // accept any key the model picks ("expression", "expr", "input", ...) and bare numbers
            guard let e = (args["expression"] as? String) ?? args.values.compactMap({ $0 as? String }).first
                    ?? args.values.compactMap({ ($0 as? NSNumber)?.stringValue }).first else { return "error: need expression" }
            do {
                var calc = Calc(e); let v = try calc.parse()
                return v == v.rounded() && abs(v) < 1e15 ? String(Int64(v)) : String(v)
            } catch { return "error: \(error)" }
        case "now":
            let f = DateFormatter(); f.dateFormat = "EEEE, MMMM d, yyyy h:mm a zzz"
            return f.string(from: Date())
        case "save_note":
            guard let t = args["text"] as? String, !t.isEmpty else { return "error: need text" }
            var n = Notes.load(); n.append(t); Notes.save(n)
            return "saved as note \(n.count)"
        case "list_notes":
            let n = Notes.load()
            return n.isEmpty ? "no notes" : n.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        case "delete_note":
            let i = (args["number"] as? Int) ?? Int("\(args["number"] ?? "")") ?? 0
            var n = Notes.load()
            guard i >= 1 && i <= n.count else { return "error: no note \(i)" }
            let gone = n.remove(at: i - 1); Notes.save(n)
            return "deleted: \(gone)"
        case "add_reminder":
            guard let title = args["title"] as? String else { return "error: need title" }
            let store = EKEventStore()
            guard (try? await store.requestFullAccessToReminders()) == true else { return "error: Reminders access not allowed (Settings > Pocket Gemma)" }
            let r = EKReminder(eventStore: store)
            r.title = title
            r.calendar = store.defaultCalendarForNewReminders()
            if let d = (args["due"] as? String).flatMap(parseDate) {
                r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: d)
                r.addAlarm(EKAlarm(absoluteDate: d))
            }
            do { try store.save(r, commit: true); return "reminder added: \(title)" } catch { return "error: \(error.localizedDescription)" }
        case "add_event":
            guard let title = args["title"] as? String,
                  let start = (args["start"] as? String).flatMap(parseDate) else { return "error: need title and start as YYYY-MM-DD HH:MM" }
            let mins = (args["minutes"] as? Int) ?? 60
            let store = EKEventStore()
            guard (try? await store.requestWriteOnlyAccessToEvents()) == true else { return "error: Calendar access not allowed" }
            let ev = EKEvent(eventStore: store)
            ev.title = title; ev.startDate = start; ev.endDate = start.addingTimeInterval(Double(mins) * 60)
            ev.calendar = store.defaultCalendarForNewEvents
            do { try store.save(ev, span: .thisEvent); return "event added: \(title)" } catch { return "error: \(error.localizedDescription)" }
        case "set_timer":
            let mins = (args["minutes"] as? Double) ?? Double("\(args["minutes"] ?? "")") ?? 0
            guard mins > 0 else { return "error: need minutes > 0" }
            let label = (args["label"] as? String) ?? "Timer"
            let c = UNUserNotificationCenter.current()
            guard (try? await c.requestAuthorization(options: [.alert, .sound])) == true else { return "error: notifications not allowed" }
            let content = UNMutableNotificationContent(); content.title = label; content.body = "Time's up"; content.sound = .default
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: mins * 60, repeats: false))
            do { try await c.add(req); return "timer set for \(mins) min" } catch { return "error: \(error.localizedDescription)" }
        case "copy":
            guard let t = args["text"] as? String else { return "error: need text" }
            await MainActor.run { UIPasteboard.general.string = t }
            return "copied"
        default:
            return "error: unknown tool \(name)"
        }
    }

    static func parseDate(_ raw: String) -> Date? {
        var s = raw.lowercased().trimmingCharacters(in: .whitespaces)
        var base = Date()
        for (word, days) in [("tomorrow", 1), ("today", 0)] where s.hasPrefix(word) {
            base = Calendar.current.date(byAdding: .day, value: days, to: base)!
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
            s = f.string(from: base) + s.dropFirst(word.count)
        }
        for fmt in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd"] {
            let f = DateFormatter(); f.dateFormat = fmt; f.locale = Locale(identifier: "en_US_POSIX")
            if let d = f.date(from: s.trimmingCharacters(in: .whitespaces).uppercased()) { return d }
        }
        return nil
    }
}

enum Notes {
    static var url: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("notes.json") }
    static func load() -> [String] { (try? JSONDecoder().decode([String].self, from: Data(contentsOf: url))) ?? [] }
    static func save(_ n: [String]) { try? JSONEncoder().encode(n).write(to: url) }
}

/// Small exact calculator (no NSExpression: it crashes on bad input).
struct Calc {
    enum E: Error, CustomStringConvertible { case bad(String); var description: String { if case .bad(let s) = self { return s }; return "" } }
    let c: [Character]; var i = 0
    init(_ s: String) { c = Array(s.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/").replacingOccurrences(of: ",", with: "")) }
    mutating func parse() throws -> Double { let v = try expr(); if i != c.count { throw E.bad("unexpected '\(c[i])'") }; return v }
    mutating func expr() throws -> Double {
        var v = try term()
        while i < c.count, c[i] == "+" || c[i] == "-" { let op = c[i]; i += 1; let r = try term(); v = op == "+" ? v + r : v - r }
        return v
    }
    mutating func term() throws -> Double {
        var v = try power()
        while i < c.count, "*/%".contains(c[i]) {
            let op = c[i]; i += 1; let r = try power()
            if op == "*" { v *= r } else if op == "/" { guard r != 0 else { throw E.bad("divide by zero") }; v /= r } else { v = v.truncatingRemainder(dividingBy: r) }
        }
        return v
    }
    mutating func power() throws -> Double {
        let b = try unary()
        if i < c.count, c[i] == "^" { i += 1; return pow(b, try power()) }
        return b
    }
    mutating func unary() throws -> Double {
        if i < c.count, c[i] == "-" { i += 1; return -(try unary()) }
        if i < c.count, c[i] == "+" { i += 1; return try unary() }
        return try atom()
    }
    mutating func atom() throws -> Double {
        if i < c.count, c[i] == "(" { i += 1; let v = try expr(); guard i < c.count, c[i] == ")" else { throw E.bad("missing )") }; i += 1; return v }
        let s = i
        while i < c.count, c[i].isNumber || c[i] == "." { i += 1 }
        guard s < i, let v = Double(String(c[s..<i])) else { throw E.bad("expected a number") }
        if i < c.count, c[i] == "(" { throw E.bad("missing operator") }
        return v
    }
}
