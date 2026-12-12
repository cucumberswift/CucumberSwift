//
//  ProcessProfiles.swift
//  CucumberSwift
//
//  Shared with CucumberSwiftTesting through the Sources/CucumberSwiftTesting/Coverage symlink, so it
//  uses neither XCTest nor Swift Testing.
//

// swiftlint:disable file_length
import Foundation

/// A raw profile that a process's profile runtime wrote, in continuous mode, as part of a file.
private struct RawProfile {
    static let magic: UInt64 = 0xFF6C_7072_6F66_7281
    static let headerSize = 16 * 8
    static let recordSize = 64

    let version: UInt64
    let data: [UInt8]
    let names: [UInt8]
    /// Where the counters and the bitmap are in the file, and their sizes.
    let countersOffset: Int
    let countersSize: Int
    let bitmapOffset: Int
    let bitmapSize: Int
    let countersDelta: UInt64
    let bitmapDelta: UInt64
    let namesAddress: UInt64
    /// Where the raw profile ends in the file, after its names and their padding.
    let end: Int

    /// The raw profile at `offset` in `bytes`, which start at `base` in the file. Nil when it isn't one, or the file
    /// doesn't hold all of it yet.
    init?(bytes: UnsafeRawBufferPointer, offset: Int, base: Int) {
        guard offset + Self.headerSize <= bytes.count else { return nil }
        func word(_ index: Int) -> UInt64 { bytes.loadUnaligned(fromByteOffset: offset + index * 8, as: UInt64.self) }
        guard word(0) == Self.magic else { return nil }
        let sizes = (0..<16).map { Int(truncatingIfNeeded: word($0)) }
        // The header's words: version, binary IDs' size, data records, padding, counters, padding, bitmap bytes,
        // padding, names' size, then the counters', the bitmap's and the names' places.
        // Each size has to fit in the bytes that follow the header, which also keeps the sums and products below from
        // overflowing, so that a damaged header is rejected instead of ending the run.
        let remaining = bytes.count - offset - Self.headerSize
        guard (2...9).allSatisfy({ sizes[$0] >= 0 && sizes[$0] <= remaining }),
              sizes[3] <= remaining / Self.recordSize,
              sizes[5] <= remaining / 8
        else { return nil }
        let data = offset + Self.headerSize + sizes[2]
        let counters = data + sizes[3] * Self.recordSize + sizes[4]
        let bitmap = counters + sizes[5] * 8 + sizes[6]
        let names = bitmap + sizes[7] + sizes[8]
        let namesEnd = names + sizes[9]
        guard namesEnd <= bytes.count else { return nil }
        version = word(1)
        self.data = [UInt8](bytes[data..<(data + sizes[3] * Self.recordSize)])
        self.names = [UInt8](bytes[names..<namesEnd])
        countersOffset = base + counters
        countersSize = sizes[5] * 8
        bitmapOffset = base + bitmap
        bitmapSize = sizes[7]
        countersDelta = word(10)
        bitmapDelta = word(11)
        namesAddress = word(12)
        end = base + namesEnd + (8 - sizes[9] % 8) % 8
    }
}

