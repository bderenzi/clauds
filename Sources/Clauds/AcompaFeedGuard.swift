import Foundation
import Sparkle

/// Acompa build: Sparkle checks only jiko's apps service. Any other feed (above all upstream's appcast,
/// which would replace this app with the official one) is refused before Sparkle downloads anything.
extension Updates: SPUUpdaterDelegate {
    nonisolated func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard updater.feedURL?.host == "apps.sawfish-sun.ts.net" else {
            throw NSError(domain: "com.acompahealth.clauds.updates", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Updates come only from apps.sawfish-sun.ts.net."])
        }
    }
}
