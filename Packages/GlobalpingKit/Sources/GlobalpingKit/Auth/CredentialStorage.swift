import Foundation
import Security
import Synchronization

/// What the app signs in with.
public enum Credential: Codable, Sendable, Hashable {
	/// A token created on the dashboard's Tokens page. The user manages it there, so signing out only forgets it.
	case apiToken(String)
	/// Tokens from signing in with globalping-auth, revoked on sign-out.
	case oauth(OAuthTokens)

	/// The token the API is sent.
	public var accessToken: String {
		switch self {
			case .apiToken(let token): token
			case .oauth(let tokens): tokens.accessToken
		}
	}
}

/// Keeps the credential between launches.
public protocol CredentialStorage: Sendable {
	func load() throws -> Credential?
	func save(_ credential: Credential) throws
	func delete() throws
}

/// A generic password item in the login keychain, holding the credential as JSON.
public struct KeychainCredentialStorage: CredentialStorage {
	public let service: String
	public let account: String

	public init(service: String, account: String = "credential") {
		self.service = service
		self.account = account
	}

	private var query: [CFString: Any] {
		[
			kSecClass: kSecClassGenericPassword,
			kSecAttrService: service,
			kSecAttrAccount: account,
		]
	}

	public func load() throws -> Credential? {
		var query = query
		query[kSecReturnData] = true
		query[kSecMatchLimit] = kSecMatchLimitOne

		var result: CFTypeRef?
		let status = SecItemCopyMatching(query as CFDictionary, &result)

		switch status {
			case errSecSuccess:
				guard let data = result as? Data else {
					throw KeychainError(status: errSecDecode)
				}

				return try JSONDecoder().decode(Credential.self, from: data)
			case errSecItemNotFound:
				return nil
			default:
				throw KeychainError(status: status)
		}
	}

	public func save(_ credential: Credential) throws {
		let data = try JSONEncoder().encode(credential)
		let status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)

		switch status {
			case errSecSuccess:
				return
			case errSecItemNotFound:
				var item = query
				item[kSecValueData] = data
				item[kSecAttrLabel] = "Globalping"

				let addStatus = SecItemAdd(item as CFDictionary, nil)

				guard addStatus == errSecSuccess else {
					throw KeychainError(status: addStatus)
				}
			default:
				throw KeychainError(status: status)
		}
	}

	public func delete() throws {
		let status = SecItemDelete(query as CFDictionary)

		guard status == errSecSuccess || status == errSecItemNotFound else {
			throw KeychainError(status: status)
		}
	}
}

public struct KeychainError: LocalizedError, Sendable, Hashable, CustomStringConvertible {
	public let status: OSStatus

	public var description: String {
		SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)"
	}

	public var errorDescription: String? {
		description
	}
}

/// Keeps the credential in memory only, for tests and previews.
public final class InMemoryCredentialStorage: CredentialStorage {
	private let credential: Mutex<Credential?>

	public init(_ credential: Credential? = nil) {
		self.credential = Mutex(credential)
	}

	public var stored: Credential? {
		credential.withLock { $0 }
	}

	public func load() throws -> Credential? {
		stored
	}

	public func save(_ credential: Credential) throws {
		self.credential.withLock { $0 = credential }
	}

	public func delete() throws {
		credential.withLock { $0 = nil }
	}
}
