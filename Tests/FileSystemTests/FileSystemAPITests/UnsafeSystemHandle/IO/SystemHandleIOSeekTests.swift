import Testing
import Foundation
import SwiftFileSystem



extension UnsafeSystemHandleAPITests.IOTests {

    @Test
    func `Seek positions from beginning, current and end`() throws {

        let path = try workspace.makeFile(at: "file", contents: "Hello Swift!")

        let handle = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly))

        try #expect(handle.seek(offset: 6) == 6)
        try #expect(handle.seek(offset: 2, whence: .current) == 8)
        try #expect(handle.seek(offset: -2, whence: .current) == 6)
        try #expect(handle.seek(offset: 0, whence: .end) == 12)
        try #expect(handle.seek(offset: -6, whence: .end) == 6)

        var buffer = Data(count: 6)
        _ = try handle.read(into: buffer.mutableBytes)

        #expect(buffer == Data("Swift!".utf8))

        try handle.close()

    }


    @Test
    func `Seek beyond EOF is allowed and reads zero bytes there`() throws {

        let path = try workspace.makeFile(at: "file", contents: "abc")

        let handle = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly))

        try #expect(handle.seek(offset: 100) == 100)
        #expect(try handle.tell() == 100)

        var buffer = Data(count: 4)
        let bytesRead = try handle.read(into: buffer.mutableBytes)

        #expect(bytesRead == 0)

        try handle.close()

    }


    @Test
    func `Negative seek reports invalidInput and keeps the offset`() throws {

        let path = try workspace.makeFile(at: "file", contents: "Hello Swift!")

        let handle = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly))

        try handle.seek(offset: 3)

        let error = #expect(throws: LowLevelError.self) {
            try handle.seek(offset: -1)
        }

        #expect(error?.kind == .invalidInput)
        #if canImport(WinSDK)
        #expect(error?.systemCode == .negativeSeek)
        #else
        #expect(error?.systemCode == .invalidArgument)
        #endif

        let endError = #expect(throws: LowLevelError.self) {
            try handle.seek(offset: -20, whence: .end)
        }

        #expect(endError?.kind == .invalidInput)
        #expect(try handle.tell() == 3)

        try handle.close()

    }


    @Test
    func `Undefined whence reports invalidInput and keeps the offset`() throws {

        let path = try workspace.makeFile(at: "file", contents: "Hello Swift!")

        let handle = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly))

        try handle.seek(offset: 3)

        let error = #expect(throws: LowLevelError.self) {
            try handle.seek(offset: 0, whence: .init(rawValue: 99))
        }

        #expect(error?.kind == .invalidInput)
        #if canImport(WinSDK)
        #expect(error?.systemCode == .invalidParameter)
        #else
        #expect(error?.systemCode == .invalidArgument)
        #endif
        #expect(try handle.tell() == 3)

        try handle.close()

    }


    @Test(arguments: [
        (.beginning, 2, 2),
        (.current, 2, 8),
        (.end, -2, 10),
    ] as [(SeekOrigin, Int64, Int64)])
    func `Native whence of an origin seeks relative to that origin`(
        origin: SeekOrigin,
        offset: Int64,
        expected: Int64
    ) throws {

        let path = try workspace.makeFile(at: "file", contents: "Hello Swift!")

        let handle = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly))

        try handle.seek(offset: 6)

        try #expect(handle.seek(offset: offset, whence: origin.platformSeekWhence) == expected)

        try handle.close()

    }

}



#if canImport(Darwin) || os(Linux) || os(Android) || os(FreeBSD)
extension UnsafeSystemHandleAPITests.IOTests {

    @Test
    func `In a file without holes, next data is the offset itself and next hole is the end`() throws {

        let path = try workspace.makeFile(at: "file", contents: "Hello Swift!")

        let handle = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly))

        try #expect(handle.seek(offset: 3, whence: .nextData) == 3)
        try #expect(handle.seek(offset: 3, whence: .nextHole) == 12)
        #expect(try handle.tell() == 12)

        try handle.close()

    }


    @Test
    func `Next data from the end of the file reports ENXIO and keeps the offset`() throws {

        let path = try workspace.makeFile(at: "file", contents: "Hello Swift!")

        let handle = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly))

        try handle.seek(offset: 3)

        let error = #expect(throws: LowLevelError.self) {
            try handle.seek(offset: 12, whence: .nextData)
        }

        #expect(error?.systemCode == .noSuchDeviceOrAddress)
        #expect(try handle.tell() == 3)

        try handle.close()

    }

}
#endif
