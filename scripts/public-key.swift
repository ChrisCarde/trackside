// Prints the public half of the update key given on standard input.
import CryptoKit
import Foundation

guard let key = readLine().flatMap({ Data(base64Encoded: $0) }),
      let pair = try? Curve25519.Signing.PrivateKey(rawRepresentation: key) else { exit(1) }
print(pair.publicKey.rawRepresentation.base64EncodedString())
