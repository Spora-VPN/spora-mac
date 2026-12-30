import Foundation

/// User-facing error vocabulary (Android parity: `UserError`). Raw Rust error
/// strings are English debug text — never shown. Each case maps to a localized
/// string via `messageKey`, resolved by the UI layer (which owns the String
/// Catalog). Errors are snapshotted per connection at failure time and survive
/// service teardown (see `AppModel`).
public enum SporaError: Error, Equatable, Sendable, Codable, CaseIterable {
    case invalidUrl
    case connectFailed
    /// The link asks for a newer Spora than this one: this app needs an
    /// update.
    case appOutdated
    /// The sharer answered and runs an older Spora than the link lets it:
    /// the app on the sharing device needs an update, and trying again does
    /// not help.
    case sharerOutdated
    case shareFailed
    /// The service that holds the device identity is not up.
    case shareUnavailable
    /// The share was made under a device identity this Mac no longer has (its
    /// service state was lost): only a new share (a new link) helps.
    case shareLinkLost
    /// Spora's relays off and none of the user's own: no share can be made.
    case noRelays
    /// Spora's relays asked for, and the API could not be reached.
    case relaysUnreachable
    /// The API answered with no relays.
    case noSporaRelays
    case vpnPermissionDenied
    case vpnUnavailable
    /// The direct build's tunnel is a system extension: the user has not
    /// allowed it (yet) in System Settings.
    case extensionNotAllowed
    /// The direct build runs outside /Applications, where macOS refuses to
    /// activate a system extension.
    case notInApplications
    case generic

    /// String Catalog key for the localized message.
    public var messageKey: String {
        switch self {
        case .invalidUrl: return "error_invalid_url"
        case .connectFailed: return "error_connect_failed"
        case .appOutdated: return "error_app_outdated"
        case .sharerOutdated: return "error_sharer_outdated"
        case .shareFailed: return "error_share_failed"
        case .shareUnavailable: return "error_share_unavailable"
        case .shareLinkLost: return "error_share_link_lost"
        case .noRelays: return "error_no_relays"
        case .relaysUnreachable: return "error_relays_unreachable"
        case .noSporaRelays: return "error_no_spora_relays"
        case .vpnPermissionDenied: return "error_vpn_permission"
        case .vpnUnavailable: return "error_vpn_unavailable"
        case .extensionNotAllowed: return "error_extension_not_allowed"
        case .notInApplications: return "error_not_in_applications"
        case .generic: return "error_generic"
        }
    }

    /// The relay settings are the fix: the error offers to open them.
    public var opensRelaySettings: Bool { self == .noRelays || self == .noSporaRelays }

    /// Reverse-lookup from a `messageKey` (used to decode an error carried
    /// across the app ↔ tunnel-appex boundary).
    public init(messageKey: String?) {
        self = SporaError.allCases.first { $0.messageKey == messageKey } ?? .generic
    }

    /// Parse the harness `err=` token (Android `UserError.valueOf`).
    public init(token: String?) {
        switch token?.uppercased() {
        case "INVALID_URL": self = .invalidUrl
        case "CONNECT_FAILED": self = .connectFailed
        case "APP_OUTDATED": self = .appOutdated
        case "SHARER_OUTDATED": self = .sharerOutdated
        case "SHARE_FAILED": self = .shareFailed
        case "SHARE_UNAVAILABLE": self = .shareUnavailable
        case "SHARE_LINK_LOST": self = .shareLinkLost
        case "NO_RELAYS": self = .noRelays
        case "RELAYS_UNREACHABLE": self = .relaysUnreachable
        case "NO_SPORA_RELAYS": self = .noSporaRelays
        case "VPN_PERMISSION_DENIED", "VPN_PERMISSION": self = .vpnPermissionDenied
        case "VPN_UNAVAILABLE": self = .vpnUnavailable
        case "EXTENSION_NOT_ALLOWED": self = .extensionNotAllowed
        case "NOT_IN_APPLICATIONS": self = .notInApplications
        default: self = .generic
        }
    }

    /// Map a raw FFI error into the user vocabulary (Android `toUserError`).
    /// `ConnectError.InvalidUrl` → invalid link; a link from a newer Spora →
    /// update this app; an outdated sharer → update there; other connect errors →
    /// couldn't-connect; a share under a lost identity → make a new link; the
    /// service down → unavailable; no relay advice → no Spora relays; other
    /// share errors → couldn't-start-sharing.
    public static func from(_ error: Error, defaultCase: SporaError = .generic) -> SporaError {
        switch error {
        case ConnectError.InvalidUrl:
            return .invalidUrl
        case ConnectError.AppOutdated:
            return .appOutdated
        case ConnectError.SharerOutdated:
            return .sharerOutdated
        case is ConnectError:
            return .connectFailed
        case ShareError.IdentityMismatch:
            return .shareLinkLost
        case ShareError.NotInitialized:
            return .shareUnavailable
        case ShareError.NoRelayAdvice:
            return .noSporaRelays
        case is ShareError:
            return .shareFailed
        default:
            return defaultCase
        }
    }
}
