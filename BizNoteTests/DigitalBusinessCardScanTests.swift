import Testing
@testable import BizNote

struct DigitalBusinessCardScanTests {
    private static let vCard = [
        "BEGIN:VCARD", "VERSION:3.0", "N:Kim;Jina;;;",
        "FN:Jina Kim", "ORG:Example;Research", "TITLE:Engineer",
        "TEL;TYPE=CELL:+821012345678", "TEL;TYPE=WORK:+82212345678",
        "EMAIL:jina@example.com", "URL:https://example.com", "END:VCARD", ""
    ].joined(separator: "\r\n")

    private static let meCard = #"MECARD:N:김,지나;TEL:01012345678;ORG:Example\; Lab;EMAIL:jina@example.com;;"#

    @Test func mapsVCardFields() throws {
        let draft = try #require(DigitalBusinessCardReader.parse(Self.vCard))
        checkVCardFields(draft)
    }

    @Test func mapsMeCardFieldsWithEscapedSeparators() throws {
        let draft = try #require(DigitalBusinessCardReader.parse(Self.meCard))

        #expect(draft.name == "김 지나")
        #expect(draft.company == "Example; Lab")
        #expect(draft.phone == "01012345678")
        #expect(draft.email == "jina@example.com")
    }

    @Test(arguments: ["https://example.com", "123456789", "MECARD:NOTE:No contact fields;;"])
    func ignoresNonContactPayloads(_ payload: String) {
        #expect(DigitalBusinessCardReader.parse(payload) == nil)
    }

    private func checkVCardFields(_ draft: BusinessCardDraft) {
        #expect(draft.name.contains("Jina"))
        #expect(draft.company == "Example")
        #expect(draft.department == "Research")
        #expect(draft.jobTitle == "Engineer")
        #expect(draft.phone == "+821012345678")
        #expect(draft.officePhone == "+82212345678")
        #expect(draft.email == "jina@example.com")
        #expect(draft.website == "https://example.com")
    }
}

// The simulator's Vision barcode detector cannot create its inference context.
#if os(iOS) && !targetEnvironment(simulator)
import CoreImage.CIFilterBuiltins
import UIKit

extension DigitalBusinessCardScanTests {
    @Test func fillsDraftFromVCardQR() async throws {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(Self.vCard.utf8)
        let image = try renderedImage(filter.outputImage, scaleX: 8, scaleY: 8)
        let drafts = try await BusinessCardScanProcessor.process([image])
        let draft = try #require(drafts.first)
        defer {
            if !draft.imagePath.isEmpty, let directory = try? FileManager.ensureCardImagesDirectory() {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(draft.imagePath))
            }
        }

        #expect(drafts.count == 1)
        checkVCardFields(draft)
        #expect(!draft.imagePath.isEmpty)
        #expect(draft.imageData?.isEmpty == false)
    }

    @Test func fillsDraftFromMeCardCode128() throws {
        let filter = CIFilter.code128BarcodeGenerator()
        filter.message = Data("MECARD:N:Kim;TEL:1234;;".utf8)
        filter.quietSpace = 20
        let image = try renderedImage(filter.outputImage, scaleX: 3, scaleY: 10)
        let draft = try #require(DigitalBusinessCardReader.read(from: image))

        #expect(draft.name == "Kim")
        #expect(draft.phone == "1234")
    }

    private func renderedImage(_ output: CIImage?, scaleX: CGFloat, scaleY: CGFloat) throws -> UIImage {
        let image = try #require(output).transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        let bounds = image.extent.insetBy(dx: -40, dy: -40)
        let background = CIImage(color: .white).cropped(to: bounds)
        let rendered = try #require(CIContext().createCGImage(image.composited(over: background), from: bounds))
        return UIImage(cgImage: rendered)
    }
}
#endif
