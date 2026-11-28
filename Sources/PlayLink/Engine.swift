import ChiakiLib

/// Wrapper around chiaki-lib, the Remote Play engine.
enum Engine {
    /// Initializes chiaki-lib once. "ok" on success, otherwise the error text.
    static let initResult: String = {
        guard playlink_engine_symbol_count() == 7 else { return "Engine incomplete" }
        let err = chiaki_lib_init()
        if err == CHIAKI_ERR_SUCCESS { return "ok" }
        return String(cString: chiaki_error_string(err))
    }()

    static var isReady: Bool { initResult == "ok" }
}
