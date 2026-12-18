import AppKit

/// Tells other wallpaper apps on this Mac (Tidewall) which screens the cover hides completely, so they can rest there
/// instead of drawing what nobody sees, and wake as soon as it is going to fade (on a pause, at the start of the hold:
/// seconds before any of them shows). Only screen numbers are sent, never what is playing.
///
/// Distributed notification `app.afterglow.covers`, user info:
/// - `displays`: the CGDirectDisplayIDs whose desktop the cover hides now (empty: none)
/// - `for`: seconds this holds unless it is sent again. It is renewed every 10 s while any screen is hidden, so a
///   crash can never leave another app resting under a cover that is gone.
final class CoverNotice {
    static let name = Notification.Name("app.afterglow.covers")
    private var sent: [UInt32] = [], renew: Timer?

    init() { post() }                                      // a claim left by an earlier run that crashed ends now

    func set(_ displays: [UInt32]) {
        let d = displays.sorted()
        guard d != sent else { return }
        sent = d
        post()
        renew?.invalidate()
        renew = nil
        if !d.isEmpty {
            let t = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.post() }
            t.tolerance = 2
            renew = t
        }
    }

    private func post() {
        guard !Addon.isTestCopy else { return }                // (a test copy must never rest the real Tidewall)
        DistributedNotificationCenter.default().postNotificationName(CoverNotice.name, object: nil,
            userInfo: ["displays": sent.map { NSNumber(value: $0) }, "for": 25], deliverImmediately: true)
    }
}
