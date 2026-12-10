//
//  ProfileCounters.swift
//  CucumberSwift
//
//  Shared with CucumberSwiftTesting through the Sources/CucumberSwiftTesting/Coverage symlink, so it
//  uses neither XCTest nor Swift Testing.
//

import Foundation
#if canImport(MachO) && _pointerBitWidth(_64)
import MachO
#endif

// Not with 32-bit pointers, as on watchOS devices (arm64_32): their images are 32-bit Mach-O, which this code doesn't
// read, and MachO's functions take a 32-bit header there. A watchOS Simulator is arm64, so it is covered.
// The condition is the pointer width, not `arch(arm64_32)`: with `!arch(arm64_32)` on these lines, the Swift
// Package Index's build for generic/platform=watchOS (Xcode 26.4) still failed with the same error in the same
// code (#625), and with `_pointerBitWidth(_64)` it succeeded. This file doesn't show why the architecture check
// misses, so don't change the condition back without building for generic/platform=watchOS.
#if canImport(MachO) && _pointerBitWidth(_64)
/// Reads a loaded 64-bit Mach-O image: its sections, its UUID, and the private symbols in its symbol
/// table, which `dlsym` can't find.
struct MachImage {
    let header: UnsafeRawPointer
    let slide: Int

    var uuid: String? {
        for command in loadCommands where command.load(as: load_command.self).cmd == UInt32(LC_UUID) {
            let uuid = command.load(as: uuid_command.self).uuid
            return UUID(uuid: uuid).uuidString
        }
        return nil
    }

    private var loadCommands: [UnsafeRawPointer] {
        let header = self.header.assumingMemoryBound(to: mach_header_64.self).pointee
        var command = self.header + MemoryLayout<mach_header_64>.size
        var commands = [UnsafeRawPointer]()
        for _ in 0..<header.ncmds {
            commands.append(command)
            command += Int(command.load(as: load_command.self).cmdsize)
        }
        return commands
    }

    /// A fixed-size C string, such as a segment's name, which Swift imports as a tuple of characters.
    private static func name<CString>(of characters: CString) -> String {
        withUnsafeBytes(of: characters) { String(bytes: $0.prefix { $0 != 0 }, encoding: .utf8) ?? "" }
    }

    /// The bytes of a section, or nil if the image has none. A section can be empty and still have an
    /// address, as the bitmap of a binary with no branches does, and the raw profile records it.
    func section(segment: String, name: String, allowsEmpty: Bool = false) -> UnsafeMutableRawBufferPointer? {
        var size: UInt = 0
        let header64 = header.assumingMemoryBound(to: mach_header_64.self)
        guard let start = getsectiondata(header64, segment, name, &size), size > 0 || allowsEmpty else { return nil }
        return UnsafeMutableRawBufferPointer(start: start, count: Int(size))
    }

    /// The address of a symbol in the image's symbol table, local symbols included.
    func localSymbol(_ symbol: String) -> UnsafeRawPointer? {
        var linkEdit: segment_command_64?
        var symtab: symtab_command?
        for command in loadCommands {
            switch command.load(as: load_command.self).cmd {
                case UInt32(LC_SEGMENT_64):
                    let segment = command.load(as: segment_command_64.self)
                    if Self.name(of: segment.segname) == SEG_LINKEDIT { linkEdit = segment }
                case UInt32(LC_SYMTAB):
                    symtab = command.load(as: symtab_command.self)
                default:
                    break
            }
        }
        guard let linkEdit, let symtab,
              let linkEditBase = UnsafeRawPointer(bitPattern: Int(linkEdit.vmaddr) + slide - Int(linkEdit.fileoff)) else { return nil }
        let symbols = linkEditBase + Int(symtab.symoff)
        let strings = (linkEditBase + Int(symtab.stroff)).assumingMemoryBound(to: CChar.self)
        for index in 0..<Int(symtab.nsyms) {
            let entry = symbols.loadUnaligned(fromByteOffset: index * MemoryLayout<nlist_64>.size, as: nlist_64.self)
            // A defined symbol in a section, not a debugging entry.
            guard entry.n_type & UInt8(N_STAB) == 0, entry.n_type & UInt8(N_TYPE) == UInt8(N_SECT),
                  strcmp(strings + Int(entry.n_un.n_strx), symbol) == 0 else { continue }
            return UnsafeRawPointer(bitPattern: Int(entry.n_value) + slide)
        }
        return nil
    }
}
#endif

