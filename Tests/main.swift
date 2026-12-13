import Foundation

var failures = 0

func check<T: Equatable>(_ actual: T, _ expected: T, _ name: String) {
    if actual != expected {
        failures += 1
        print("FAIL \(name): expected \(expected), got \(actual)")
    }
}

let defaultDir = "/Users/u/Library/Application Support/Claude"
let personal = Profile(id: "personal", name: "Особистий", dataDir: nil)
let work = Profile(id: "work", name: "Робота", dataDir: "/Users/u/Library/Application Support/Claude-Profiles/work")

// Which data folder a running Claude uses, read from its arguments
check(dataDir(fromArguments: ["/Applications/Claude.app/Contents/MacOS/Claude"], defaultDir: defaultDir), nil, "no flag means default")
check(dataDir(fromArguments: ["Claude", "--user-data-dir=\(work.dataDir!)"], defaultDir: defaultDir), work.dataDir, "flag with spaces in path")
check(dataDir(fromArguments: ["Claude", "--user-data-dir=\(work.dataDir!)/"], defaultDir: defaultDir), work.dataDir, "trailing slash ignored")
check(dataDir(fromArguments: ["Claude", "--user-data-dir=\(defaultDir)"], defaultDir: defaultDir), nil, "explicit default folder is default")

// Launch arguments
check(launchArguments(for: personal), [], "default profile launches without flags")
check(launchArguments(for: work), ["--user-data-dir=\(work.dataDir!)"], "other profile gets its folder")

// Switching: only one Claude may stay open
check(plan(target: work, running: []), SwitchPlan(quit: [], activate: nil), "nothing open: just launch")
check(plan(target: work, running: [Instance(pid: 1, dataDir: nil)]), SwitchPlan(quit: [1], activate: nil), "other open: quit it, then launch")
check(plan(target: work, running: [Instance(pid: 2, dataDir: work.dataDir)]), SwitchPlan(quit: [], activate: 2), "target open: only focus")
check(plan(target: personal, running: [Instance(pid: 1, dataDir: nil), Instance(pid: 2, dataDir: work.dataDir)]),
      SwitchPlan(quit: [2], activate: 1), "both open: quit the other, focus target")

// New profile ids stay unique and safe as folder names
check(makeID(from: "Робота 2", taken: []), "robota-2", "cyrillic name is transliterated")
check(makeID(from: "Work", taken: ["work"]), "work-2", "duplicate id gets a suffix")
check(makeID(from: "../..", taken: []), "profile", "path characters never survive")

// Config round trip, and a broken file is reported rather than overwritten
let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cs-tests-\(UUID().uuidString)")
let file = dir.appendingPathComponent("profiles.json")
let defaults = [personal, work]
check(try! loadProfiles(from: file, defaults: defaults), defaults, "missing file creates defaults")
check(try! loadProfiles(from: file, defaults: []), defaults, "saved file is read back")
try! Data("not json".utf8).write(to: file)
check((try? loadProfiles(from: file, defaults: defaults)) == nil, true, "broken file throws")
check(try! String(contentsOf: file, encoding: .utf8), "not json", "broken file is left untouched")
try? FileManager.default.removeItem(at: dir)

print(failures == 0 ? "All tests passed" : "\(failures) test(s) failed")
exit(failures == 0 ? 0 : 1)
