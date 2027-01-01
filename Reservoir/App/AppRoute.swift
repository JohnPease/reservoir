import Foundation

/// A screen inside the app that a link or an answer card can open. Today is the root; the others
/// are pushed on top of it. Carried as a `reservoir://` URL, which any app can open, so parsing is
/// strict: a link that does not make sense is ignored rather than guessed at.
///
/// - `reservoir://today`, `reservoir://budget`
/// - `reservoir://categories?month=2026-12`
/// - `reservoir://charges?month=2026-12` with `&merchant=...`, or `&category=...` and/or
///   `&detailed=...`, or `&uncategorized=1` (charges with no category, which is not the same as all).
///   `month` is the last month listed; `&from=2026-08` makes it a range starting there, written only
///   for a range. A `from` after `month`, too far back or malformed ignores the link; one equal to
///   `month` is the single month.
enum AppRoute: Hashable, Sendable {
    case today
    /// Today, on the budget hero's month page.
    case budgetMonth
    case categories(month: MonthKey)
    /// `month` is the last month listed and `from` the first; nil `from` is `month` alone.
    case charges(month: MonthKey, from: MonthKey? = nil, scope: ChargesScope)

    /// A calendar month, written "2026-12".
    struct MonthKey: Hashable, Comparable, Sendable {
        var year: Int
        var month: Int

        static func < (lhs: MonthKey, rhs: MonthKey) -> Bool {
            (lhs.year, lhs.month) < (rhs.year, rhs.month)
        }

        init(year: Int, month: Int) {
            self.year = year
            self.month = month
        }

        /// The month holding `date`.
        init(containing date: Date, calendar: Calendar) {
            let parts = calendar.dateComponents([.year, .month], from: date)
            self.init(year: parts.year ?? 0, month: parts.month ?? 1)
        }

        /// "2026-12".
        var text: String { String(format: "%04d-%02d", year, month) }

        /// Reads "2026-12"; nil for anything else.
        init?(text: String) {
            let parts = text.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].count == 4, parts[1].count == 2,
                  parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
                  let year = Int(parts[0]), let month = Int(parts[1]), (1...12).contains(month)
            else { return nil }
            self.init(year: year, month: month)
        }

        /// The first day of the month.
        func start(calendar: Calendar) -> Date? {
            calendar.date(from: DateComponents(year: year, month: month, day: 1))
        }
    }

    /// What a charges list is narrowed to.
    enum ChargesScope: Hashable, Sendable {
        case all
        case merchant(String)
        /// `primary` nil with `detailed` nil is uncategorized spend; a `detailed` label narrows to
        /// that label whatever its primary category.
        case category(primary: String?, detailed: String?)
    }

    static let scheme = "reservoir"
    /// The longest merchant or category text a link may carry.
    static let maximumTextLength = 200
    /// How far back a month may be, so a link cannot ask for something absurd.
    static let maximumMonthsBack = 120

    // MARK: - URL

    var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        var items: [(String, String)] = []
        switch self {
        case .today:
            components.host = "today"
        case .budgetMonth:
            components.host = "budget"
        case .categories(let month):
            components.host = "categories"
            items = [("month", month.text)]
        case .charges(let month, let from, let scope):
            components.host = "charges"
            items = [("month", month.text)]
            if let from { items.append(("from", from.text)) }
            switch scope {
            case .all: break
            case .merchant(let name): items.append(("merchant", name))
            case .category(let primary, let detailed):
                if let primary { items.append(("category", primary)) }
                if let detailed { items.append(("detailed", detailed)) }
                if primary == nil, detailed == nil { items.append(("uncategorized", "1")) }
            }
        }
        if !items.isEmpty {
            components.percentEncodedQueryItems = items.map {
                URLQueryItem(name: $0.0, value: Self.encode($0.1))
            }
        }
        return components.url ?? URL(string: "\(Self.scheme)://today")!
    }

    /// The route a link names, or nil when it is not one of ours, is malformed, or asks for a month
    /// in the future or too far back relative to `now`.
    init?(url: URL, now: Date, calendar: Calendar) {
        guard url.scheme?.lowercased() == Self.scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased()
        else { return nil }
        var query: [String: String] = [:]
        for item in components.percentEncodedQueryItems ?? [] {
            guard let name = item.name.removingPercentEncoding, let raw = item.value,
                  let value = raw.removingPercentEncoding, query[name] == nil
            else { return nil }
            query[name] = value
        }
        func month(_ name: String = "month") -> MonthKey? {
            guard let text = query[name], let key = MonthKey(text: text) else { return nil }
            let current = MonthKey(containing: now, calendar: calendar)
            let earliest = calendar.date(byAdding: .month, value: -Self.maximumMonthsBack, to: now)
                .map { MonthKey(containing: $0, calendar: calendar) }
            guard key <= current, let earliest, key >= earliest else { return nil }
            return key
        }
        func text(_ name: String) -> String?? {
            guard let value = query[name] else { return .some(nil) }
            return value.isEmpty || value.count > Self.maximumTextLength ? nil : .some(value)
        }
        switch host {
        case "today":
            self = .today
        case "budget":
            self = .budgetMonth
        case "categories":
            guard let key = month() else { return nil }
            self = .categories(month: key)
        case "charges":
            guard let key = month(),
                  let merchant = text("merchant"), let category = text("category"), let detailed = text("detailed")
            else { return nil }
            var from: MonthKey?
            if query["from"] != nil {
                guard let first = month("from"), first <= key else { return nil }
                from = first == key ? nil : first
            }
            let uncategorized = query["uncategorized"] == "1"
            if let merchant {
                guard category == nil, detailed == nil, !uncategorized else { return nil }
                self = .charges(month: key, from: from, scope: .merchant(merchant))
            } else if uncategorized {
                guard category == nil, detailed == nil else { return nil }
                self = .charges(month: key, from: from, scope: .category(primary: nil, detailed: nil))
            } else if category != nil || detailed != nil {
                self = .charges(month: key, from: from, scope: .category(primary: category, detailed: detailed))
            } else {
                self = .charges(month: key, from: from, scope: .all)
            }
        default:
            return nil
        }
    }

    /// Everything except unreserved characters is percent-encoded, so `&`, `+`, `%`, spaces and
    /// accents survive exactly.
    private static func encode(_ text: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}