/// The code coverage counters of the binaries in this process that were built with code coverage.
///
/// The compiler puts counters into every binary it builds with coverage, such as the test bundle, a
/// framework and an app that hosts the tests. Each binary counts only its own code, so CucumberSwift
/// handles each binary on its own.
///
/// A scenario's coverage is what its counters gained while it ran. ``snapshot()`` copies every counter
/// when the scenario starts, and ``writeProfiles(named:in:since:)`` writes the difference when
/// it ends. The counters keep their totals, so the coverage report that Xcode or `swift test` builds at the
/// end of the run is unchanged.
struct ProfileCounters {
    /// A binary built with code coverage: its counters, and the sections the raw profile needs to describe them.
    struct Binary {
        let path: String
        let uuid: String?
        fileprivate let source: Source
        #if canImport(Compression)
        /// The binary's coverage map, which the scores need. Nil when it can't be read, as
        /// ``mapProblem`` says.
        var map: CoverageMap?
        #endif
        /// Why the binary has no coverage map.
        var mapProblem: String?
        /// The same binary in processes that the tests launched, whose counters add to the ones in this process.
        fileprivate var launched = [ProcessProfiles.Binary]()

        /// Whether the binary has a coverage map.
        var mapCanBeRead: Bool {
            #if canImport(Compression)
            return map != nil
            #else
            return false
            #endif
        }

        /// The size of the binary's counters, in bytes.
        var countersSize: Int {
            switch source {
                case .loaded(let loaded): loaded.counters.count
                case .process(let process): process.countersSize
            }
        }

