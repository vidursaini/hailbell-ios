import SwiftUI
import UIKit
import XCTest
@testable import Hailbell
@testable import HailbellNotificationService

// A push about a request on the Requests board: { "hb": { "n": "rqn_...", "request": "req_..." } }.

private func requestPush(_ request: String = "req_1", n: String = "rqn_1") -> [AnyHashable: Any] {
    ["aps": ["alert": ["title": "New reply: Dark mode", "body": "The team replied to your request."]],
     "hb": ["n": n, "s": "sub_1", "request": request]]
}

@MainActor
final class RequestPushParsingTests: XCTestCase {
    func testTheRequestIdIsReadFromThePush() throws {
        let note = try XCTUnwrap(HailbellNotification(userInfo: requestPush("req_42", n: "rqn_9")))
        XCTAssertEqual(note.id, "rqn_9")
        XCTAssertEqual(note.requestId, "req_42")
        XCTAssertNil(note.url)
        // The tapped copy handed to `onOpen` keeps it.
        XCTAssertEqual(HailbellNotification(copying: note, actionId: nil, url: nil).requestId, "req_42")
    }

    func testAPushLibraryThatFlattensThePayloadPassesTheSameObjectAsText() throws {
        let note = try XCTUnwrap(HailbellNotification(userInfo: ["hb": #"{"n":"rqn_1","request":"req_7"}"#]))
        XCTAssertEqual(note.requestId, "req_7")
        XCTAssertNil(HailbellNotification(userInfo: ["hb": "not json"]))
        XCTAssertNil(HailbellNotification(userInfo: ["hb": "[1,2]"]))
    }

    func testOtherPushesCarryNoRequest() throws {
        XCTAssertNil(try XCTUnwrap(HailbellNotification(userInfo: ["hb": ["n": "ntf_1", "u": "myapp://offer"]])).requestId)
        XCTAssertNil(try XCTUnwrap(HailbellNotification(userInfo: ["hb": ["n": "rqn_1", "request": ""]])).requestId)
        XCTAssertNil(try XCTUnwrap(HailbellNotification(userInfo: ["hb": ["n": "rqn_1", "request": 7]])).requestId)
        XCTAssertNil(HailbellNotification(userInfo: ["hb": ["request": "req_1"]]), "without the Hailbell id it is not a Hailbell push")
    }

    func testTheExtensionSendsNoReceiptForARequestPush() {
        XCTAssertFalse(HailbellNotificationService.wantsReceipt(["n": "rqn_1", "s": "sub_1", "request": "req_1"]))
        XCTAssertTrue(HailbellNotificationService.wantsReceipt(["n": "ntf_1", "s": "sub_1"]))
    }
}

/// The router on its own: when a tap opens, and what.
@MainActor
final class RequestPushRouterTests: XCTestCase {
    private var router: RequestPushRouter!
    private var session = RequestPushRouter.Session.live
    private var boardOn = true
    private var generation = 0
    private var screen = true
    private var front = true
    private var clock = Date(timeIntervalSince1970: 1_000)
    private var opened: [String] = []
    /// Whether each opened tap still had its window.
    private var hadScene: [Bool] = []
    private var asked = 0
    private var fellBack = 0

    override func setUp() async throws {
        router = RequestPushRouter()
        router.session = { [unowned self] in session }
        router.boardOn = { [unowned self] in boardOn }
        router.generation = { [unowned self] in generation }
        router.inFront = { [unowned self] in front }
        router.open = { [unowned self] id, scene in
            asked += 1
            guard screen else { return false }
            opened.append(id)
            hadScene.append(scene != nil)
            return true
        }
        router.now = { [unowned self] in clock }
        router.patience = 0     // no timers unless a test asks for one
        router.retryEvery = 0
    }

    private func tap(_ request: String = "req_1", n: String = "rqn_1", scene: AnyObject? = nil) {
        router.tapped(requestId: request, notificationId: n, scene: scene) { [unowned self] in fellBack += 1 }
    }

    func testWithASessionAndAScreenItOpensAtOnce() {
        tap()
        XCTAssertEqual(opened, ["req_1"])
        XCTAssertFalse(router.isWaiting)
        XCTAssertEqual(fellBack, 0)
    }

    func testALaunchFromTheNotificationWaitsForConfigureThenTheSession() {
        session = .unconfigured
        tap()
        router.flush()
        router.flush(patient: false)
        XCTAssertEqual(opened, [], "nothing to open on before configure, however long it takes")
        session = .starting
        router.flush()
        XCTAssertEqual(opened, [])
        XCTAssertTrue(router.isWaiting)
        session = .live
        router.flush()
        XCTAssertEqual(opened, ["req_1"])
        // The session starting again later opens nothing more.
        router.flush()
        XCTAssertEqual(opened, ["req_1"])
    }

    func testBehindAnotherAppItOpensWhenTheAppComesToTheFront() {
        front = false
        tap()
        // However often it is asked meanwhile: no screen is tried, so none is counted as refused.
        for _ in 0..<10 { router.flush() }
        XCTAssertEqual(asked, 0)
        XCTAssertTrue(router.isWaiting)
        front = true
        router.flush()   // didBecomeActive
        XCTAssertEqual(opened, ["req_1"])
        XCTAssertFalse(router.isWaiting)
    }

    func testBehindAnotherAppASlowSessionIsStillNotWaitedForOnceInFront() {
        session = .starting
        front = false
        tap()
        router.flush(patient: false)   // the wait for the session ran out while the app was behind
        XCTAssertEqual(opened, [])
        front = true
        router.flush()                 // didBecomeActive, the session still starting
        XCTAssertEqual(opened, ["req_1"])
    }

    // MARK: a refused screen

    func testARefusedScreenIsTriedAgainShortlyAfter() async throws {
        screen = false   // in front, but UIKit takes no screen: the one on top is on its way out
        router.retryEvery = 0.03
        tap()
        XCTAssertEqual(opened, [])
        XCTAssertTrue(router.isWaiting)
        try await Task.sleep(nanoseconds: 50_000_000)
        screen = true
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(opened, ["req_1"], "without waiting for the app to leave and come back")
        XCTAssertFalse(router.isWaiting)
    }

    func testAScreenRefusedEveryTimeDropsTheTap() async throws {
        screen = false
        router.retryEvery = 0.02
        tap()
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(asked, 1 + RequestPushRouter.retries, "the tap, then three more tries")
        XCTAssertFalse(router.isWaiting)
        screen = true
        router.flush()
        XCTAssertEqual(opened, [], "nothing opens later, out of the blue")
    }

    // MARK: how long a tap is kept

    func testATapThatCouldNotOpenForAMinuteIsForgotten() {
        session = .unconfigured   // the app calls configure only after its own sign-in screen
        tap()
        clock += 59
        router.flush()
        XCTAssertTrue(router.isWaiting)
        clock += 2
        session = .live
        router.flush()
        XCTAssertEqual(opened, [], "ten minutes after the tap nothing opens over what the user is doing")
        XCTAssertFalse(router.isWaiting)
        XCTAssertEqual(fellBack, 0)
        // Within the minute it opens.
        session = .unconfigured
        tap(n: "rqn_2")
        clock += 30
        session = .live
        router.flush()
        XCTAssertEqual(opened, ["req_1"])
    }

    func testTheWaitForASlowSessionStartsWhenTheSessionIsAskedFor() async throws {
        session = .unconfigured
        router.patience = 0.1
        tap()
        // Longer than the wait, and still not configured: the timer from the tap is long over.
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertEqual(opened, [])
        session = .starting
        router.sessionAsked()   // Hailbell.configure
        XCTAssertEqual(opened, [], "the session gets its few seconds from here")
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(opened, ["req_1"], "and when they are over it opens on what the phone has saved")
    }

    func testASessionAskedForAgainDoesNotRestartTheWait() async throws {
        session = .starting
        router.patience = 0.15
        tap()
        try await Task.sleep(nanoseconds: 100_000_000)
        router.sessionAsked()   // identify, setMetadata: the wait is not pushed back each time
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(opened, ["req_1"])
    }

    // MARK: the window that was tapped (iPad)

    func testTheTappedWindowGoesWithTheTapAndIsNotKeptAlive() {
        var window: NSObject? = NSObject()
        session = .starting
        tap(scene: window)
        session = .live
        router.flush()
        XCTAssertEqual(hadScene, [true])
        // A window closed while the tap waited: the tap opens in the window in front instead.
        session = .starting
        tap(n: "rqn_2", scene: window)
        window = nil
        session = .live
        router.flush()
        XCTAssertEqual(opened.count, 2)
        XCTAssertEqual(hadScene, [true, false])
    }

    func testOfflineItOpensOnWhatThePhoneHasSaved() {
        session = .starting
        tap()
        session = .down
        router.flush()
        XCTAssertEqual(opened, ["req_1"])
    }

    func testASlowSessionIsNotWaitedForForever() async throws {
        session = .starting
        router.patience = 0.05
        tap()
        XCTAssertEqual(opened, [])
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(opened, ["req_1"])
    }

    func testWithTheBoardOffItFallsBackToAnOrdinaryPushTap() {
        boardOn = false
        tap()
        XCTAssertEqual(opened, [])
        XCTAssertEqual(fellBack, 1)
        XCTAssertFalse(router.isWaiting)
        router.flush()
        XCTAssertEqual(fellBack, 1, "once")
    }

    func testTheBoardTurnedOffSinceTheLastLaunchIsLearnedFromTheSession() {
        // Saved: on. The tap waits for the session, which says it is off now.
        session = .starting
        tap()
        XCTAssertEqual(fellBack, 0)
        boardOn = false
        session = .live
        router.flush()
        XCTAssertEqual(opened, [])
        XCTAssertEqual(fellBack, 1)
    }

    func testNothingTappedBeforeASignOutOpensAfterIt() {
        session = .starting
        tap()
        // Hailbell.reset() by someone signed in: the person counter moves and the router is told.
        generation += 1
        session = .live
        router.flush()
        XCTAssertEqual(opened, [])
        XCTAssertEqual(fellBack, 0)
        XCTAssertFalse(router.isWaiting)

        session = .starting
        tap("req_2", n: "rqn_2")
        router.reset()
        session = .live
        router.flush()
        XCTAssertEqual(opened, [])
        // A tap after the sign-out is the new person's and opens.
        tap("req_2", n: "rqn_2")
        XCTAssertEqual(opened, ["req_2"])
    }

    func testOneTapReportedTwiceOpensOnce() {
        tap()
        clock += 0.2
        tap()   // the same notification, from the app's second call
        XCTAssertEqual(opened, ["req_1"])
        // Tapping the same request's next notification, or the same one much later, opens again.
        tap(n: "rqn_2")
        XCTAssertEqual(opened, ["req_1", "req_1"])
        clock += 30
        tap(n: "rqn_2")
        XCTAssertEqual(opened.count, 3)
    }

    func testOneTapReportedTwiceWhileWaitingOpensOnce() {
        session = .starting
        tap()
        tap()
        session = .live
        router.flush()
        router.flush()
        XCTAssertEqual(opened, ["req_1"])
    }

    func testTheNewestTapWins() {
        session = .starting
        tap("req_1", n: "rqn_1")
        tap("req_2", n: "rqn_2")
        session = .live
        router.flush()
        XCTAssertEqual(opened, ["req_2"])
    }
}

/// The whole path through the SDK's public entry points, with the presenting swapped out.
@MainActor
final class RequestPushOpenTests: XCTestCase {
    private var presented: [UIViewController] = []
    private var saved: (present: (UIViewController, UIViewController) -> Void, top: () -> UIViewController?)?
    private var savedTaken: ((UIViewController) -> Bool)?
    private var savedTopIn: ((AnyObject) -> UIViewController?)?
    private var savedAPI: (() -> RequestsAPI?)?
    private var defaults: UserDefaults!
    private let suite = "hailbell-request-push-tests"
    private var api: FakeRequestsAPI!
    private var session = RequestPushRouter.Session.live
    private var clock = Date(timeIntervalSince1970: 5_000)
    private var handedToApp: [HailbellNotification] = []

    override func setUp() async throws {
        let hailbell = Hailbell.shared
        saved = (hailbell.present, hailbell.topViewController)
        savedAPI = hailbell.requests.api
        let root = UIViewController()
        hailbell.topViewController = { root }
        hailbell.present = { [weak self] sheet, _ in self?.presented.append(sheet) }
        savedTaken = hailbell.wasPresented
        savedTopIn = hailbell.topViewControllerIn
        hailbell.wasPresented = { _ in true }
        defaults = UserDefaults(suiteName: suite)
        Hailbell.presentation = .automatic
        Hailbell.darkMode = nil
        Hailbell.canPresent = { true }
        api = FakeRequestsAPI()
        api.details["req_1"] = RequestDetail(request: FeatureRequest(id: "req_1", title: "Dark mode", votes: 3), comments: [])
        api.details["req_2"] = RequestDetail(request: FeatureRequest(id: "req_2", title: "Widgets", votes: 1), comments: [])
        hailbell.requests.api = { [weak self] in self?.api }
        hailbell.requests.sessionStarted()
        session = .live
        hailbell.requestPush.reset()
        hailbell.requestPush.session = { [unowned self] in session }
        hailbell.requestPush.now = { [unowned self] in clock }
        hailbell.requestPush.patience = 0
        hailbell.requestPush.retryEvery = 0
        Hailbell.push.onOpen = { [weak self] note in
            self?.handedToApp.append(note)
            return true
        }
    }

    override func tearDown() async throws {
        let hailbell = Hailbell.shared
        await settle()
        hailbell.chat.disappeared()
        hailbell.applyRequests(nil, appId: "app_test", defaults: defaults)
        hailbell.boardHost = nil
        hailbell.stopGoneWatch()
        Hailbell.reset()   // whoever a test signed in
        hailbell.requestPush.reset()
        hailbell.requests.reset()
        hailbell.requests.sessionStarted()
        if let saved { hailbell.present = saved.present; hailbell.topViewController = saved.top }
        if let savedTaken { hailbell.wasPresented = savedTaken }
        if let savedTopIn { hailbell.topViewControllerIn = savedTopIn }
        if let savedAPI { hailbell.requests.api = savedAPI }
        defaults.removePersistentDomain(forName: suite)
        Hailbell.push.onOpen = nil
        Hailbell.canPresent = { UIApplication.shared.applicationState == .active }
        presented = []
    }

    private func use(_ mode: RequestsConfig.Mode?) {
        Hailbell.shared.applyRequests(mode.map { RequestsConfig(mode: $0) }, appId: "app_test", defaults: defaults)
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 40_000_000)
    }

    private var board: BoardHostingController? { presented.last as? BoardHostingController }

    func testATapOpensTheBoardOnThatRequestInEveryMode() throws {
        for mode in [RequestsConfig.Mode.requestsFirst, .chatFirst, .requests] {
            presented = []
            Hailbell.shared.boardHost = nil
            clock += 60
            use(mode)
            XCTAssertTrue(Hailbell.push.handle(userInfo: requestPush()))
            XCTAssertEqual(presented.count, 1)
            let host = try XCTUnwrap(board)
            // The board is the first screen, so closing the request leaves its list, then the app.
            XCTAssertEqual(host.launch.root, .board)
            XCTAssertEqual(host.launch.requestId, "req_1")
            XCTAssertEqual(host.modalPresentationStyle, .fullScreen)
        }
        XCTAssertTrue(handedToApp.isEmpty, "the SDK opens it; the app's link handler is not asked")
    }

    func testBothEntryPointsForOneTapOpenOnce() throws {
        use(.requestsFirst)
        let push = requestPush()
        XCTAssertTrue(Hailbell.push.handle(userInfo: push))
        XCTAssertTrue(Hailbell.handleNotification(push))
        XCTAssertEqual(presented.count, 1)
        XCTAssertNil(try XCTUnwrap(board).navigator.pending, "and the open board is not asked to move")
    }

    func testHandleNotificationAloneOpensTheRequest() throws {
        use(.requestsFirst)
        XCTAssertTrue(Hailbell.handleNotification(requestPush("req_2")))
        XCTAssertEqual(try XCTUnwrap(board).launch.requestId, "req_2")
    }

    func testHandleNotificationStillLeavesOtherPushesAlone() {
        use(.requestsFirst)
        XCTAssertFalse(Hailbell.handleNotification(["hb": ["n": "ntf_1", "u": "myapp://offer"]]), "a campaign stays with push.handle")
        XCTAssertFalse(Hailbell.handleNotification(["aps": ["alert": "Daily verse"]]))
        XCTAssertFalse(Hailbell.handleNotification([:]))
        XCTAssertTrue(presented.isEmpty)
        XCTAssertTrue(Hailbell.handleNotification(["hailbell": ["conversationId": "c1"]]), "a reply opens the chat as before")
        XCTAssertEqual(board?.launch.root, .chat)
    }

    func testWithTheBoardOnAnotherRequestItMovesToTheNewOne() throws {
        use(.requestsFirst)
        Hailbell.push.handle(userInfo: requestPush("req_1", n: "rqn_1"))
        let host = try XCTUnwrap(board)
        Hailbell.push.handle(userInfo: requestPush("req_2", n: "rqn_2"))
        XCTAssertEqual(presented.count, 1, "no second screen")
        XCTAssertEqual(host.navigator.pending, .detail("req_2"))
    }

    func testWithTheChatOpenTheRequestIsPushedOnTheSameScreen() throws {
        use(.chatFirst)
        Hailbell.shared.open()
        let host = try XCTUnwrap(board)
        XCTAssertEqual(host.launch.root, .chat)
        Hailbell.push.handle(userInfo: requestPush("req_2"))
        XCTAssertEqual(presented.count, 1)
        XCTAssertEqual(host.navigator.pending, .detail("req_2"))
    }

    func testOverAnotherScreenOfTheAppItPresentsOnTopOfIt() throws {
        use(.requestsFirst)
        let modal = UIViewController()
        var presenter: UIViewController?
        Hailbell.shared.topViewController = { modal }
        Hailbell.shared.present = { [weak self] sheet, top in
            presenter = top
            self?.presented.append(sheet)
        }
        Hailbell.push.handle(userInfo: requestPush())
        XCTAssertTrue(presenter === modal)
        XCTAssertEqual(board?.launch.requestId, "req_1")
    }

    func testALaunchFromTheNotificationOpensOnceTheSessionStarts() throws {
        use(.requestsFirst)   // saved from the last launch
        session = .starting
        XCTAssertTrue(Hailbell.push.handle(userInfo: requestPush()))
        XCTAssertTrue(presented.isEmpty)
        session = .live
        Hailbell.shared.requestPush.flush()
        XCTAssertEqual(try XCTUnwrap(board).launch.requestId, "req_1")
        Hailbell.shared.requestPush.flush()
        XCTAssertEqual(presented.count, 1)
    }

    func testBeforeTheAppIsInFrontNothingIsPresentedUntilItIs() {
        use(.requestsFirst)
        Hailbell.canPresent = { false }
        Hailbell.push.handle(userInfo: requestPush())
        XCTAssertTrue(presented.isEmpty)
        XCTAssertNil(Hailbell.shared.boardHost, "no half-made screen is left behind")
        Hailbell.canPresent = { true }
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(presented.count, 1)
    }

    func testAGoneRequestLeavesTheBoardsList() async throws {
        use(.requestsFirst)
        Hailbell.push.handle(userInfo: requestPush("req_gone"))   // the fake answers 404
        let host = try XCTUnwrap(board)
        XCTAssertEqual(host.launch.requestId, "req_gone")
        await settle()
        XCTAssertEqual(api.calls, ["get req_gone"])
        XCTAssertEqual(host.navigator.listInstead, "req_gone", "its screen closes; the list stays")
        XCTAssertEqual(Hailbell.shared.requests.notice?.text, L10n.text("requestGone"))
        XCTAssertEqual(Hailbell.shared.requests.notice?.isError, true)
        XCTAssertNil(Hailbell.shared.goneWatch)
        XCTAssertEqual(presented.count, 1)

        // The next push, for a request that exists, opens it on the same board.
        Hailbell.push.handle(userInfo: requestPush("req_2", n: "rqn_2"))
        XCTAssertNil(host.navigator.listInstead)
        XCTAssertEqual(host.navigator.pending, .detail("req_2"))
        await settle()
        XCTAssertNil(host.navigator.listInstead)
    }

    func testARequestThatExistsStaysOpenAndIsAskedForAgain() async throws {
        use(.requestsFirst)
        Hailbell.push.handle(userInfo: requestPush("req_1"))
        await settle()
        let host = try XCTUnwrap(board)
        XCTAssertNil(host.navigator.listInstead)
        XCTAssertNil(Hailbell.shared.requests.notice)
        XCTAssertNil(Hailbell.shared.goneWatch, "the watch ends with the server's answer")
        // A second push about the request that is on screen: the news is loaded.
        clock += 60
        Hailbell.push.handle(userInfo: requestPush("req_1", n: "rqn_2"))
        await settle()
        XCTAssertEqual(api.calls, ["get req_1", "get req_1"])
        XCTAssertEqual(presented.count, 1)
    }

    func testOfflineTheRequestScreenStaysAndOffersItsRetry() async throws {
        use(.requestsFirst)
        api.failing = true
        Hailbell.push.handle(userInfo: requestPush("req_1"))
        await settle()
        XCTAssertNil(try XCTUnwrap(board).navigator.listInstead)
        XCTAssertNotNil(Hailbell.shared.requests.detail("req_1").failed)
    }

    func testWithTheBoardOffTheTapGoesWhereAnyHailbellPushGoes() throws {
        use(nil)
        XCTAssertTrue(Hailbell.push.handle(userInfo: requestPush("req_1")))
        XCTAssertTrue(presented.isEmpty, "no board, and no chat either")
        XCTAssertEqual(handedToApp.map(\.requestId), ["req_1"], "the app's onOpen hears of it, as for any push")
        // Without an onOpen there is no link to open, so nothing happens, and nothing crashes.
        Hailbell.push.onOpen = nil
        var links: [URL] = []
        let openLink = Hailbell.push.openLink
        Hailbell.push.openLink = { links.append($0) }
        defer { Hailbell.push.openLink = openLink }
        clock += 60
        XCTAssertTrue(Hailbell.handleNotification(requestPush("req_1")))
        XCTAssertTrue(presented.isEmpty)
        XCTAssertTrue(links.isEmpty)
    }

    func testATapBeforeSignOutOpensNothingAfterIt() {
        use(.requestsFirst)
        Hailbell.identify(userId: "ana")
        session = .starting
        Hailbell.push.handle(userInfo: requestPush())
        Hailbell.reset()
        session = .live
        Hailbell.shared.requestPush.flush()
        XCTAssertTrue(presented.isEmpty)
        XCTAssertFalse(Hailbell.shared.requestPush.isWaiting)
    }

    func testSigningOutWhileTheRequestLoadsDropsItsAnswer() async throws {
        use(.requestsFirst)
        Hailbell.identify(userId: "ana")
        api.holdReads = true
        Hailbell.push.handle(userInfo: requestPush("req_gone"))
        let host = try XCTUnwrap(board)
        await settle()
        Hailbell.reset()
        XCTAssertNil(Hailbell.shared.goneWatch)
        api.holdReads = false
        api.readGate?.resume()
        api.readGate = nil
        await settle()
        XCTAssertNil(host.navigator.listInstead, "the last person's answer moves nothing")
        XCTAssertNil(Hailbell.shared.requests.notice)
    }

    // MARK: review fixes

    /// What a wrapper (React Native) does with the board off: its own hand-over to JS. It must be
    /// built from the push, not by calling `push.handle` again, which is the same tap to the router.
    func testWithTheBoardOffAWrapperHandsThePushOnWithoutComingBackToTheRouter() throws {
        use(nil)
        let push = requestPush("req_1")
        var toJS: [HailbellNotification] = []
        Hailbell.shared.requestPush.tapped(requestId: "req_1", notificationId: "rqn_1") {
            if let note = Hailbell.push.tappedNote(push, actionIdentifier: nil) { toJS.append(note) }
        }
        XCTAssertEqual(toJS.map(\.id), ["rqn_1"])
        XCTAssertEqual(toJS.first?.requestId, "req_1")
        XCTAssertTrue(presented.isEmpty)

        // The way that lost it: the router takes the second call for the same tap and does nothing.
        clock += 60
        Hailbell.shared.requestPush.tapped(requestId: "req_1", notificationId: "rqn_1") {
            Hailbell.push.handle(userInfo: push)
        }
        XCTAssertTrue(handedToApp.isEmpty, "coming back with the same push reaches nobody")
    }

    func testTheTappedButtonsLinkIsOnTheNoteHandedOn() throws {
        let push: [AnyHashable: Any] = ["hb": ["n": "ntf_1", "u": "myapp://offer", "b": [["id": "buy", "text": "Buy", "url": "myapp://buy"]]]]
        let note = try XCTUnwrap(Hailbell.push.tappedNote(push, actionIdentifier: "buy"))
        XCTAssertEqual(note.actionId, "buy")
        XCTAssertEqual(note.url?.absoluteString, "myapp://buy")
        XCTAssertNil(Hailbell.push.tappedNote(["aps": [:]], actionIdentifier: nil))
    }

    func testAScreenOnItsWayOutIsNotPresentedFrom() throws {
        final class Leaving: UIViewController {
            override var isBeingDismissed: Bool { true }
        }
        use(.requestsFirst)
        let root = UIViewController(), leaving = Leaving()
        Hailbell.shared.topViewController = { leaving }
        XCTAssertTrue(Hailbell.push.handle(userInfo: requestPush()))
        XCTAssertTrue(presented.isEmpty, "UIKit would refuse it, or take it down with the screen that is leaving")
        XCTAssertNil(Hailbell.shared.boardHost)
        XCTAssertNil(Hailbell.shared.goneWatch)
        XCTAssertTrue(Hailbell.shared.requestPush.isWaiting, "the tap is kept for the next try")
        // A moment later that screen has left.
        Hailbell.shared.topViewController = { root }
        Hailbell.shared.requestPush.flush()
        XCTAssertEqual(try XCTUnwrap(board).launch.requestId, "req_1")
        XCTAssertFalse(Hailbell.shared.requestPush.isWaiting)
        // `Hailbell.shared.open()` is the app's own call and is not held back.
        presented = []
        Hailbell.shared.boardHost = nil
        Hailbell.shared.topViewController = { leaving }
        Hailbell.shared.open()
        XCTAssertEqual(presented.count, 1)
    }

    func testAPresentationUIKitDidNotTakeIsTriedAgain() throws {
        use(.requestsFirst)
        Hailbell.shared.wasPresented = { _ in false }
        XCTAssertTrue(Hailbell.push.handle(userInfo: requestPush()))
        XCTAssertEqual(presented.count, 1, "it was tried")
        XCTAssertNil(Hailbell.shared.boardHost, "and what UIKit did not take is not counted as the board on screen")
        XCTAssertTrue(Hailbell.shared.requestPush.isWaiting)
        Hailbell.shared.wasPresented = { _ in true }
        Hailbell.shared.requestPush.flush()
        XCTAssertEqual(presented.count, 2)
        XCTAssertEqual(Hailbell.shared.boardHost?.launch.requestId, "req_1")
        XCTAssertFalse(Hailbell.shared.requestPush.isWaiting)
    }

    func testWithNoScreenAtAllYetItIsTriedAgainThenDropped() async throws {
        use(.requestsFirst)
        Hailbell.shared.topViewController = { nil }   // in front, the app's first screen not up yet
        Hailbell.shared.requestPush.retryEvery = 0.02
        Hailbell.push.handle(userInfo: requestPush())
        XCTAssertTrue(Hailbell.shared.requestPush.isWaiting)
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertFalse(Hailbell.shared.requestPush.isWaiting)
        XCTAssertTrue(presented.isEmpty)
    }

    func testAResetWhileNobodyIsSignedInKeepsTheTap() throws {
        // React Native, a cold start from the notification: the app's JS calls reset() because
        // nobody is signed in. Nobody changed, so the request still opens.
        use(.requestsFirst)
        session = .starting
        Hailbell.push.handle(userInfo: requestPush())
        Hailbell.reset()
        XCTAssertTrue(Hailbell.shared.requestPush.isWaiting)
        session = .live
        Hailbell.shared.requestPush.flush()
        XCTAssertEqual(try XCTUnwrap(board).launch.requestId, "req_1")
    }

    func testSigningInAfterTheTapKeepsItAndAnotherAccountDropsIt() throws {
        use(.requestsFirst)
        session = .starting
        Hailbell.push.handle(userInfo: requestPush())
        Hailbell.identify(userId: "ana")   // the launch's own identify
        Hailbell.identify(userId: "ana", name: "Ana")
        XCTAssertTrue(Hailbell.shared.requestPush.isWaiting)
        Hailbell.identify(userId: "ben")
        XCTAssertFalse(Hailbell.shared.requestPush.isWaiting, "the push was Ana's")
        session = .live
        Hailbell.shared.requestPush.flush()
        XCTAssertTrue(presented.isEmpty)
    }

    func testAFirebaseSignInOverAnotherAccountDropsTheTap() {
        use(.requestsFirst)
        Hailbell.identify(userId: "ana")
        session = .starting
        Hailbell.push.handle(userInfo: requestPush())
        Hailbell.identify(firebaseIdToken: { "token" })
        XCTAssertFalse(Hailbell.shared.requestPush.isWaiting)
        session = .live
        Hailbell.shared.requestPush.flush()
        XCTAssertTrue(presented.isEmpty)
    }

    func testAnotherFirebaseUserDropsTheTapAndTheSameOneKeepsIt() throws {
        use(.requestsFirst)
        // A launch from the notification: the tap, then the app's Firebase identify. It opens.
        session = .starting
        Hailbell.push.handle(userInfo: requestPush())
        Hailbell.identify(firebaseIdToken: { "ana's" })
        Hailbell.shared.sessionServed(conversationId: "conv_ana")
        XCTAssertTrue(Hailbell.shared.requestPush.isWaiting)
        // The app identifies the same user again (an auth listener, a foreground): still hers.
        Hailbell.identify(firebaseIdToken: { "ana's" })
        Hailbell.shared.sessionServed(conversationId: "conv_ana")
        XCTAssertTrue(Hailbell.shared.requestPush.isWaiting)
        // Another Firebase user, without reset(): the session answers with another chat.
        Hailbell.identify(firebaseIdToken: { "ben's" })
        Hailbell.shared.sessionServed(conversationId: "conv_ben")
        XCTAssertFalse(Hailbell.shared.requestPush.isWaiting, "the push was Ana's")
        session = .live
        Hailbell.shared.requestPush.flush()
        XCTAssertTrue(presented.isEmpty)
        // After reset() the next Firebase user is not compared with the one before the sign-out.
        Hailbell.reset()
        session = .starting
        clock += 60
        Hailbell.push.handle(userInfo: requestPush())
        Hailbell.identify(firebaseIdToken: { "cal's" })
        Hailbell.shared.sessionServed(conversationId: "conv_cal")
        session = .live
        Hailbell.shared.requestPush.flush()
        XCTAssertEqual(try XCTUnwrap(board).launch.requestId, "req_1")
    }

    func testAMergedRequestEndsTheWatch() async throws {
        use(.requestsFirst)
        // The server answers for the request it was merged into.
        api.details["req_old"] = api.details["req_1"]
        Hailbell.push.handle(userInfo: requestPush("req_old"))
        let host = try XCTUnwrap(board)
        XCTAssertNotNil(Hailbell.shared.goneWatch)
        await settle()
        XCTAssertEqual(Hailbell.shared.requests.resolved("req_old"), "req_1", "the screen follows to the other request")
        XCTAssertNil(Hailbell.shared.goneWatch, "and nothing is left to watch")
        XCTAssertNil(Hailbell.shared.watchedPush)
        XCTAssertNil(host.navigator.listInstead)
        XCTAssertNil(Hailbell.shared.requests.notice)
    }

    func testOnIPadTheRequestOpensInTheWindowThatWasTapped() throws {
        let scene = NSObject()   // stands in for the UIScene of the tapped window
        use(.requestsFirst)
        let other = UIViewController()
        var presenter: UIViewController?
        Hailbell.shared.topViewControllerIn = { $0 === scene ? other : nil }
        Hailbell.shared.present = { [weak self] sheet, top in
            presenter = top
            self?.presented.append(sheet)
        }
        XCTAssertTrue(Hailbell.push.handle(userInfo: requestPush(), actionIdentifier: nil, scene: scene))
        XCTAssertTrue(presenter === other, "not in whichever window is in front")
        // A window that has gone: the one in front.
        presented = []
        Hailbell.shared.boardHost = nil
        Hailbell.shared.topViewControllerIn = { _ in nil }
        clock += 60
        XCTAssertTrue(Hailbell.push.handle(userInfo: requestPush(), actionIdentifier: nil, scene: scene))
        XCTAssertEqual(presented.count, 1)
        XCTAssertFalse(presenter === other)
    }

    func testACampaignPushIsHandedToTheAppAsBefore() {
        use(.requestsFirst)
        XCTAssertTrue(Hailbell.push.handle(userInfo: ["hb": ["n": "ntf_1", "u": "myapp://offer"]]))
        XCTAssertEqual(handedToApp.map(\.id), ["ntf_1"])
        XCTAssertNil(handedToApp.first?.requestId)
        XCTAssertTrue(presented.isEmpty)
    }
}
