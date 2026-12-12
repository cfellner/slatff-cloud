// slatff-se: a P-256 signing key inside the Secure Enclave, for the IDE bridge's DPoP proofs.
//
// The private key is created in the Secure Enclave and never leaves it. What the bridge stores
// is an encrypted reference ("blob") that only the Secure Enclave of this Mac can use.
// Software running as this user can still ask for signatures while it runs on this Mac;
// it cannot copy the key to another computer (docs/THREATS.md).
//
// Build:  swiftc -O slatff-se.swift -o slatff-se      (bridge.py hardware-key enable does this)
// Use:    slatff-se available          "yes" and exit 0, or "no" and exit 1
//         slatff-se create             new key: {"blob": ..., "x": ..., "y": ...}
//         slatff-se serve              first line on standard input: the blob. Answers with the
//                                      public key, then one signature per line of base64 input.
// Signatures are ES256 (ECDSA P-256, SHA-256) in the JWS form: r and s, 64 bytes, base64url.
import CryptoKit
import Foundation

func b64u(_ data: Data) -> String {
    return data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("slatff-se: " + message + "\n").utf8))
    exit(1)
}

func publicPart(_ key: SecureEnclave.P256.Signing.PrivateKey) -> String {
    let raw = key.publicKey.rawRepresentation          // x and y, 32 bytes each
    let x = b64u(Data(raw.prefix(32)))
    let y = b64u(Data(raw.suffix(32)))
    return "\"x\":\"\(x)\",\"y\":\"\(y)\""
}

let command = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ""

switch command {
case "available":
    print(SecureEnclave.isAvailable ? "yes" : "no")
    exit(SecureEnclave.isAvailable ? 0 : 1)

case "create":
    guard SecureEnclave.isAvailable else { fail("no Secure Enclave on this computer") }
    do {
        let key = try SecureEnclave.P256.Signing.PrivateKey()
        print("{\"blob\":\"\(key.dataRepresentation.base64EncodedString())\",\(publicPart(key))}")
    } catch {
        fail("could not create a key: \(error)")
    }

case "serve":
    guard let first = readLine(),
          let blob = Data(base64Encoded: first.trimmingCharacters(in: .whitespacesAndNewlines)) else {
        fail("no key given")
    }
    let key: SecureEnclave.P256.Signing.PrivateKey
    do {
        key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: blob)
    } catch {
        fail("this key cannot be used on this Mac: \(error)")
    }
    print("{\(publicPart(key))}")
    fflush(stdout)
    while let line = readLine() {
        if let message = Data(base64Encoded: line.trimmingCharacters(in: .whitespacesAndNewlines)),
           let signature = try? key.signature(for: message) {
            print(b64u(signature.rawRepresentation))
        } else {
            print("error")
        }
        fflush(stdout)
    }

default:
    fail("usage: slatff-se available | create | serve")
}