        /// The 64-bit counts of `first` and `second`, added.
        fileprivate static func sum(_ first: [UInt8], _ second: [UInt8]) -> [UInt8] {
            var result = first
            result.withUnsafeMutableBytes { total in
                second.withUnsafeBytes { other in
                    for index in 0..<(total.count / 8) {
                        let added = total.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self)
                            &+ other.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self)
                        total.storeBytes(of: added, toByteOffset: index * 8, as: UInt64.self)
                    }
                }
            }
            return result
        }

        /// Whether `process` is this binary, loaded in this process: the same names section, counters of the same size, and
        /// the same data records, so that another build with the same function names is not taken for it.
        fileprivate func isSameBinary(as process: ProcessProfiles.Binary) -> Bool {
            guard case .loaded(let loaded) = source, loaded.counters.count == process.countersSize else { return false }
            return loaded.names.elementsEqual(process.names)
                && ProcessProfiles.layout(ofRecords: [UInt8](loaded.data)) == process.layout
        }

        /// A copy of the binary's counters now. For a binary in other processes, the sum of its counters in each.
        /// A binary that is loaded here and in a launched process has the sum of both.
        func counts() -> [UInt8] {
            switch source {
                case .loaded(let loaded):
                    var total = [UInt8](loaded.counters)
                    for process in launched {
                        let other = process.counts()
                        guard other.count == total.count else { continue }
                        total = Self.sum(total, other)
                    }
                    return total
                case .process(let process): return process.counts()
            }
        }
    }

    /// Where a binary's counters are.
    fileprivate enum Source {
        /// In a binary loaded in the test process.
        case loaded(LoadedSections)
        /// In the raw profiles that processes the tests launched write as they run.
        case process(ProcessProfiles.Binary)
    }

    /// The sections of a binary loaded in the test process that its raw profile needs.
    fileprivate struct LoadedSections {
        let counters: UnsafeMutableRawBufferPointer
        let data: UnsafeRawBufferPointer
        let names: UnsafeRawBufferPointer
        let bitmap: UnsafeRawBufferPointer
        /// The profile runtime's raw profile version of this binary, as `__llvm_profile_raw_version` holds it.
        let version: UInt64
    }

    /// Every binary's counters at one moment.
    struct Snapshot {
        fileprivate let counts: [[UInt8]]

        /// The copied counters, one array of bytes for each binary.
        var countsForTesting: [[UInt8]] { counts }

        /// The number of binaries it has counters of.
        var binaryCount: Int { counts.count }
    }

    enum WriteError: Error, Equatable {
        case writeFailed(binary: String)
    }

    /// The raw profile version that CucumberSwift writes: the one that Xcode 26's LLVM uses. A binary
    /// built with another version is left out, and listed in ``unsupportedVersions``.
    static let supportedVersion: UInt64 = 10

    /// Whether a binary loaded now was built with code coverage. It only looks for the counters' section,
    /// so it is cheap: `auto` coverage asks it before deciding to measure.
    static var isInstrumented: Bool {
        #if canImport(MachO) && _pointerBitWidth(_64)
        return (0..<_dyld_image_count()).contains { index in
            _dyld_get_image_header(index).map { header in
                // Only 64-bit images, as `loaded()` reads.
                header.pointee.magic == MH_MAGIC_64
                    && MachImage(header: UnsafeRawPointer(header), slide: _dyld_get_image_vmaddr_slide(index))
                        .section(segment: "__DATA", name: "__llvm_prf_cnts") != nil
            } ?? false
        }
        #else
        return false
        #endif
    }

    private(set) var binaries: [Binary]
    /// The raw profile versions of the binaries that were built with code coverage but that
    /// CucumberSwift doesn't write.
    private(set) var unsupportedVersions = [UInt64]()
    /// The raw profiles of the processes that the tests launched, which ``readProcesses()`` reads.
    private(set) var processes: ProcessProfiles?

    /// The binaries loaded now that were built with code coverage. Empty when none was, or on a platform
    /// without Mach-O.
    static func loaded() -> ProfileCounters {
        #if canImport(MachO) && _pointerBitWidth(_64)
        var counters = ProfileCounters(binaries: [])
        for index in 0..<_dyld_image_count() {
            guard let header = _dyld_get_image_header(index), header.pointee.magic == MH_MAGIC_64,
                  let path = _dyld_get_image_name(index).map({ String(cString: $0) }) else { continue }
            let image = MachImage(header: UnsafeRawPointer(header), slide: _dyld_get_image_vmaddr_slide(index))
            guard let cnts = image.section(segment: "__DATA", name: "__llvm_prf_cnts"),
                  let data = image.section(segment: "__DATA", name: "__llvm_prf_data"),
                  let names = image.section(segment: "__DATA", name: "__llvm_prf_names"),
                  let versionAddress = image.localSymbol("___llvm_profile_raw_version") else { continue }
            let version = versionAddress.load(as: UInt64.self)
            guard counters.accept(version: version) else { continue }
            let sections = LoadedSections(
                counters: cnts,
                data: UnsafeRawBufferPointer(data),
                names: UnsafeRawBufferPointer(names),
                bitmap: image.section(segment: "__DATA", name: "__llvm_prf_bits", allowsEmpty: true).map { UnsafeRawBufferPointer($0) }
                    ?? UnsafeRawBufferPointer(start: nil, count: 0),
                version: version
            )
            var binary = Binary(path: path, uuid: image.uuid, source: .loaded(sections))
            #if canImport(Compression)
            if let covmap = image.section(segment: "__LLVM_COV", name: "__llvm_covmap"),
               let covfun = image.section(segment: "__LLVM_COV", name: "__llvm_covfun") {
                do {
                    binary.map = try CoverageMap(covmap: UnsafeRawBufferPointer(covmap),
                                                 covfun: UnsafeRawBufferPointer(covfun),
                                                 data: sections.data,
                                                 counters: UnsafeRawBufferPointer(cnts),
                                                 names: sections.names)
                } catch {
                    binary.mapProblem = "\(URL(fileURLWithPath: path).lastPathComponent): \(error)"
                }
            } else {
                binary.mapProblem = "\(URL(fileURLWithPath: path).lastPathComponent) has no coverage map"
            }
            #else
            binary.mapProblem = "this platform can't read coverage maps"
            #endif
            counters.binaries.append(binary)
        }
        return counters
        #else
        return ProfileCounters(binaries: [])
        #endif
    }

    /// The 64-bit counts in `now` minus those in `before`. A count that went down, which only happens if
    /// the counters were reset meanwhile, is 0.
    static func difference(_ now: [UInt8], minus before: [UInt8]) -> [UInt8] {
        var result = now
        result.withUnsafeMutableBytes { counters in
            before.withUnsafeBytes { then in
                for index in 0..<(counters.count / 8) {
                    let current = counters.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self)
                    let earlier = then.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self)
                    counters.storeBytes(of: current >= earlier ? current - earlier : 0, toByteOffset: index * 8, as: UInt64.self)
                }
            }
        }
        return result
    }

    /// The counts of two gains, one after the other, added for each binary. A binary that only one of them has keeps
    /// its counts.
    static func combined(_ first: [[UInt8]], _ second: [[UInt8]]) -> [[UInt8]] {
        (0..<max(first.count, second.count)).map { index in
            let before = index < first.count ? first[index] : []
            let after = index < second.count ? second[index] : []
            if before.isEmpty { return after }
            if after.isEmpty || after.count != before.count { return before }
            return Binary.sum(before, after)
        }
    }

    init(binaries: [Binary], unsupportedVersions: [UInt64] = []) {
        self.binaries = binaries
        self.unsupportedVersions = unsupportedVersions
    }

    /// Reads the raw profiles of the processes that the tests launched, from now on.
    mutating func readProcesses(_ processes: ProcessProfiles) {
        self.processes = processes
    }

    /// Waits until the processes the tests launched have stopped counting, as ``ProcessProfiles/settle(quiet:interval:limit:)``
    /// does. Does nothing without processes.
    func settleProcesses() {
        processes?.settle()
    }

    /// Adds the binaries that the processes the tests launched have loaded since the last call, and returns their
    /// indices in ``binaries``. A binary that several processes load, or one process loads again after a relaunch, is
    /// one binary, whose counters are the sum of its counters in each.
    mutating func readNewProcessBinaries() -> Range<Int> {
        let first = binaries.count
        guard let processes else { return first..<first }
        for binary in processes.readNewBinaries() {
            // The same binary as one loaded in this process, which is one binary whose counters are the sum, so
            // that it has one profile file and one identity in `coverage merge`.
            if let loaded = binaries.firstIndex(where: { $0.isSameBinary(as: binary) }) {
                binaries[loaded].launched.append(binary)
                continue
            }
            var added = Binary(path: binary.path, uuid: binary.uuid, source: .process(binary))
            #if canImport(Compression)
            added.map = binary.map
            #endif
            added.mapProblem = binary.mapProblem
            binaries.append(added)
        }
        return first..<binaries.count
    }

    /// Whether CucumberSwift writes a binary's raw profile `version`, as `__llvm_profile_raw_version` holds
    /// it: the low bytes hold the version, and the high bits flags for the kind of profile. Remembers a
    /// version that it doesn't write.
    mutating func accept(version: UInt64) -> Bool {
        guard version & 0xFFFF_FFFF == Self.supportedVersion else {
            unsupportedVersions.append(version & 0xFFFF_FFFF)
            return false
        }
        return true
    }

    func snapshot() -> Snapshot {
        Snapshot(counts: binaries.map { $0.counts() })
    }

    /// `base`, with the counters now of each binary added since it. The binaries that `base` has keep its counters, so
    /// that what they gained after it counts toward the interval that starts with it.
    func snapshot(extending base: Snapshot) -> Snapshot {
        Snapshot(counts: base.counts + binaries.dropFirst(base.counts.count).map { $0.counts() })
    }

    /// Writes what each binary's counters gained since `snapshot`, as one `.profraw` file for each binary,
    /// named `<name>-<binary file name>.profraw`, in `folder`. Returns the files' names.
    ///
    /// CucumberSwift writes the raw profile itself, from the binary's sections, and never calls the
    /// profile runtime: the linker can remove the runtime's functions, as Xcode does by default in a
    /// project with dead code stripping on. It works in every mode of the runtime, including the
    /// continuous mode (`%c` in `LLVM_PROFILE_FILE`), and leaves the run's own profile as it is.
    func writeProfiles(named name: String, in folder: URL, since snapshot: Snapshot) throws -> [String] {
        try writeProfiles(named: name, in: folder, counts: differences(since: snapshot))
    }

    /// What each binary's counters gained since `snapshot`, one array of bytes for each binary, empty for a
    /// binary whose counters changed size. A binary added since `snapshot`, from a process that the tests
    /// launched, gained all its counts.
    func differences(since snapshot: Snapshot) -> [[UInt8]] {
        advance(since: snapshot).gain
    }

    /// What each binary's counters gained since `snapshot`, as ``differences(since:)`` returns it, and the counters
    /// that it was worked out from, from one reading. The next interval starts from that reading, so that a counter
    /// that changes while this one is worked out counts toward exactly one of the two.
    func advance(since snapshot: Snapshot) -> (gain: [[UInt8]], end: Snapshot) {
        let end = self.snapshot()
        return (differences(from: snapshot, to: end), end)
    }

    /// What each binary's counters gained between two snapshots, as ``differences(since:)`` returns it.
    func differences(from start: Snapshot, to end: Snapshot) -> [[UInt8]] {
        end.counts.enumerated().map { index, now -> [UInt8] in
            guard index < start.counts.count else { return now }
            let before = start.counts[index]
            return now.count == before.count ? Self.difference(now, minus: before) : []
        }
    }

    /// Writes `counts`, from ``differences(since:)``, as ``writeProfiles(named:in:since:)`` does.
    func writeProfiles(named name: String, in folder: URL, counts: [[UInt8]]) throws -> [String] {
        var files = [String]()
        for (index, (binary, gained)) in zip(binaries, counts).enumerated() where binary.countersSize == gained.count && !gained.isEmpty {
            var file = "\(name)-\(URL(fileURLWithPath: binary.path).lastPathComponent).profraw"
            // Two binaries can have the same file name, such as the apps of two launches, and the second must not
            // overwrite the first.
            var suffix = index
            while files.contains(file) {
                file = "\(name)-\(URL(fileURLWithPath: binary.path).lastPathComponent)-\(suffix).profraw"
                suffix += 1
            }
            let profile = binary.rawProfile(counters: gained)
            do {
                try profile.write(to: folder.appendingPathComponent(file))
            } catch {
                throw WriteError.writeFailed(binary: binary.path)
            }
            files.append(file)
        }
        return files
    }
}

