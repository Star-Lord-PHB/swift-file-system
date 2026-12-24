#if canImport(WinSDK)

import Foundation
import PlatformCLib
import Testing
import SwiftFileSystem



extension PlatformTypesAPITests {

    @Suite("Windows extended attribute list")
    struct WindowsRawExtendedAttributeListTests {}

}



extension PlatformTypesAPITests.WindowsRawExtendedAttributeListTests {

    private static func bytesOf(_ span: RawSpan) -> [UInt8] {
        span.withUnsafeBytes { Array($0) }
    }


    @Test
    func `Empty list has zero byteCount and yields no entries`() {

        let list = WindowsRawExtendedAttributeList()

        #expect(list.isEmpty == true)
        #expect(list.byteCount == 0)

        let view = list.view
        #expect(view.isEmpty == true)
        #expect(view.byteCount == 0)
        let hasFirst = view.first != nil
        #expect(!hasFirst)
        #expect(view.map { Self.bytesOf($0.name) }.isEmpty)

        list.withUnsafeRawBytes { buffer in
            #expect(buffer.isEmpty)
        }

    }


    @Test
    func `Appending entries encodes ULONG-aligned FILE_FULL_EA_INFORMATION chain`() throws {

        var list = WindowsRawExtendedAttributeList()

        // Span-based append with odd total size to exercise 4-byte padding.
        let name1 = Data("A".utf8)
        let val1 = Data([1, 2])
        try list.append(name: name1.bytes, value: val1.bytes, flags: [.needEA])

        // Pointer-based append with empty value (deletion entry).
        try list.appendDeletion(for: "DEL")

        // Pointer-based append with non-empty value.
        let val3 = [0xDE, 0xAD, 0xBE, 0xEF] as [UInt8]
        try val3.withUnsafeBytes { ptr in
            try list.append(name: "THIRD", value: ptr)
        }

        // Underlying buffer is ULONG-aligned.
        list.withUnsafeRawBytes { raw in
            let address = UInt(bitPattern: raw.baseAddress)
            #expect(address % UInt(MemoryLayout<ULONG>.alignment) == 0)
            #expect(raw.count == list.byteCount)
        }

        // Inspect decoded entries through View and owning sequence-like forwarding methods.
        let entries = list.map { entry in
            (
                flags: entry.flags,
                name: Self.bytesOf(entry.name),
                value: Self.bytesOf(entry.value)
            )
        }
        #expect(entries.count == 3)
        #expect(list.reduce(0) { acc, _ in acc + 1 } == 3)
        if let firstEntry = list.first {
            #expect(Self.bytesOf(firstEntry.name) == Array("A".utf8))
        } else {
            Issue.record("Expected non-empty first entry")
        }
        let hasNeedEA = list.contains { $0.flags.contains(.needEA) }
        #expect(hasNeedEA)
        let nonDeletionNames = list.compactMap { entry in
            entry.value.isEmpty ? nil : Self.bytesOf(entry.name)
        }
        #expect(nonDeletionNames == [Array("A".utf8), Array("THIRD".utf8)])
        #expect(entries[0].flags == [.needEA])
        #expect(entries[0].name == Array("A".utf8))
        #expect(entries[0].value == [1, 2])

        #expect(entries[1].flags == [])
        #expect(entries[1].name == Array("DEL".utf8))
        #expect(entries[1].value.isEmpty)

        #expect(entries[2].flags == [])
        #expect(entries[2].name == Array("THIRD".utf8))
        #expect(entries[2].value == val3)

        // Detach and copyingRawBytes preserve exact chain contents.
        let detached = list.view.detach()
        #expect(detached.byteCount == list.byteCount)
        #expect(detached.view.map { Self.bytesOf($0.name) } == entries.map(\.name))

        let roundTrippedValues = list.withUnsafeRawBytes { raw -> [[UInt8]] in
            let span = RawSpan(_unsafeBytes: raw)
            guard let roundTripped = WindowsRawExtendedAttributeList(copyingRawBytes: span) else {
                Issue.record("Expected valid copyingRawBytes round-trip")
                return []
            }
            return roundTripped.view.map { Self.bytesOf($0.value) }
        }
        #expect(roundTrippedValues == entries.map(\.value))

    }


