import Foundation

typealias SpeechLanguage = (code: String, name: String)

/// The languages of the cloud models. Each code was accepted by the provider.
enum CloudLanguages {
    static let grok = named("""
        ar bg bs ca cs da de el en es fa fi fil fr hi hr hu id it ja ko mk ms nb nl pl pt ro ru sk sv th tr uk ur vi \
        yue zh
        """)

    static let maiTranscribe = named("""
        af ar as az bg bn bs ca cs cy da de el en es et fa fi fil fr gl gu he hi hr hu hy id is it ja jv kk kn ko lt lv \
        mk ml mr ms my nb ne nl or pa pl pt ro ru sk sl sr sv sw ta te th tr uk ur vi yue zh
        """)

    static let scribe = named("""
        af am ar as ast az be bg bn bs ca ceb cs cy da de el en es et fa fi fil fr ga gl gu ha he hi hr hu hy id ig \
        is it ja jv ka kea kk km kn ko ku ky lb lg lo lt luo lv mi mk ml mn mr ms mt my nb ne nl nso oc or pa pl ps \
        pt ro ru sd si sk sl sn so sr sv sw ta te tg th tr uk umb ur uz vi wo xh yue zh zu
        """)

    /// Grok writes numbers and currencies as digits only in these languages.
    static func grokFormatsNumbers(in code: String?) -> Bool {
        guard let code else { return false }
        return ["ar", "de", "en", "es", "fr", "ja", "pt", "ru", "sv", "vi", "zh"].contains(code)
    }

    /// English first, then by name.
    private static func named(_ codes: String) -> [SpeechLanguage] {
        let english = Locale(identifier: "en")
        return codes.split(separator: " ")
            .map { (code: String($0), name: english.localizedString(forLanguageCode: String($0)) ?? String($0)) }
            .sorted { ($0.code == "en" ? "" : $0.name) < ($1.code == "en" ? "" : $1.name) }
    }
}