extension ProfileCounters.Binary {
    // swiftlint:disable:next function_parameter_count
    static func rawProfile(version: UInt64,
                           data: [UInt8],
                           counters: [UInt8],
                           bitmap: [UInt8],
                           names: [UInt8],
                           countersDelta: UInt64,
                           bitmapDelta: UInt64,
                           namesAddress: UInt64) -> Data {
        let recordSize = 64
        func padding(_ size: Int) -> Int { (8 - size % 8) % 8 }

        var header = [UInt64](repeating: 0, count: 16)
        header[0] = 0xFF6C_7072_6F66_7281 // "\xFFlprofr\x81"
        header[1] = version
        header[3] = UInt64(data.count / recordSize)
        header[5] = UInt64(counters.count / 8)
        header[7] = UInt64(bitmap.count)
        header[8] = UInt64(padding(bitmap.count))
        header[9] = UInt64(names.count)
        header[10] = countersDelta
        header[11] = bitmapDelta
        header[12] = namesAddress
        header[15] = 2 // The last kind of value that a profile can hold.

        var records = data
        // A record's three counts of value sites, which this profile has no data for, come after its
        // 32-bit counter count at byte 48.
        for record in stride(from: 0, to: records.count - recordSize + 1, by: recordSize) {
            for byte in (record + 52)..<(record + 58) { records[byte] = 0 }
        }

        var profile = Data()
        header.withUnsafeBytes { profile.append(contentsOf: $0) }
        profile.append(contentsOf: records)
        profile.append(contentsOf: counters)
        profile.append(contentsOf: bitmap)
        profile.append(contentsOf: [UInt8](repeating: 0, count: padding(bitmap.count)))
        profile.append(contentsOf: names)
        profile.append(contentsOf: [UInt8](repeating: 0, count: padding(names.count)))
        return profile
    }