    @Test
    func `Appending onto a copied chain works and keeps existing entries intact`() throws {

        var initial = WindowsRawExtendedAttributeList()
        let n1 = Data("FIRST".utf8)
        let v1 = Data("one".utf8)
        try initial.append(name: n1.bytes, value: v1.bytes)

        var copy = initial.view.detach()
        let n2 = Data("SECOND".utf8)
        let v2 = Data("two".utf8)
        try copy.append(name: n2.bytes, value: v2.bytes)

        #expect(initial.view.map { Self.bytesOf($0.name) } == [Array("FIRST".utf8)])
        #expect(copy.view.map { Self.bytesOf($0.name) } == [Array("FIRST".utf8), Array("SECOND".utf8)])
        #expect(copy.view.map { Self.bytesOf($0.value) } == [Array("one".utf8), Array("two".utf8)])

    }


    @Test
    func `Append rejects empty name, embedded NUL, name over 255 bytes, and value over 65535 bytes`() {

        // Empty name
        let emptyErr = #expect(throws: LowLevelError.self) {
            var list = WindowsRawExtendedAttributeList()
            let empty = Data()
            try list.append(name: empty.bytes, value: empty.bytes)
        }
        #expect(emptyErr?.kind == .invalidInput)
        #expect(emptyErr?.systemCode == nil)

        // Embedded NUL in name
        let nulErr = #expect(throws: LowLevelError.self) {
            var list = WindowsRawExtendedAttributeList()
            let badName = Data([0x41, 0x00, 0x42])
            let val = Data([1])
            try list.append(name: badName.bytes, value: val.bytes)
        }
        #expect(nulErr?.kind == .invalidInput)
        #expect(nulErr?.systemCode == nil)

        // Name length 256 (> UInt8.max)
        let longNameErr = #expect(throws: LowLevelError.self) {
            var list = WindowsRawExtendedAttributeList()
            let longName = Data(repeating: 0x41, count: 256)
            let val = Data([1])
            try list.append(name: longName.bytes, value: val.bytes)
        }
        #expect(longNameErr?.kind == .invalidInput)
        #expect(longNameErr?.systemCode == nil)

        // Value length 65536 (> UInt16.max)
        let longValErr = #expect(throws: LowLevelError.self) {
            var list = WindowsRawExtendedAttributeList()
            let name = Data("OK".utf8)
            let longVal = Data(repeating: 0x01, count: 65536)
            try list.append(name: name.bytes, value: longVal.bytes)
        }
        #expect(longValErr?.kind == .invalidInput)
        #expect(longValErr?.systemCode == nil)

    }


    @Test
    func `copyingRawBytes rejects malformed FILE_FULL_EA_INFORMATION chains`() {

        let invalidChains = [
            // Shorter than 8-byte header
            [0, 0, 0, 0, 0],
            // EaNameLength == 0
            [0, 0, 0, 0, 0, 0, 0, 0, 0],
            // Missing terminating NUL at name[EaNameLength]
            [0, 0, 0, 0, 0, 1, 0, 0, 0x41, 0x42],
            // Truncated value
            [0, 0, 0, 0, 0, 1, 4, 0, 0x41, 0x00, 0x01],
            // Unaligned NextEntryOffset (10 instead of multiple of 4)
            [10, 0, 0, 0, 0, 1, 0, 0, 0x41, 0x00, 0, 0, 0, 0, 0, 1, 0, 0, 0x42, 0x00],
            // NextEntryOffset pointing past end
            [64, 0, 0, 0, 0, 1, 0, 0, 0x41, 0x00, 0, 0],
            // Trailing garbage beyond 4-byte padding of last entry
            [0, 0, 0, 0, 0, 1, 0, 0, 0x41, 0x00, 0, 0, 0, 0, 0, 0]
        ] as [[UInt8]]

        for bytes in invalidChains {
            bytes.withUnsafeBytes { raw in
                let span = RawSpan(_unsafeBytes: raw)
                if WindowsRawExtendedAttributeList(copyingRawBytes: span) != nil {
                    Issue.record("Expected copyingRawBytes to reject malformed chain \(bytes)")
                }
            }
        }

    }

}

#endif