/// A checksum of `bytes`. Every byte counts: `Data`'s own hash only looks at the first few.
private func profileChecksum(of bytes: [UInt8]) -> [UInt8] {
    let sum = bytes.reduce(into: UInt64(14_695_981_039_346_656_037)) { $0 = ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    return withUnsafeBytes(of: sum) { Array($0) }
}

/// A process's raw profile file, which its profile runtime adds a raw profile to for each binary built with code
/// coverage that the process loads. Each raw profile starts at a page boundary.
private final class ProfileFile {
    let url: URL
    /// Set when the file can't be opened or read, which `ProcessProfiles` reports.
    private(set) var unreadable = false
    /// Where to look for the next raw profile.
    private var next = 0
    /// The file's size when the raw profile at ``next`` was incomplete, or -1.
    private var incompleteAt = -1
    /// The file's size when it ended with a raw profile that the runtime hadn't finished writing, or nil when it didn't.
    var incompleteSize: Int? { incompleteAt >= 0 ? incompleteAt : nil }

    /// The file isn't kept open between reads, so that a run that launches many processes doesn't use a
    /// descriptor for each of them.
    init(url: URL) {
        self.url = url
        unreadable = !FileManager.default.isReadableFile(atPath: url.path)
    }

    /// `count` bytes at `offset` in the file, or nil if it doesn't hold them.
    func read(at offset: Int, count length: Int) -> [UInt8]? {
        guard length >= 1 else { return [] }
        let descriptor = open(url.path, O_RDONLY)
        guard descriptor >= 0 else {
            unreadable = true
            return nil
        }
        defer { close(descriptor) }
        var bytes = [UInt8](repeating: 0, count: length)
        let read = bytes.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, length, off_t(offset)) }
        if read < 0 { unreadable = true }
        return read == length ? bytes : nil
    }

    /// A checksum and the size of the bytes after the last raw profile that was read, which a process may still be
    /// writing, or which hold a raw profile that no one has read yet. Empty when there are none.
    func unreadChecksum() -> [UInt8] {
        var info = stat()
        // At most a megabyte: a profile that is still being written changes the file's size too, which is also compared.
        guard stat(url.path, &info) == 0, Int(info.st_size) > next,
              let bytes = read(at: next, count: min(Int(info.st_size) - next, 1_048_576)) else { return [] }
        return profileChecksum(of: bytes) + withUnsafeBytes(of: bytes.count) { Array($0) }
    }

    /// The raw profiles added to the file since the last call.
    func readNewProfiles() -> [RawProfile] {
        var info = stat()
        guard stat(url.path, &info) == 0 else {
            unreadable = true
            return []
        }
        let size = Int(info.st_size)
        // A raw profile that was incomplete at this size is not read again until the file grows.
        guard size > next, size != incompleteAt, let bytes = read(at: next, count: size - next) else { return [] }
        let base = next
        var profiles = [RawProfile]()
        incompleteAt = -1
        bytes.withUnsafeBytes { bytes in
            // The smallest page size, so that a raw profile is found whatever the page size of the process.
            let page = 4_096
            var offset = 0
            while offset + RawProfile.headerSize <= bytes.count {
                if bytes.loadUnaligned(fromByteOffset: offset, as: UInt64.self) == RawProfile.magic {
                    guard let profile = RawProfile(bytes: bytes, offset: offset, base: base) else {
                        // The runtime is still writing it.
                        incompleteAt = size
                        break
                    }
                    profiles.append(profile)
                    offset = (profile.end - base + page - 1) / page * page
                    next = base + offset
                } else {
                    offset += page
                    if offset > bytes.count { break }
                    next = base + offset
                }
            }
        }
        return profiles
    }
}

/// The code coverage counters of processes that the tests launch, such as an app under UI test, or a host
/// app that loads a plugin built with code coverage.
///
/// A test launches the process with ``environment(name:)``, which sets `LLVM_PROFILE_FILE` to a file in
/// ``folder``, named after the process and its process ID, in continuous mode (`%c`). The profile runtime of
/// each binary in that process that was built with code coverage then adds a raw profile to the file, and keeps
/// its counters in the file up to date while the process runs. A binary that the process loads later, such as a
/// plugin bundle, adds its raw profile when it loads.
///
/// The raw profile doesn't say which binary it is from, so CucumberSwift finds the binary by its names section,
/// which the raw profile copies, in the build folders: the folders that hold the test bundle, the folders that
/// Xcode names in `__XCODE_BUILT_PRODUCTS_DIR_PATHS`, and the folders the test gives. It reads the binary's
/// coverage map from that file.
final class ProcessProfiles {
    /// A binary built with code coverage that processes the tests launched loaded, and its raw profile in each
    /// of those processes' files.
    final class Binary {
        let path: String
        let uuid: String?
        /// The raw profile version, as the raw profile's header gives it.
        let version: UInt64
        /// The binary's data records and names, as its first raw profile holds them.
        let data: [UInt8]
        let names: [UInt8]
        let countersSize: Int
        let bitmapSize: Int
        /// Where the counters and the bitmap are, from the raw profile's header: relative to the data records, as
        /// `llvm-profdata` reads them.
        let countersDelta: UInt64
        let bitmapDelta: UInt64
        let namesAddress: UInt64
        /// The data records, without the words that depend on where the process loaded the binary, so that two raw
        /// profiles of the same build compare equal.
        let layout: [UInt8]
        #if canImport(Compression)
        var map: CoverageMap?
        #endif
        var mapProblem: String?
        fileprivate var launches = [Launch]()

