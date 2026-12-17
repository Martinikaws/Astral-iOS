// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: base/extensions/Package.kt.
// Pure Swift + CryptoKit + Apple Compression framework (iOS 15.0+ / macOS 12+).

#if canImport(Compression)
import Compression
#endif
import CryptoKit
import Foundation

/// Errors thrown when inspecting or unpacking an extension `.zip` / `.mext` or theme `.json`.
public enum ExtensionPackageError: Error, Equatable, Sendable {
    case tooLarge(String)
    case tooManyEntries(Int)
    case unsafePath(String)
    case malformedArchive(String)
    case unsupportedCompression(UInt16)
    case checksumMismatch(String)
    case missingRequiredFile(String)
    case unexpectedFiles([String])
    case invalidManifest([String])
    case notAThemeManifest
}

/// Validated, unpacked extension or custom theme package ready for installation or preview.
public struct ExtensionPackage: Equatable, Sendable {
    public static let maxZipBytes = 2 * 1024 * 1024
    public static let maxScriptBytes = 1024 * 1024
    public static let maxIconBytes = 256 * 1024
    public static let maxEntries = 30
    public static let allowedAuxFiles: Set<String> = [
        "manifest.json", "icon.png", "LICENSE", "LICENSE.txt", "README.md",
    ]

    public let manifest: ExtensionManifest
    public let manifestJSON: String
    public let script: String
    public let iconData: Data?
    public let packageSHA256: String
    public let scriptSHA256: String

    public init(
        manifest: ExtensionManifest,
        manifestJSON: String,
        script: String,
        iconData: Data?,
        packageSHA256: String,
        scriptSHA256: String
    ) {
        self.manifest = manifest
        self.manifestJSON = manifestJSON
        self.script = script
        self.iconData = iconData
        self.packageSHA256 = packageSHA256
        self.scriptSHA256 = scriptSHA256
    }

    /// Reads, decompresses, and validates an Astral extension/theme ZIP (`.zip` / `.mext`).
    public static func read(zipData: Data) throws -> ExtensionPackage {
        guard zipData.count <= maxZipBytes else {
            throw ExtensionPackageError.tooLarge("package larger than \(maxZipBytes / 1024 / 1024) MB")
        }
        let files = try ExtensionZipArchive.extractFiles(
            from: zipData,
            maxEntries: maxEntries,
            maxEntryBytes: maxScriptBytes + 1
        )
        guard let manifestBytes = files["manifest.json"],
              let manifestText = String(data: manifestBytes, encoding: .utf8) else {
            throw ExtensionPackageError.missingRequiredFile("no manifest.json at the root of the package")
        }
        let manifest: ExtensionManifest
        do {
            manifest = try JSONDecoder().decode(ExtensionManifest.self, from: manifestBytes)
        } catch {
            throw ExtensionPackageError.invalidManifest(["manifest.json: \(error.localizedDescription)"])
        }
        let problems = manifest.problems()
        guard problems.isEmpty else {
            throw ExtensionPackageError.invalidManifest(problems)
        }
        guard let scriptBytes = files[manifest.main] else {
            throw ExtensionPackageError.missingRequiredFile("\(manifest.main) (main) is not in the package")
        }
        guard scriptBytes.count <= maxScriptBytes else {
            throw ExtensionPackageError.tooLarge("\(manifest.main) larger than 1 MB")
        }
        guard let scriptText = String(data: scriptBytes, encoding: .utf8) else {
            throw ExtensionPackageError.malformedArchive("\(manifest.main) is not valid UTF-8")
        }

        let iconName = manifest.icon ?? "icon.png"
        if manifest.icon != nil && files[iconName] == nil {
            throw ExtensionPackageError.missingRequiredFile("\(iconName) (icon) is not in the package")
        }
        let iconBytes = files[iconName]
        if let iconBytes, iconBytes.count > maxIconBytes {
            throw ExtensionPackageError.tooLarge("\(iconName) larger than 256 KB")
        }

        var allowed = allowedAuxFiles
        allowed.insert(manifest.main)
        allowed.insert(iconName)
        let extra = files.keys.filter { !allowed.contains($0) }.sorted()
        guard extra.isEmpty else {
            throw ExtensionPackageError.unexpectedFiles(extra)
        }

        return ExtensionPackage(
            manifest: manifest,
            manifestJSON: manifestText,
            script: scriptText,
            iconData: iconBytes,
            packageSHA256: sha256Hex(zipData),
            scriptSHA256: sha256Hex(Data(scriptText.utf8))
        )
    }

