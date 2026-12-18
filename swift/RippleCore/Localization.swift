import Foundation

/// Lightweight localization helper backed by standard Apple `.lproj/Localizable.strings`
/// tables in the app bundle (`en` and `zh-Hans`). Automatically follows macOS system language.
public enum RippleL10n {
    public static func string(_ key: String, bundle: Bundle = .main) -> String {
        bundle.localizedString(forKey: key, value: key, table: nil)
    }

    public static func format(_ key: String, bundle: Bundle = .main, _ args: CVarArg...) -> String {
        let template = string(key, bundle: bundle)
        guard !args.isEmpty else { return template }
        return String(format: template, locale: Locale.current, arguments: args)
    }
}