        fileprivate init(path: String, uuid: String?, profile: RawProfile) {
            self.path = path
            self.uuid = uuid
            version = profile.version
            data = profile.data
            names = profile.names
            countersSize = profile.countersSize
            bitmapSize = profile.bitmapSize
            countersDelta = profile.countersDelta
            bitmapDelta = profile.bitmapDelta
            namesAddress = profile.namesAddress
            layout = ProcessProfiles.layout(ofRecords: profile.data)
        }

        /// The binary's counters now: the sum of its counters in each process that loaded it.
        func counts() -> [UInt8] {
            var total = [UInt8](repeating: 0, count: countersSize)
            for launch in launches {
                guard let counts = launch.file.read(at: launch.countersOffset, count: countersSize) else { continue }
                let counted = launch.counted
                total.withUnsafeMutableBytes { total in
                    counts.withUnsafeBytes { counts in
                        for index in 0..<(countersSize / 8) {
                            var added = counts.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self)
                            if let counted, counted.count == countersSize {
                                added &-= counted.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self) }
                            }
                            let sum = total.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self) &+ added
                            total.storeBytes(of: sum, toByteOffset: index * 8, as: UInt64.self)
                        }
                    }
                }
            }
            return total
        }

        /// The binary's bitmap bytes now: each bit set in any process that loaded it.
        func bitmap() -> [UInt8] {
            var bits = [UInt8](repeating: 0, count: bitmapSize)
            for launch in launches {
                guard let read = launch.file.read(at: launch.bitmapOffset, count: bitmapSize) else { continue }
                for index in bits.indices { bits[index] |= read[index] }
            }
            return bits
        }
    }

    /// What a binary is searched for by: its names, and its data records without the addresses. Two builds with the same
    /// names can differ in their records.
    private struct ProfileKey: Hashable {
        let names: [UInt8]
        let layout: [UInt8]
    }

    /// A raw profile that matched no binary yet.
    private struct Unmatched {
        let file: ProfileFile
        let profile: RawProfile
    }

    /// A raw profile of the binary in one process's file.
    fileprivate struct Launch {
        let file: ProfileFile
        let countersOffset: Int
        let bitmapOffset: Int
        /// The counters that the raw profile already had when it was matched to its binary after the search folders
        /// grew. They come from work done before then, so no later interval counts them.
        var counted: [UInt8]?
    }

    /// The start of the problem that a raw profile matches no binary, which is removed once every one matches.
    private static let unreadableBaseline = "a process that the tests launched has counters that can't be read, so its code isn't scored"
    private static let incompleteProfile = " is incomplete at"
    private static let missingBinary = "a process that the tests launched has a binary built with code coverage that isn't in"

    /// The folder the processes write their raw profiles in.
    let folder: URL
    /// Why some code in the processes isn't measured, each said once.
    private(set) var problems = [String]()
    private let lock = NSLock()
    private var searchFolders = [URL]()
    private var files = [String: ProfileFile]()
    /// The binaries read so far, and the raw profiles that matched no binary, by their names section.
    private var binaries = [[UInt8]: Binary]()
    private var unmatched = [Unmatched]()
    private var unmatchedNames = Set<ProfileKey>()
    /// The raw profiles that matched a binary, whose counters the processes had before they were matched couldn't be
    /// read yet, which is tried again each time the processes are read.
    private var unbaselined = [Unmatched]()
    /// How many files have been read, which a test checks to see that a poll stopped at its deadline.
    var readFileCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return files.count
    }

    /// The raw profiles that were read and not matched yet, because a poll reached its deadline, with whether each was kept
    /// before.
    private var deferred = [(item: Unmatched, retried: Bool)]()
    /// The binaries read since the last call of ``readNewBinaries()``.
    private var discovered = [Binary]()
    private var retryUnmatched = false
    private var candidates: [URL]?

    /// The folders CucumberSwift searches for the processes' binaries by default: those that hold the test bundle
    /// and the binaries loaded in the test process, and those that Xcode names in `__XCODE_BUILT_PRODUCTS_DIR_PATHS`.
    static func buildFolders(binaries: [String],
                             environment: [String: String] = ProcessInfo.processInfo.environment,
                             mainBundlePath: String = Bundle.main.bundlePath) -> [URL] {
        var folders = [URL]()
        func add(_ url: URL) {
            let resolved = url.resolvingSymlinksInPath()
            if !folders.contains(resolved) { folders.append(resolved) }
        }
        for path in environment["__XCODE_BUILT_PRODUCTS_DIR_PATHS"]?.split(separator: ":") ?? [] {
            add(URL(fileURLWithPath: String(path), isDirectory: true))
        }
        // The main bundle, such as a UI test runner, only when it is a bundle: `swift test` runs the tests with the
        // `xctest` tool, which is inside Xcode.
        let main = mainBundlePath
        // The test bundles that are loaded count too, so that a test bundle built without code coverage still has its
        // folder searched, where a plugin that the tests launch with is built.
        let testBundles = Bundle.allBundles.map(\.bundlePath).filter { $0.hasSuffix(".xctest") }
        let bundles = binaries + testBundles + (main.hasSuffix(".app") || main.hasSuffix(".xctest") ? [main] : [])
        for path in bundles {
            // The folder that holds the test bundle or the app, such as `.build/debug` for a SwiftPM test bundle, or
            // `Build/Products/Debug` for a UI test runner that Xcode builds.
            let components = URL(fileURLWithPath: path).pathComponents
            guard let bundle = components.firstIndex(where: { $0.hasSuffix(".xctest") || $0.hasSuffix(".app") }), bundle > 0 else { continue }
            add(URL(fileURLWithPath: "/" + components[1..<bundle].joined(separator: "/"), isDirectory: true))
        }
        for folder in simulatorAppFolders(runner: main) { add(folder) }
        return folders
    }

    /// The folders of the other apps installed on the iOS Simulator that runs the UI test runner at `runner`. Xcode
    /// installs the runner and the app under test in folders next to each other, such as
    /// `Containers/Bundle/Application/<ID>/Greeter.app`, and builds neither in the products folder that the runner
    /// is in.
    static func simulatorAppFolders(runner: String) -> [URL] {
        let installed = URL(fileURLWithPath: runner).deletingLastPathComponent().deletingLastPathComponent()
        guard installed.path.hasSuffix("/Containers/Bundle/Application") else { return [] }
        let own = URL(fileURLWithPath: runner).deletingLastPathComponent().resolvingSymlinksInPath()
        let folders = (try? FileManager.default.contentsOfDirectory(at: installed, includingPropertiesForKeys: nil)) ?? []
        return folders.map { $0.resolvingSymlinksInPath() }.filter { $0 != own }
    }

    init(folder: URL) {
        self.folder = folder
    }

    /// The value of `LLVM_PROFILE_FILE` for a process named `name`: a file in ``folder`` named after the process
    /// and its process ID, so that a relaunched process doesn't reset the counts of the process before it, in
    /// continuous mode.
    func profileFile(name: String) -> String {
        let safeName = String(name.map { $0 == "/" || $0 == "%" || $0 == ":" ? "_" : $0 })
        return folder.appendingPathComponent("\(safeName.isEmpty ? "process" : safeName)-%p%c.profraw").path
    }

    /// Adds `folders` to the folders searched for the binaries of the processes' raw profiles.
    func search(_ folders: [URL]) {
        lock.lock()
        defer { lock.unlock() }
        for folder in folders where !searchFolders.contains(folder) {
            searchFolders.append(folder)
            candidates = nil
            retryUnmatched = true
        }
    }

    /// Reads the raw profiles the processes added to their files since the last call, and returns the binaries
    /// that none of the earlier ones was from. A raw profile of a binary read before adds to that binary's counts.
    /// A raw profile that matched no binary is tried again when ``search(_:)`` adds a folder.
    func readNewBinaries() -> [Binary] {
        lock.lock()
        defer { lock.unlock() }
        readFiles()
        defer { discovered = [] }
        return discovered
    }

    /// Reads the raw profiles in the files that no one has read yet, with the lock held. The binaries that none of the
    /// earlier ones was from wait in `discovered` for the next call of ``readNewBinaries()``.
    /// With `expired`, it stops before each file once that returns true, so that a poll doesn't pass a deadline: the
    /// files it didn't read are read at the next call.
    private func readFiles(expired: () -> Bool = { false }) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        // Each raw profile with whether it was kept before: what its process counted until now belongs to no interval
        // that is still open.
        var incoming = deferred
        deferred = []
        if retryUnmatched {
            retryUnmatched = false
            incoming = unmatched.map { ($0, true) }
            unmatched = []
            unmatchedNames = []
        }
        incoming += unbaselined.map { ($0, true) }
        unbaselined = []
        for name in names.sorted() where name.hasSuffix(".profraw") {
            if expired() { break }
            let file: ProfileFile
            if let known = files[name] {
                file = known
            } else {
                file = ProfileFile(url: folder.appendingPathComponent(name))
                files[name] = file
            }
            incoming += file.readNewProfiles().map { (Unmatched(file: file, profile: $0), false) }
        }
        for (item, retried) in incoming {
            // The raw profiles that the deadline leaves are matched at the next call.
            if expired() {
                deferred.append((item, retried))
                continue
            }
            if let binary = place(item, retried: retried) { discovered.append(binary) }
        }
        if unmatched.isEmpty, deferred.isEmpty { problems.removeAll { $0.hasPrefix(Self.missingBinary) } }
        if unbaselined.isEmpty { problems.removeAll { $0 == Self.unreadableBaseline } }
        for file in files.values where file.unreadable {
            note("the file \(file.url.lastPathComponent) of a process that the tests launched can't be read, so its code isn't measured")
        }
        problems.removeAll { $0.contains(Self.incompleteProfile) }
        for file in files.values {
            guard let size = file.incompleteSize else { continue }
            note("the file \(file.url.lastPathComponent) of a process that the tests launched ends with a raw profile that\(Self.incompleteProfile) \(size) bytes,"
                + " so its code isn't measured")
        }
    }

    /// Waits until the processes' counters have not changed for `quiet` seconds, or `limit` seconds have passed.
    /// A process can keep working after the step that started the work returns, as an app does after a UI step, and
    /// the work then counts toward that step and its scenario, not the next one. A process that never stops counting,
    /// such as one with a timer, is read at `limit`. Work that starts later than `quiet` after the step still counts
    /// toward whatever is reading when it happens. `now` and `sleep` are the clock and the wait between two readings,
    /// and `afterFirstReading` runs once, after the first reading of the counters, which lets a test control the time
    /// and change the counters at a known moment. Returns whether it saw the counters change.
    @discardableResult
    func settle(quiet: TimeInterval = 0.1,
                interval: TimeInterval = 0.02,
                limit: TimeInterval = 1,
                now: () -> Date = Date.init,
                sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
                afterFirstReading: () -> Void = {}) -> Bool {
        let deadline = now().addingTimeInterval(limit)
        var last = fingerprint { now() >= deadline } ?? []
        afterFirstReading()
        var changed = now()
        var sawChange = false
        while now() < deadline, now().timeIntervalSince(changed) < quiet {
            sleep(max(0, min(interval, deadline.timeIntervalSince(now()))))
            // The deadline passed while waiting: the caller reads the counters now.
            if now() >= deadline { break }
            // Nil when the deadline passed during the reading, which the caller then takes its own reading after.
            guard let reading = fingerprint(expired: { now() >= deadline }) else { break }
            if reading != last {
                last = reading
                changed = now()
                sawChange = true
            }
        }
        return sawChange
    }

    /// The binary that `profile` is from, with its coverage map, or nil when no binary in the build folders is.
    private func binary(of profile: RawProfile) -> Binary? {
        if candidates == nil {
            candidates = MachFile.candidates(in: searchFolders)
        }
        for url in candidates ?? [] {
            guard let file = MachFile(url: url) else { continue }
            for slice in file.slices where Self.isBuild(of: profile, slice) {
                let binary = Binary(path: url.path, uuid: slice.uuid, profile: profile)
                #if canImport(Compression)
                if let covmap = slice.section(segment: "__LLVM_COV", name: "__llvm_covmap"),
                   let covfun = slice.section(segment: "__LLVM_COV", name: "__llvm_covfun") {
                    do {
                        binary.map = try Data(covmap).withUnsafeBytes { covmap in
                            try Data(covfun).withUnsafeBytes { covfun in
                                try profile.data.withUnsafeBytes { data in
                                    try profile.names.withUnsafeBytes { names in
                                        try CoverageMap(covmap: covmap,
                                                        covfun: covfun,
                                                        data: data,
                                                        countersDelta: Int(truncatingIfNeeded: profile.countersDelta),
                                                        countersSize: profile.countersSize,
                                                        names: names)
                                    }
                                }
                            }
                        }
                    } catch {
                        binary.mapProblem = "\(url.lastPathComponent): \(error)"
                    }
                } else {
                    binary.mapProblem = "\(url.lastPathComponent) has no coverage map"
                }
                #else
                binary.mapProblem = "this platform can't read coverage maps"
                #endif
                return binary
            }
        }
        let folders = searchFolders.map(\.path).joined(separator: ", ")
        note("\(Self.missingBinary) \(folders.isEmpty ? "any build folder" : folders),"
            + " so its code isn't measured. Pass the folder that contains it to Cucumber.coverageEnvironment(forProcess:binariesIn:)")
        return nil
    }

    private func note(_ problem: String) {
        if !problems.contains(problem) { problems.append(problem) }
    }
}