    /// Reads a standalone Custom Theme `manifest.json` (must declare `ui.style` and `ui`, with no non-style actions).
    public static func readThemeJSON(_ data: Data) throws -> ExtensionPackage {
        guard data.count <= maxScriptBytes else {
            throw ExtensionPackageError.tooLarge("theme JSON larger than 1 MB")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw ExtensionPackageError.malformedArchive("theme JSON is not valid UTF-8")
        }
        let manifest: ExtensionManifest
        do {
            manifest = try JSONDecoder().decode(ExtensionManifest.self, from: data)
        } catch {
            throw ExtensionPackageError.invalidManifest(["manifest.json: \(error.localizedDescription)"])
        }
        let problems = manifest.problems()
        guard problems.isEmpty else {
            throw ExtensionPackageError.invalidManifest(problems)
        }
        guard manifest.isThemeOnly else {
            throw ExtensionPackageError.notAThemeManifest
        }
        let syntheticScript = "// Theme-only package: styling declared in manifest.json (\"ui\").\n"
        return ExtensionPackage(
            manifest: manifest,
            manifestJSON: text,
            script: syntheticScript,
            iconData: nil,
            packageSHA256: sha256Hex(data),
            scriptSHA256: sha256Hex(Data(syntheticScript.utf8))
        )
    }

    /// Packs root files deterministically into a Stored (method 0) ZIP archive.
    public static func packFiles(_ files: [String: Data]) throws -> Data {
        for name in files.keys {
            guard isSafeRootEntryName(name) else {
                throw ExtensionPackageError.unsafePath(name)
            }
        }
        return ExtensionZipArchive.buildStoredZip(files: files)
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    internal static func isSafeRootEntryName(_ name: String) -> Bool {
        guard !name.isEmpty,
              !name.contains(".."),
              !name.hasPrefix("/"),
              !name.contains("\\"),
              !name.contains("\0") else {
            return false
        }
        return true
    }
}

// MARK: - Minimal Safe ZIP Reader & Deterministic Stored Writer

public enum ExtensionZipArchive {
    private static let eocdSignature: UInt32 = 0x0605_4b50
    private static let cdhSignature: UInt32 = 0x0201_4b50
    private static let lfhSignature: UInt32 = 0x0403_4b50

