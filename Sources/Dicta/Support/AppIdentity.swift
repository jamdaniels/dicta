/// Debug builds are a separate app, "Dicta Dev", with their own permissions,
/// settings, history, models and API keys. Keep in step with script/build_app.sh.
enum AppIdentity {
    #if DEBUG
    static let name = "Dicta Dev"
    static let bundleID = "com.jamdaniels.dicta.dev"
    #else
    static let name = "Dicta"
    static let bundleID = "com.jamdaniels.dicta"
    #endif
}
