import Foundation

public enum InviteeResponse: String, Equatable, Hashable, Sendable, Codable {
    case accepted, declined, tentative, pending, unknown
}

public struct Invitee: Equatable, Hashable, Sendable, Identifiable, Codable {
    /// For display, never empty.
    public var name: String
    /// Lower case, without "mailto:"; nil when the invite gave none.
    public var email: String?
    public var isOrganizer: Bool
    public var response: InviteeResponse
    public var id: String { email ?? "name:" + name.lowercased() }

    public init(name: String, email: String?, isOrganizer: Bool = false, response: InviteeResponse = .unknown) {
        self.name = name
        self.email = email
        self.isOrganizer = isOrganizer
        self.response = response
    }
}

/// One attendee exactly as the calendar gave it, before any cleaning.
public struct RawInvitee: Equatable, Sendable {
    public var name: String?
    /// Usually "mailto:riley@example.com"; may be a phone number or nil.
    public var address: String?
    public var isCurrentUser: Bool
    public var isOrganizer: Bool
    /// False for rooms, resources and groups.
    public var isPerson: Bool
    public var response: InviteeResponse

    public init(name: String?, address: String?, isCurrentUser: Bool = false,
                isOrganizer: Bool = false, isPerson: Bool = true, response: InviteeResponse = .unknown) {
        self.name = name
        self.address = address
        self.isCurrentUser = isCurrentUser
        self.isOrganizer = isOrganizer
        self.isPerson = isPerson
        self.response = response
    }
}

public struct InviteeList: Equatable, Sendable {
    /// The person using this Mac, when the invite lists them.
    public var me: Invitee?
    /// Everyone else, at most `InviteeReader.maxOthers`, in the calendar's order.
    public var others: [Invitee]
    /// Others beyond the cap.
    public var hiddenCount: Int

    public static let empty = InviteeList()

    public init(me: Invitee? = nil, others: [Invitee] = [], hiddenCount: Int = 0) {
        self.me = me
        self.others = others
        self.hiddenCount = hiddenCount
    }

    /// `others` without those who declined.
    public var candidates: [Invitee] { others.filter { $0.response != .declined } }

    public var organizer: Invitee? {
        if let me, me.isOrganizer { return me }
        return others.first(where: \.isOrganizer)
    }
}

public enum InviteeReader {
    public static let maxOthers = 50

    public static func read(_ raw: [RawInvitee]) -> InviteeList {
        var me: Invitee?
        var others: [Invitee] = []
        var indexByID: [String: Int] = [:]

        for entry in raw where entry.isPerson {
            let email = email(fromAddress: entry.address)
            let invitee = Invitee(
                name: displayName(name: entry.name, email: email),
                email: email, isOrganizer: entry.isOrganizer, response: entry.response)
            if entry.isCurrentUser {
                if me == nil { me = invitee }
                continue
            }
            if let index = indexByID[invitee.id] {
                if invitee.isOrganizer { others[index].isOrganizer = true }
                if others[index].response == .unknown { others[index].response = invitee.response }
            } else {
                indexByID[invitee.id] = others.count
                others.append(invitee)
            }
        }
        if let myEmail = me?.email { others.removeAll { $0.email == myEmail } }
        let hidden = max(0, others.count - maxOthers)
        return InviteeList(me: me, others: Array(others.prefix(maxOthers)), hiddenCount: hidden)
    }

    public static func email(fromAddress address: String?) -> String? {
        var text = (address ?? "").trimmingCharacters(in: .whitespaces)
        if text.lowercased().hasPrefix("mailto:") { text = String(text.dropFirst("mailto:".count)) }
        text = text.trimmingCharacters(in: .whitespaces).lowercased()
        return text.contains("@") ? text : nil
    }

    public static func displayName(name: String?, email: String?) -> String {
        var cleaned = collapse(name ?? "")
        if !cleaned.isEmpty, !cleaned.contains("@") {
            let parts = cleaned.components(separatedBy: ",")
            if parts.count == 2 {
                let last = parts[0].trimmingCharacters(in: .whitespaces)
                let first = parts[1].trimmingCharacters(in: .whitespaces)
                if !last.isEmpty, !first.isEmpty { cleaned = first + " " + last }
            }
            return cleaned
        }
        if let email, let local = email.split(separator: "@", omittingEmptySubsequences: false).first {
            let words = local.split(whereSeparator: { ".-_".contains($0) })
                .filter { !$0.allSatisfy(\.isNumber) }
                .map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
            if !words.isEmpty { return words.joined(separator: " ") }
        }
        return "Unknown"
    }

    private static func collapse(_ text: String) -> String {
        text.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }
}
