import Foundation
import XCTest

final class ModelTransferTests:XCTestCase {
    func testJoinAtUnalignedOffset() throws {
        let prefix = URL.temporaryDirectory.appending(path:UUID().uuidString)
        let rest = prefix.appendingPathExtension("tail")
        defer {
            try? FileManager.default.removeItem(at:prefix)
            try? FileManager.default.removeItem(at:rest)
        }
        let head = Data([3,4,5])
        let tail = Data(repeating:22,count:4*1024*1024+1)
        try head.write(to:prefix)
        try FileManager.default.setAttributes([.posixPermissions:0o400],ofItemAtPath:prefix.path)
        let count = head.count + tail.count
        XCTAssertFalse(ModelTransfer.canResume(prefix,rest,size:count))
        try tail.write(to:rest)
        XCTAssertThrowsError(try ModelTransfer.join(prefix,rest,size:count+1) { _ in XCTFail() })
        XCTAssertTrue(ModelTransfer.canResume(prefix,rest,size:count))
        var temp:URL?
        XCTAssertThrowsError(try ModelTransfer.join(prefix,rest,size:count) { file in
            temp = file
            throw LiveIssue("Bad digest")
        })
        XCTAssertNil(ModelTransfer.length(try XCTUnwrap(temp)))
        XCTAssertEqual(try Data(contentsOf:prefix),head)
        XCTAssertEqual(try Data(contentsOf:rest),tail)
        var installed = false
        try ModelTransfer.join(prefix,rest,size:count) { file in
            XCTAssertEqual(ModelTransfer.length(file),count)
            XCTAssertEqual(try Data(contentsOf:file),head + tail)
            installed = true
        }
        XCTAssertTrue(installed)
        XCTAssertNil(ModelTransfer.length(prefix))
        XCTAssertNil(ModelTransfer.length(rest))
        XCTAssertThrowsError(try ModelTransfer.join(prefix,rest,size:count) { _ in XCTFail() })
    }
}
