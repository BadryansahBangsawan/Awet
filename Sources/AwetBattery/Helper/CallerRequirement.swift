import CryptoKit
import Foundation
import Security

/// Who may talk to whom: both sides must be signed with the same certificate, whatever that certificate is.
package enum CallerRequirement: Equatable, Sendable {
    case signed(String)
    /// Debug builds without a certificate only.
    case anyone
    case nobody

    package static func make(identifier: String, leaf: Data?, isDebug: Bool) -> CallerRequirement {
        guard let leaf, leaf.count == 20 else { return isDebug ? .anyone : .nobody }
        let hash = leaf.map { String(format: "%02x", $0) }.joined()
        return .signed("identifier \"\(identifier)\" and certificate leaf = H\"\(hash)\"")
    }

    package static func forCallers(of identifier: String) -> CallerRequirement {
        #if DEBUG
        make(identifier: identifier, leaf: ownLeaf(), isDebug: true)
        #else
        make(identifier: identifier, leaf: ownLeaf(), isDebug: false)
        #endif
    }

    /// SHA-1 of the certificate this process was signed with, the form requirements use. nil when ad-hoc or unsigned.
    package static func ownLeaf() -> Data? {
        var code: SecCode?
        var file: SecStaticCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCheckValidity(code, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file else { return nil }
        return leaf(of: file)
    }

    static func leaf(ofFileAt url: URL) -> Data? {
        var file: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &file) == errSecSuccess, let file else { return nil }
        return leaf(of: file)
    }

    private static func leaf(of file: SecStaticCode) -> Data? {
        var details: CFDictionary?
        guard SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSSigningInformation), &details) == errSecSuccess,
              let certificates = (details as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first else { return nil }
        return Data(Insecure.SHA1.hash(data: SecCertificateCopyData(leaf) as Data))
    }

    /// Checks a program on disk before it is handed to the administrator prompt.
    func accepts(fileAt url: URL) -> Bool {
        guard case .signed(let text) = self else { return self == .anyone }
        var file: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &file) == errSecSuccess, let file,
              SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess else { return false }
        return SecStaticCodeCheckValidity(file, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess
    }
}
