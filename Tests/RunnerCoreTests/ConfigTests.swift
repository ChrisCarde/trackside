import Foundation
import Testing
@testable import RunnerCore

private let sample = #"""
# Mine. Don't touch.
listen_address = "127.0.0.1:9252"
concurrent = 20 # the Mac copes
check_interval = 0

[session_server]
  session_timeout = 1800

[[runners]]
  name = "Mac \"shell\" # 1"
  url = "https://gitlab.example.com"
  id = 9
  limit = 1
  token = "glrt-secret-one"
  executor = "shell"
  pre_build_script = """
limit = 99
[[runners]]
echo "hi"
"""
  environment = ["PATH=/opt/bin:/bin", "LANG=en_US.UTF-8"]

[[runners]]
	name = 'docker'
	url = "https://gitlab.example.com"
	id = 10
	limit=16
	# Cloud Run runs amd64.
	environment = [
	  "A=1", # about A
	  "B=x, y ] #2",
	]
	token = "glrt-secret-two"
	executor = "docker"
	[runners.docker]
	  image = "ruby:3.3"
	  privileged = true
	  cpus   =   "6"   # of 18
	  memory = "8g"
	  pull_policy = ["if-not-present"]
	  [[runners.docker.services]]
	    name = "postgres"
"""#

@Suite struct ConfigTests {
    private func changed(_ key: ConfigFile.Key, _ value: ConfigFile.Value?, in text: String = sample) -> String {
        var file = ConfigFile(text)
        file.set(key, to: value)
        return file.text
    }

    @Test func readsAroundEverythingElse() {
        let file = ConfigFile(sample)
        #expect(file.text == sample)
        #expect(file.runnerCount == 2)
        #expect(file.value(.global("concurrent")) == .integer(20))
        #expect(file.value(.runner(0, "limit")) == .integer(1))
        #expect(file.value(.runner(0, "name")) == .string("Mac \"shell\" # 1"))
        #expect(file.value(.runner(0, "environment")) == .strings(["PATH=/opt/bin:/bin", "LANG=en_US.UTF-8"]))
        #expect(file.value(.runner(1, "name")) == .string("docker"))
        #expect(file.value(.runner(1, "environment")) == .strings(["A=1", "B=x, y ] #2"]))
        #expect(file.value(.runner(1, "docker.cpus")) == .string("6"))
        #expect(file.value(.runner(1, "docker.privileged")) == .boolean(true))
        #expect(file.value(.runner(0, "docker.cpus")) == nil)
        #expect(file.value(.global("limit")) == nil)
    }

    @Test func changesOnlyTheValue() {
        #expect(changed(.global("concurrent"), .integer(8)) == sample.replacing("concurrent = 20 #", with: "concurrent = 8 #"))
        #expect(changed(.runner(0, "limit"), .integer(3)) == sample.replacing("  limit = 1\n", with: "  limit = 3\n"))
        #expect(changed(.runner(1, "limit"), .integer(4)) == sample.replacing("limit=16", with: "limit=4"))
        #expect(changed(.runner(1, "docker.cpus"), .string("4")) == sample.replacing("\"6\"   # of 18", with: "\"4\"   # of 18"))
        #expect(changed(.runner(1, "docker.image"), .string("a\"b\\c")) == sample.replacing("\"ruby:3.3\"", with: #""a\"b\\c""#))
        // And back again, byte for byte.
        #expect(changed(.runner(1, "limit"), .integer(16), in: changed(.runner(1, "limit"), .integer(4))) == sample)
    }

    @Test func addsAndRemovesLines() {
        let added = changed(.runner(0, "output_limit"), .integer(8192))
        #expect(added == sample.replacing("\"LANG=en_US.UTF-8\"]\n", with: "\"LANG=en_US.UTF-8\"]\n  output_limit = 8192\n"))
        #expect(changed(.runner(0, "output_limit"), nil, in: added) == sample)
        let docker = changed(.runner(1, "docker.shm_size"), .integer(5))
        #expect(docker == sample.replacing("[\"if-not-present\"]\n", with: "[\"if-not-present\"]\n\t  shm_size = 5\n"))
        #expect(changed(.global("log_level"), .string("info"))
            == sample.replacing("check_interval = 0\n", with: "check_interval = 0\nlog_level = \"info\"\n"))
        // A table that isn't there yet, and a file without a last line break.
        let bare = "[[runners]]\n  id = 1\n[[runners]]\n  id = 2"
        #expect(changed(.runner(0, "docker.cpus"), .string("2"), in: bare)
            == "[[runners]]\n  id = 1\n  [runners.docker]\n    cpus = \"2\"\n[[runners]]\n  id = 2")
        #expect(changed(.runner(1, "limit"), .integer(3), in: bare) == bare + "\n  limit = 3\n")
        #expect(changed(.global("concurrent"), .integer(3), in: bare) == "concurrent = 3\n" + bare)
    }

    @Test func editsArraysInPlace() {
        func set(_ list: [String]) -> String { changed(.runner(1, "environment"), .strings(list)) }
        #expect(set(["A=2", "B=x, y ] #2"]) == sample.replacing("\"A=1\"", with: "\"A=2\""))
        #expect(set(["A=1", "B=x, y ] #2", "C=3"]) == sample.replacing("] #2\",\n", with: "] #2\",\n\t  \"C=3\",\n"))
        #expect(set(["B=x, y ] #2"]) == sample.replacing("\"A=1\", # about A\n\t  ", with: ""))
        #expect(ConfigFile(set(["A=1"])).value(.runner(1, "environment")) == .strings(["A=1"]))
        #expect(set(["A=1"]).contains("# about A"))
        #expect(ConfigFile(set([])).value(.runner(1, "environment")) == .strings([]))
        #expect(changed(.runner(0, "environment"), .strings(["PATH=/opt/bin:/bin"])).contains("environment = [\"PATH=/opt/bin:/bin\"]\n"))
        #expect(changed(.runner(0, "environment"), .strings(["X=1", "PATH=/opt/bin:/bin", "LANG=en_US.UTF-8"]))
            == sample.replacing("[\"PATH", with: "[\"X=1\", \"PATH"))
        #expect(changed(.runner(0, "environment"), .strings(["X=1"]), in: "[[runners]]\nenvironment = []\n") == "[[runners]]\nenvironment = [\"X=1\"]\n")
    }

    @Test func survivesNonsense() {
        for text in ["", "=", "[", "[[", "a = ", "a = \"", "a = [\"x\\", "a = [", "a = [\"x\"", "a = \"\"\"", "[[runners]]\nlimit", "a = 'x\nb = 1", "\\"] {
            #expect(ConfigFile(text).text == text)
            _ = ConfigFile(text).runnerCount
            _ = changed(.global("a"), .strings(["b"]), in: text)
            _ = changed(.runner(0, "limit"), .integer(1), in: text)
        }
    }

    // MARK: Settings

    @Test func settingsRoundTrip() throws {
        var file = ConfigFile(sample)
        let old = RunnerSettings(file)
        #expect(old.concurrent == 20 && old.checkInterval == 3)
        #expect(old.runners.map(\.label) == ["macOS shell", "Docker"])
        #expect(old.runners[0].docker == nil)
        #expect(old.runners[1].docker == .init(cpus: 6, memory: 8 * 1_073_741_824, image: "ruby:3.3", pullPolicy: ["if-not-present"], privileged: true))
        #expect(!String(describing: old).contains("glrt-"))

        try old.write(to: &file, changedFrom: old)
        #expect(file.text == sample)

        var new = old
        new.concurrent = 12
        new.checkInterval = 10
        new.runners[0].requestConcurrency = 2
        new.runners[1].docker?.cpus = 1.5
        new.runners[1].docker?.memory = 1.5 * 1_073_741_824
        new.runners[1].docker?.privileged = false
        try new.write(to: &file, changedFrom: old)
        #expect(RunnerSettings(file) == new)
        #expect(file.text.contains("cpus   =   \"1.5\"   # of 18") && file.text.contains("memory = \"1536m\""))
        #expect(file.text.contains("glrt-secret-one") && file.text.contains("glrt-secret-two") && file.text.contains("# Mine."))

        // No limit is an empty value, and undoing it restores the line.
        var unlimited = new
        unlimited.runners[1].docker?.memory = nil
        try unlimited.write(to: &file, changedFrom: new)
        #expect(file.text.contains("memory = \"\"") && RunnerSettings(file) == unlimited)
    }

    @Test func findsTheRunnerAgainAfterItMoved() throws {
        let old = RunnerSettings(ConfigFile("[[runners]]\nid = 1\nlimit = 1\n[[runners]]\nid = 2\nlimit = 2\n"))
        var new = old
        new.runners[1].limit = 9
        var moved = ConfigFile("[[runners]]\nid = 2\nlimit = 2\n[[runners]]\nid = 1\nlimit = 1\n")
        try new.write(to: &moved, changedFrom: old)
        #expect(moved.text == "[[runners]]\nid = 2\nlimit = 9\n[[runners]]\nid = 1\nlimit = 1\n")
        var gone = ConfigFile("[[runners]]\nid = 1\n")
        #expect(throws: RunnerSettings.RunnerGone.self) { try new.write(to: &gone, changedFrom: old) }
    }

    /// Old entries have no `id`, so two of them on one server look the same.
    @Test func keepsTwinsApart() throws {
        let text = """
        concurrent = 1
        [[runners]]
          url = "https://h"
          executor = "docker"
          limit = 1
          [runners.docker]
            privileged = false
        [[runners]]
          url = "https://h"
          executor = "docker"
          limit = 2
          environment = ["SECRET=x"]
          [runners.docker]
            privileged = true

        """
        let old = RunnerSettings(ConfigFile(text))
        #expect(Set(old.runners.map(\.id)).count == 2)
        var new = old
        new.concurrent = 4
        var file = ConfigFile(text)
        try new.write(to: &file, changedFrom: old)
        #expect(file.text == text.replacing("concurrent = 1", with: "concurrent = 4"))

        new = old
        new.runners[1].limit = 9
        file = ConfigFile(text)
        try new.write(to: &file, changedFrom: old)
        #expect(file.text == text.replacing("limit = 2", with: "limit = 9"))

        // Once their order may have changed, nothing says which is which.
        let start = text.range(of: "[[runners]]")!.lowerBound, second = text.range(of: "[[runners]]", options: .backwards)!.lowerBound
        let swapped = String(text[..<start] + text[second...] + text[start..<second]), one = String(text[..<start] + text[second...])
        new.runners[0].limit = 5
        for changed in [swapped, one] {
            var file = ConfigFile(changed)
            #expect(throws: (any Error).self) { try new.write(to: &file, changedFrom: old) }
        }
    }

    @Test func dockerSizes() {
        let gigabyte = 1_073_741_824.0
        #expect(RunnerSettings.bytes("8g") == 8 * gigabyte)
        #expect(RunnerSettings.bytes("8GB") == 8 * gigabyte)
        #expect(RunnerSettings.bytes("512m") == gigabyte / 2)
        #expect(RunnerSettings.bytes("1.5g") == 1.5 * gigabyte)
        #expect(RunnerSettings.bytes("1048576") == 1_048_576)
        #expect(RunnerSettings.bytes("") == nil && RunnerSettings.bytes("0") == nil && RunnerSettings.bytes("lots") == nil)
        #expect(RunnerSettings.size(8 * gigabyte) == "8g" && RunnerSettings.size(gigabyte / 2) == "512m")
    }

    @Test func fullHouse() {
        func runner(_ id: Int, limit: Int, cpus: Double? = nil, docker: Bool = true) -> RunnerSettings.Runner {
            var runner = RunnerSettings.Runner()
            (runner.runnerID, runner.limit, runner.executor) = (id, limit, docker ? "docker" : "shell")
            if docker { runner.docker = .init(cpus: cpus, memory: cpus.map { $0 * 1e9 }) }
            return runner
        }
        var settings = RunnerSettings()
        settings.concurrent = 20
        settings.runners = [runner(1, limit: 1, docker: false), runner(2, limit: 16, cpus: 6)]
        var house = FullHouse(settings)
        #expect(house.jobs == 17 && house.dockerJobs == 16 && house.cores == 96 && house.memory == 96e9)
        #expect(FullHouse.hint(settings) == "The runners' limits add up to 17, so no more than 17 jobs run at once.")

        settings.concurrent = 10
        house = FullHouse(settings)
        #expect(house.jobs == 10 && house.cores == 60)
        #expect(FullHouse.hint(settings) == "Docker never reaches its limit of 16, because only 10 jobs can run at once.")

        // The hungriest jobs count first, and no limit means no telling.
        settings.runners = [runner(1, limit: 8, cpus: 1), runner(2, limit: 4, cpus: 6)]
        #expect(FullHouse(settings).cores == 30.0)
        settings.runners[0].limit = 0
        #expect(FullHouse(settings).jobs == 10 && FullHouse.hint(settings) == nil)
        settings.runners[1].docker?.cpus = nil
        #expect(FullHouse(settings).cores == nil)
        settings.runners = [runner(1, limit: 2, docker: false)]
        #expect(FullHouse(settings).cores == 0 && FullHouse(settings).dockerJobs == 0)
    }

    // MARK: Saving

    private func temporaryFile() throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: "runner-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "config.toml")
        try Data(sample.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return url
    }
    private func read(_ url: URL) throws -> String { String(decoding: try Data(contentsOf: url), as: UTF8.self) }
    private func mode(_ url: URL) throws -> Int? { try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }

    @Test func savesPrivatelyWithABackup() async throws {
        let url = try temporaryFile(), folder = url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        let saver = ConfigSaver(url: url) { draft in
            let mode = try FileManager.default.attributesOfItem(atPath: draft.path)[.posixPermissions] as? Int
            return mode == 0o600 ? nil : "readable by others"
        }
        let old = RunnerSettings(ConfigFile(sample))
        var new = old
        new.concurrent = 5
        #expect(try await saver.save(new, changedFrom: old) == new)
        var newer = new
        newer.concurrent = 6
        try await saver.save(newer, changedFrom: new)

        #expect(try read(url) == sample.replacing("concurrent = 20", with: "concurrent = 6"))
        #expect(try read(ConfigSaver.backupURL(for: url)) == sample)
        #expect(try mode(url) == 0o600 && mode(ConfigSaver.backupURL(for: url)) == 0o600)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["config.toml", "config.toml.bak-trackside"])

        // Another time, the copy still is the file from before Trackside.
        var newest = newer
        newest.concurrent = 7
        try await ConfigSaver(url: url) { _ in nil }.save(newest, changedFrom: newer)
        #expect(try read(ConfigSaver.backupURL(for: url)) == sample)
    }

    @Test func keepsTokensOutOfALinkedFolder() async throws {
        let target = try temporaryFile(), shared = target.deletingLastPathComponent(), files = FileManager.default
        let folder = shared.deletingLastPathComponent().appending(path: "runner-tests-link-\(UUID().uuidString)")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { for url in [shared, folder] { try? files.removeItem(at: url) } }
        let link = folder.appending(path: "config.toml")
        try files.createSymbolicLink(at: link, withDestinationURL: target)
        // Left behind by a save that was cut short, and one that may still be under way.
        for (name, age) in [("old", -7200.0), ("new", -5)] {
            let draft = shared.appending(path: ".config.toml.trackside-\(name)")
            try Data("token".utf8).write(to: draft)
            try files.setAttributes([.modificationDate: Date.now.addingTimeInterval(age)], ofItemAtPath: draft.path)
        }
        try await ConfigSaver(url: link) { _ in nil }.edit { $0.set(.global("concurrent"), to: .integer(3)) }
        #expect(try read(target).contains("concurrent = 3") && files.destinationOfSymbolicLink(atPath: link.path) == target.path)
        #expect(try files.contentsOfDirectory(atPath: shared.path).sorted() == [".config.toml.trackside-new", "config.toml"])
        #expect(try read(ConfigSaver.backupURL(for: link)) == sample)
    }

    @Test func savesNothingThatWasNotChecked() {
        #expect(ConfigSaver.isAboutTheFile("FATAL: decoding config: decoding configuration file: toml: line 1: x"))
        #expect(ConfigSaver.isAboutTheFile("FATAL: 1 unknown key(s) found in x:\n  unknown key: y"))
        for text in ["FATAL: Command lint not found.", "", "FATAL: decoding config: decoding configuration file: open x: permission denied"] {
            #expect(!ConfigSaver.isAboutTheFile(text))
        }
    }

    @Test func refusesWhatGitLabRunnerRefuses() async throws {
        let url = try temporaryFile(), folder = url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = RunnerSettings(ConfigFile(sample))
        var new = old
        new.concurrent = 5
        let strict = ConfigSaver(url: url) { try String(contentsOf: $0, encoding: .utf8).contains("concurrent = 5") ? "No." : nil }
        await #expect(throws: ConfigSaver.Refused.self) { try await strict.save(new, changedFrom: old) }
        #expect(try read(url) == sample)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["config.toml"])

        // A complaint the file already had is not a reason to refuse.
        try await ConfigSaver(url: url) { _ in "unknown key" }.save(new, changedFrom: old)
        #expect(try read(url).contains("concurrent = 5"))

        // Changed by something else during the check.
        let busy = ConfigSaver(url: url) { _ in try Data("concurrent = 1\n".utf8).write(to: url); return nil }
        var newer = new
        newer.concurrent = 7
        await #expect(throws: ConfigSaver.Refused.self) { try await busy.save(newer, changedFrom: new) }
        #expect(try read(url) == "concurrent = 1\n")
    }

    @Test func explainsTheProblem() {
        let file = URL(fileURLWithPath: "/tmp/x/.config.toml.trackside-1")
        #expect(ConfigSaver.problem(in: """
        Runtime platform   arch=arm64
        \u{1B}[31;1mFATAL: decoding config: decoding configuration file: toml: line 1 (last key "concurrent"): incompatible types\u{1B}[0;m
        """, file: file) == "toml: line 1 (last key \"concurrent\"): incompatible types")
        #expect(ConfigSaver.problem(in: "FATAL: 1 unknown key(s) found in /tmp/x/.config.toml.trackside-1:\n  unknown key: runners.docker.cpuz", file: file)
            == "1 unknown key(s) found in config.toml: unknown key: runners.docker.cpuz")
        #expect(ConfigSaver.problem(in: "", file: file) == "It gave no reason.")
    }
}
