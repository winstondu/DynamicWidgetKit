import Foundation

public enum WidgetFailure: LocalizedError {
    case incompatible, invalidDownload, missing, changed, unavailable, failed

    public var errorDescription: String? {
        switch self {
        case .incompatible: "Update the app to use this widget."
        case .invalidDownload: "Couldn’t verify this download. Refresh the catalog."
        case .missing: "Choose an installed widget in Edit Widget."
        case .changed: "Widget changed. Reopen it and try again."
        case .unavailable: "Open the app to finish setup."
        case .failed: "Couldn’t load the catalog. Try again."
        }
    }
}
