import SwiftData
import Foundation

struct BusinessCardDraft: Identifiable, Sendable {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var scannedLanguage: String = "ko"

    var name: String = ""
    var namePhonetic: String = ""
    var company: String = ""
    var department: String = ""
    var jobTitle: String = ""
    var email: String = ""
    var phone: String = ""
    var officePhone: String = ""
    var fax: String = ""
    var address: String = ""
    var website: String = ""
    var memo: String = ""

    var imagePath: String = ""
    var imageData: Data?

    /// OCR confidence (0...1) per field, keyed by field name. Not persisted — used only to
    /// highlight low-confidence fields for the user to double-check in the scan review screen.
    var fieldConfidence: [String: Double] = [:]

    func makeBusinessCard() -> BusinessCard {
        let card = BusinessCard()
        card.id = id
        card.createdAt = createdAt
        card.scannedLanguage = scannedLanguage
        card.name = name
        card.namePhonetic = namePhonetic
        card.company = company
        card.department = department
        card.jobTitle = jobTitle
        card.email = email
        card.phone = phone
        card.officePhone = officePhone
        card.fax = fax
        card.address = address
        card.website = website
        card.memo = memo
        card.imagePath = imagePath
        card.imageData = imageData ?? FileManager.localCardImageData(path: imagePath, id: id)
        return card
    }
}

@Model
final class BusinessCard {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var scannedLanguage: String = "ko"

    var name: String = ""
    var namePhonetic: String = ""
    var company: String = ""
    var department: String = ""
    var jobTitle: String = ""
    var email: String = ""
    var phone: String = ""
    var officePhone: String = ""
    var fax: String = ""
    var address: String = ""
    var website: String = ""
    var memo: String = ""

    var imagePath: String = ""
    @Attribute(.externalStorage) var imageData: Data? = nil

    var note: Note?

    static func backfillImageData(in container: ModelContainer) throws {
        let context = ModelContext(container)
        let missingImages = FetchDescriptor<BusinessCard>(
            predicate: #Predicate { $0.imageData == nil && !$0.imagePath.isEmpty }
        )
        for card in try context.fetch(missingImages) {
            if let data = FileManager.localCardImageData(path: card.imagePath, id: card.id) {
                card.imageData = data
                // Save each image as it is read to limit the pending data in memory.
                try context.save()
            }
        }
    }

    init() {
        self.id = UUID()
        self.createdAt = Date()
    }
}
