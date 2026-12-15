import Combine
import SwiftUI
import UIKit
import XCTest
@testable import Hailbell

// 1.9.0: appearance inheritance, the background gradient, haptics, and "Post anonymously".

// MARK: - light or dark

@MainActor
final class LookTests: XCTestCase {
    func testCustomSupportBackgroundUsesResolvedSchemeAndCanBeCleared() {
        let previous = Hailbell.supportBackground
        defer { Hailbell.supportBackground = previous }
        var schemes: [Bool] = []
        Hailbell.supportBackground = { dark in
            schemes.append(dark)
            return AnyView(Color.orange)
        }
        for scheme in [ColorScheme.light, .dark] {
            let view = Color.clear.hailbellBackdrop(ChatTheme(Appearance(), dark: scheme == .dark))
                .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: view.frame(width: 320, height: 600))
            XCTAssertNotNil(renderer.uiImage)
            XCTAssertEqual(schemes.last, scheme == .dark)
        }
        Hailbell.supportBackground = nil
        XCTAssertNil(Hailbell.supportBackground)
    }

    private var presented: [UIViewController] = []
    private var saved: (present: (UIViewController, UIViewController) -> Void, top: () -> UIViewController?)?
    private let root = UIViewController()

    override func setUp() async throws {
        let hailbell = Hailbell.shared
        saved = (hailbell.present, hailbell.topViewController)
        hailbell.topViewController = { [root] in root }
        hailbell.present = { [weak self] sheet, _ in self?.presented.append(sheet) }
        Hailbell.darkMode = nil
        Hailbell.presentation = .automatic
    }

    override func tearDown() async throws {
        let hailbell = Hailbell.shared
        hailbell.chat.disappeared()
        hailbell.boardHost = nil
        hailbell.reportSheet = nil
        if let saved { hailbell.present = saved.present; hailbell.topViewController = saved.top }
        Hailbell.darkMode = nil
        presented = []
    }

    func testTheAppsOwnSettingWinsThenTheDashboardThenTheScreenThatOpenedIt() {
        // 1. The app's code.
        XCTAssertEqual(HailbellLook.style(app: true, dashboard: "light", opener: .light), .dark)
        XCTAssertEqual(HailbellLook.style(app: false, dashboard: "dark", opener: .dark), .light)
        // 2. The dashboard, when it says light or dark.
        XCTAssertEqual(HailbellLook.style(app: nil, dashboard: "dark", opener: .light), .dark)
        XCTAssertEqual(HailbellLook.style(app: nil, dashboard: "light", opener: .dark), .light)
        // 3. The screen that opened it.
        for none in [nil, "auto", "", "sepia", "DARK"] {
            XCTAssertEqual(HailbellLook.style(app: nil, dashboard: none, opener: .dark), .dark, none ?? "nil")
            XCTAssertEqual(HailbellLook.style(app: nil, dashboard: none, opener: .light), .light, none ?? "nil")
            XCTAssertNil(HailbellLook.fixed(app: nil, dashboard: none), none ?? "nil")
        }
        XCTAssertEqual(HailbellLook.fixed(app: nil, dashboard: "dark"), true)
        XCTAssertEqual(HailbellLook.fixed(app: false, dashboard: "dark"), false)
    }

    func testAutomaticHostTracksWindowWhileOpenAndAfterDashboardOverride() {
        let window = UIWindow(frame: UIScreen.main.bounds)
        // This test window has no scene. Drive its traits directly so children inherit the change.
        func setWindowStyle(_ style: UIUserInterfaceStyle) {
            if #available(iOS 17, *) { window.traitOverrides.userInterfaceStyle = style }
            else { window.overrideUserInterfaceStyle = style }
            window.layoutIfNeeded()
        }
        setWindowStyle(.light)
        window.rootViewController = root
        window.isHidden = false
        defer { window.isHidden = true }
        let host = LookHostingController(rootView: EmptyView())
        host.keepLook(of: root, chat: ChatModel())
        root.addChild(host)
        root.view.addSubview(host.view)
        host.didMove(toParent: root)
        XCTAssertEqual(host.overrideUserInterfaceStyle, .unspecified)
        XCTAssertEqual(host.traitCollection.userInterfaceStyle, .light)
        setWindowStyle(.dark)
        XCTAssertEqual(host.traitCollection.userInterfaceStyle, .dark)
        var forced = Appearance()
        forced.scheme = Lenient("light")
        let changes = PassthroughSubject<Appearance, Never>()
        host.keepLook(opener: host.openerStyle, appearance: forced, changes: changes.eraseToAnyPublisher())
        XCTAssertEqual(host.traitCollection.userInterfaceStyle, .light)
        changes.send(Appearance())
        XCTAssertEqual(host.traitCollection.userInterfaceStyle, .dark)
        setWindowStyle(.light)
        XCTAssertEqual(host.traitCollection.userInterfaceStyle, .light)
    }

    /// The bug: a dark-only app on a phone in light mode. The screen is pinned to the dark it
    /// opened over, so it has nothing left to follow when the app's screen goes away.
    func testEveryPresentedScreenIsPinnedToTheLookOfTheScreenThatOpenedIt() throws {
        root.overrideUserInterfaceStyle = .dark
        XCTAssertEqual(root.traitCollection.userInterfaceStyle, .dark)

        Hailbell.shared.open()   // the chat, as a page sheet
        XCTAssertEqual(try XCTUnwrap(presented.last).overrideUserInterfaceStyle, .dark)

        Hailbell.shared.chat.disappeared()
        Hailbell.shared.applyRequests(RequestsConfig(mode: .requestsFirst), appId: "app_look", defaults: UserDefaults(suiteName: "hailbell-look-tests")!)
        defer {
            Hailbell.shared.applyRequests(nil, appId: "app_look", defaults: UserDefaults(suiteName: "hailbell-look-tests")!)
            UserDefaults().removePersistentDomain(forName: "hailbell-look-tests")
        }
        Hailbell.shared.open()   // the board, full screen
        let board = try XCTUnwrap(presented.last as? BoardHostingController)
        XCTAssertEqual(board.modalPresentationStyle, .fullScreen)
        XCTAssertEqual(board.overrideUserInterfaceStyle, .dark)

        Hailbell.shared.captureScreen = { nil }
        Hailbell.reportBug()
        XCTAssertEqual(try XCTUnwrap(presented.last as? ReportHostingController).overrideUserInterfaceStyle, .dark)

        // And a light app on a dark phone the other way round.
        Hailbell.shared.boardHost = nil
        root.overrideUserInterfaceStyle = .light
        Hailbell.shared.open()
        XCTAssertEqual(try XCTUnwrap(presented.last).overrideUserInterfaceStyle, .light)
    }

    func testTheAppsSettingBeatsTheScreenThatOpenedIt() throws {
        root.overrideUserInterfaceStyle = .dark
        Hailbell.darkMode = false
        Hailbell.shared.open()
        XCTAssertEqual(try XCTUnwrap(presented.last).overrideUserInterfaceStyle, .light)
    }

    func testTheDashboardsSchemeAppliesWhenItArrivesAndTheOpenersLookComesBackWhenItGoes() throws {
        let host = LookHostingController(rootView: EmptyView())
        let changes = PassthroughSubject<Appearance, Never>()
        host.keepLook(opener: .dark, appearance: Appearance(), changes: changes.eraseToAnyPublisher())
        XCTAssertEqual(host.overrideUserInterfaceStyle, .dark, "no opinion: the opener's look")

        var light = Appearance(); light.scheme = Lenient("light")
        changes.send(light)
        XCTAssertEqual(host.overrideUserInterfaceStyle, .light, "the dashboard chose light")

        var auto = Appearance(); auto.scheme = Lenient("auto")
        changes.send(auto)
        XCTAssertEqual(host.overrideUserInterfaceStyle, .dark, "back to the look it opened over, not the phone's")

        // The app's own setting outranks the dashboard.
        Hailbell.darkMode = true
        changes.send(light)
        XCTAssertEqual(host.overrideUserInterfaceStyle, .dark)
    }

    /// The new request form, the photo picker: UIKit would give them the window's look.
    func testASheetOpenedFromAPinnedScreenTakesItsLook() {
        let host = LookHostingController(rootView: EmptyView())
        host.keepLook(opener: .dark, appearance: Appearance(), changes: Empty().eraseToAnyPublisher())
        let sheet = UIViewController()
        host.present(sheet, animated: false)
        XCTAssertEqual(sheet.overrideUserInterfaceStyle, .dark)
        // One that already chose its own look keeps it.
        let own = UIViewController()
        own.overrideUserInterfaceStyle = .light
        host.present(own, animated: false)
        XCTAssertEqual(own.overrideUserInterfaceStyle, .light)
    }

    /// The form over a board is pinned from inside its own content, so it does not matter which
    /// controller SwiftUI presented it from: no `present` is called here at all.
    func testASheetTakesTheBoardsLookWhoeverPresentedIt() {
        // What SwiftUI builds for a sheet: the presented controller, a navigation stack in it,
        // and the content's own controller inside that.
        let sheet = UIViewController()
        let stack = UINavigationController()
        let content = UIViewController()
        sheet.addChild(stack)
        sheet.view.addSubview(stack.view)
        stack.setViewControllers([content], animated: false)

        let pin = SheetLook.Pin()
        content.view.addSubview(pin)
        XCTAssertTrue(pin.sheet === sheet, "the controller at the top, not the one the content sits in")
        pin.style = .dark
        XCTAssertEqual(sheet.overrideUserInterfaceStyle, .dark)
        XCTAssertEqual(content.overrideUserInterfaceStyle, .unspecified, "only the sheet itself is pinned")

        // The dashboard's choice arrives while the form is up.
        pin.style = .light
        XCTAssertEqual(sheet.overrideUserInterfaceStyle, .light)

        // Not in a screen yet, or no look to give: nothing is touched.
        let loose = SheetLook.Pin()
        loose.style = .dark
        XCTAssertNil(loose.sheet)
        let other = UIViewController()
        let quiet = SheetLook.Pin()
        other.view.addSubview(quiet)
        quiet.style = .unspecified
        XCTAssertEqual(other.overrideUserInterfaceStyle, .unspecified)
    }

    func testTheSchemeIsReadFromTheSessionAndABadOneIsNoOpinion() throws {
        func scheme(_ appearance: String) throws -> String? {
            let json = #"{"token":"t","conversationId":"c","unread":0,"appName":"Slow Read","appearance":\#(appearance)}"#
            return try JSONDecoder().decode(Session.self, from: Data(json.utf8)).appearance?.scheme?.value
        }
        XCTAssertEqual(try scheme(#"{"scheme":"dark"}"#), "dark")
        XCTAssertEqual(try scheme(#"{"scheme":"light","title":"Help"}"#), "light")
        XCTAssertEqual(try scheme(#"{"scheme":"auto"}"#), "auto")
        // What production sends today, and values of the wrong kind: the session still starts.
        for none in [#"{"title":"Help"}"#, #"{"scheme":null}"#, #"{"scheme":7}"#, #"{"scheme":{"mode":"dark"}}"#, #"{"scheme":true}"#] {
            XCTAssertNil(try scheme(none), none)
        }
    }
}

// MARK: - the gradient

final class BackdropTests: XCTestCase {
    private func palette(_ json: String) throws -> Appearance.Palette {
        try JSONDecoder().decode(Appearance.Palette.self, from: Data(json.utf8))
    }

    func testBothColoursMakeAGradientAndOneAloneIsTheSolidBackground() throws {
        let both = try XCTUnwrap(ThemeGradient(try palette(##"{"background":"#0b1020","backgroundEnd":"#3b1d60","backgroundAngle":135}"##)))
        XCTAssertEqual(both.start, Color(hex: "#0b1020"))
        XCTAssertEqual(both.end, Color(hex: "#3b1d60"))
        XCTAssertEqual(both.angle, 135)

        XCTAssertNil(ThemeGradient(try palette(##"{"background":"#0b1020"}"##)), "no end: exactly as before")
        XCTAssertNil(ThemeGradient(try palette(##"{"backgroundEnd":"#3b1d60","backgroundAngle":90}"##)), "the end is only used with a background")
        XCTAssertNil(ThemeGradient(try palette(##"{"background":"#0b1020","backgroundEnd":null}"##)))
        XCTAssertNil(ThemeGradient(nil))
    }

    func testABadColourIsNoGradientAndNeverAFailedSession() throws {
        for bad in [##""#3b1d6""##, ##""3b1d60""##, ##""#3b1d6g""##, ##""purple""##, ##""""##, "12", "true", "[]", ##"{"hex":"#3b1d60"}"##] {
            let p = try palette(##"{"background":"#0b1020","backgroundEnd":\##(bad)}"##)
            XCTAssertEqual(p.background, "#0b1020", bad)
            XCTAssertNil(ThemeGradient(p), bad)
        }
        XCTAssertNil(ThemeGradient(try palette(##"{"background":"navy","backgroundEnd":"#3b1d60"}"##)), "a bad background too")

        // Inside a whole session: the chat still starts, with its other colours.
        let json = ##"{"token":"t","conversationId":"c","unread":0,"appName":"Slow Read","appearance":{"light":{"accent":"#5b5bd6","background":"#ffffff","backgroundEnd":42,"backgroundAngle":"steep"}}}"##
        let session = try JSONDecoder().decode(Session.self, from: Data(json.utf8))
        XCTAssertEqual(session.appearance?.light?.accent, "#5b5bd6")
        XCTAssertNil(ThemeGradient(session.appearance?.light))
    }

    func testTheAngleDefaultsTo180AndStaysBetween0And359() throws {
        XCTAssertEqual(ThemeGradient.angle(nil), 180)
        XCTAssertEqual(ThemeGradient.angle(0), 0)
        XCTAssertEqual(ThemeGradient.angle(359), 359)
        XCTAssertEqual(ThemeGradient.angle(90), 90)
        for bad in [-1.0, 360, 720, 45.5, .infinity, .nan] {
            XCTAssertEqual(ThemeGradient.angle(bad), 180, "\(bad)")
        }
        let absent = try XCTUnwrap(ThemeGradient(try palette(##"{"background":"#000000","backgroundEnd":"#ffffff"}"##)))
        XCTAssertEqual(absent.angle, 180)
        for bad in [##""45""##, "null", "400", "-10", "12.5", "true"] {
            let g = try XCTUnwrap(ThemeGradient(try palette(##"{"background":"#000000","backgroundEnd":"#ffffff","backgroundAngle":\##(bad)}"##)), bad)
            XCTAssertEqual(g.angle, 180, bad)
        }
    }

    func testAPaletteWithoutTheNewFieldsDecodesAndThemesExactlyAsBefore() throws {
        let p = try palette(##"{"accent":"#5b5bd6","onAccent":"#ffffff","background":"#101014","incoming":"#1c1c22","incomingText":"#f2f2f7"}"##)
        XCTAssertNil(p.backgroundEnd)
        XCTAssertNil(p.backgroundAngle)
        var appearance = Appearance()
        appearance.dark = p
        let theme = ChatTheme(appearance, dark: true)
        XCTAssertNil(theme.gradient)
        XCTAssertEqual(theme.surface, Color(hex: "#101014"))
        XCTAssertNil(ChatTheme(Appearance(), dark: false).gradient)
        // The copy of the appearance kept on the phone reads back the same, with and without them.
        for a in [appearance, Appearance()] {
            XCTAssertEqual(try JSONDecoder().decode(Appearance.self, from: try JSONEncoder().encode(a)), a)
        }
        var full = Appearance()
        full.scheme = Lenient("dark")
        full.dark = try palette(##"{"background":"#0b1020","backgroundEnd":"#3b1d60","backgroundAngle":135}"##)
        XCTAssertEqual(try JSONDecoder().decode(Appearance.self, from: try JSONEncoder().encode(full)), full)
    }

    /// The angle is CSS's: 180 runs top to bottom, 90 left to right, 135 top-left to bottom-right.
    func testTheGradientRunsTheWayCSSDrawsIt() throws {
        let screen = CGRect(x: 0, y: 0, width: 400, height: 800)
        func line(_ angle: Int) throws -> (from: CGPoint, to: CGPoint) {
            try XCTUnwrap(ThemeGradient(try palette(##"{"background":"#000000","backgroundEnd":"#ffffff","backgroundAngle":\##(angle)}"##))).line(in: screen)
        }
        func assertPoint(_ p: CGPoint, _ x: CGFloat, _ y: CGFloat, _ what: String, line: UInt = #line) {
            XCTAssertEqual(p.x, x, accuracy: 0.001, what, line: line)
            XCTAssertEqual(p.y, y, accuracy: 0.001, what, line: line)
        }
        assertPoint(try line(180).from, 200, 0, "180 starts at the top")
        assertPoint(try line(180).to, 200, 800, "180 ends at the bottom")
        assertPoint(try line(0).from, 200, 800, "0 starts at the bottom")
        assertPoint(try line(90).from, 0, 400, "90 starts at the left")
        assertPoint(try line(90).to, 400, 400, "90 ends at the right")
        assertPoint(try line(270).from, 400, 400, "270 starts at the right")
        // 135: the top-left corner is exactly the first colour, the bottom-right exactly the last.
        let diagonal = try line(135)
        let along = CGVector(dx: diagonal.to.x - diagonal.from.x, dy: diagonal.to.y - diagonal.from.y)
        func position(_ p: CGPoint) -> CGFloat {
            ((p.x - diagonal.from.x) * along.dx + (p.y - diagonal.from.y) * along.dy) / (along.dx * along.dx + along.dy * along.dy)
        }
        XCTAssertEqual(position(CGPoint(x: 0, y: 0)), 0, accuracy: 0.001)
        XCTAssertEqual(position(CGPoint(x: 400, y: 800)), 1, accuracy: 0.001)
    }

    /// A bar (the composer, a header) paints its own slice of the screen's gradient, so it is the
    /// same colour as the screen behind it at every point and never shows as a band.
    func testABarContinuesTheScreensGradient() throws {
        let g = try XCTUnwrap(ThemeGradient(try palette(##"{"background":"#000000","backgroundEnd":"#ffffff"}"##)))
        let screen = CGRect(x: 0, y: 0, width: 400, height: 800)
        let whole = g.unitPoints(for: screen, of: screen)
        XCTAssertEqual(whole.from.y, 0, accuracy: 0.001)
        XCTAssertEqual(whole.to.y, 1, accuracy: 0.001)
        // A composer over the bottom 100 points: the gradient starts 700 points above it and ends at its foot.
        let bar = g.unitPoints(for: CGRect(x: 0, y: 700, width: 400, height: 100), of: screen)
        XCTAssertEqual(bar.from.y, -7, accuracy: 0.001)
        XCTAssertEqual(bar.to.y, 1, accuracy: 0.001)
        XCTAssertEqual(bar.from.x, 0.5, accuracy: 0.001)
    }

    /// A bar shows the screen's own gradient through a window its size: the gradient is moved
    /// back by the bar's position, so it lies exactly over the one behind wherever the bar is,
    /// and while the keyboard is moving it.
    func testABarShowsTheScreensGradientShiftedBackToTheScreensCorner() {
        let screen = CGRect(x: 0, y: 0, width: 400, height: 800)
        XCTAssertEqual(ThemeGradient.shift(of: screen, for: CGRect(x: 0, y: 700, width: 400, height: 100)), CGSize(width: 0, height: -700))
        XCTAssertEqual(ThemeGradient.shift(of: screen, for: CGRect(x: 0, y: 400, width: 400, height: 100)), CGSize(width: 0, height: -400))
        XCTAssertEqual(ThemeGradient.shift(of: screen, for: screen), .zero)
        // A screen that does not start at the window's corner (a sheet).
        let sheet = CGRect(x: 0, y: 60, width: 400, height: 740)
        XCTAssertEqual(ThemeGradient.shift(of: sheet, for: CGRect(x: 12, y: 760, width: 376, height: 40)), CGSize(width: -12, height: -700))
    }
}

// MARK: - post with my name, or anonymously

final class PostAsDecodingTests: XCTestCase {
    private func requests(_ json: String) throws -> RequestsConfig? {
        let session = #"{"token":"t","conversationId":"c","unread":0,"appName":"Slow Read","requests":\#(json)}"#
        return try JSONDecoder().decode(Session.self, from: Data(session.utf8)).requests
    }

    func testPostAsPresentAbsentAndNull() throws {
        XCTAssertEqual(try requests(#"{"mode":"requests_first","names":"first","postAs":"Emma"}"#)?.postAs, "Emma")
        XCTAssertEqual(try requests(#"{"mode":"requests_first","names":"first","postAs":"  Emma "}"#)?.postAs, "Emma")
        // What production sends today.
        let before = try requests(#"{"mode":"requests_first","names":"first"}"#)
        XCTAssertNil(before?.postAs)
        XCTAssertEqual(before, RequestsConfig(mode: .requestsFirst, names: "first"), "exactly the config it was before the field existed")
        XCTAssertNil(try requests(#"{"mode":"requests_first","names":"first","postAs":null}"#)?.postAs)
        // Blank or the wrong kind: no switch, and the board still opens.
        for none in [#""""#, #""   ""#, "7", "true", #"{"first":"Emma"}"#, #"["Emma"]"#] {
            let config = try requests(#"{"mode":"chat_first","postAs":\#(none)}"#)
            XCTAssertEqual(config?.mode, .chatFirst, none)
            XCTAssertNil(config?.postAs, none)
        }
    }

    func testTheNameIsNotKeptOnThePhone() throws {
        let suite = "hailbell-postas-tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        RequestsConfig.save(RequestsConfig(mode: .requestsFirst, label: "Ideas", names: "first", postAs: "Emma"), appId: "app_x", in: defaults)
        let raw = try XCTUnwrap(defaults.data(forKey: RequestsConfig.key("app_x")))
        XCTAssertFalse(try XCTUnwrap(String(data: raw, encoding: .utf8)).contains("Emma"))
        XCTAssertEqual(RequestsConfig.saved(appId: "app_x", in: defaults), RequestsConfig(mode: .requestsFirst, label: "Ideas", names: "first"))
    }

    /// Each language's own table is read, not `L10n.text`, which falls back to English and so
    /// would pass for a language that has none of these.
    func testEveryLanguageSaysWhatTheSwitchDoes() throws {
        XCTAssertEqual(L10n.requestsTable.count, 14)
        for (lang, own) in L10n.requestsTable {
            for key in ["postAnonymously", "postNameHidden", "postShownAs"] {
                let words = try XCTUnwrap(own[key], "\(lang) has no \(key)")
                XCTAssertFalse(words.trimmingCharacters(in: .whitespaces).isEmpty, "\(lang).\(key)")
            }
            XCTAssertEqual(own["postShownAs"]?.components(separatedBy: "{name}").count, 2, "\(lang) names the person once")
            XCTAssertTrue(L10n.text("postShownAs", ["name": "Emma"], lang: lang).contains("Emma"), lang)
            XCTAssertFalse(L10n.text("postShownAs", ["name": "Emma"], lang: lang).contains("{"), lang)
        }
        XCTAssertEqual(L10n.text("postAnonymously", lang: "en"), "Post anonymously")
        XCTAssertEqual(L10n.text("postShownAs", ["name": "Emma"], lang: "en"), "Shown as Emma")
        XCTAssertEqual(L10n.text("postNameHidden", lang: "en"), "Your name won’t be shown")
    }
}

@MainActor
final class PostAsTests: XCTestCase {
    private var api: FakeRequestsAPI!
    private var store: RequestsStore!
    private var folder: URL!
    private var defaults: UserDefaults!
    private let suite = "hailbell-postas-store-tests"
    private var played: [Haptics.Kind] = []

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("hailbell-postas-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: suite)
        api = FakeRequestsAPI()
        store = makeStore()
        played = []
        Haptics.played = { [weak self] in self?.played.append($0) }
    }

    override func tearDown() async throws {
        Haptics.played = nil
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeStore(appId: String = "app_test") -> RequestsStore {
        let s = RequestsStore()
        s.defaults = defaults
        s.attach(appId: appId, cacheFolder: folder)
        s.api = { [weak self] in self?.api }
        return s
    }

    func testTheCreateBodyCarriesAnonymousOnlyWhenTheSwitchIsOn() throws {
        let plain = Client.createBody(title: "Export to PDF", body: "For sharing", anonymous: false)
        XCTAssertEqual(Set(plain.keys), ["title", "body"], "off: the body a server before 1.9 always got")
        XCTAssertEqual(plain["title"] as? String, "Export to PDF")
        XCTAssertEqual(plain["body"] as? String, "For sharing")

        let hidden = Client.createBody(title: "Export to PDF", body: "", anonymous: true)
        XCTAssertEqual(Set(hidden.keys), ["title", "body", "anonymous"])
        XCTAssertEqual(hidden["anonymous"] as? Bool, true)
        // As JSON it is the boolean true, not 1 or "true".
        let json = try XCTUnwrap(String(data: try JSONSerialization.data(withJSONObject: hidden, options: [.sortedKeys]), encoding: .utf8))
        XCTAssertEqual(json, #"{"anonymous":true,"body":"","title":"Export to PDF"}"#)
    }

    func testTheStorePassesTheChoiceToTheServer() async throws {
        try await store.create(title: "Export to PDF", body: "")
        try await store.create(title: "Read aloud", body: "", anonymous: true)
        try await store.create(title: "More fonts", body: "", anonymous: false)
        XCTAssertEqual(api.anonymous, [false, true, false])
    }

    func testTheChoiceIsRememberedOnThePhoneForTheNextRequest() {
        XCTAssertFalse(store.postAnonymously, "off until the person turns it on")
        store.postAnonymously = true
        XCTAssertTrue(makeStore().postAnonymously, "a new board, as after the app restarts")
        // Signing out empties the board but the phone keeps the switch where it was left.
        store.reset()
        XCTAssertTrue(store.postAnonymously)
        store.postAnonymously = false
        XCTAssertFalse(makeStore().postAnonymously)
        // Per app: another app on the same phone starts off.
        store.postAnonymously = true
        XCTAssertFalse(makeStore(appId: "app_other").postAnonymously)
        XCTAssertTrue(PostAnonymously.saved(appId: "app_test", in: defaults))
    }

    // MARK: the name while it is not known

    private func answer(_ name: String?) {
        Hailbell.shared.applyRequests(RequestsConfig(mode: .requestsFirst, names: "first", postAs: name), appId: "app_postas", defaults: defaults)
    }

    private func forgetEveryone() {
        Hailbell.reset()
        Hailbell.shared.sessionDown = false
        Hailbell.shared.applyRequests(nil, appId: "app_postas", defaults: defaults)
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 30_000_000)
    }

    /// Many apps call `identify` each time they come to the front. The person is the same, so the
    /// form keeps its switch and a post still carries the choice.
    func testIdentifyingThePersonAlreadyHereKeepsTheirName() async throws {
        let hailbell = Hailbell.shared
        forgetEveryone()
        defer { forgetEveryone() }
        Hailbell.identify(userId: "emma", name: "Emma Johnson")
        XCTAssertFalse(hailbell.postNameKnown, "nothing is known until the session answers")
        answer("Emma")
        XCTAssertTrue(hailbell.postNameKnown)

        Hailbell.identify(userId: "emma", name: "Emma Johnson", email: "emma@example.com")
        XCTAssertEqual(hailbell.requestsConfig?.postAs, "Emma", "the open form keeps its switch")
        XCTAssertTrue(hailbell.postNameKnown)
        store.postAnonymously = true
        try await NewRequestView.post(title: "Export to PDF", details: "", anonymous: store.postAnonymously,
                                      name: { try await hailbell.postName() }, store: store)
        XCTAssertEqual(api.anonymous, [true], "posted in that moment, it still hides the name")

        // A new name is a new answer to wait for, and so is another person.
        Hailbell.identify(userId: "emma", name: "Em Johnson")
        XCTAssertNil(hailbell.requestsConfig?.postAs)
        XCTAssertFalse(hailbell.postNameKnown)
        answer("Em")
        Hailbell.identify(userId: "ben", name: "Ben Lee")
        XCTAssertNil(hailbell.requestsConfig?.postAs, "Ben is never offered Emma's name")
        XCTAssertFalse(hailbell.postNameKnown)
    }

    /// The person changed and the session has not answered: Post waits, then sends what the
    /// switch says. Before, it went at once with no `anonymous` and showed the name.
    func testAPostWaitsForTheNameAndThenKeepsTheChoice() async throws {
        let hailbell = Hailbell.shared
        forgetEveryone()
        defer { forgetEveryone() }
        Hailbell.identify(userId: "ben", name: "Ben Lee")
        let store = try XCTUnwrap(self.store)
        let post = Task { try await NewRequestView.post(title: "Read aloud", details: "", anonymous: true,
                                                        name: { try await hailbell.postName() }, store: store) }
        await settle()
        XCTAssertEqual(api.calls, [], "nothing is sent while the name is not known")
        answer("Ben")
        try await post.value
        XCTAssertEqual(api.anonymous, [true])

        // Known to have no name (an anonymous board, or nobody named): no flag, and no waiting.
        Hailbell.identify(userId: "cal")
        answer(nil)
        try await NewRequestView.post(title: "More fonts", details: "", anonymous: true,
                                      name: { try await hailbell.postName() }, store: store)
        XCTAssertEqual(api.anonymous, [true, false])
    }

    func testAPostWhoseSessionCannotStartSaysSoAndSendsNothing() async throws {
        let hailbell = Hailbell.shared
        forgetEveryone()
        defer { forgetEveryone() }
        Hailbell.identify(userId: "dee", name: "Dee")
        let store = try XCTUnwrap(self.store)
        let post = Task { try await NewRequestView.post(title: "Landscape", details: "", anonymous: true,
                                                        name: { try await hailbell.postName() }, store: store) }
        await settle()
        played = []
        hailbell.sessionDown = true   // the session failed while the post waited
        do {
            try await post.value
            XCTFail("there was no session to learn the name from")
        } catch {
            XCTAssertEqual(error.localizedDescription, L10n.text("requestsOffline"))
        }
        XCTAssertEqual(api.calls, [])
        XCTAssertEqual(played, [.error])
    }

    /// The SDK cannot tell one Firebase user from the next, so the switch stays where it is for
    /// the same name but a post waits for the session all the same.
    func testAFirebaseSignInAgainKeepsTheSwitchButWaitsToPost() {
        let hailbell = Hailbell.shared
        forgetEveryone()
        defer { forgetEveryone() }
        Hailbell.identify(name: "Emma Johnson", firebaseIdToken: { "token" })
        answer("Emma")
        Hailbell.identify(name: "Emma Johnson", firebaseIdToken: { "token" })
        XCTAssertEqual(hailbell.requestsConfig?.postAs, "Emma")
        XCTAssertFalse(hailbell.postNameKnown)
        answer("Emma")
        Hailbell.identify(name: "Ben Lee", firebaseIdToken: { "token" })
        XCTAssertNil(hailbell.requestsConfig?.postAs)
        XCTAssertFalse(hailbell.postNameKnown)
    }

    // MARK: haptics

    func testAPostedRequestGivesTheSuccessHapticAndARefusedOneTheErrorOnce() async throws {
        try await store.create(title: "Export to PDF", body: "")
        XCTAssertEqual(played, [.success])

        played = []
        api.failing = true
        api.failure = APIError(status: 429, message: "You can post 5 requests a day.")
        do {
            try await store.create(title: "One more", body: "")
            XCTFail("the server refused it")
        } catch {}
        XCTAssertEqual(played, [.error], "one error haptic, and no success")
    }

    func testARefusedCommentGivesTheErrorHaptic() async throws {
        api.failing = true
        do {
            try await store.addComment(to: "r1", body: "Yes please", replyingTo: nil)
            XCTFail("the server refused it")
        } catch {}
        XCTAssertEqual(played, [.error])
    }

    func testAVoteThatLandsGivesTheFirmerTick() async throws {
        api.pages["open|votes||"] = RequestsPage(requests: [FeatureRequest(id: "r1", title: "Dark mode", votes: 10)])
        await store.load(RequestsListKey())
        played = []
        store.toggleVote("r1")
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(played, [.landed], "the tap itself is the button's; the store ticks when the server has the vote")

        // Taking the vote back, and a vote the server refuses: no tick.
        played = []
        store.toggleVote("r1")
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 30_000_000)
        api.failing = true
        store.toggleVote("r1")
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(played, [])
    }

    /// Off and on again before the first call leaves: the server is asked nothing, so nothing landed.
    func testTwoQuickTapsBackToAVoteAlreadyThereGiveNoTick() async throws {
        api.pages["open|votes||"] = RequestsPage(requests: [FeatureRequest(id: "r1", title: "Dark mode", votes: 11, voted: true)])
        await store.load(RequestsListKey())
        played = []
        store.toggleVote("r1")
        store.toggleVote("r1")
        await settle()
        XCTAssertEqual(store.byId["r1"]?.voted, true)
        XCTAssertFalse(api.calls.contains { $0.hasPrefix("vote") }, "no call went out")
        XCTAssertEqual(played, [])

        // Off, answered, then on again: that vote did land.
        store.toggleVote("r1")
        await settle()
        store.toggleVote("r1")
        await settle()
        XCTAssertEqual(played, [.landed])
    }

    /// The photo picker and the menus get their tap from a gesture beside them, which also fires
    /// on a greyed-out control. The attach button with four attachments stays silent.
    func testAGreyedOutControlGivesNoTap() {
        Haptics.tapBeside(enabled: false)
        XCTAssertEqual(played, [])
        Haptics.tapBeside(enabled: true)
        XCTAssertEqual(played, [.tap])
    }
}
