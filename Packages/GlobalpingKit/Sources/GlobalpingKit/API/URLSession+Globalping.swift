import Foundation

extension URLSession {
	/// The session for Globalping's services. It has no URL cache: the API marks finished measurements and the probe
	/// list as cacheable, and a cached response would store its request, Bearer token included, on disk. ETags are
	/// handled explicitly instead.
	public static let globalping: URLSession = {
		let configuration = URLSessionConfiguration.default
		configuration.urlCache = nil
		configuration.requestCachePolicy = .reloadIgnoringLocalCacheData

		return URLSession(configuration: configuration)
	}()
}