// Matching a raw profile to its binary.
extension ProcessProfiles {
    /// `records`, a raw profile's data records, with the function and values pointers zeroed: each record's words
    /// at byte 32 to 47 hold addresses in the process, which differ between processes. The rest, such as the name
    /// reference, the function hash, the counters' place and their number, is the same in every process that loads
    /// the same build.
    static func layout(ofRecords records: [UInt8]) -> [UInt8] {
        var normalized = records
        var record = 0
        while record + RawProfile.recordSize <= normalized.count {
            for index in (record + 32)..<(record + 48) { normalized[index] = 0 }
            record += RawProfile.recordSize
        }
        return normalized
    }

    /// Whether `slice` is the build that wrote `profile`: it has the same names and the same data records. Two builds can have the same function names and the same total counters but different function
    /// hashes or counter places, and their coverage maps are not interchangeable.
    private static func isBuild(of profile: RawProfile, _ slice: MachFile.Slice) -> Bool {
        guard slice.section(segment: nil, name: "__llvm_prf_names").map({ $0.elementsEqual(profile.names) }) == true else { return false }
        // A build whose records can't be read, because it has no data section or declares a size that doesn't fit in the
        // file, is not the profile's.
        guard let records = slice.section(segment: nil, name: "__llvm_prf_data") else { return false }
        return layout(ofRecords: [UInt8](records)) == layout(ofRecords: profile.data)
    }

