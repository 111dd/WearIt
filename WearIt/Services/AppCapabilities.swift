import Foundation

/// Apple services this build is signed for.
///
/// The "WearIt Free" scheme builds the `FreeDev` configuration, which defines
/// `WEARIT_FREE`. A free Apple ID (Personal Team) can't sign iCloud, WeatherKit,
/// Sign in with Apple, push or App Groups, so that build runs as a separate,
/// local-only app (`com.dordavid.WearIt.free`). Every other build keeps them all.
enum AppCapabilities {
    #if WEARIT_FREE
    static let iCloud = false
    static let weatherKit = false
    static let signInWithApple = false
    #else
    static let iCloud = true
    static let weatherKit = true
    static let signInWithApple = true
    #endif
}
