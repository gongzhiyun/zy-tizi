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

    public static func bundledResourceURL(
        named name: String,
        withExtension ext: String,
        resourceBundleName: String = "Tizi_Tizi",
        mainBundle: Bundle = .main,
        workspaceRelativePath: String? = nil,
        currentDirectoryPath: String = FileManager.default.currentDirectoryPath
    ) -> URL? {
        if let direct = mainBundle.url(forResource: name, withExtension: ext) {
            return direct
        }

        let fm = FileManager.default
        let bundleDirName = "\(resourceBundleName).bundle"
        let fileName = ext.isEmpty ? name : "\(name).\(ext)"
        var bundleCandidates: [URL] = []

        if let resURL = mainBundle.resourceURL {
            bundleCandidates.append(resURL.appendingPathComponent(bundleDirName, isDirectory: true))
        }
        bundleCandidates.append(mainBundle.bundleURL.appendingPathComponent(bundleDirName, isDirectory: true))
        if let execURL = mainBundle.executableURL {
            let execDir = execURL.deletingLastPathComponent()
            bundleCandidates.append(execDir.appendingPathComponent(bundleDirName, isDirectory: true))
            let resourcesDir = execDir.deletingLastPathComponent().appendingPathComponent("Resources", isDirectory: true)
            bundleCandidates.append(resourcesDir.appendingPathComponent(bundleDirName, isDirectory: true))
        }

        for bundleURL in bundleCandidates {
            if let url = Bundle(url: bundleURL)?.url(forResource: name, withExtension: ext) {
                return url
            }
            for relative in ["Contents/Resources/\(fileName)", fileName] {
                let candidate = bundleURL.appendingPathComponent(relative)
                if fm.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
        }

        if let execURL = mainBundle.executableURL {
            let directInResources = execURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Resources/\(fileName)")
            if fm.fileExists(atPath: directInResources.path) {
                return directInResources
            }
        }

        if let relative = workspaceRelativePath?.nonEmpty {
            let fallback = URL(fileURLWithPath: currentDirectoryPath).appendingPathComponent(relative)
            if fm.fileExists(atPath: fallback.path) {
                return fallback
            }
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

        if let trimmedCustom = customDirectory.nonEmpty {
            let prefix = trimmedCustom.hasSuffix("/") ? trimmedCustom : trimmedCustom + "/"
            if cnPath.hasPrefix(prefix) {
                return (true, L10n.tr("自定义规则目录"), modDate)
            }
        }
        let userPrefix = userRulesDirectory.path.hasSuffix("/") ? userRulesDirectory.path : userRulesDirectory.path + "/"
        if cnPath.hasPrefix(userPrefix) {
            return (true, L10n.tr("已在线更新"), modDate)
        }
        return (true, L10n.tr("应用内置规则"), modDate)
    }
}
