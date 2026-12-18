import Foundation
public final class Arguments {
    private let values: [String: Value]
    public private(set) var notices: [String] = []

    public init(_ values: [String: Value]?) {
        self.values = values ?? [:]
    }
    private func given(_ name: String) -> Value? {
        guard let raw = values[name], !raw.isNull else { return nil }
        return raw
    }
    public func requireOnly(_ allowed: [String]) throws {
        let unknown = values.keys.filter { !allowed.contains($0) }.sorted()
        guard let first = unknown.first else { return }
        throw ToolError.unknownArgument(
            name: first, others: unknown.count - 1, allowed: allowed.sorted())
    }
    public func refuse(_ names: [String], because reason: String) throws {
        guard let name = names.first(where: { given($0) != nil }) else { return }
        throw ToolError.badArgument(name: name, reason: reason)
    }
    func filling(in defaults: [String: Value]) -> Arguments {
        let merged = Arguments(values.merging(defaults) { given, _ in given })
        merged.notices = notices
        return merged
    }

    private func wholeNumber(_ name: String) throws -> Int? {
        guard let raw = given(name) else { return nil }
        guard let number = raw.intValue else {
            throw ToolError.badArgument(name: name, reason: "a whole number was expected")
        }
        return number
    }

    public func isGiven(_ name: String) -> Bool { given(name) != nil }

    public func confirmation() throws -> Bool {
        guard let raw = given("confirm") else { return false }
        guard let flag = raw.boolValue else {
            throw ToolError.badArgument(name: "confirm", reason: "true or false was expected")
        }
        return flag
    }

    public func expectedName() throws -> String {
        guard let raw = given("expected_name") else { throw ToolError.missingArgument("expected_name") }
        guard let text = raw.stringValue else {
            throw ToolError.badArgument(name: "expected_name", reason: "text was expected")
        }
        return text
    }

    public func optionalString(_ name: String) throws -> String? {
        guard let raw = given(name) else { return nil }
        guard let text = raw.stringValue else {
            throw ToolError.badArgument(name: name, reason: "text was expected")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func requiredString(_ name: String) throws -> String {
        guard let text = try optionalString(name) else { throw ToolError.missingArgument(name) }
        return text
    }
    public func int(_ name: String, default fallback: Int, in range: ClosedRange<Int>) throws
        -> Int
    {
        guard let number = try wholeNumber(name) else { return fallback }
        return ToolStandard.clamp(number, to: range, argument: name, notices: &notices)
    }
    public func identifier(_ name: String, default fallback: Int, in range: ClosedRange<Int>) throws
        -> Int
    {
        guard let number = try wholeNumber(name) else { return fallback }
        guard range.contains(number) else {
            throw ToolError.badArgument(
                name: name,
                reason: "a whole number from \(range.lowerBound) to \(range.upperBound) was expected")
        }
        return number
    }
    public func page(defaultLimit: Int, limits: ClosedRange<Int>) throws -> (limit: Int, offset: Int) {
        (
            try int("limit", default: defaultLimit, in: limits),
            try int("offset", default: 0, in: ToolCatalog.offsetRange)
        )
    }
    public func window(offsetAllowed: Bool = true) throws -> (characterOffset: Int, maxCharacters: Int) {
        (
            offsetAllowed ? try int("character_offset", default: 0, in: ToolCatalog.offsetRange) : 0,
            try int(
                "max_characters", default: ToolCatalog.defaultMaxCharacters,
                in: ToolCatalog.maxCharactersRange)
        )
    }
    public func object(_ name: String) throws -> [String: Value] {
        guard let raw = given(name) else { return [:] }
        guard let fields = raw.objectValue else {
            throw ToolError.badArgument(name: name, reason: "an object was expected")
        }
        return fields
    }
}
