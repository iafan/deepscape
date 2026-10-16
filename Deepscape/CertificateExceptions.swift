import Foundation
import Security

/// Server certificates the user chose to trust despite a failed validation ("Continue Anyway"
/// on a certificate error), so self-signed hosts on a LAN or in development can be browsed.
///
/// An exception pins the exact leaf certificate for a host and port: a different certificate
/// served there later (a renewal, or an interception) fails validation again rather than riding
/// on the earlier decision. Exceptions live in memory for the app session and are shared by
/// every tab — like Safari, they're never written to disk, so a relaunch asks again.
final class CertificateExceptions {
    static let shared = CertificateExceptions()

    private var accepted: [String: Data] = [:]

    private static func key(host: String, port: Int) -> String { "\(host):\(port)" }

    private static func leafData(_ trust: SecTrust) -> Data? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else { return nil }
        return SecCertificateCopyData(leaf) as Data
    }

    /// Record the leaf certificate of `trust` as accepted for `host:port`.
    func accept(_ trust: SecTrust, host: String, port: Int) {
        guard let data = Self.leafData(trust) else { return }
        accepted[Self.key(host: host, port: port)] = data
    }

    /// Whether `trust`'s leaf certificate is the one accepted for `host:port`.
    func isAccepted(_ trust: SecTrust, host: String, port: Int) -> Bool {
        guard let stored = accepted[Self.key(host: host, port: port)] else { return false }
        return Self.leafData(trust) == stored
    }

    /// The server trust attached to a certificate-validation failure, or nil for any other
    /// error. Only these failures can be overridden, and the trust is what gets pinned.
    static func overridableTrust(in error: NSError) -> SecTrust? {
        guard error.domain == NSURLErrorDomain,
              (NSURLErrorServerCertificateNotYetValid...NSURLErrorServerCertificateHasBadDate)
                .contains(error.code),
              let value = error.userInfo[NSURLErrorFailingURLPeerTrustErrorKey] else { return nil }
        // userInfo is untyped; a SecTrust bridges as a CF object, so check its type ID.
        let object = value as CFTypeRef
        guard CFGetTypeID(object) == SecTrustGetTypeID() else { return nil }
        return (object as! SecTrust)
    }
}