    /// Adds the raw profile in `item` to the binary it is from, and returns that binary if none of the earlier ones was.
    /// A profile that no binary matches is kept to try again. With `retried`, the profile was kept before, and what the
    /// process counted until now belongs to no interval that is still open.
    private func place(_ item: Unmatched, retried: Bool) -> Binary? {
        let profile = item.profile
        // Before either way of finding the binary, so that a profile of an unsupported version never adds to the
        // counters of a binary that has the same names.
        guard isSupported(profile) else {
            unmatched.append(item)
            return nil
        }
        var launch = Launch(file: item.file, countersOffset: profile.countersOffset, bitmapOffset: profile.bitmapOffset)
        let known = binaries[profile.names]
        let key = ProfileKey(names: profile.names, layout: ProcessProfiles.layout(ofRecords: profile.data))
        guard known != nil || !unmatchedNames.contains(key), let binary = known ?? binary(of: profile) else {
            unmatchedNames.insert(key)
            unmatched.append(item)
            return nil
        }
        if known != nil, binary.countersSize != profile.countersSize || binary.layout != ProcessProfiles.layout(ofRecords: profile.data) {
            note("a process that the tests launched ran a binary whose functions or code coverage counters differ from another binary"
                + " with the same names, so its code isn't scored (the counters differ in size or in place)")
            return nil
        }
        if retried {
            // Without the baseline, what the process counted before now would count as new work: try again later.
            guard let counted = item.file.read(at: profile.countersOffset, count: profile.countersSize) else {
                note(Self.unreadableBaseline)
                unbaselined.append(item)
                return nil
            }
            launch.counted = counted
            if counted.contains(where: { $0 != 0 }) {
                note("a process that the tests launched ran code before CucumberSwift found its binary, and that code isn't scored")
            }
        }
        binary.launches.append(launch)
        if known != nil { return nil }
        binaries[profile.names] = binary
        return binary
    }

