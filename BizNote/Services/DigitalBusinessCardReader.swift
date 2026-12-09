import Contacts
import UIKit
import Vision

enum DigitalBusinessCardReader {
    static func read(from image: UIImage) -> BusinessCardDraft? {
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        let handler: VNImageRequestHandler
        if let cgImage = image.cgImage {
            handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation)
        } else if let ciImage = image.ciImage {
            handler = VNImageRequestHandler(ciImage: ciImage, orientation: orientation)
        } else {
            return nil
        }

        let request = VNDetectBarcodesRequest()
        guard (try? handler.perform([request])) != nil else { return nil }

        // Each scanned image yields one card. Prefer the largest readable contact code.
        let observations = (request.results ?? []).sorted {
            $0.boundingBox.width * $0.boundingBox.height > $1.boundingBox.width * $1.boundingBox.height
        }
        for observation in observations {
            let payload = observation.payloadStringValue
                ?? observation.payloadData.flatMap { String(data: $0, encoding: .utf8) }
            if let payload, let draft = parse(payload) {
                return draft
            }
        }
        return nil
    }

    static func parse(_ payload: String) -> BusinessCardDraft? {
        let text = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        let draft: BusinessCardDraft
        if text.uppercased().hasPrefix("BEGIN:VCARD") {
            guard let contacts = try? CNContactVCardSerialization.contacts(with: Data(text.utf8)),
                  let first = contacts.lazy.map(vCardDraft).first(where: hasContactFields) else {
                return nil
            }
            draft = first
        } else if text.uppercased().hasPrefix("MECARD:") {
            draft = meCardDraft(String(text.dropFirst("MECARD:".count)))
        } else {
            return nil
        }
        return hasContactFields(draft) ? draft : nil
    }

    private static func vCardDraft(_ contact: CNContact) -> BusinessCardDraft {
        var draft = BusinessCardDraft()
        draft.name = CNContactFormatter.string(from: contact, style: .fullName) ?? ""
        draft.namePhonetic = [contact.phoneticFamilyName, contact.phoneticGivenName]
            .filter { !$0.isEmpty }.joined(separator: " ")
        draft.company = contact.organizationName
        draft.department = contact.departmentName
        draft.jobTitle = contact.jobTitle
        draft.email = contact.emailAddresses.first.map { $0.value as String } ?? ""
        draft.website = contact.urlAddresses.first.map { $0.value as String } ?? ""
        if let postalAddress = contact.postalAddresses.first?.value {
            draft.address = CNPostalAddressFormatter.string(from: postalAddress, style: .mailingAddress)
                .components(separatedBy: .newlines).joined(separator: ", ")
        }
        if contact.isKeyAvailable(CNContactNoteKey) {
            draft.memo = contact.note
        }

        for number in contact.phoneNumbers {
            let value = number.value.stringValue
            switch number.label {
            case CNLabelPhoneNumberWorkFax, CNLabelPhoneNumberHomeFax, CNLabelPhoneNumberOtherFax:
                if draft.fax.isEmpty { draft.fax = value }
            case CNLabelWork:
                if draft.officePhone.isEmpty { draft.officePhone = value }
            case CNLabelPhoneNumberMobile, CNLabelPhoneNumberiPhone:
                draft.phone = value
            default:
                if draft.phone.isEmpty { draft.phone = value }
            }
        }
        return draft
    }

    private static func meCardDraft(_ body: String) -> BusinessCardDraft {
        var fields: [String: [String]] = [:]
        for field in split(body, on: ";") {
            guard let separator = field.firstIndex(of: ":") else { continue }
            let key = String(field[..<separator]).uppercased()
            let value = String(field[field.index(after: separator)...])
            fields[key, default: []].append(value)
        }

        func value(_ key: String) -> String {
            fields[key, default: []].map(unescape).first { !$0.isEmpty } ?? ""
        }

        var draft = BusinessCardDraft()
        draft.name = split(fields["N"]?.first ?? "", on: ",")
            .map(unescape).filter { !$0.isEmpty }.joined(separator: " ")
        draft.namePhonetic = value("SOUND")
        draft.company = value("ORG")
        draft.jobTitle = value("TITLE")
        draft.email = value("EMAIL")
        draft.phone = value("TEL")
        draft.officePhone = fields["TEL", default: []].map(unescape)
            .first { !$0.isEmpty && $0 != draft.phone } ?? ""
        draft.fax = value("FAX")
        draft.address = split(fields["ADR"]?.first ?? "", on: ",")
            .map(unescape).filter { !$0.isEmpty }.joined(separator: ", ")
        draft.website = value("URL")
        draft.memo = value("NOTE")
        return draft
    }

    private static func split(_ text: String, on delimiter: Character) -> [String] {
        var parts: [String] = []
        var part = ""
        var escaped = false
        for character in text {
            if character == delimiter && !escaped {
                parts.append(part)
                part = ""
            } else {
                part.append(character)
            }
            escaped = character == "\\" && !escaped
        }
        parts.append(part)
        return parts
    }

    private static func unescape(_ text: String) -> String {
        var result = ""
        var escaped = false
        for character in text {
            if escaped {
                result.append(character == "n" || character == "N" ? "\n" : character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else {
                result.append(character)
            }
        }
        if escaped { result.append("\\") }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func hasContactFields(_ draft: BusinessCardDraft) -> Bool {
        [draft.name, draft.company, draft.jobTitle, draft.email, draft.phone, draft.officePhone,
         draft.fax, draft.address, draft.website].contains {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}
