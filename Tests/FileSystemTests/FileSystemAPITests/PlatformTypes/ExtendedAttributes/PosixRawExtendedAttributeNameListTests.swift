#if canImport(Darwin) || os(Linux) || os(Android) || os(FreeBSD)

import Foundation
import Testing
import SwiftFileSystem



extension PlatformTypesAPITests {

    @Suite("POSIX extended attribute name list")
    struct PosixRawExtendedAttributeNameListTests {}

}



extension PlatformTypesAPITests.PosixRawExtendedAttributeNameListTests {

    private static func bytesOf(_ span: RawSpan) -> [UInt8] {
        span.withUnsafeBytes { Array($0) }
    }


    @Test
    func `Empty list has zero byteCount and yields no entries`() {

        let list = PosixRawExtendedAttributeNameList()

        #expect(list.isEmpty == true)
        #expect(list.byteCount == 0)
        #expect(list.rawBytes.isEmpty == true)

        let view = list.view
        #expect(view.isEmpty == true)
        #expect(view.byteCount == 0)
        let hasFirst = view.first != nil
        #expect(!hasFirst)
        #expect(view.map { Self.bytesOf($0) }.isEmpty)

        list.withUnsafeRawBytes { buffer in
            #expect(buffer.isEmpty)
        }

    }


    @Test
    func `View and owning list iterate valid entries including non-UTF-8 bytes`() throws {

        let firstName = Array("user.alpha".utf8)
        let rawNonUtf8Name = Array("user.".utf8) + ([0xFF, 0xFE, 0x80] as [UInt8])
        let thirdName = Array("user.gamma".utf8)

        #if os(FreeBSD)
        let wireBytes = [firstName, rawNonUtf8Name, thirdName].flatMap { [UInt8($0.count)] + $0 }
        #else
        let wireBytes = [firstName, rawNonUtf8Name, thirdName].flatMap { $0 + [0 as UInt8] }
        #endif

        let expected = [firstName, rawNonUtf8Name, thirdName]

        // Direct zero-copy View over external RawSpan.
        let viewNames = wireBytes.withUnsafeBytes { rawBuffer -> [[UInt8]] in
            let span = RawSpan(_unsafeBytes: rawBuffer)
            guard let view = PosixRawExtendedAttributeNameList.View(rawBytes: span) else {
                Issue.record("Expected valid wire format")
                return []
            }
            #expect(view.isEmpty == false)
            #expect(view.byteCount == wireBytes.count)

            if let first = view.first {
                #expect(Self.bytesOf(first) == firstName)
            } else {
                Issue.record("Expected non-empty first entry")
            }
            let hasNonUtf8 = view.contains { Self.bytesOf($0) == rawNonUtf8Name }
            let hasMissing = view.contains { Self.bytesOf($0) == Array("user.missing".utf8) }
            #expect(hasNonUtf8)
            #expect(!hasMissing)

            if let found = view.first(where: { Self.bytesOf($0) == thirdName }) {
                #expect(Self.bytesOf(found) == thirdName)
            } else {
                Issue.record("Expected to find third entry")
            }

            let reduced = view.reduce(into: [[UInt8]]()) { acc, name in
                acc.append(Self.bytesOf(name))
            }
            #expect(reduced == expected)

            let detached = view.detach()
            #expect(detached.view.map { Self.bytesOf($0) } == expected)

            return view.map { Self.bytesOf($0) }
        }
        #expect(viewNames == expected)

        // Owning copy via copyingRawBytes and owning sequence-like forwarding methods.
        let ownedNames = wireBytes.withUnsafeBytes { rawBuffer -> [[UInt8]] in
            let span = RawSpan(_unsafeBytes: rawBuffer)
            guard let owned = PosixRawExtendedAttributeNameList(copyingRawBytes: span) else {
                Issue.record("Expected valid owning copy")
                return []
            }
            #expect(owned.byteCount == wireBytes.count)

            if let first = owned.first {
                #expect(Self.bytesOf(first) == firstName)
            } else {
                Issue.record("Expected non-empty first on owning list")
            }
            let hasThird = owned.contains { Self.bytesOf($0) == thirdName }
            #expect(hasThird)
            if let matched = owned.first(where: { Self.bytesOf($0) == rawNonUtf8Name }) {
                #expect(Self.bytesOf(matched) == rawNonUtf8Name)
            } else {
                Issue.record("Expected to find rawNonUtf8Name on owning list")
            }
            let countViaReduce = owned.reduce(0) { acc, _ in acc + 1 }
            #expect(countViaReduce == 3)
            let compactUtf8 = owned.compactMap { String(bytes: Self.bytesOf($0), encoding: .utf8) }
            #expect(compactUtf8 == ["user.alpha", "user.gamma"])

            return owned.map { Self.bytesOf($0) }
        }
        #expect(ownedNames == expected)

    }


    @Test
    func `View and copyingRawBytes reject malformed wire bytes`() {

        #if os(FreeBSD)
        let invalidCases = [
            [0],                          // zero-length name record
            [5, 0x61, 0x62],              // truncated length-prefixed record
            [1, 0x61, 3, 0x62]            // second record truncated
        ] as [[UInt8]]
        #else
        let invalidCases = [
            [0x61, 0x62],                 // missing trailing NUL
            [0],                          // empty name segment
            [0, 0x61, 0],                 // leading empty segment
            [0x61, 0, 0],                 // consecutive NUL bytes (empty segment)
            [0x61, 0, 0x62]               // second entry missing trailing NUL
        ] as [[UInt8]]
        #endif

        for bytes in invalidCases {
            bytes.withUnsafeBytes { rawBuffer in
                let span = RawSpan(_unsafeBytes: rawBuffer)
                if PosixRawExtendedAttributeNameList.View(rawBytes: span) != nil {
                    Issue.record("Expected View(rawBytes:) to reject malformed bytes \(bytes)")
                }
                if PosixRawExtendedAttributeNameList(copyingRawBytes: span) != nil {
                    Issue.record("Expected copyingRawBytes to reject malformed bytes \(bytes)")
                }
            }
        }

    }


    @Test
    func `Empty rawBytes is valid for View and copyingRawBytes`() {

        if let empty = PosixRawExtendedAttributeNameList.View(rawBytes: RawSpan()) {
            #expect(empty.isEmpty == true)
        } else {
            Issue.record("Expected empty RawSpan to be valid for View")
        }

        if let owned = PosixRawExtendedAttributeNameList(copyingRawBytes: RawSpan()) {
            #expect(owned.isEmpty == true)
        } else {
            Issue.record("Expected empty RawSpan to be valid for copyingRawBytes")
        }

    }

}

#endif