    /// Whether CucumberSwift reads the version of `profile`. Notes the version when it doesn't.
    private func isSupported(_ profile: RawProfile) -> Bool {
        guard profile.version & 0xFFFF_FFFF == ProfileCounters.supportedVersion else {
            note("a process that the tests launched has a binary whose profile format is version \(profile.version & 0xFFFF_FFFF),"
                + " and CucumberSwift reads version \(ProfileCounters.supportedVersion), the one of Xcode 26")
            return false
        }
        return true
    }

    /// What changes when a process does work or loads a binary: the sizes of the processes' files, the bytes that no
    /// one has read yet, and the counters of the raw profiles that were read. It reads those counters, not the whole
    /// files, so that a poll takes time in proportion to the counters and not to every file in the folder.
    private func fingerprint(expired: () -> Bool) -> [[UInt8]]? {
        lock.lock()
        defer { lock.unlock() }
        // Reads each file's new raw profiles first, so that a poll doesn't hash a file that is complete.
        readFiles(expired: expired)
        if expired() { return nil }
        var parts = [[UInt8]]()
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() {
            if expired() { return nil }
            var info = stat()
            let size = stat(folder.appendingPathComponent(name).path, &info) == 0 ? Int(info.st_size) : -1
            parts.append(withUnsafeBytes(of: size) { Array($0) })
            // A raw profile that the process is still writing.
            if let file = files[name] { parts.append(file.unreadChecksum()) }
        }
        // A raw profile that no binary matched yet has counters that change without its file growing.
        for item in unmatched + unbaselined {
            if expired() { return nil }
            let counters = item.file.read(at: item.profile.countersOffset, count: item.profile.countersSize) ?? []
            parts.append(profileChecksum(of: counters))
        }
        return parts + binaries.values.map { $0.counts() }
    }
}

