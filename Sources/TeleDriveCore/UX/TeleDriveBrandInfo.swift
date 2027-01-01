import Foundation

/// Centralized brand metadata, developer attribution, and external support configuration.
public enum TeleDriveBrandInfo {
    public static let appName = "TeleDrive"
    public static let tagline = "Personal cloud storage powered by Telegram."
    public static let developerCredit = "Developed by Riyad Hasan"
    public static let supportButtonTitle = "Buy Me a Coffee"
    public static let supportComingSoonCaption = "Link Coming Soon"
    public static let engineDescription = "Telegram TDLib (1.8.71)"

    /// Placeholder URL used until the developer configures a verified external Buy Me a Coffee URL.
    /// Never invents a live payment link.
    public static let placeholderDonationURLString = "https://buymeacoffee.com/YOUR_USERNAME"

    /// Resolves the configured donation URL string from `Info.plist` (`TeleDriveDonationURL`)
    /// or falls back to the explicit placeholder.
    public static func configuredDonationURLString(bundle: Bundle = .main) -> String {
        if let configured = bundle.object(forInfoDictionaryKey: "TeleDriveDonationURL") as? String {
            let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return placeholderDonationURLString
    }

    /// Validates that a donation URL is a real, non-placeholder HTTPS URL safe to open externally.
    public static func validatedDonationURL(from rawString: String) -> URL? {
        let trimmed = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lowered = trimmed.lowercased()
        let placeholderMarkers = ["your_username", "your-username", "placeholder", "example.com", "changeme"]
        if placeholderMarkers.contains(where: { lowered.contains($0) }) {
            return nil
        }
        guard let url = URL(string: trimmed),
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return url
    }

    public static func activeDonationURL(bundle: Bundle = .main) -> URL? {
        validatedDonationURL(from: configuredDonationURLString(bundle: bundle))
    }
}
