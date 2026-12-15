import XCTest
@testable import CameraTransfer

final class FTPSessionTests: XCTestCase {
    private var root: URL!
    private var session: FTPSession!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FTPSessionTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        session = FTPSession(root: root, username: "camera", password: "secret")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: Helpers

    private func replies(_ actions: [FTPAction]) -> [String] {
        actions.compactMap { action in
            if case .reply(let text) = action { return text }
            return nil
        }
    }

    private func code(_ line: String) -> String {
        let text = replies(session.handle(line: line)).last ?? ""
        return String(text.prefix(3))
    }

    private func login() {
        XCTAssertEqual(code("USER camera"), "331")
        XCTAssertEqual(code("PASS secret"), "230")
    }

    /// Uploads `text` as `name` through STOR on this session; returns the 226 reply and the saved file.
    @discardableResult
    private func upload(_ name: String, _ text: String, command: String = "STOR") -> (reply: String, saved: URL?) {
        openPassive()
        let actions = session.handle(line: "\(command) \(name)")
        guard case .receiveFile(let partURL, _, let append)? = actions.last else {
            XCTFail("expected receiveFile for \(name), got \(actions)")
            return ("", nil)
        }
        XCTAssertFalse(append, "nothing is ever appended in place")
        XCTAssertNoThrow(try Data(text.utf8).write(to: partURL))
        let result = session.storeFinished(success: true)
        return (result.reply, result.savedFile)
    }

    private func contents(_ name: String) -> String? {
        (try? Data(contentsOf: root.appendingPathComponent(name))).map { String(decoding: $0, as: UTF8.self) }
    }

    private func openPassive() {
        let actions = session.handle(line: "PASV")
        XCTAssertEqual(actions, [.openPassiveListener(extended: false)])
        _ = session.passiveListenerReady(ipv4: "172.20.10.1", port: 50001, extended: false)
    }

    // MARK: Login

    func testCommandsRequireLogin() {
        XCTAssertEqual(code("PWD"), "530")
        XCTAssertEqual(code("LIST"), "530")
        XCTAssertEqual(code("STOR x.jpg"), "530")
        XCTAssertEqual(code("SYST"), "215")
        XCTAssertEqual(code("NOOP"), "200")
    }

    func testLoginSuccessAndFailure() {
        XCTAssertEqual(code("PASS secret"), "503", "PASS before USER")
        XCTAssertEqual(code("USER camera"), "331")
        XCTAssertEqual(code("PASS wrong"), "530")
        XCTAssertFalse(session.isLoggedIn)
        XCTAssertEqual(code("USER someone"), "331")
        XCTAssertEqual(code("PASS secret"), "530", "wrong user name")
        login()
        XCTAssertTrue(session.isLoggedIn)
        XCTAssertEqual(code("PWD"), "257")
    }

    func testCommandParsingIsCaseInsensitiveAndStripsCRLF() {
        XCTAssertEqual(code("user camera\r\n"), "331")
        XCTAssertEqual(code("pass secret\r\n"), "230")
    }

    func testTLSIsRefused() {
        XCTAssertEqual(code("AUTH TLS"), "502")
    }

    func testQuitClosesConnection() {
        let actions = session.handle(line: "QUIT")
        XCTAssertEqual(actions.last, .close)
        XCTAssertEqual(replies(actions).first?.prefix(3), "221")
    }

    func testFeatIsMultiline() {
        let reply = replies(session.handle(line: "FEAT")).first ?? ""
        XCTAssertTrue(reply.hasPrefix("211-"))
        XCTAssertTrue(reply.hasSuffix("211 End"))
        XCTAssertTrue(reply.contains(" EPSV"))
    }

    // MARK: Passive / active

    func testPasvReplyFormat() {
        XCTAssertEqual(FTPSession.pasvReply(ipv4: "192.168.0.5", port: 50001),
                       "227 Entering Passive Mode (192,168,0,5,195,81).")
        XCTAssertEqual(FTPSession.pasvReply(ipv4: "172.20.10.1", port: 2122),
                       "227 Entering Passive Mode (172,20,10,1,8,74).")
        XCTAssertEqual(FTPSession.pasvReply(ipv4: "garbage", port: 256),
                       "227 Entering Passive Mode (0,0,0,0,1,0).")
        login()
        XCTAssertEqual(session.handle(line: "PASV"), [.openPassiveListener(extended: false)])
        let reply = session.passiveListenerReady(ipv4: "10.0.0.2", port: 60000, extended: false)
        XCTAssertEqual(reply, "227 Entering Passive Mode (10,0,0,2,234,96).")
        XCTAssertEqual(session.dataMode, .passive)
    }

