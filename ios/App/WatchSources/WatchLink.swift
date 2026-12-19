import Foundation
import WatchConnectivity

/// The watch side of the paired-iPhone link, used for one thing: asking the iPhone app for a sign-in of the watch's
/// own, so nobody has to type the code on the small screen. Everything else the watch does goes straight to the server.
final class WatchLink: NSObject, WCSessionDelegate {
    static let shared = WatchLink()
    enum Answer { case tokens(access: String, refresh: String, member: String), phoneSignedOut, alreadySignedIn, unreachable, failed }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        if WCSession.default.activationState != .activated { WCSession.default.activate() }
    }

    /// Asks the iPhone (woken in the background if needed). Gives up after 20 seconds.
    func requestSignIn() async -> Answer {
        guard WCSession.isSupported() else { return .unreachable }
        activate()
        // Activation is quick, but the first request can come right after launch.
        for _ in 0..<20 where WCSession.default.activationState != .activated { try? await Task.sleep(nanoseconds: 100_000_000) }
        let session = WCSession.default
        guard session.activationState == .activated, session.isCompanionAppInstalled else { return .unreachable }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Answer, Never>) in
            let once = Once(continuation)
            session.sendMessage([ "action": "watchSignIn" ], replyHandler: { reply in
                once.resume(Self.answer(reply))
            }, errorHandler: { _ in once.resume(.unreachable) })
            DispatchQueue.global().asyncAfter(deadline: .now() + 20) { once.resume(.unreachable) }
        }
    }

    static func answer(_ reply: [String: Any]) -> Answer {
        if let access = reply["access"] as? String, let refresh = reply["refresh"] as? String, let member = reply["member"] as? String,
           !access.isEmpty, !refresh.isEmpty, UUID(uuidString: member) != nil {
            return .tokens(access: access, refresh: refresh, member: member)
        }
        switch reply["error"] as? String {
        case "phone_signed_out": return .phoneSignedOut
        case "already_signed_in": return .alreadySignedIn
        case "offline": return .unreachable
        default: return .failed
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}

    /// Resumes a continuation exactly once (the reply, the error and the timeout race).
    private final class Once: @unchecked Sendable {
        private var continuation: CheckedContinuation<Answer, Never>?
        private let lock = NSLock()
        init(_ continuation: CheckedContinuation<Answer, Never>) { self.continuation = continuation }
        func resume(_ answer: Answer) {
            lock.lock(); let c = continuation; continuation = nil; lock.unlock()
            c?.resume(returning: answer)
        }
    }
}
