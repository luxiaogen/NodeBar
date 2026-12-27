import Foundation

enum AppLanguage: String, CaseIterable {
    case system
    case chinese = "zh-Hans"
    case english = "en"

    static let didChange = Notification.Name("NodeBarLanguageDidChange")
    private static let key = "interfaceLanguage"

    static var selection: AppLanguage {
        get { UserDefaults.standard.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .system }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }

    func resolve(_ preferred: [String]) -> AppLanguage {
        guard self == .system else { return self }
        for identifier in preferred {
            switch Locale.Language(identifier: identifier).languageCode?.identifier {
            case "zh": return .chinese
            case "en": return .english
            default: continue
            }
        }
        return .english
    }

    static var current: AppLanguage { selection.resolve(Locale.preferredLanguages) }

    var label: String {
        switch self {
        case .system: return L("跟随系统")
        case .chinese: return "简体中文"
        case .english: return "English"
        }
    }
}

// 中文原文兼作缺少翻译时的回退。只翻译模板，不对主机名或外部命令输出做查表。
private let english = Bundle.main.url(forResource: "en", withExtension: "lproj").flatMap(Bundle.init(url:))

private func render(_ key: String, _ values: [CustomStringConvertible]) -> String {
    let template = AppLanguage.current == .english
        ? english?.localizedString(forKey: key, value: key, table: nil) ?? key : key
    return values.isEmpty ? template : String(format: template, arguments: values.map(\.description))
}

func L(_ key: String, _ values: CustomStringConvertible...) -> String {
    render(key, values)
}

/// 缓存的是消息及其参数，等显示时才翻译。切换语言无需重新解析设置或重连 SSH。
struct LocalizedMessage: CustomStringConvertible {
    private let key: String
    private let values: [CustomStringConvertible]

    init(_ key: String, _ values: CustomStringConvertible...) {
        self.key = key
        self.values = values
    }

    var description: String { render(key, values) }
}