    func testEpsvReply() {
        login()
        XCTAssertEqual(session.handle(line: "EPSV"), [.openPassiveListener(extended: true)])
        XCTAssertEqual(session.passiveListenerReady(ipv4: "10.0.0.2", port: 60000, extended: true),
                       "229 Entering Extended Passive Mode (|||60000|)")
        XCTAssertEqual(code("EPSV 2"), "522")
    }

    func testPortAndEprtParsing() {
        login()
        let actions = session.handle(line: "PORT 192,168,0,9,4,1")
        XCTAssertEqual(actions.first, .connectActive(host: "192.168.0.9", port: 1025))
        XCTAssertEqual(replies(actions).first?.prefix(3), "200")
        let eprt = session.handle(line: "EPRT |1|172.20.10.2|6275|")
        XCTAssertEqual(eprt.first, .connectActive(host: "172.20.10.2", port: 6275))
        XCTAssertEqual(code("PORT 1,2,3"), "501")
        XCTAssertEqual(code("PORT 300,1,1,1,1,1"), "501")
        XCTAssertEqual(code("EPRT |2|::1|6275|"), "522")
    }

    // MARK: Paths

    func testPathTraversalIsRejected() {
        login()
        XCTAssertNil(session.resolve(".."))
        XCTAssertNil(session.resolve("../etc/passwd"))
        XCTAssertNil(session.resolve("/a/../../b"))
        XCTAssertNil(session.resolve("a\\..\\b"))
        XCTAssertEqual(code("CWD .."), "550")
        XCTAssertEqual(code("CWD /../.."), "550")
        XCTAssertEqual(code("MKD ../outside"), "550")
        openPassive()
        let actions = session.handle(line: "STOR ../evil.jpg")
        XCTAssertEqual(replies(actions).first?.prefix(3), "553")
        XCTAssertFalse(actions.contains { if case .receiveFile = $0 { return true } else { return false } })
        XCTAssertEqual(code("RNFR ../x"), "550")
        XCTAssertEqual(code("DELE ../x"), "550")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.deletingLastPathComponent().appendingPathComponent("outside").path))
    }

    func testDirectoryNavigation() {
        login()
        XCTAssertEqual(code("MKD DCIM"), "257")
        XCTAssertEqual(code("MKD DCIM"), "257", "existing directory is fine")
        XCTAssertEqual(code("CWD DCIM"), "250")
        XCTAssertEqual(session.currentDirectory, "/DCIM")
        XCTAssertEqual(replies(session.handle(line: "PWD")).first, "257 \"/DCIM\" is the current directory.")
        XCTAssertEqual(code("CWD missing"), "550")
        XCTAssertEqual(code("CDUP"), "250")
        XCTAssertEqual(session.currentDirectory, "/")
        XCTAssertEqual(code("CDUP"), "250")
        XCTAssertEqual(session.currentDirectory, "/", "cannot go above root")
        XCTAssertEqual(code("XMKD /A/B"), "257")
        XCTAssertEqual(code("XCWD /A/B"), "250")
        XCTAssertEqual(session.currentDirectory, "/A/B")
    }

    func testStoreRequiresDataConnection() {
        login()
        XCTAssertEqual(code("STOR DSC00001.JPG"), "425")
        XCTAssertEqual(code("LIST"), "425")
    }

    func testStorPathResolutionAndCompletion() throws {
        login()
        XCTAssertEqual(code("MKD 100MSDCF"), "257")
        XCTAssertEqual(code("CWD 100MSDCF"), "250")
        XCTAssertEqual(code("TYPE I"), "200")
        openPassive()

        let actions = session.handle(line: "STOR DSC00001.ARW")
        XCTAssertEqual(replies(actions).first?.prefix(3), "150")
        guard case .receiveFile(let partURL, let finalURL, let append)? = actions.last else {
            return XCTFail("expected receiveFile, got \(actions)")
        }
        let expectedFinal = root.appendingPathComponent("100MSDCF").appendingPathComponent("DSC00001.ARW")
        XCTAssertEqual(finalURL.standardizedFileURL.path, expectedFinal.standardizedFileURL.path)
        XCTAssertEqual(partURL.deletingLastPathComponent().standardizedFileURL.path,
                       expectedFinal.deletingLastPathComponent().standardizedFileURL.path)
        XCTAssertTrue(partURL.lastPathComponent.hasPrefix("."))
        XCTAssertTrue(partURL.lastPathComponent.hasSuffix(".part"))
        XCTAssertFalse(append)

        // Simulate the transport writing the data.
        try Data("hello".utf8).write(to: partURL)
        let result = session.storeFinished(success: true)
        XCTAssertEqual(result.reply.prefix(3), "226")
        XCTAssertEqual(result.savedFile?.lastPathComponent, "DSC00001.ARW")
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedFinal.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: partURL.path))
        XCTAssertEqual(session.dataMode, .inactive, "data connection is single use")

        XCTAssertEqual(replies(session.handle(line: "SIZE DSC00001.ARW")).first, "213 5")
        XCTAssertEqual(replies(session.handle(line: "SIZE /100MSDCF/DSC00001.ARW")).first, "213 5")
        XCTAssertEqual(code("MDTM DSC00001.ARW"), "213")
        XCTAssertEqual(code("SIZE nothing.jpg"), "550")
    }

    func testAbsoluteStorPathCreatesFolders() {
        login()
        openPassive()
        let actions = session.handle(line: "STOR /DCIM/100MSDCF/DSC00002.JPG")
        guard case .receiveFile(_, let finalURL, _)? = actions.last else {
            return XCTFail("expected receiveFile")
        }
        XCTAssertEqual(finalURL.lastPathComponent, "DSC00002.JPG")
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: finalURL.deletingLastPathComponent().path, isDirectory: &isDir))
        XCTAssertTrue(isDir.boolValue)
    }

    func testFailedStoreRemovesPartFile() throws {
        login()
        openPassive()
        let actions = session.handle(line: "STOR broken.jpg")
        guard case .receiveFile(let partURL, let finalURL, _)? = actions.last else {
            return XCTFail("expected receiveFile")
        }
        try Data("partial".utf8).write(to: partURL)
        let result = session.storeFinished(success: false)
        XCTAssertEqual(result.reply.prefix(3), "426")
        XCTAssertNil(result.savedFile)
        XCTAssertFalse(FileManager.default.fileExists(atPath: partURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: finalURL.path))
    }

    func testListing() throws {
        login()
        try Data("abc".utf8).write(to: root.appendingPathComponent("A.JPG"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("SUB"), withIntermediateDirectories: true)
        openPassive()
        let actions = session.handle(line: "LIST -la")
        guard case .sendData(let data)? = actions.last else {
            return XCTFail("expected sendData")
        }
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("-rw-r--r-- 1 camera camera 3 "))
        XCTAssertTrue(text.contains(" A.JPG\r\n"))
        XCTAssertTrue(text.contains("drwxr-xr-x"))
        XCTAssertEqual(session.sendFinished(success: true).prefix(3), "226")

        openPassive()
        guard case .sendData(let names)? = session.handle(line: "NLST").last else {
            return XCTFail("expected sendData")
        }
        XCTAssertEqual(String(decoding: names, as: UTF8.self), "A.JPG\r\nSUB\r\n")
    }

    // MARK: Rename and delete

    func testRenameFromTo() throws {
        login()
        upload("tmp.jpg", "x")
        XCTAssertEqual(code("RNTO new.jpg"), "503", "RNTO without RNFR")
        XCTAssertEqual(code("RNFR missing.jpg"), "550")
        XCTAssertEqual(code("RNFR tmp.jpg"), "350")
        XCTAssertEqual(code("RNTO final.jpg"), "250")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("final.jpg").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("tmp.jpg").path))
        XCTAssertEqual(code("RNTO again.jpg"), "503", "RNFR is consumed")
        XCTAssertEqual(code("RNFR final.jpg"), "350")
        XCTAssertEqual(code("RNTO ../escape.jpg"), "553")
    }

    func testDeleteOnlyOwnUploads() throws {
        login()
        try Data("old".utf8).write(to: root.appendingPathComponent("existing.jpg"))
        XCTAssertEqual(code("DELE existing.jpg"), "550")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("existing.jpg").path))

        openPassive()
        guard case .receiveFile(let partURL, _, _)? = session.handle(line: "STOR mine.jpg").last else {
            return XCTFail("expected receiveFile")
        }
        try Data("new".utf8).write(to: partURL)
        _ = session.storeFinished(success: true)
        XCTAssertEqual(code("RNFR mine.jpg"), "350")
        XCTAssertEqual(code("RNTO renamed.jpg"), "250")
        XCTAssertEqual(code("DELE renamed.jpg"), "250", "renamed own upload can still be deleted")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("renamed.jpg").path))
    }

    func testMiscCommands() {
        login()
        XCTAssertEqual(code("TYPE A"), "200")
        XCTAssertEqual(code("TYPE X"), "504")
        XCTAssertEqual(code("MODE S"), "200")
        XCTAssertEqual(code("MODE B"), "504")
        XCTAssertEqual(code("STRU F"), "200")
        XCTAssertEqual(code("OPTS UTF8 ON"), "200")
        XCTAssertEqual(code("ALLO 1000"), "202")
        XCTAssertEqual(code("REST 0"), "350")
        XCTAssertEqual(code("REST 100"), "502")
        XCTAssertEqual(code("RETR anything"), "550")
        XCTAssertEqual(code("FOO"), "502")
        let abort = session.handle(line: "ABOR")
        XCTAssertEqual(abort.first, .abortTransfer)
        XCTAssertEqual(replies(abort).first?.prefix(3), "226")
    }

    // MARK: Never overwrite (audit H1)

    func testStorNeverReplacesAnExistingFile() throws {
        login()
        try Data("earlier original".utf8).write(to: root.appendingPathComponent("DSC01234.JPG"))
        openPassive()
        let actions = session.handle(line: "STOR DSC01234.JPG")
        let opening = replies(actions).first ?? ""
        XCTAssertTrue(opening.hasPrefix("150 FILE: DSC01234-2.JPG"), opening)
        guard case .receiveFile(let partURL, let finalURL, _)? = actions.last else {
            return XCTFail("expected receiveFile")
        }
        XCTAssertEqual(finalURL.lastPathComponent, "DSC01234-2.JPG")
        XCTAssertNotEqual(partURL.standardizedFileURL.path, finalURL.standardizedFileURL.path)
        try Data("new upload".utf8).write(to: partURL)
        let result = session.storeFinished(success: true)
        XCTAssertTrue(result.reply.hasPrefix("226"), result.reply)
        XCTAssertTrue(result.reply.contains("FILE: DSC01234-2.JPG"), result.reply)
        XCTAssertEqual(result.savedFile?.lastPathComponent, "DSC01234-2.JPG")
        XCTAssertEqual(contents("DSC01234.JPG"), "earlier original")
        XCTAssertEqual(contents("DSC01234-2.JPG"), "new upload")
        // Re-sending the same name again never replaces either file, including this session's own.
        let again = upload("DSC01234.JPG", "third")
        XCTAssertEqual(again.saved?.lastPathComponent, "DSC01234-3.JPG")
        XCTAssertEqual(contents("DSC01234.JPG"), "earlier original")
        XCTAssertEqual(contents("DSC01234-2.JPG"), "new upload")
    }

    func testNameTakenDuringTransferGetsFreeName() throws {
        login()
        openPassive()
        guard case .receiveFile(let partURL, let finalURL, _)? = session.handle(line: "STOR race.jpg").last else {
            return XCTFail("expected receiveFile")
        }
        XCTAssertEqual(finalURL.lastPathComponent, "race.jpg")
        try Data("arrived meanwhile".utf8).write(to: root.appendingPathComponent("race.jpg"))
        try Data("upload".utf8).write(to: partURL)
        let result = session.storeFinished(success: true)
        XCTAssertEqual(result.savedFile?.lastPathComponent, "race-2.jpg")
        XCTAssertTrue(result.reply.contains("FILE: race-2.jpg"), result.reply)
        XCTAssertEqual(contents("race.jpg"), "arrived meanwhile")
        XCTAssertEqual(contents("race-2.jpg"), "upload")
        XCTAssertFalse(FileManager.default.fileExists(atPath: partURL.path))
    }

    func testAppeOntoExistingFileIsRefused() throws {
        login()
        try Data("original".utf8).write(to: root.appendingPathComponent("A.JPG"))
        openPassive()
        let actions = session.handle(line: "APPE A.JPG")
        XCTAssertEqual(replies(actions).first?.prefix(3), "550")
        XCTAssertFalse(actions.contains { if case .receiveFile = $0 { return true } else { return false } })
        XCTAssertEqual(contents("A.JPG"), "original")
        // This session's own finished upload is not appended to either.
        upload("B.JPG", "mine")
        openPassive()
        XCTAssertEqual(code("APPE B.JPG"), "550")
        XCTAssertEqual(contents("B.JPG"), "mine")
        // APPE to a new name creates the file like STOR.
        let created = upload("C.JPG", "fresh", command: "APPE")
        XCTAssertEqual(created.saved?.lastPathComponent, "C.JPG")
        XCTAssertEqual(contents("C.JPG"), "fresh")
    }

    func testRenameOnlyOwnUploadsAndNeverOntoExistingTarget() throws {
        login()
        try Data("someone else's".utf8).write(to: root.appendingPathComponent("old.jpg"))
        XCTAssertEqual(code("RNFR old.jpg"), "550", "a file not uploaded in this session cannot be renamed")
        XCTAssertEqual(code("RNTO stolen.jpg"), "503")
        XCTAssertEqual(contents("old.jpg"), "someone else's")

        upload("mine.jpg", "mine")
        XCTAssertEqual(code("RNFR mine.jpg"), "350")
        XCTAssertEqual(code("RNTO old.jpg"), "553", "never renamed over an existing file")
        XCTAssertEqual(contents("old.jpg"), "someone else's")
        XCTAssertEqual(contents("mine.jpg"), "mine")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("DIR"), withIntermediateDirectories: true)
        XCTAssertEqual(code("RNFR mine.jpg"), "350")
        XCTAssertEqual(code("RNTO DIR"), "553")
        XCTAssertEqual(contents("mine.jpg"), "mine")
    }

    func testAbortRemovesOnlyTheScratchFile() throws {
        login()
        try Data("keep".utf8).write(to: root.appendingPathComponent("K.JPG"))
        openPassive()
        guard case .receiveFile(let partURL, _, _)? = session.handle(line: "STOR K.JPG").last else {
            return XCTFail("expected receiveFile")
        }
        try Data("half".utf8).write(to: partURL)
        session.transferAborted()
        XCTAssertFalse(FileManager.default.fileExists(atPath: partURL.path))
        XCTAssertEqual(contents("K.JPG"), "keep")
    }

    // MARK: Auto mode removes only the file that went to Photos (audit H1)

    func testAutoAddDeletionRequiresSameFileAndReadBack() throws {
        let url = root.appendingPathComponent("SYN00001.JPG")
        try Data("synthetic jpeg one".utf8).write(to: url)
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: url.path)
        let recorded = ExportedFileIdentity.read(url)
        XCTAssertNotNil(recorded)

        XCTAssertEqual(AutoAddDeletion.decide(name: "SYN00001.JPG", recorded: recorded,
                                              current: ExportedFileIdentity.read(url), photosConfirmed: true), .delete)
        guard case .keep = AutoAddDeletion.decide(name: "SYN00001.JPG", recorded: recorded,
                                                  current: ExportedFileIdentity.read(url), photosConfirmed: false) else {
            return XCTFail("an add Photos did not read back never removes the app's copy")
        }

        // Same size and same modification date, different bytes: a different file took the path.
        try Data("synthetic jpeg two".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: url.path)
        let replaced = ExportedFileIdentity.read(url)
        XCTAssertEqual(replaced?.size, recorded?.size)
        guard case .keep(let reason) = AutoAddDeletion.decide(name: "SYN00001.JPG", recorded: recorded,
                                                               current: replaced, photosConfirmed: true) else {
            return XCTFail("a changed file must be kept")
        }
        XCTAssertTrue(reason.contains("kept"))

        // Same bytes, different date: also kept.
        try Data("synthetic jpeg one".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: stamp.addingTimeInterval(60)], ofItemAtPath: url.path)
        guard case .keep = AutoAddDeletion.decide(name: "SYN00001.JPG", recorded: recorded,
                                                  current: ExportedFileIdentity.read(url), photosConfirmed: true) else {
            return XCTFail("a different modification date must be kept")
        }
        // Gone or unreadable: kept (nothing to delete safely).
        try FileManager.default.removeItem(at: url)
        XCTAssertNil(ExportedFileIdentity.read(url))
        guard case .keep = AutoAddDeletion.decide(name: "SYN00001.JPG", recorded: recorded, current: nil,
                                                  photosConfirmed: true),
              case .keep = AutoAddDeletion.decide(name: "SYN00001.JPG", recorded: nil, current: recorded,
                                                  photosConfirmed: true) else {
            return XCTFail("missing identity must keep")
        }
    }
}
