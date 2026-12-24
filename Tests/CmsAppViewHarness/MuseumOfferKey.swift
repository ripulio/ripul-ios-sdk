import CryptoKit
import Foundation

/// The museum's key for Apple's promotional offers, new each run: Apple's test store has it in its configuration, and the
/// museum's server signs with it.
struct MuseumOfferKey {
    /// Eight hexadecimal digits, as Xcode numbers one.
    let id = "4D555345"
    private let key: P256.Signing.PrivateKey

    init() { key = .init() }

    /// As a check hands it to the app, where the server is.
    var handed: String { key.rawRepresentation.base64EncodedString() }
    init?(handed: String?) {
        guard let raw = handed.flatMap({ Data(base64Encoded: $0) }), let key = try? P256.Signing.PrivateKey(rawRepresentation: raw) else { return nil }
        self.key = key
    }

    /// What is on sale (Membership.storekit) with this key in it, as a file for `SKTestSession`.
    func configuration(_ bundle: Bundle) throws -> URL {
        guard let plans = bundle.url(forResource: "Membership", withExtension: "storekit"),
              var config = try JSONSerialization.jsonObject(with: Data(contentsOf: plans)) as? [String: Any] else { throw CocoaError(.fileNoSuchFile) }
        config["subscriptionOffersKeyPair"] = ["id": id, "privateKey": asXcodeWritesIt.base64EncodedString()]
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("Membership-\(UUID().uuidString).storekit")
        try JSONSerialization.data(withJSONObject: config).write(to: copy)
        return copy
    }

    /// The row a site's server answers when it is asked to sign an offer (`subscriptions.signature`): one signed text.
    func signs(_ offer: String, of product: String, in app: String) throws -> [String: Any] {
        func part(_ data: Data) -> String {
            data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let header = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": id, "typ": "JWT"])
        let claims = try JSONSerialization.data(withJSONObject: [
            "iss": "4d757365-756d-4000-8000-000000000000", "iat": Int(Date().timeIntervalSince1970), "aud": "promotional-offer", "bid": app,
            "nonce": UUID().uuidString.lowercased(), "productId": product, "offerIdentifier": offer
        ] as [String: Any])
        let words = part(header) + "." + part(claims)
        return ["jws": words + "." + part(try key.signature(for: Data(words.utf8)).rawRepresentation)]
    }

    /// The same in the four parts Apple took before, in its own order. Apple's test store on iOS 26 takes only the other.
    func signsInParts(_ offer: String, of product: String, for stamp: String, in app: String) throws -> [String: Any] {
        let nonce = UUID().uuidString.lowercased(), time = Int(Date().timeIntervalSince1970 * 1000)
        let words = [app, id, product, offer, stamp.lowercased(), nonce, String(time)].joined(separator: "\u{2063}")
        let proof = try key.signature(for: Data(words.utf8)).derRepresentation
        return ["key_id": id, "nonce": nonce, "signature": proof.base64EncodedString(), "timestamp": time]
    }

    /// PKCS#8 with the curve named inside the key as well. CryptoKit's own leaves that out, and Apple's test store then
    /// refuses every offer.
    private var asXcodeWritesIt: Data {
        func part(_ tag: UInt8, _ body: Data) -> Data { Data([tag]) + Data(body.count < 128 ? [UInt8(body.count)] : [0x81, UInt8(body.count)]) + body }
        let ecKey = Data([6, 7, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 2, 1]), curve = Data([6, 8, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 3, 1, 7])
        let inner = Data([2, 1, 1]) + part(4, key.rawRepresentation) + part(0xA0, curve) + part(0xA1, part(3, Data([0]) + key.publicKey.x963Representation))
        return part(0x30, Data([2, 1, 0]) + part(0x30, ecKey + curve) + part(4, part(0x30, inner)))
    }
}
