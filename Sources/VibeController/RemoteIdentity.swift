enum RemoteIdentity {
    // Over Bluetooth the USB-C Siri Remote names itself by serial number, so
    // its product ID identifies it. Older remotes still match by name.
    static let usbCSiriRemoteProductID = 0x0315

    // Reject unknown devices, including trackpads and generic Apple keyboards.
    static func matches(vendor: Int?, productID: Int?, product: String?) -> Bool {
        guard vendor == 0x004C else { return false }
        if productID == usbCSiriRemoteProductID { return true }
        guard let product else { return false }
        return ["siri remote", "apple tv remote", "apple tv siri remote"].contains(product.lowercased())
    }
}
