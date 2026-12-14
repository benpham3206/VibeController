enum RemoteIdentity {
    // Reject unknown devices, including trackpads and generic Apple keyboards.
    static func matches(vendor: Int?, product: String?) -> Bool {
        guard vendor == 0x004C, let product else { return false }
        return ["siri remote", "apple tv remote", "apple tv siri remote"].contains(product.lowercased())
    }
}
