import CryptoKit
import Foundation

/// A Proof Key for Code Exchange pair (RFC 7636) with the S256 method, which globalping-auth requires of every
/// client: the verifier stays here, the challenge goes into the authorization request.
public struct PKCE: Sendable, Hashable {
	public static let method = "S256"

	/// 43 characters of base64url, from 32 random bytes.
	public let verifier: String

	/// The base64url SHA-256 of the verifier, without padding.
	public var challenge: String {
		Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
	}

	public init(verifier: String) {
		self.verifier = verifier
	}

	/// A pair with a new random verifier.
	public static func generate() -> PKCE {
		PKCE(verifier: randomURLSafeString(byteCount: 32))
	}

	/// Random bytes as base64url, for verifiers and the authorization request's `state`.
	static func randomURLSafeString(byteCount: Int) -> String {
		var generator = SystemRandomNumberGenerator()

		return Data((0..<byteCount).map { _ in UInt8.random(in: .min ... .max, using: &generator) }).base64URLEncodedString()
	}
}

extension Data {
	/// Base64 with the URL-safe alphabet and no padding (RFC 4648 §5).
	func base64URLEncodedString() -> String {
		base64EncodedString()
			.replacingOccurrences(of: "+", with: "-")
			.replacingOccurrences(of: "/", with: "_")
			.replacingOccurrences(of: "=", with: "")
	}
}