// TEMPORARY (#632): what the raw profiles of the processes hold and which binaries CucumberSwift matches them against.
// Printed when CUCUMBER_COVERAGE_DEBUG is set. Removed before the pull request is ready.
extension ProcessProfiles {
    func debugReport() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        var lines = ["debug: search folders \(searchFolders.map(\.path))"]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names.sorted() where name.hasSuffix(".profraw") {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else {
                lines.append("debug: \(name) can't be read")
                continue
            }
            lines.append("debug: \(name) \(data.count) bytes")
            data.withUnsafeBytes { bytes in
                var offset = 0
                while offset + RawProfile.headerSize <= bytes.count {
                    guard bytes.loadUnaligned(fromByteOffset: offset, as: UInt64.self) == RawProfile.magic else {
                        offset += 4_096
                        continue
                    }
                    let header = (0..<14).map { bytes.loadUnaligned(fromByteOffset: offset + $0 * 8, as: UInt64.self) }
                    let parsed = RawProfile(bytes: bytes, offset: offset, base: 0)
                    var sum: UInt64 = 0
                    var nonzero = 0
                    if let parsed, parsed.countersOffset + parsed.countersSize <= bytes.count {
                        for index in 0..<(parsed.countersSize / 8) {
                            let value = bytes.loadUnaligned(fromByteOffset: parsed.countersOffset + index * 8, as: UInt64.self)
                            sum &+= value
                            if value != 0 { nonzero += 1 }
                        }
                    }
                    lines.append("debug:   at \(offset): version \(header[1]), binary IDs \(header[2]) bytes, data records \(header[3]),"
                        + " counters \(header[5]), bitmap bytes \(header[7]), names \(header[9]) bytes, complete \(parsed != nil),"
                        + " counter sum \(sum), nonzero counters \(nonzero),"
                        + " names checksum \(parsed.map { profileChecksum(of: $0.names).map { String($0, radix: 16) }.joined() } ?? "-")")
                    offset = parsed.map { ($0.end + 4_095) / 4_096 * 4_096 } ?? offset + 4_096
                }
            }
        }
        let candidates = MachFile.candidates(in: searchFolders)
        lines.append("debug: \(candidates.count) candidate binaries")
        for url in candidates {
            guard let file = MachFile(url: url) else { continue }
            for slice in file.slices {
                let section = { (name: String) in slice.section(segment: nil, name: name) }
                guard section("__llvm_prf_names") != nil || section("__llvm_prf_data") != nil || section("__llvm_prf_cnts") != nil else { continue }
                lines.append("debug: \(url.path) uuid \(slice.uuid ?? "-"), names \(section("__llvm_prf_names")?.count ?? -1) bytes,"
                    + " data \(section("__llvm_prf_data")?.count ?? -1) bytes, counters \(section("__llvm_prf_cnts")?.count ?? -1) bytes,"
                    + " names checksum \(section("__llvm_prf_names").map { profileChecksum(of: [UInt8]($0)).map { String($0, radix: 16) }.joined() } ?? "-")")
            }
        }
        return lines
    }
}
