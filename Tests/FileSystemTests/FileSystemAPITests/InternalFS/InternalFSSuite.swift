import Testing



@Suite("InternalFS", .executionGroup(.default), .catchTestCancellation)
struct InternalFSAPITests {

    typealias Support = FileSystemTestSupport

}
