import WebKit

extension WKWebView {
    /// Runs the body of a function in the page, which may use `await`.
    ///
    /// WebKit takes what an app runs for something the user has just done, and a
    /// page may put things into the clipboard then. Nobody has done anything when
    /// an agent uses a page or a block's state has changed, so it is run without
    /// that where WebKit has a way to.
    func runUnasked(_ body: String, _ given: [String: Any] = [:], in world: WKContentWorld = .page, then: @escaping @MainActor (Result<Any?, any Error>) -> Void) {
        let way = NSSelectorFromString("_evaluateJavaScript:asAsyncFunction:withSourceURL:withArguments:forceUserGesture:inFrame:inWorld:completionHandler:")
        guard responds(to: way) else {
            return callAsyncJavaScript(body, arguments: given, in: nil, in: world) { then($0.map { $0 }) }
        }
        typealias Run = @convention(c) (AnyObject, Selector, NSString, Bool, NSURL?, NSDictionary?, Bool, WKFrameInfo?, WKContentWorld, @escaping @convention(block) @MainActor (Any?, NSError?) -> Void) -> Void
        unsafeBitCast(method(for: way), to: Run.self)(self, way, body as NSString, true, nil, given as NSDictionary, false, nil, world) { v, e in
            then(e.map { .failure($0) } ?? .success(v))
        }
    }
}
