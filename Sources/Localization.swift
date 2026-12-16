import Foundation
import Observation

// The app's own interface language is independent of terminal locales and macOS.
@Observable final class AppLanguage {
    static let shared = AppLanguage()
    private static let key = "uiLanguage"
    private static var saved: String {
        UserDefaults.standard.string(forKey: key) == "en" ? "en" : "zh-Hans"
    }
    var code = AppLanguage.saved {
        didSet { UserDefaults.standard.set(code, forKey: Self.key) }
    }

    static var english: Bool {
        // SwiftUI observes the choice. Background command failures read the persisted value.
        (Thread.isMainThread ? shared.code : saved) == "en"
    }
    static let englishBundle = Bundle.main.resourceURL.flatMap {
        Bundle(url: $0.appendingPathComponent("en.lproj"))
    }
}

func L(_ key: String) -> String {
    guard AppLanguage.english else { return key }
    return AppLanguage.englishBundle?.localizedString(forKey: key, value: key, table: nil) ?? key
}

func L(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: L(key), arguments: arguments)
}

func localizedCount(_ count: Int, _ key: String, singular: String) -> String {
    if count == 1 && AppLanguage.english { return singular }
    return L(key, count)
}

// Only for diagnostics produced by Route. Never translate user-defined names,
// policy chains, shell output or configuration values.
func routeMessage(_ raw: String) -> String {
    guard AppLanguage.english else { return raw }
    let exact = L(raw)
    if exact != raw { return exact }
    if raw.hasPrefix("已暂停 · ") {
        return L("已暂停 · ") + routeMessage(String(raw.dropFirst("已暂停 · ".count)))
    }
    if raw.hasPrefix("已拒绝启动 "), let split = raw.range(of: " · ") {
        return L("已拒绝启动 ") + raw[..<split.lowerBound].dropFirst("已拒绝启动 ".count) + " · " + routeMessage(String(raw[split.upperBound...]))
    }
    for prefix in ["剩余额度 ≤ ", "数据目录归属或类型异常，未修改 ", "旧目录归属或类型异常，未修改 ",
                   "目标不是普通目录，未覆盖 ", "请检查旧数据链接 ", "新旧数据目录同时存在，未覆盖 "] where raw.hasPrefix(prefix) {
        let tail = String(raw.dropFirst(prefix.count))
        return L(prefix) + (prefix.hasPrefix("新旧") ? tail.replacingOccurrences(of:" 或 ", with:" or ") : tail)
    }
    for (start, end) in [("请先给 ", " 选择其他供应商，再清空其接口地址"), ("请在菜单栏为 ", " 选择已配置接口的供应商"),
                         ("该供应商未配置 ", " 接口"), ("Clash 不支持 /", " 或接口不可用"),
                         ("无法确认对应的 ", " 分流规则"), ("未找到对应的 ", " 分流规则")] {
        if raw.hasPrefix(start), raw.hasSuffix(end) {
            return L(start) + raw.dropFirst(start.count).dropLast(end.count) + L(end)
        }
    }
    for suffix in ["格式无效", "端口无效", "需为 http(s) 地址，不含账号、密码、查询参数或片段"] where raw.hasSuffix(suffix) {
        let field = String(raw.dropLast(suffix.count))
        for agent in ["claude", "codex"] where field.hasPrefix(agent) {
            return agent.capitalized + L(String(field.dropFirst(agent.count))) + L(suffix)
        }
        return L(field) + L(suffix)
    }
    return raw
}
