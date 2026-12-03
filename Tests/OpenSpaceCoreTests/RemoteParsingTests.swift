import Foundation
import Testing
@testable import OpenSpaceCore

@Suite("Remote Protocol Parsers Tests")
struct RemoteParsingTests {
    @Test("WebDAVParser parses multistatus XML across namespace prefixes and URL-encoded names")
    func webDAVParsing() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:multistatus xmlns:D="DAV:">
          <D:response>
            <D:href>/dav/docs/</D:href>
            <D:propstat>
              <D:prop>
                <D:resourcetype><D:collection/></D:resourcetype>
              </D:prop>
            </D:propstat>
          </D:response>
          <D:response>
            <D:href>/dav/docs/My%20Folder/</D:href>
            <D:propstat>
              <D:prop>
                <D:displayname>My Folder</D:displayname>
                <D:resourcetype><D:collection/></D:resourcetype>
              </D:prop>
            </D:propstat>
          </D:response>
          <D:response>
            <D:href>/dav/docs/%E6%B5%8B%E8%AF%95%E6%96%87%E6%A1%A3.pdf</D:href>
            <D:propstat>
              <D:prop>
                <D:getcontentlength>54321</D:getcontentlength>
                <D:getlastmodified>Thu, 03 Dec 2026 15:00:00 GMT</D:getlastmodified>
                <D:resourcetype/>
              </D:prop>
            </D:propstat>
          </D:response>
        </D:multistatus>
        """

        let entries = WebDAVParser.parse(data: Data(xml.utf8), requestPath: "/dav/docs")
        #expect(entries.count == 2)

        let folder = entries.first(where: { $0.name == "My Folder" })
        #expect(folder?.isDirectory == true)
        #expect(folder?.path == "/dav/docs/My Folder")

        let file = entries.first(where: { $0.name == "测试文档.pdf" })
        #expect(file?.isDirectory == false)
        #expect(file?.size == 54321)
        #expect(file?.modificationDate != nil)
    }

    @Test("SFTPListParser parses POSIX ls -la lines including spaces and symlinks")
    func sftpParsing() {
        let output = """
        sftp> ls -la "/home/roy"
        total 48
        drwxr-xr-x    5 roy  staff    160 Dec  3 23:10 .
        drwxr-xr-x    3 root wheel     96 Dec  1  2025 ..
        drwxr-xr-x    2 roy  staff     64 Dec  3 14:22 Projects Backup
        -rw-r--r--    1 roy  staff  12345 Dec  3 09:05 report final.csv
        lrwxr-xr-x    1 roy  staff     14 Dec  2  2025 current -> Projects Backup
        """

        let entries = SFTPListParser.parse(output, directoryPath: "/home/roy")
        #expect(entries.count == 3)

        let dir = entries.first(where: { $0.name == "Projects Backup" })
        #expect(dir?.isDirectory == true)
        #expect(dir?.path == "/home/roy/Projects Backup")

        let file = entries.first(where: { $0.name == "report final.csv" })
        #expect(file?.isDirectory == false)
        #expect(file?.size == 12345)

        let link = entries.first(where: { $0.name == "current" })
        #expect(link != nil)
        #expect(link?.path == "/home/roy/current")
    }
}
