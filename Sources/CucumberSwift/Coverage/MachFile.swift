//
//  MachFile.swift
//  CucumberSwift
//
//  Shared with CucumberSwiftTesting through the Sources/CucumberSwiftTesting/Coverage symlink, so it
//  uses neither XCTest nor Swift Testing.
//

import Foundation

/// A Mach-O file on disk, or each architecture's slice of a universal one.
struct MachFile {
    /// A 64-bit Mach-O image in the file.
    struct Slice {
        let bytes: Data

        /// The offsets of the load commands, after the 32-byte header.
        private var commands: [Int] {
            guard bytes.count >= 32 else { return [] }
            var offsets = [Int]()
            var offset = 32
            for _ in 0..<u32(16) {
                guard offset + 8 <= bytes.count else { break }
                offsets.append(offset)
                offset += Int(u32(offset + 4))
            }
            return offsets
        }

        var uuid: String? {
            for offset in commands where u32(offset) == 0x1B && offset + 24 <= bytes.count { // LC_UUID
                let start = bytes.startIndex + offset + 8
                let uuid = [UInt8](bytes[start..<(start + 16)])
                return UUID(uuid: (uuid[0], uuid[1], uuid[2], uuid[3], uuid[4], uuid[5], uuid[6], uuid[7],
                                   uuid[8], uuid[9], uuid[10], uuid[11], uuid[12], uuid[13], uuid[14], uuid[15])).uuidString
            }
            return nil
        }

        private func u32(_ offset: Int) -> UInt32 {
            bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
        }

        private func u64(_ offset: Int) -> UInt64 {
            bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self) }
        }

        private func name(_ offset: Int) -> String {
            String(bytes: bytes[(bytes.startIndex + offset)..<(bytes.startIndex + offset + 16)].prefix { $0 != 0 }, encoding: .utf8) ?? ""
        }

        /// The bytes of the section `name` in the segment `segment`, or in any segment with nil. Nil when the image has
        /// no such section, or it is empty.
        func section(segment: String?, name sectionName: String) -> Data? {
            guard let (declared, start) = sectionHeader(segment: segment, name: sectionName) else { return nil }
            // The size is a 64-bit word: compare it with the bytes that follow the start before converting it.
            guard declared > 0, start <= bytes.count, declared <= UInt64(bytes.count - start) else { return nil }
            let length = Int(declared)
            return bytes.subdata(in: (bytes.startIndex + start)..<(bytes.startIndex + start + length))
        }

        /// Whether the image has a section `name` in the segment `segment`, or in any segment with nil, even one that is
        /// empty or whose size and place don't fit in the file.
        func hasSection(segment: String?, name sectionName: String) -> Bool {
            sectionHeader(segment: segment, name: sectionName) != nil
        }

        /// The size and the file offset that the header of the section `name` declares, or nil when it has none.
        private func sectionHeader(segment: String?, name sectionName: String) -> (size: UInt64, start: Int)? {
            for offset in commands where u32(offset) == 0x19 { // LC_SEGMENT_64
                // A truncated file can end inside the command, so read nothing the command doesn't contain.
                let size = Int(u32(offset + 4))
                guard size >= 72, offset + size <= bytes.count else { continue }
                guard segment == nil || name(offset + 8) == segment else { continue }
                for index in 0..<min(Int(u32(offset + 64)), (size - 72) / 80) {
                    let section = offset + 72 + index * 80
                    guard name(section) == sectionName else { continue }
                    return (u64(section + 40), Int(u32(section + 48)))
                }
            }
            return nil
        }
    }

    let slices: [Slice]

    /// The executable files in `folders` and the folders inside them, which may be Mach-O binaries. Leaves out
    /// debug symbols and SwiftPM's folders of intermediate files.
    static func candidates(in folders: [URL]) -> [URL] {
        var found = [URL]()
        var seen = Set<String>()
        let keys: [URLResourceKey] = [.isRegularFileKey, .isExecutableKey, .isDirectoryKey]
        for folder in folders {
            guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in enumerator {
                guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
                if values.isDirectory == true {
                    if ["dSYM", "build", "swiftmodule", "noindex", "xcassets"].contains(url.pathExtension) { enumerator.skipDescendants() }
                    continue
                }
                guard values.isRegularFile == true, values.isExecutable == true,
                      seen.insert(url.resolvingSymlinksInPath().path).inserted else { continue }
                found.append(url)
            }
        }
        return found
    }

    init?(url: URL) {
        guard let bytes = try? Data(contentsOf: url, options: .alwaysMapped), bytes.count >= 8 else { return nil }
        let magic = bytes.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        if magic == 0xFEED_FACF { // MH_MAGIC_64
            slices = [Slice(bytes: bytes)]
            return
        }
        // A universal file's header is big-endian: FAT_MAGIC, or FAT_MAGIC_64 with 64-bit offsets.
        let bigMagic = UInt32(bigEndian: magic)
        guard bigMagic == 0xCAFE_BABE || bigMagic == 0xCAFE_BABF else { return nil }
        let is64 = bigMagic == 0xCAFE_BABF
        func u32(_ offset: Int) -> Int { Int(UInt32(bigEndian: bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) })) }
        func u64(_ offset: Int) -> Int { Int(UInt64(bigEndian: bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self) })) }
        var slices = [Slice]()
        let entrySize = is64 ? 32 : 20
        for index in 0..<u32(4) {
            let entry = 8 + index * entrySize
            guard entry + entrySize <= bytes.count else { break }
            let offset = is64 ? u64(entry + 8) : u32(entry + 8)
            let size = is64 ? u64(entry + 16) : u32(entry + 12)
            guard offset + size <= bytes.count, size >= 32 else { continue }
            let slice = bytes.subdata(in: offset..<(offset + size))
            if slice.withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) }) == 0xFEED_FACF {
                slices.append(Slice(bytes: slice))
            }
        }
        self.slices = slices
    }
}
