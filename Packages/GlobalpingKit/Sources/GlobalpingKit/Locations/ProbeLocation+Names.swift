import Foundation

extension ProbeLocation {
	public var countryName: String {
		LocationCatalog.countryName(code: country) ?? country
	}

	/// `City, Country`, or `City, State` in the US.
	public var placeName: String {
		if let state, country == "US" {
			return "\(city), \(LocationCatalog.stateName(code: state) ?? state)"
		}

		return "\(city), \(countryName)"
	}

	/// `Network · AS123`.
	public var networkName: String {
		"\(network) · AS\(asn)"
	}
}
