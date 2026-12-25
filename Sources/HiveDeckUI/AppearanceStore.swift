import Foundation

/// The saved theme choice: `appearance.json` beside the fleet file.
/// A file that exists but cannot be read is never written to, so its bytes stay as they were.
public struct AppearanceStore: Sendable {
    public enum LoadResult: Equatable, Sendable {
        case missing
        case unreadable
        case loaded(HiveDeckThemeMode)
    }

    public let fileURL: URL

    public init(directory: URL) {
        fileURL = directory.appendingPathComponent("appearance.json")
    }

    /// The saved theme. A HUDdy or HUDdy Slate choice saved before System existed moves to System, once.
    public func load() -> LoadResult {
        switch read() {
        case .missing: return .missing
        case .unreadable: return .unreadable
        case .values(let values, let theme):
            let moved = values["themeSystemMoved"] as? Bool ?? false
            guard !moved, theme == .huddy || theme == .slate else { return .loaded(theme) }
            save(.system)
            return .loaded(.system)
        }
    }

    /// Saves a choice. Returns false when nothing was written.
    @discardableResult
    public func save(_ theme: HiveDeckThemeMode) -> Bool {
        var values: [String: Any]
        switch read() {
        case .unreadable: return false
        case .missing: values = [:]
        case .values(let existing, _): values = existing
        }
        values["theme"] = theme.rawValue
        values["themeSystemMoved"] = true
        do {
            let data = try JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys])
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private enum Contents {
        case missing
        case unreadable
        case values([String: Any], HiveDeckThemeMode)
    }

    private func read() -> Contents {
        do {
            _ = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return .missing
        } catch {
            return .unreadable
        }
        guard let data = try? Data(contentsOf: fileURL),
              let values = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let name = values["theme"] as? String,
              let theme = HiveDeckThemeMode(rawValue: name.lowercased())
        else { return .unreadable }
        return .values(values, theme)
    }
}
