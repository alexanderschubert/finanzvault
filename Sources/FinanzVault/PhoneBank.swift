import FinanzVaultKit
import SwiftUI

/// The way to the bank. On iPhone and iPad the person changes to the app of the
/// bank in the middle of it, and iOS stops this app a few seconds later.
enum BankLine {
    static var send: BankClient.Send {
        let line = BankRun.testSend ?? BankClient.https
        #if os(macOS)
        return line
        #else
        return { url, data in
            // Nothing starts in the background, where iOS could cut it off half way.
            while await MainActor.run(body: { UIApplication.shared.applicationState == .background }) { try await Task.sleep(for: .seconds(0.3)) }
            // What is on its way when the person leaves may still arrive.
            let more = await MainActor.run { ExtraTime() }
            do {
                let answer = try await line(url, data)
                await more.end()
                return answer
            } catch {
                await more.end()
                throw error
            }
        }
        #endif
    }
}

extension AppModel {
    /// A conversation with the bank is running, a transfer or a fetch.
    var isBanking: Bool {
        #if os(iOS)
        // The page of a bank is open: the person may be in another app for a code.
        if BankBrowser.current?.views.isEmpty == false { return true }
        #endif
        return PaymentRun.current?.isBusy == true || BankRun.current?.isBusy == true || OpenBankingRun.current?.isBusy == true
    }

    /// The person was away for `seconds`, or the device was locked. While the bank
    /// waits for an approval in another app, locking would leave a transfer with an
    /// unknown end. So the app waits up to five minutes and locks when the window closes.
    func lockAfterLeaving(_ seconds: TimeInterval) {
        if isBanking, seconds < 300 { locksLater = true } else { lock() }
    }

    func lockIfWaiting() { if locksLater, sheet == nil { lock() } }
}

#if os(iOS)
@MainActor
private final class ExtraTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    init() { id = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.end() } } }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// The windows for the bank: a form that fills the sheet, and the buttons in reach of the thumb.
struct BankPage<Content: View, Buttons: View>: View {
    @Environment(\.scenePhase) private var scene
    let title: String
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    var body: some View {
        NavigationStack {
            Form { content }
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge: .bottom) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Space.md) { buttons }
                        VStack(alignment: .trailing, spacing: Space.md) { buttons }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .lineLimit(1)
                    .buttonStyle(.bordered).controlSize(.large)
                    .padding(.horizontal, Space.margin).padding(.vertical, Space.md)
                    .background(.bar)
                }
        }
        // The app switcher must not show the payment.
        .overlay { if scene != .active { PrivacyCover() } }
    }
}
#endif
