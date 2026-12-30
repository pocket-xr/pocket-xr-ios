import CryptoKit
import Foundation

/// PC helper protocol v2 (pocket-xr's pc-helper/PROTOCOL-V2.md, Dec 2026): after pairing, this phone's token never
/// crosses the network. The phone says {"op":"hello","v":2}, the helper answers with a nonce, and the request goes as
/// {"v":2,"id":tokenId(token),"body":request JSON string,"auth":sign(token, nonce, body)}. The same hashes as Android's
/// PcVrHelper and the Windows, Linux and Deck helpers.
public enum HelperProtocolV2 {
    static func hex<D: Sequence>(_ bytes: D) -> String where D.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// Which phone: the SHA-256 of its token, which says nothing of the token itself.
    public static func tokenId(_ token: String) -> String { hex(SHA256.hash(data: Data(token.utf8))) }

    /// HMAC-SHA256 keyed by the token over the nonce, a newline and the request as sent.
    public static func sign(token: String, nonce: String, body: String) -> String {
        hex(HMAC<SHA256>.authenticationCode(for: Data((nonce + "\n" + body).utf8), using: SymmetricKey(data: Data(token.utf8))))
    }

    /// The signed request line's fields.
    public static func envelope(token: String, nonce: String, body: String) -> [String: Any] {
        ["v": 2, "id": tokenId(token), "body": body, "auth": sign(token: token, nonce: nonce, body: body)]
    }
}
