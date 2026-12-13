import Foundation

/// One Claude account. `dataDir == nil` is Claude's own default folder.
struct Profile: Codable, Equatable {
    var id: String
    var name: String
    var dataDir: String?
}

/// A running Claude.app process and the data folder it was started with.
struct Instance: Equatable {
    var pid: Int32
    var dataDir: String?
}

/// What it takes to leave only the target profile open.
struct SwitchPlan: Equatable {
    var quit: [Int32]
    var activate: Int32?  // nil: the target has to be launched
}

let dataDirFlag = "--user-data-dir="

private func normalized(_ path: String) -> String {
    (path as NSString).standardizingPath
}

func dataDir(fromArguments arguments: [String], defaultDir: String) -> String? {
    guard let flag = arguments.last(where: { $0.hasPrefix(dataDirFlag) }) else { return nil }
    let path = normalized(String(flag.dropFirst(dataDirFlag.count)))
    return path == normalized(defaultDir) ? nil : path
}

func launchArguments(for profile: Profile) -> [String] {
    profile.dataDir.map { [dataDirFlag + $0] } ?? []
}

func matches(_ instance: Instance, _ profile: Profile) -> Bool {
    instance.dataDir.map(normalized) == profile.dataDir.map(normalized)
}

func plan(target: Profile, running: [Instance]) -> SwitchPlan {
    let keep = running.first { matches($0, target) }?.pid
    return SwitchPlan(quit: running.map(\.pid).filter { $0 != keep }, activate: keep)
}

func makeID(from name: String, taken: [String]) -> String {
    let latin = name.applyingTransform(.toLatin, reverse: false)?
        .applyingTransform(.stripDiacritics, reverse: false) ?? name
    let words = latin.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
    let base = words.isEmpty ? "profile" : words.joined(separator: "-")
    var id = base
    var n = 2
    while taken.contains(id) {
        id = "\(base)-\(n)"
        n += 1
    }
    return id
}

func saveProfiles(_ profiles: [Profile], to file: URL) throws {
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
    try encoder.encode(profiles).write(to: file, options: .atomic)
}

/// Creates the file with `defaults` on first run. A broken file throws and is never overwritten.
func loadProfiles(from file: URL, defaults: [Profile]) throws -> [Profile] {
    guard FileManager.default.fileExists(atPath: file.path) else {
        try saveProfiles(defaults, to: file)
        return defaults
    }
    return try JSONDecoder().decode([Profile].self, from: Data(contentsOf: file))
}
