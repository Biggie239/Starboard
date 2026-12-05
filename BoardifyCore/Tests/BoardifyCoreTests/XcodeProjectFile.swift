import Foundation

/// The app project's configuration file, for tests that guard its settings.
struct XcodeProjectFile {
    let root: [String: Any]

    init(projectRootURL: URL) throws {
        let url = projectRootURL.appendingPathComponent("Apps/BoardifyApps.xcodeproj/project.xcproj")
        // JSON5 because the format allows trailing commas.
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url), options: .json5Allowed)
        root = object as? [String: Any] ?? [:]
    }

    var projectBuildSettings: [String: Any] {
        root["build-settings"] as? [String: Any] ?? [:]
    }

    var targets: [[String: Any]] {
        root["targets"] as? [[String: Any]] ?? []
    }

    /// The target memberships of the file at `path`, relative to the repository root.
    func membership(ofFileAt path: String) -> [String] {
        let files = root["files"] as? [[String: Any]] ?? []
        return Self.membership(ofFileAt: path, in: files, under: "Apps")
    }

    private static func membership(ofFileAt path: String, in files: [[String: Any]], under folder: String) -> [String] {
        files.flatMap { file -> [String] in
            let filePath = (file["path"] as? String).map {
                URL(fileURLWithPath: folder).appendingPathComponent($0).standardizedFileURL.path
            }
            if let children = file["children"] as? [[String: Any]] {
                return membership(ofFileAt: path, in: children, under: filePath ?? folder)
            }
            guard let filePath, filePath.hasSuffix("/" + path) else { return [] }
            return file["target-membership"] as? [String] ?? []
        }
    }
}
