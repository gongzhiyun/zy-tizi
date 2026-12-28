import Foundation

public enum AppResources {
    public static var userDataDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("Tizi", isDirectory: true)
    }

    public static var userRulesDirectory: URL {
        userDataDirectory.appendingPathComponent("rules", isDirectory: true)
    }

    public static var bundledSingBoxPath: String? {
        let fm = FileManager.default
        var candidates: [String] = []

        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("bin/sing-box").path)
        }
        // Development / `swift test` fallback inside project workspace
        let cwd = fm.currentDirectoryPath
        candidates.append("\(cwd)/vendor/bin/sing-box")

        // Relative to executable (e.g. .build/debug/Tizi or inside .app)
        if let execURL = Bundle.main.executableURL {
            let contentsDir = execURL.deletingLastPathComponent().deletingLastPathComponent()
            candidates.append(contentsDir.appendingPathComponent("Resources/bin/sing-box").path)
        }

        candidates.append(contentsOf: [
            "/opt/homebrew/bin/sing-box",
            "/usr/local/bin/sing-box"
        ])

        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    public static var bundledRulesDirectory: String? {
        let fm = FileManager.default
        var candidates: [String] = []

        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("rules").path)
        }
        let cwd = fm.currentDirectoryPath
        candidates.append("\(cwd)/vendor/rules")

        if let execURL = Bundle.main.executableURL {
            let contentsDir = execURL.deletingLastPathComponent().deletingLastPathComponent()
            candidates.append(contentsDir.appendingPathComponent("Resources/rules").path)
        }

        for dir in candidates where fm.fileExists(atPath: "\(dir)/geosite-cn.srs") {
            return dir
        }
        return nil
    }

    public static func resolveSingBoxPath(customOverride: String) -> String {
        if let custom = customOverride.nonEmpty {
            return custom
        }
        return bundledSingBoxPath ?? ""
    }

    public static func resolveRuleFilePath(named filename: String, customDirectory: String = "") -> String? {
        let fm = FileManager.default

        if let custom = customDirectory.nonEmpty {
            let candidate = "\(custom)/\(filename)"
            if fm.fileExists(atPath: candidate) {
                return candidate
            }
        }

        // Prefer user-updated rules inside ~/Library/Application Support/Tizi/rules/
        let userCandidate = userRulesDirectory.appendingPathComponent(filename).path
        if fm.fileExists(atPath: userCandidate) {
            return userCandidate
        }

        // Fallback to bundled rules inside Tizi.app/Contents/Resources/rules/
        if let bundledDir = bundledRulesDirectory {
            let bundledCandidate = "\(bundledDir)/\(filename)"
            if fm.fileExists(atPath: bundledCandidate) {
                return bundledCandidate
            }
        }

        return nil
    }

    public static func activeRulesSourceDescription(customDirectory: String = "") -> (ready: Bool, label: String, updatedAt: Date?) {
        let fm = FileManager.default
        guard let cnPath = resolveRuleFilePath(named: "geosite-cn.srs", customDirectory: customDirectory) else {
            return (false, L10n.tr("规则缺失"), nil)
        }
        let attrs = try? fm.attributesOfItem(atPath: cnPath)
        let modDate = attrs?[.modificationDate] as? Date

        if !customDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           cnPath.hasPrefix(customDirectory) {
            return (true, L10n.tr("自定义规则目录"), modDate)
        }
        if cnPath.hasPrefix(userRulesDirectory.path) {
            return (true, L10n.tr("已在线更新"), modDate)
        }
        return (true, L10n.tr("应用内置规则"), modDate)
    }
}
