import Foundation

/// Long IP addresses over two lines, as the website's results table writes them (`splitIPv6` in
/// `results-table-output.html`).
public enum AddressLines {
	/// The address on two lines when it has more than four non-empty groups, split after the fourth group, or after
	/// the third when the fourth is empty, with the second line starting with `:`. Other addresses, such as IPv4 and
	/// short IPv6 addresses, stay on one line.
	///
	/// For example, `2a00:1450:4001:82b::200e` becomes `2a00:1450:4001:82b` and `::200e`.
	public static func split(_ address: String) -> [String] {
		let groups = address.split(separator: ":", omittingEmptySubsequences: false)

		guard groups.count(where: { !$0.isEmpty }) > 4 else {
			return [address]
		}

		let splitIndex = groups[3].isEmpty ? 3 : 4

		return [groups[..<splitIndex].joined(separator: ":"), ":" + groups[splitIndex...].joined(separator: ":")]
	}
}
