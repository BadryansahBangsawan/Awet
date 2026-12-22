// Usage: swift scripts/verify-update.swift <file> <signature> <public key>   (both base64)
// Checks an update against the key inside the built app, which is what installed copies will use.
import CryptoKit
import Foundation

let args = Array(CommandLine.arguments.dropFirst())
guard args.count == 3, let file = FileManager.default.contents(atPath: args[0]),
      let signature = Data(base64Encoded: args[1]), let raw = Data(base64Encoded: args[2]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw)
else { exit(2) }
exit(key.isValidSignature(signature, for: file) ? 0 : 1)
