import Foundation
import os

/// Log lines for spending questions. They record which form fields were filled, enum values, month
/// offsets, match kinds, clamps and timings, and never an amount, a merchant, category or account
/// name, or the question itself, so they are safe to read with `privacy: .public`.
enum SpendingQueryLog {
    static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.johnpease.Reservoir", category: "siri"
    )

    /// The form as the model filled it: enums, numbers, and which text fields were present.
    static func summary(_ raw: RawQuery) -> String {
        var parts = ["intent=\(raw.intent.rawValue)"]
        if let metric = raw.metric { parts.append("metric=\(metric.rawValue)") }
        if let period = raw.period { parts.append("period=\(summary(period))") }
        if let compare = raw.comparePeriod { parts.append("compare=\(summary(compare))") }
        if let refusal = raw.refusal { parts.append("refusal=\(refusal.kind.rawValue)") }
        if !raw.otherNames.isEmpty { parts.append("otherNames=\(raw.otherNames.count)") }
        if !raw.groupBy.isEmpty { parts.append("groupBy=" + raw.groupBy.map(\.rawValue).joined(separator: "+")) }
        let present: [(String, Bool)] = [
            ("merchantText", raw.merchantText != nil), ("categoryText", raw.categoryText != nil),
            ("accountText", raw.accountText != nil), ("fixedVariable", raw.fixedVariable != nil),
            ("approximateAmount", raw.approximateAmount != nil), ("minAmount", raw.minAmount != nil),
            ("maxAmount", raw.maxAmount != nil), ("pendingOnly", raw.pendingOnly != nil),
            ("manualOnly", raw.manualOnly != nil), ("limit", raw.limit != nil), ("sort", raw.sort != nil),
        ]
        let names = present.filter(\.1).map(\.0)
        if !names.isEmpty { parts.append("fields=" + names.joined(separator: ",")) }
        return parts.joined(separator: " ")
    }

    /// What validation decided: period kinds, match kinds, clamps, or the rejection case.
    static func summary(_ validation: QueryValidation) -> String {
        switch validation {
        case .rejected(let rejection):
            if case .nameNotFound(let kind, _) = rejection { return "rejected=nameNotFound(\(kind.rawValue))" }
            return "rejected=\(rejection.kind.rawValue)"
        case .valid(let request):
            var parts = ["intent=\(request.intent.rawValue)", "period=\(request.period.kind.rawValue)"]
            if let compare = request.comparePeriod { parts.append("compare=\(compare.kind.rawValue)\(compare.isSameDaysSlice ? "(sameDays)" : "")") }
            if !request.groupBy.isEmpty { parts.append("groupBy=" + request.groupBy.map(\.rawValue).joined(separator: "+")) }
            let filters = request.filters
            if let kind = filters.merchantMatch { parts.append("merchantMatch=\(kind.rawValue):\(filters.merchants.count)") }
            if let kind = filters.categoryMatch { parts.append("categoryMatch=\(kind.rawValue):\(filters.categories.count)") }
            if let kind = filters.accountMatch { parts.append("accountMatch=\(kind.rawValue):\(filters.accountIDs.count)") }
            if !request.clamps.isEmpty { parts.append("clamps=" + request.clamps.map(\.logName).joined(separator: ",")) }
            return parts.joined(separator: " ")
        }
    }

    /// The kind and the relative counts only (months back, days, months): never a month, day, year or
    /// weekday, which would put a date from the question in the log.
    private static func summary(_ period: RawQuery.Period) -> String {
        let numbers: [(String, Int?)] = [("monthsAgo", period.monthsAgo), ("nDays", period.nDays), ("nMonths", period.nMonths)]
        let set = numbers.compactMap { name, value in value.map { "\(name)=\($0)" } }
        return set.isEmpty ? period.kind.rawValue : "\(period.kind.rawValue)(\(set.joined(separator: ",")))"
    }
}

extension Clamp {
    /// A name for logs: the case, never its associated values.
    var logName: String {
        switch self {
        case .periodDefaulted: "periodDefaulted"
        case .startedAtEarliestData: "startedAtEarliestData"
        case .limitedTo24Months: "limitedTo24Months"
        case .startedAtWindow: "startedAtWindow"
        case .numberLimited: "numberLimited"
        case .amountRangeSwapped: "amountRangeSwapped"
        case .limitChanged: "limitChanged"
        case .groupByDropped: "groupByDropped"
        case .groupByDefaulted: "groupByDefaulted"
        case .nameKindSwapped: "nameKindSwapped"
        case .nameBroadened: "nameBroadened"
        }
    }
}
