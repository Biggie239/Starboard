import Foundation

public extension Error {
    /// What a log may say about an error in public: its kind, and its code where the kind is
    /// known to number its cases itself. Never its text: an error description can carry a file
    /// path, and with it the name of an attachment. A domain or code that an error sets for
    /// itself is not trusted either and stays out.
    var logSummary: String {
        let bridged = self as NSError
        if ErrorLogSummary.frameworkDomains.contains(bridged.domain) {
            return "\(bridged.domain) \(bridged.code)"
        }
        // An `NSError` object from an unknown domain: nothing about it is safe to repeat.
        if type(of: self as Any) is NSError.Type {
            return "unknown"
        }
        // A Swift error type's name comes from the code. Its code is the case number only while
        // the type leaves the bridging to Swift: a type that sets domain or code itself
        // (`CustomNSError`) gets no code, whatever domain it names.
        let typeName = String(reflecting: type(of: self))
        if self is any CustomNSError || bridged.domain != typeName {
            return typeName
        }
        return "\(typeName) \(bridged.code)"
    }
}

private enum ErrorLogSummary {
    /// Domains whose codes the system frameworks define.
    static let frameworkDomains: Set<String> = [
        NSCocoaErrorDomain,
        NSPOSIXErrorDomain,
        NSOSStatusErrorDomain,
        NSURLErrorDomain,
        "CKErrorDomain",
        "NSSQLiteErrorDomain",
        "UNErrorDomain",
        "CSIndexErrorDomain",
        "com.apple.AuthenticationServices.AuthorizationError",
    ]
}