    /// The raw profile of `counters`, laid out as the profile runtime lays out its own: a header of 16
    /// 64-bit words, the data records, the counters, the bitmap bytes, and the names, each padded to 8 bytes.
    /// `llvm-profdata` reads it as it reads the runtime's.
    func rawProfile(counters: [UInt8]) -> Data {
        // The bitmap of a binary that is loaded here and in processes: each bit set in any.
        func combinedBitmap(of loaded: ProfileCounters.LoadedSections) -> [UInt8] {
            var bits = [UInt8](loaded.bitmap)
            for process in launched {
                let other = process.bitmap()
                guard other.count == bits.count else { continue }
                for index in bits.indices { bits[index] |= other[index] }
            }
            return bits
        }
        switch source {
            case .loaded(let loaded):
                let address = { (buffer: UnsafeRawBufferPointer) in UInt64(UInt(bitPattern: buffer.baseAddress)) }
                // The counters and the bitmap are located relative to the data, and the names by their address.
                return Self.rawProfile(version: loaded.version,
                                       data: [UInt8](loaded.data),
                                       counters: counters,
                                       bitmap: combinedBitmap(of: loaded),
                                       names: [UInt8](loaded.names),
                                       countersDelta: address(UnsafeRawBufferPointer(loaded.counters)) &- address(loaded.data),
                                       bitmapDelta: loaded.bitmap.baseAddress == nil ? 0 : address(loaded.bitmap) &- address(loaded.data),
                                       namesAddress: address(loaded.names))
            case .process(let process):
                return Self.rawProfile(version: process.version,
                                       data: process.data,
                                       counters: counters,
                                       bitmap: process.bitmap(),
                                       names: process.names,
                                       countersDelta: process.countersDelta,
                                       bitmapDelta: process.bitmapDelta,
                                       namesAddress: process.namesAddress)
        }
    }
}