    public static func extractFiles(
        from data: Data,
        maxEntries: Int,
        maxEntryBytes: Int
    ) throws -> [String: Data] {
        let bytes = [UInt8](data)
        guard bytes.count >= 22 else {
            throw ExtensionPackageError.malformedArchive("archive truncated")
        }

        // Locate End of Central Directory (search backwards up to 65,557 bytes for optional comment).
        let minEOCDOffset = max(0, bytes.count - 22 - 65_535)
        var eocdOffset: Int?
        var idx = bytes.count - 22
        while idx >= minEOCDOffset {
            if readUInt32LE(bytes, at: idx) == eocdSignature {
                eocdOffset = idx
                break
            }
            idx -= 1
        }
        guard let eocd = eocdOffset else {
            throw ExtensionPackageError.malformedArchive("missing ZIP end-of-central-directory")
        }

        let entryCount = Int(readUInt16LE(bytes, at: eocd + 10))
        let cdSize = Int(readUInt32LE(bytes, at: eocd + 12))
        let cdOffset = Int(readUInt32LE(bytes, at: eocd + 16))
        guard entryCount <= maxEntries else {
            throw ExtensionPackageError.tooManyEntries(entryCount)
        }
        guard cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= bytes.count else {
            throw ExtensionPackageError.malformedArchive("central directory out of bounds")
        }

        var result: [String: Data] = [:]
        var cursor = cdOffset
        var processed = 0
        while processed < entryCount {
            guard cursor + 46 <= cdOffset + cdSize,
                  readUInt32LE(bytes, at: cursor) == cdhSignature else {
                throw ExtensionPackageError.malformedArchive("corrupt central directory header")
            }
            let method = readUInt16LE(bytes, at: cursor + 10)
            let expectedCRC = readUInt32LE(bytes, at: cursor + 16)
            let compressedSize = Int(readUInt32LE(bytes, at: cursor + 20))
            let uncompressedSize = Int(readUInt32LE(bytes, at: cursor + 24))
            let nameLen = Int(readUInt16LE(bytes, at: cursor + 28))
            let extraLen = Int(readUInt16LE(bytes, at: cursor + 30))
            let commentLen = Int(readUInt16LE(bytes, at: cursor + 32))
            let localHeaderOffset = Int(readUInt32LE(bytes, at: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLen
            guard nameEnd + extraLen + commentLen <= cdOffset + cdSize else {
                throw ExtensionPackageError.malformedArchive("central directory entry truncated")
            }
            let nameBytes = bytes[nameStart..<nameEnd]
            guard let name = String(bytes: nameBytes, encoding: .utf8) else {
                throw ExtensionPackageError.malformedArchive("non-UTF8 entry name")
            }
            cursor = nameEnd + extraLen + commentLen
            processed += 1

            if name.hasSuffix("/") { continue }
            guard ExtensionPackage.isSafeRootEntryName(name) else {
                throw ExtensionPackageError.unsafePath(name)
            }
            guard uncompressedSize >= 0, uncompressedSize <= maxEntryBytes else {
                throw ExtensionPackageError.tooLarge("\(name) exceeds entry size limit")
            }
            guard compressedSize >= 0 else {
                throw ExtensionPackageError.malformedArchive("negative compressed size")
            }

            // Parse Local File Header to find payload start.
            guard localHeaderOffset >= 0,
                  localHeaderOffset + 30 <= bytes.count,
                  readUInt32LE(bytes, at: localHeaderOffset) == lfhSignature else {
                throw ExtensionPackageError.malformedArchive("invalid local file header for \(name)")
            }
            let lfhNameLen = Int(readUInt16LE(bytes, at: localHeaderOffset + 26))
            let lfhExtraLen = Int(readUInt16LE(bytes, at: localHeaderOffset + 28))
            let payloadStart = localHeaderOffset + 30 + lfhNameLen + lfhExtraLen
            let payloadEnd = payloadStart + compressedSize
            guard payloadStart >= 0, payloadEnd <= bytes.count else {
                throw ExtensionPackageError.malformedArchive("payload out of bounds for \(name)")
            }

            let entryData: Data
            switch method {
            case 0: // Stored
                guard compressedSize == uncompressedSize else {
                    throw ExtensionPackageError.malformedArchive("stored size mismatch for \(name)")
                }
                entryData = Data(bytes[payloadStart..<payloadEnd])

            case 8: // Deflate (raw RFC 1951 via Apple Compression COMPRESSION_ZLIB)
                if uncompressedSize == 0 {
                    entryData = Data()
                } else {
                    #if canImport(Compression)
                    let compressed = Array(bytes[payloadStart..<payloadEnd])
                    var output = [UInt8](repeating: 0, count: uncompressedSize)
                    let decodedCount: Int = compressed.withUnsafeBufferPointer { srcBuf in
                        output.withUnsafeMutableBufferPointer { dstBuf in
                            guard let srcBase = srcBuf.baseAddress, let dstBase = dstBuf.baseAddress else {
                                return 0
                            }
                            return compression_decode_buffer(
                                dstBase,
                                uncompressedSize,
                                srcBase,
                                compressed.count,
                                nil,
                                COMPRESSION_ZLIB
                            )
                        }
                    }
                    guard decodedCount == uncompressedSize else {
                        throw ExtensionPackageError.malformedArchive("deflate decompression failed for \(name)")
                    }
                    entryData = Data(output)
                    #else
                    throw ExtensionPackageError.unsupportedCompression(method)
                    #endif
                }

            default:
                throw ExtensionPackageError.unsupportedCompression(method)
            }

            let actualCRC = crc32(entryData)
            guard actualCRC == expectedCRC else {
                throw ExtensionPackageError.checksumMismatch("\(name) CRC-32 mismatch")
            }
            result[name] = entryData
        }

        return result
    }

    /// Builds a deterministic Stored (method 0) ZIP archive sorted by filename.
    public static func buildStoredZip(files: [String: Data]) -> Data {
        var archive = Data()
        var centralDirectory = Data()
        let sortedNames = files.keys.sorted()

        for name in sortedNames {
            guard let payload = files[name] else { continue }
            let nameData = Data(name.utf8)
            let checksum = crc32(payload)
            let localOffset = UInt32(archive.count)
            let size = UInt32(payload.count)

            // Local File Header
            appendUInt32LE(lfhSignature, to: &archive)
            appendUInt16LE(20, to: &archive) // version needed: 2.0
            appendUInt16LE(0x0800, to: &archive) // UTF-8 flag
            appendUInt16LE(0, to: &archive) // method: stored
            appendUInt16LE(0, to: &archive) // fixed mod time
            appendUInt16LE(0x0021, to: &archive) // fixed mod date (1980-01-01)
            appendUInt32LE(checksum, to: &archive)
            appendUInt32LE(size, to: &archive)
            appendUInt32LE(size, to: &archive)
            appendUInt16LE(UInt16(nameData.count), to: &archive)
            appendUInt16LE(0, to: &archive) // extra len
            archive.append(nameData)
            archive.append(payload)

            // Central Directory Header
            appendUInt32LE(cdhSignature, to: &centralDirectory)
            appendUInt16LE(20, to: &centralDirectory) // version made by
            appendUInt16LE(20, to: &centralDirectory) // version needed
            appendUInt16LE(0x0800, to: &centralDirectory) // UTF-8 flag
            appendUInt16LE(0, to: &centralDirectory) // method: stored
            appendUInt16LE(0, to: &centralDirectory) // mod time
            appendUInt16LE(0x0021, to: &centralDirectory) // mod date
            appendUInt32LE(checksum, to: &centralDirectory)
            appendUInt32LE(size, to: &centralDirectory)
            appendUInt32LE(size, to: &centralDirectory)
            appendUInt16LE(UInt16(nameData.count), to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory) // extra len
            appendUInt16LE(0, to: &centralDirectory) // comment len
            appendUInt16LE(0, to: &centralDirectory) // disk number
            appendUInt16LE(0, to: &centralDirectory) // internal attrs
            appendUInt32LE(0, to: &centralDirectory) // external attrs
            appendUInt32LE(localOffset, to: &centralDirectory)
            centralDirectory.append(nameData)
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDirectory.count)
        let count = UInt16(sortedNames.count)
        archive.append(centralDirectory)

        // End of Central Directory
        appendUInt32LE(eocdSignature, to: &archive)
        appendUInt16LE(0, to: &archive) // disk number
        appendUInt16LE(0, to: &archive) // cd start disk
        appendUInt16LE(count, to: &archive)
        appendUInt16LE(count, to: &archive)
        appendUInt32LE(cdSize, to: &archive)
        appendUInt32LE(cdOffset, to: &archive)
        appendUInt16LE(0, to: &archive) // comment len
        return archive
    }

    #if canImport(Compression)
    /// Builds a Deflate-compressed (method 8) ZIP archive (used by tests to verify deflate extraction).
    public static func buildDeflatedZip(files: [String: Data]) -> Data {
        var archive = Data()
        var centralDirectory = Data()
        let sortedNames = files.keys.sorted()

        for name in sortedNames {
            guard let payload = files[name] else { continue }
            let nameData = Data(name.utf8)
            let checksum = crc32(payload)
            let localOffset = UInt32(archive.count)
            let uncompressedSize = UInt32(payload.count)

            var method: UInt16 = 0
            var body = payload
            if !payload.isEmpty {
                let src = [UInt8](payload)
                var dst = [UInt8](repeating: 0, count: max(64, src.count + 64))
                let encodedCount: Int = src.withUnsafeBufferPointer { srcBuf in
                    dst.withUnsafeMutableBufferPointer { dstBuf in
                        guard let s = srcBuf.baseAddress, let d = dstBuf.baseAddress else { return 0 }
                        return compression_encode_buffer(d, dstBuf.count, s, srcBuf.count, nil, COMPRESSION_ZLIB)
                    }
                }
                if encodedCount > 0 {
                    method = 8
                    body = Data(dst[0..<encodedCount])
                }
            }
            let compressedSize = UInt32(body.count)

            appendUInt32LE(lfhSignature, to: &archive)
            appendUInt16LE(20, to: &archive)
            appendUInt16LE(0x0800, to: &archive)
            appendUInt16LE(method, to: &archive)
            appendUInt16LE(0, to: &archive)
            appendUInt16LE(0x0021, to: &archive)
            appendUInt32LE(checksum, to: &archive)
            appendUInt32LE(compressedSize, to: &archive)
            appendUInt32LE(uncompressedSize, to: &archive)
            appendUInt16LE(UInt16(nameData.count), to: &archive)
            appendUInt16LE(0, to: &archive)
            archive.append(nameData)
            archive.append(body)

            appendUInt32LE(cdhSignature, to: &centralDirectory)
            appendUInt16LE(20, to: &centralDirectory)
            appendUInt16LE(20, to: &centralDirectory)
            appendUInt16LE(0x0800, to: &centralDirectory)
            appendUInt16LE(method, to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt16LE(0x0021, to: &centralDirectory)
            appendUInt32LE(checksum, to: &centralDirectory)
            appendUInt32LE(compressedSize, to: &centralDirectory)
            appendUInt32LE(uncompressedSize, to: &centralDirectory)
            appendUInt16LE(UInt16(nameData.count), to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt32LE(0, to: &centralDirectory)
            appendUInt32LE(localOffset, to: &centralDirectory)
            centralDirectory.append(nameData)
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDirectory.count)
        let count = UInt16(sortedNames.count)
        archive.append(centralDirectory)

        appendUInt32LE(eocdSignature, to: &archive)
        appendUInt16LE(0, to: &archive)
        appendUInt16LE(0, to: &archive)
        appendUInt16LE(count, to: &archive)
        appendUInt16LE(count, to: &archive)
        appendUInt32LE(cdSize, to: &archive)
        appendUInt32LE(cdOffset, to: &archive)
        appendUInt16LE(0, to: &archive)
        return archive
    }
    #endif

    // MARK: - Little-Endian & CRC-32 Helpers

    private static func readUInt16LE(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func appendUInt16LE(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private static func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }

    public static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                if (crc & 1) != 0 {
                    crc = (crc >> 1) ^ 0xEDB8_8320
                } else {
                    crc >>= 1
                }
            }
        }
        return crc ^ 0xFFFF_FFFF
    }
}
