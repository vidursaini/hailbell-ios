import SwiftUI
import UIKit
import XCTest
@_spi(HailbellInternal) @testable import Hailbell

// MARK: - which screen opens

final class RequestsLaunchTests: XCTestCase {
    private let first = RequestsConfig(mode: .requestsFirst)
    private let chatFirst = RequestsConfig(mode: .chatFirst, label: "Ideas")
    private let only = RequestsConfig(mode: .requests)

    func testChatOnlyAlwaysOpensThePlainChat() {
        for surface in [nil, HailbellSurface.chat, .requests] {
            let launch = RequestsLaunch.resolve(config: nil, surface: surface, requestId: surface == .requests ? "r1" : nil)
            XCTAssertFalse(launch.board)
            XCTAssertEqual(launch.root, .chat)
            XCTAssertFalse(launch.requestsButton)
            XCTAssertFalse(launch.chatButton)
            XCTAssertNil(launch.requestId)
        }
    }

    func testOpenFollowsTheMode() {
        let a = RequestsLaunch.resolve(config: first)
        XCTAssertEqual(a.root, .board)
        XCTAssertTrue(a.chatButton, "requests_first: the floating chat button")
        XCTAssertFalse(a.requestsButton)

        let b = RequestsLaunch.resolve(config: chatFirst)
        XCTAssertEqual(b.root, .chat)
        XCTAssertTrue(b.requestsButton, "chat_first: the Requests button in the chat's header")
        XCTAssertFalse(b.chatButton)
        XCTAssertEqual(b.label, "Ideas")

        let c = RequestsLaunch.resolve(config: only)
        XCTAssertEqual(c.root, .board)
        XCTAssertFalse(c.chatButton, "board only: no chat button anywhere")
        XCTAssertFalse(c.requestsButton)
    }

    func testOpenASurfaceDirectly() {
        // Every mode × every surface: (root, chat button, Requests button).
        let expected: [(RequestsConfig, HailbellSurface, RequestsLaunch.Root, Bool, Bool)] = [
            (first, .requests, .board, true, false),
            (first, .chat, .chat, false, true),
            (chatFirst, .requests, .board, true, false),
            (chatFirst, .chat, .chat, false, true),
            (only, .requests, .board, false, false),
            (only, .chat, .board, false, false),   // the chat is off: the board opens instead
        ]
        for (config, surface, root, chatButton, requestsButton) in expected {
            let launch = RequestsLaunch.resolve(config: config, surface: surface)
            XCTAssertTrue(launch.board)
            XCTAssertEqual(launch.root, root, "\(config.mode) \(surface)")
            XCTAssertEqual(launch.chatButton, chatButton, "\(config.mode) \(surface)")
            XCTAssertEqual(launch.requestsButton, requestsButton, "\(config.mode) \(surface)")
        }
    }

    func testOneRequestOpensOnTheBoard() {
        let launch = RequestsLaunch.resolve(config: chatFirst, surface: .requests, requestId: "r9")
        XCTAssertEqual(launch.root, .board)
        XCTAssertEqual(launch.requestId, "r9")
        XCTAssertTrue(launch.chatButton)
    }

    func testPresentationStyle() {
        let chatOnly = RequestsLaunch.resolve(config: nil)
        let board = RequestsLaunch.resolve(config: first)
        let chat = RequestsLaunch.resolve(config: chatFirst)
        XCTAssertFalse(chatOnly.fullScreen(.automatic), "chat only keeps the page sheet")
        XCTAssertTrue(board.fullScreen(.automatic))
        XCTAssertTrue(chat.fullScreen(.automatic), "any Requests mode is full screen")
        for launch in [chatOnly, board, chat] {
            XCTAssertFalse(launch.fullScreen(.sheet))
            XCTAssertTrue(launch.fullScreen(.fullScreen))
        }
    }

    func testTheSavedModeIsReadBackAndClearedWhenRequestsIsTurnedOff() throws {
        let name = "hailbell-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertNil(RequestsConfig.saved(appId: "app_1", in: defaults), "nothing saved: chat")
        RequestsConfig.save(chatFirst, appId: "app_1", in: defaults)
        XCTAssertEqual(RequestsConfig.saved(appId: "app_1", in: defaults), chatFirst)
        XCTAssertNil(RequestsConfig.saved(appId: "app_2", in: defaults), "saved per app")
        RequestsConfig.save(nil, appId: "app_1", in: defaults)
        XCTAssertNil(RequestsConfig.saved(appId: "app_1", in: defaults))
        // A saved value from a newer SDK that this one can't read is chat, not a crash.
        defaults.set(Data(#"{"mode":"kanban"}"#.utf8), forKey: RequestsConfig.key("app_1"))
        XCTAssertNil(RequestsConfig.saved(appId: "app_1", in: defaults))
    }

    func testTheLabelReplacesTheWordRequests() {
        XCTAssertEqual(RequestsConfig.title(nil), L10n.text("requests"))
        XCTAssertEqual(RequestsConfig.title("Ideas"), "Ideas")
        XCTAssertEqual(RequestsConfig.searchPrompt(nil), L10n.text("searchRequests"))
        XCTAssertTrue(RequestsConfig.searchPrompt("Ideas").contains("Ideas"))
    }
}

// MARK: - what open() presents

/// `Hailbell.shared.open` with the presenting swapped out, as in ChatSheetTests.
@MainActor
final class RequestsOpenTests: XCTestCase {
    private var presented: [UIViewController] = []
    private var saved: (present: (UIViewController, UIViewController) -> Void, top: () -> UIViewController?)?
    private var defaults: UserDefaults!
    private let suite = "hailbell-open-tests"

    override func setUp() async throws {
        let hailbell = Hailbell.shared
        saved = (hailbell.present, hailbell.topViewController)
        let root = UIViewController()
        hailbell.topViewController = { root }
        hailbell.present = { [weak self] sheet, _ in self?.presented.append(sheet) }
        defaults = UserDefaults(suiteName: suite)
        Hailbell.presentation = .automatic
        Hailbell.darkMode = nil
    }

    override func tearDown() async throws {
        let hailbell = Hailbell.shared
        hailbell.chat.disappeared()
        hailbell.applyRequests(nil, appId: "app_test", defaults: defaults)   // back to chat only for the other tests
        hailbell.boardHost = nil
        if let saved { hailbell.present = saved.present; hailbell.topViewController = saved.top }
        defaults.removePersistentDomain(forName: suite)
        Hailbell.presentation = .automatic
        Hailbell.darkMode = nil
        presented = []
    }

    private func use(_ mode: RequestsConfig.Mode?, label: String? = nil) {
        Hailbell.shared.applyRequests(mode.map { RequestsConfig(mode: $0, label: label) }, appId: "app_test", defaults: defaults)
    }

    func testChatOnlyPresentsExactlyAsBefore() throws {
        use(nil)
        for open in [{ Hailbell.shared.open() }, { Hailbell.shared.open(.chat) }, { Hailbell.shared.open(.requests) }, { Hailbell.shared.open(requestId: "r1") }] {
            presented = []
            open()
            XCTAssertEqual(presented.count, 1)
            let host = try XCTUnwrap(presented.first)
            XCTAssertTrue(host is UIHostingController<HailbellChatView>, "chat only must present the plain chat, got \(type(of: host))")
            XCTAssertEqual(host.modalPresentationStyle, .pageSheet)
            let sheet = try XCTUnwrap(host.sheetPresentationController)
            XCTAssertTrue(sheet.prefersGrabberVisible)
            XCTAssertEqual(sheet.detents.count, 1)
            // With no choice from the app or the dashboard it keeps the look of the screen it opened over.
            XCTAssertEqual(host.overrideUserInterfaceStyle, Hailbell.shared.topViewController()?.traitCollection.userInterfaceStyle)
        }
        XCTAssertNil(Hailbell.shared.boardHost)
    }

    func testChatOnlyFollowsDarkModeAndAFullScreenChoice() throws {
        use(nil)
        Hailbell.darkMode = true
        Hailbell.presentation = .fullScreen
        Hailbell.shared.open()
        let host = try XCTUnwrap(presented.first)
        XCTAssertTrue(host is UIHostingController<HailbellChatView>)
        XCTAssertEqual(host.modalPresentationStyle, .fullScreen)
        XCTAssertEqual(host.overrideUserInterfaceStyle, .dark)
    }

    func testEachModeOpensItsFirstScreenFullScreen() throws {
        let cases: [(RequestsConfig.Mode, RequestsLaunch.Root)] = [(.requestsFirst, .board), (.chatFirst, .chat), (.requests, .board)]
        for (mode, root) in cases {
            presented = []
            Hailbell.shared.boardHost = nil
            use(mode)
            Hailbell.shared.open()
            let host = try XCTUnwrap(presented.first as? BoardHostingController, "\(mode)")
            XCTAssertEqual(host.launch.root, root, "\(mode)")
            XCTAssertEqual(host.modalPresentationStyle, .fullScreen)
        }
    }

    func testTheSheetChoiceKeepsAPageSheetForTheBoard() throws {
        use(.requestsFirst)
        Hailbell.presentation = .sheet
        Hailbell.shared.open()
        let host = try XCTUnwrap(presented.first as? BoardHostingController)
        XCTAssertEqual(host.modalPresentationStyle, .pageSheet)
        XCTAssertTrue(try XCTUnwrap(host.sheetPresentationController).prefersGrabberVisible)
    }

    func testOpeningASurfaceThatIsOffOpensTheOneThatIsOn() throws {
        use(.requests)
        Hailbell.shared.open(.chat)
        XCTAssertEqual(try XCTUnwrap(presented.first as? BoardHostingController).launch.root, .board)
    }

    func testASecondOpenMovesInsideTheScreenInsteadOfStacking() throws {
        use(.requestsFirst)
        Hailbell.shared.open()
        let host = try XCTUnwrap(presented.first as? BoardHostingController)
        // A reply's notification is tapped with the board up: the chat is pushed on it.
        XCTAssertTrue(Hailbell.handleNotification(["hailbell": ["conversationId": "c1"]]))
        XCTAssertEqual(presented.count, 1)
        XCTAssertEqual(host.navigator.pending, .chat)
        // And one request by id goes to that request.
        Hailbell.shared.open(requestId: "r7")
        XCTAssertEqual(presented.count, 1)
        XCTAssertEqual(host.navigator.pending, .detail("r7"))
    }

    func testAReplyNotificationOpensTheChatEvenWhenTheBoardComesFirst() throws {
        use(.requestsFirst)
        XCTAssertTrue(Hailbell.handleNotification(["hailbell": ["conversationId": "c1"]]))
        XCTAssertEqual(try XCTUnwrap(presented.first as? BoardHostingController).launch.root, .chat)
    }

    func testAFreshModeWhileOpenKeepsTheScreenAndAppliesOnTheNextOpen() throws {
        // Saved from the last launch: the board first.
        use(.requestsFirst)
        Hailbell.shared.open()
        let host = try XCTUnwrap(presented.first as? BoardHostingController)
        XCTAssertEqual(host.launch.root, .board)

        // The server now says chat first, while the board is on screen.
        use(.chatFirst)
        XCTAssertEqual(host.launch.root, .board, "the open screen keeps the plan it opened with")
        XCTAssertTrue(host.launch.chatButton)
        Hailbell.shared.open()
        XCTAssertEqual(presented.count, 1, "still the same screen")

        // Closed and opened again: the new mode.
        Hailbell.shared.boardHost = nil
        Hailbell.shared.open()
        XCTAssertEqual(presented.count, 2)
        XCTAssertEqual(try XCTUnwrap(presented.last as? BoardHostingController).launch.root, .chat)
        XCTAssertEqual(RequestsConfig.saved(appId: "app_test", in: defaults)?.mode, .chatFirst, "saved for the next launch")
    }

    func testRequestsTurnedOffAppliesOnTheNextOpenToo() throws {
        use(.requestsFirst)
        Hailbell.shared.open()
        XCTAssertTrue(presented.first is BoardHostingController)
        use(nil)
        Hailbell.shared.boardHost = nil
        Hailbell.shared.open()
        XCTAssertTrue(presented.last is UIHostingController<HailbellChatView>)
        XCTAssertNil(RequestsConfig.saved(appId: "app_test", in: defaults))
    }

    func testANavigatorMovesWithoutChangingThePlan() {
        let board = RequestsLaunch.resolve(config: RequestsConfig(mode: .requestsFirst))
        let chat = RequestsLaunch.resolve(config: RequestsConfig(mode: .chatFirst))
        let navigator = RequestsNavigator()
        navigator.go(to: chat, from: board)
        XCTAssertEqual(navigator.pending, .chat)
        navigator.pending = nil
        navigator.go(to: board, from: chat)
        XCTAssertEqual(navigator.showBoard, 1, "the chat's own Requests button, pressed for the user")
        navigator.go(to: board, from: board)
        XCTAssertEqual(navigator.popToRoot, 1)
        // Board only: asked for the chat, which is off. Nothing to push.
        let only = RequestsLaunch.resolve(config: RequestsConfig(mode: .requests))
        navigator.go(to: RequestsLaunch.resolve(config: RequestsConfig(mode: .requests), surface: .chat), from: only)
        XCTAssertNil(navigator.pending)
    }
}

// MARK: - decoding

final class RequestsDecodingTests: XCTestCase {
    private func session(_ requests: String?) throws -> Session {
        let extra = requests.map { #","requests":\#($0)"# } ?? ""
        let json = #"{"token":"t","conversationId":"c","unread":0,"appName":"Slow Read"\#(extra)}"#
        return try JSONDecoder().decode(Session.self, from: Data(json.utf8))
    }

    func testSessionWithoutRequestsIsChatOnly() throws {
        XCTAssertNil(try session(nil).requests)
        XCTAssertNil(try session("null").requests)
    }

    func testSessionWithRequests() throws {
        let s = try session(#"{"mode":"requests_first","label":"Ideas","names":"first"}"#)
        XCTAssertEqual(s.requests, RequestsConfig(mode: .requestsFirst, label: "Ideas", names: "first"))
        XCTAssertEqual(try session(#"{"mode":"chat_first"}"#).requests?.mode, .chatFirst)
        XCTAssertEqual(try session(#"{"mode":"requests","label":"  "}"#).requests, RequestsConfig(mode: .requests), "a blank label is no label")
        XCTAssertEqual(try session(#"{"mode":"requests","label":7,"names":false}"#).requests, RequestsConfig(mode: .requests))
    }

    func testModerationIsOptionalAndNeverRestoredFromDisk() throws {
        let board = try XCTUnwrap(session(#"{"mode":"requests","moderation":{"provider":"Acme (ai.example)","revision":"v2"}}"#).requests)
        XCTAssertEqual(board.moderation, .init(provider: "Acme (ai.example)", revision: "v2"))
        XCTAssertNil(try JSONDecoder().decode(RequestsConfig.self, from: JSONEncoder().encode(board)).moderation)
        for bad in ["null", "42", "{}", #"{"provider":" ","revision":"v2"}"#,
                    #"{"provider":"Acme","revision":1}"#, #"{"provider":"Acme","revision":""}"#] {
            XCTAssertEqual(try session(#"{"mode":"requests","moderation":\#(bad)}"#).requests, RequestsConfig(mode: .requests))
        }
    }

    func testAMalformedRequestsFieldNeverFailsTheSession() throws {
        for bad in [#""requests_first""#, "true", "[]", "{}", #"{"mode":"kanban"}"#, #"{"mode":3}"#, #"{"label":"Ideas"}"#] {
            let s = try session(bad)
            XCTAssertEqual(s.token, "t", bad)
            XCTAssertNil(s.requests, bad)
        }
    }

    func testRequestDecoding() throws {
        let json = #"{"id":"r1","title":"Dark mode for the reader","body":"The white page is bright at night.","status":"planned","votes":351,"comments":12,"voted":true,"mine":false,"pending":false,"team":false,"author":{"name":"Emily","team":false,"you":false},"createdAt":1765400000000}"#
        let r = try JSONDecoder().decode(FeatureRequest.self, from: Data(json.utf8))
        XCTAssertEqual(r.status, .planned)
        XCTAssertEqual(r.votes, 351)
        XCTAssertEqual(r.comments, 12)
        XCTAssertTrue(r.voted)
        XCTAssertEqual(r.author.name, "Emily")
        XCTAssertEqual(r.date, Date(timeIntervalSince1970: 1_765_400_000))
        // What the disk copy holds reads back the same.
        XCTAssertEqual(try JSONDecoder().decode(FeatureRequest.self, from: JSONEncoder().encode(r)), r)
    }

    func testAnUnknownStatusReadsAsInReview() throws {
        for raw in [#""shipping_soon""#, "null", "4"] {
            let r = try JSONDecoder().decode(FeatureRequest.self, from: Data(#"{"id":"r1","title":"Widgets","status":\#(raw)}"#.utf8))
            XCTAssertEqual(r.status, .inReview, raw)
        }
        XCTAssertEqual(RequestStatus(lenient: "not_planned"), .notPlanned)
        XCTAssertTrue(RequestStatus.completed.isDone)
        XCTAssertTrue(RequestStatus.notPlanned.isDone)
        XCTAssertFalse(RequestStatus.inProgress.isDone)
    }

    func testARequestWithOnlyAnIdAndTitleTakesQuietDefaults() throws {
        let r = try JSONDecoder().decode(FeatureRequest.self, from: Data(#"{"id":"r1","title":"Widgets","votes":-4,"author":"nobody"}"#.utf8))
        XCTAssertEqual(r.body, "")
        XCTAssertEqual(r.votes, 0)
        XCTAssertFalse(r.voted)
        XCTAssertEqual(r.author, RequestAuthor())
    }

    func testAPageSkipsARequestItCannotRead() throws {
        let json = #"{"requests":[{"id":"r1","title":"One"},{"title":"no id"},7,{"id":"r2","title":"Two"}],"counts":{"open":74,"done":338},"next":"abc"}"#
        let page = try JSONDecoder().decode(RequestsPage.self, from: Data(json.utf8))
        XCTAssertEqual(page.requests.map(\.id), ["r1", "r2"])
        XCTAssertEqual(page.counts, RequestCounts(open: 74, done: 338))
        XCTAssertEqual(page.next, "abc")
        let last = try JSONDecoder().decode(RequestsPage.self, from: Data(#"{"requests":[],"counts":{"open":0,"done":0},"next":null}"#.utf8))
        XCTAssertNil(last.next)
    }

    func testCommentAndAuthorDecoding() throws {
        let json = #"{"request":{"id":"r1","title":"One"},"comments":[{"id":"c1","parentId":null,"body":"Yes please","author":{"name":null,"team":false,"you":false},"pending":false,"createdAt":1},{"id":"c2","parentId":"c1","body":"On the list.","author":{"name":"Slow Read","team":true,"you":false},"pending":false,"createdAt":2},{"id":"c3","body":"Mine","author":{"name":null,"team":false,"you":true},"pending":true,"createdAt":3},{"body":"no id"}]}"#
        let detail = try JSONDecoder().decode(RequestDetail.self, from: Data(json.utf8))
        XCTAssertEqual(detail.comments.map(\.id), ["c1", "c2", "c3"])
        XCTAssertNil(detail.comments[0].parentId)
        XCTAssertEqual(detail.comments[1].parentId, "c1")
        XCTAssertTrue(detail.comments[2].pending)
        XCTAssertEqual(detail.comments[0].author.displayName(appName: "Slow Read"), L10n.text("anonymous"))
        XCTAssertEqual(detail.comments[1].author.displayName(appName: "Other"), "Slow Read")
        XCTAssertTrue(detail.comments[1].author.team)
        XCTAssertEqual(detail.comments[2].author.displayName(appName: "Slow Read"), L10n.text("you"))
        // The team with no name of its own takes the app's.
        XCTAssertEqual(RequestAuthor(team: true).displayName(appName: "Slow Read"), "Slow Read")
    }
}

// MARK: - pure rules

final class RequestsRulesTests: XCTestCase {
    func testOneTapFlipsTheVoteAndTheCount() {
        let r = FeatureRequest(id: "r1", title: "One", votes: 351)
        let voted = r.togglingVote()
        XCTAssertTrue(voted.voted)
        XCTAssertEqual(voted.votes, 352)
        XCTAssertEqual(voted.togglingVote(), r)
        XCTAssertEqual(FeatureRequest(id: "r2", title: "Two", votes: 0, voted: true).togglingVote().votes, 0, "never below zero")
    }

    func testAReplyToAReplyAttachesToItsParent() {
        let top = RequestComment(id: "c1", body: "Top")
        let reply = RequestComment(id: "c2", parentId: "c1", body: "Reply")
        XCTAssertEqual(top.parentForReply, "c1")
        XCTAssertEqual(reply.parentForReply, "c1", "one level only")
    }

    func testThreadsGroupRepliesUnderTheirParentOldestFirst() {
        let list = [
            RequestComment(id: "a", body: "A"),
            RequestComment(id: "b", body: "B"),
            RequestComment(id: "a1", parentId: "a", body: "A1"),
            RequestComment(id: "a2", parentId: "a1", body: "A2, from an older server that nested deeper"),
            RequestComment(id: "x", parentId: "hidden", body: "Its parent was hidden"),
            RequestComment(id: "b1", parentId: "b", body: "B1"),
        ]
        let threads = CommentThread.build(list)
        XCTAssertEqual(threads.map(\.id), ["a", "b", "x"])
        XCTAssertEqual(threads[0].replies.map(\.id), ["a1", "a2"])
        XCTAssertEqual(threads[1].replies.map(\.id), ["b1"])
        XCTAssertTrue(threads[2].replies.isEmpty)
    }

    func testTheListCacheRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hailbell-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try XCTUnwrap(RequestsCache.url(appId: "app_1/../x", in: folder))
        XCTAssertEqual(url.lastPathComponent, "hailbell-requests-app_1x.json", "the app id can't leave the folder")
        XCTAssertEqual(RequestsCache.load(from: url), RequestsCache(), "nothing saved yet")

        var cache = RequestsCache()
        cache.lists[RequestsCache.key(.open, .votes)] = [
            FeatureRequest(id: "r1", title: "Dark mode", body: "Please", status: .inProgress, votes: 351, comments: 3, voted: true,
                           author: RequestAuthor(name: "Emily"), createdAt: 1_765_400_000_000),
            FeatureRequest(id: "r2", title: "Widgets", mine: true, pending: true, author: RequestAuthor(you: true)),
        ]
        cache.lists[RequestsCache.key(.done, .new)] = [FeatureRequest(id: "r3", title: "Search", status: .completed, team: true, author: RequestAuthor(name: "Slow Read", team: true))]
        cache.counts = RequestCounts(open: 74, done: 338)
        cache.save(to: url)
        XCTAssertEqual(RequestsCache.load(from: url), cache)

        try Data("not json".utf8).write(to: url)
        XCTAssertEqual(RequestsCache.load(from: url), RequestsCache(), "a damaged file is an empty cache")
        RequestsCache.clear(url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testVoiceOverReadsTheVoteButton() {
        XCTAssertEqual(RequestsFormat.voteLabel(votes: 351, voted: true), [L10n.text("vote"), L10n.text("votesMany", ["n": "351"]), L10n.text("voted").lowercased()].joined(separator: ", "))
        XCTAssertEqual(RequestsFormat.voteLabel(votes: 1, voted: false), [L10n.text("vote"), L10n.text("votesOne")].joined(separator: ", "))
        XCTAssertEqual(L10n.text("vote", lang: "en") + ", " + L10n.text("votesMany", ["n": "351"], lang: "en") + ", " + L10n.text("voted", lang: "en").lowercased(), "Vote, 351 votes, voted")
        XCTAssertEqual(RequestsFormat.count(351), "351")
    }

    func testEveryLanguageHasEveryRequestsString() throws {
        let english = try XCTUnwrap(L10n.requestsTable["en"])
        XCTAssertEqual(L10n.requestsTable.count, 14)
        for (lang, table) in L10n.requestsTable {
            XCTAssertEqual(Set(table.keys), Set(english.keys), lang)
            for (key, text) in table {
                XCTAssertFalse(text.trimmingCharacters(in: .whitespaces).isEmpty, "\(lang).\(key)")
                // The same {placeholders} as English, so nothing is left unfilled.
                let holes: (String) -> Set<String> = { s in Set(s.components(separatedBy: "{").dropFirst().compactMap { $0.components(separatedBy: "}").first }) }
                XCTAssertEqual(holes(text), holes(english[key] ?? ""), "\(lang).\(key)")
            }
        }
        // And none of them shadows a string the chat already had.
        for key in english.keys {
            XCTAssertEqual(L10n.text(key, lang: "en"), english[key], key)
        }
    }

    func testIdsAreSentAsOnePathSegment() {
        XCTAssertEqual(Client.segment("req_1"), "req_1")
        XCTAssertEqual(Client.segment("a/b?c#d"), "a%2Fb%3Fc%23d")
    }
}

// MARK: - the store

/// A server that answers from memory and can be told to fail.
final class FakeRequestsAPI: RequestsAPI {
    var pages: [String: RequestsPage] = [:]
    var details: [String: RequestDetail] = [:]
    var failing = false
    var failure: Error = URLError(.notConnectedToInternet)
    var voteAnswer: ((String, Bool) -> (votes: Int, voted: Bool))?
    /// Holds a vote call until the test lets it go.
    var voteGate: CheckedContinuation<Void, Never>?
    var holdVotes = false
    /// Holds a list or a single-request call the same way. The answer is the one the server had when
    /// the call arrived, as a real answer on its way would be.
    var readGate: CheckedContinuation<Void, Never>?
    var holdReads = false
    private(set) var calls: [String] = []
    /// What each new request asked for: true is "Post anonymously".
    private(set) var anonymous: [Bool] = []
    private(set) var consents: [String?] = []

    func requests(tab: RequestsTab, sort: RequestsSort, query: String, cursor: String?) async throws -> RequestsPage {
        calls.append("list \(tab.rawValue) \(sort.rawValue) q=\(query) cursor=\(cursor ?? "-")")
        let fails = failing, page = pages["\(tab.rawValue)|\(sort.rawValue)|\(query)|\(cursor ?? "")"]
        if holdReads { await withCheckedContinuation { readGate = $0 } }
        if fails { throw failure }
        return page ?? RequestsPage(requests: [])
    }

    func request(id: String) async throws -> RequestDetail {
        calls.append("get \(id)")
        let fails = failing, detail = details[id]
        if holdReads { await withCheckedContinuation { readGate = $0 } }
        if fails { throw failure }
        guard let d = detail else { throw APIError(status: 404, message: "Not found") }
        return d
    }

    func createRequest(title: String, body: String, anonymous: Bool, moderationConsent: String?) async throws -> FeatureRequest {
        calls.append("create \(title)")
        consents.append(moderationConsent)
        self.anonymous.append(anonymous)
        if failing { throw failure }
        return FeatureRequest(id: "new", title: title, body: body, votes: 1, voted: true, mine: true, author: RequestAuthor(you: true))
    }

    func vote(id: String, voted: Bool) async throws -> (votes: Int, voted: Bool) {
        calls.append("vote \(id) \(voted)")
        if holdVotes { await withCheckedContinuation { voteGate = $0 } }
        if failing { throw failure }
        return voteAnswer?(id, voted) ?? (voted ? 11 : 10, voted)
    }

    func comment(requestId: String, body: String, parentId: String?, moderationConsent: String?) async throws -> RequestComment {
        consents.append(moderationConsent)
        calls.append("comment \(requestId) parent=\(parentId ?? "-")")
        if failing { throw failure }
        return RequestComment(id: "c-new", parentId: parentId, body: body, author: RequestAuthor(you: true))
    }

    func delete(_ target: RequestsTarget) async throws {
        calls.append("delete \(target)")
        if failing { throw failure }
    }

    func report(_ target: RequestsTarget) async throws {
        calls.append("report \(target)")
        if failing { throw failure }
    }

    func hideAuthor(_ target: RequestsTarget) async throws {
        calls.append("hide \(target)")
        if failing { throw failure }
    }
}

@MainActor
final class RequestsStoreTests: XCTestCase {
    private var api: FakeRequestsAPI!
    private var store: RequestsStore!
    private var folder: URL!
    private let key = RequestsListKey()

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("hailbell-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        api = FakeRequestsAPI()
        api.pages["open|votes||"] = RequestsPage(requests: [
            FeatureRequest(id: "r1", title: "Dark mode", votes: 10, comments: 2, author: RequestAuthor(name: "Emily")),
            FeatureRequest(id: "r2", title: "Widgets", votes: 4, author: RequestAuthor(name: "Jacob")),
        ], counts: RequestCounts(open: 2, done: 1), next: "p2")
        api.pages["open|votes||p2"] = RequestsPage(requests: [FeatureRequest(id: "r3", title: "Search", votes: 1)], counts: nil, next: nil)
        store = makeStore()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeStore() -> RequestsStore {
        let s = RequestsStore()
        s.attach(appId: "app_test", cacheFolder: folder)
        s.api = { [weak self] in self?.api }
        return s
    }

    /// Lets the store's own tasks (a vote in flight) run to their next pause.
    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 30_000_000)
    }

    func testTheListLoadsPagesAndCounts() async {
        await store.load(key)
        XCTAssertEqual(store.requests(key).map(\.id), ["r1", "r2"])
        XCTAssertEqual(store.counts, RequestCounts(open: 2, done: 1))
        XCTAssertTrue(store.state(key).loaded)
        await store.loadMore(key)
        XCTAssertEqual(store.requests(key).map(\.id), ["r1", "r2", "r3"])
        XCTAssertNil(store.state(key).next)
        await store.loadMore(key)
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("list") }.count, 2, "no page after the last")
    }

    func testTheSavedListShowsAtOnceAndOffline() async {
        await store.load(key)
        // The next launch, with no connection: the first page as it was, and a line saying so.
        api.failing = true
        let next = makeStore()
        XCTAssertEqual(next.counts, RequestCounts(open: 2, done: 1))
        await next.load(key)
        XCTAssertEqual(next.requests(key).map(\.title), ["Dark mode", "Widgets"], "only the first page is saved")
        XCTAssertNotNil(next.state(key).failed)
        XCTAssertFalse(next.state(key).loading)
        // A search is never saved.
        let search = RequestsListKey(query: "dark")
        await next.load(search)
        XCTAssertTrue(next.requests(search).isEmpty)
    }

    func testAVoteShowsAtOnceThenTakesTheServersCount() async {
        await store.load(key)
        api.voteAnswer = { _, voted in (voted ? 12 : 11, voted) }   // someone else voted meanwhile
        api.details["r1"] = RequestDetail(request: FeatureRequest(id: "r1", title: "Dark mode", votes: 12, comments: 2, voted: true), comments: [])
        api.holdVotes = true
        store.toggleVote("r1")
        XCTAssertEqual(store.byId["r1"]?.votes, 11, "the count changes before the server answers")
        XCTAssertEqual(store.byId["r1"]?.voted, true)
        await settle()
        api.voteGate?.resume()
        await settle()
        XCTAssertEqual(store.byId["r1"]?.votes, 12)
        XCTAssertEqual(store.requests(key).first?.votes, 12, "the list and the request's own screen read the same request")
        XCTAssertNil(store.notice)
    }

    func testAFailedVoteGoesBackAndSaysSo() async {
        await store.load(key)
        api.failing = true
        store.toggleVote("r1")
        XCTAssertEqual(store.byId["r1"]?.votes, 11)
        await settle()
        XCTAssertEqual(store.byId["r1"]?.votes, 10)
        XCTAssertEqual(store.byId["r1"]?.voted, false)
        XCTAssertEqual(store.notice?.text, L10n.text("voteFailed"))
    }

    func testTwoQuickTapsEndWhereTheUserLeftThemAndAFailureGoesBackToTheServersValue() async {
        await store.load(key)
        store.toggleVote("r1")
        store.toggleVote("r1")
        XCTAssertEqual(store.byId["r1"]?.votes, 10)
        await settle()
        XCTAssertEqual(store.byId["r1"]?.voted, false)
        XCTAssertEqual(store.byId["r1"]?.votes, 10)

        // Voted for real, then a tap to take it back fails: still voted.
        store.toggleVote("r1")
        await settle()
        XCTAssertEqual(store.byId["r1"]?.voted, true)
        api.failing = true
        store.toggleVote("r1")
        XCTAssertEqual(store.byId["r1"]?.voted, false)
        await settle()
        XCTAssertEqual(store.byId["r1"]?.voted, true)
        XCTAssertEqual(store.byId["r1"]?.votes, 11)
    }

    func testARefusalIsToldInTheUsersLanguageNeverInTheServersWords() async {
        await store.load(key)
        api.failing = true
        api.failure = APIError(status: 429, message: "You can post 5 requests a day. Try again tomorrow.")
        do {
            try await store.create(title: "One more", body: "")
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error.localizedDescription, L10n.text("limitRequests"))
        }
        XCTAssertEqual(store.requests(key).count, 2)
        api.failure = APIError(status: 429, message: "You're commenting too fast. Try again in a little while.")
        do {
            try await store.addComment(to: "r1", body: "Again", replyingTo: nil)
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error.localizedDescription, L10n.text("limitComments"))
        }
        api.failure = APIError(status: 403, message: "You can't post here.")
        do {
            try await store.create(title: "One more", body: "")
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error.localizedDescription, L10n.text("cantPost"))
        }
        api.failure = APIError(status: 400, message: "That is your own post.")
        await store.hideAuthor(of: .request("r2"), in: "r2")
        XCTAssertEqual(store.notice?.text, L10n.text("didntWork"))

        // By status and by what was being done. Whatever the server wrote stays out.
        let raw = "Keep the title under 100 characters."
        XCTAssertEqual(RequestsStore.sentence(APIError(status: 400, message: raw), doing: .create), L10n.text("didntWork"))
        XCTAssertEqual(RequestsStore.sentence(APIError(status: 403, message: "Requests is off for this app.")), L10n.text("cantPost"))
        XCTAssertEqual(RequestsStore.sentence(APIError(status: 429, message: raw), doing: .create), L10n.text("limitRequests"))
        XCTAssertEqual(RequestsStore.sentence(APIError(status: 429, message: raw), doing: .comment), L10n.text("limitComments"))
        XCTAssertEqual(RequestsStore.sentence(APIError(status: 429, message: raw), fallback: "voteFailed"), L10n.text("voteFailed"))
        for status in [400, 403, 404, 409, 413, 422, 429, 500] {
            for action in [RequestsStore.Action.create, .comment, .other] {
                XCTAssertNotEqual(RequestsStore.sentence(APIError(status: status, message: raw), doing: action), raw, "\(status)")
            }
        }
        // A server error or no connection: the offline line.
        XCTAssertEqual(RequestsStore.sentence(APIError(status: 500, message: "Request failed (500)")), L10n.text("requestsOffline"))
        XCTAssertEqual(RequestsStore.sentence(URLError(.timedOut)), L10n.text("requestsOffline"))
    }

    func testTheRefusalSentencesExistInAll14Languages() throws {
        XCTAssertEqual(L10n.requestsTable.count, 14)
        for key in ["limitRequests", "limitComments", "cantPost", "didntWork"] {
            let english = try XCTUnwrap(L10n.requestsTable["en"]?[key], key)
            for (lang, table) in L10n.requestsTable {
                let text = try XCTUnwrap(table[key], "\(lang).\(key)")
                XCTAssertFalse(text.trimmingCharacters(in: .whitespaces).isEmpty, "\(lang).\(key)")
                if lang != "en" { XCTAssertNotEqual(text, english, "\(lang).\(key) is still English") }
            }
        }
        XCTAssertEqual(L10n.text("limitRequests", lang: "en"), "You’ve posted the most requests allowed for today. Try again tomorrow.")
        XCTAssertEqual(L10n.text("limitComments", lang: "en"), "You’re commenting too fast. Try again in a little while.")
        XCTAssertEqual(L10n.text("cantPost", lang: "en"), "You can’t post here.")
        XCTAssertEqual(L10n.text("didntWork", lang: "en"), "That didn’t work. Check it and try again.")
    }

    func testANewRequestAppearsAtTheTop() async throws {
        await store.load(key)
        let made = try await store.create(title: "Export to PDF", body: "For sharing")
        XCTAssertEqual(store.requests(key).map(\.id), ["new", "r1", "r2"])
        XCTAssertEqual(made.votes, 1)
        XCTAssertTrue(made.voted)
        XCTAssertEqual(store.counts?.open, 3)
    }

    func testModerationBodiesOnlyIncludeExplicitConsent() {
        let request = Client.createBody(title: "PDF", body: "", anonymous: true, moderationConsent: "r1")
        XCTAssertEqual(request["moderationConsent"] as? String, "r1")
        XCTAssertEqual(request["anonymous"] as? Bool, true)
        XCTAssertNil(Client.createBody(title: "PDF", body: "", anonymous: false)["moderationConsent"])
        XCTAssertEqual(Client.commentBody(body: "Yes", parentId: nil, moderationConsent: nil) as? [String: String], ["body": "Yes"])
        XCTAssertEqual(Client.commentBody(body: "Yes", parentId: "c", moderationConsent: "r1") as? [String: String],
                       ["body": "Yes", "parentId": "c", "moderationConsent": "r1"])
    }

    func testModerationAsksAgainForEveryPostIncludingReplies() async throws {
        let offer = RequestsConfig.Moderation(provider: "Acme (ai.example)", revision: "r1")
        var choices: [RequestsStore.Review] = [.share, .manual, .share, .cancel]
        let ask: RequestsStore.Ask = { shown in
            XCTAssertEqual(shown, offer)
            return choices.removeFirst()
        }
        try await store.create(title: "Legacy", body: "", ask: ask)
        try await NewRequestView.post(title: "PDF", details: "Export", anonymous: true, name: {
            self.store.moderation = offer
            return "Emma"
        }, store: store, ask: ask)
        try await store.addComment(to: "r1", body: "Yes", replyingTo: nil, ask: ask)
        let parent = RequestComment(id: "c", body: "Which format?", author: RequestAuthor(name: "Emma"))
        try await store.addComment(to: "r1", body: "PDF", replyingTo: parent, ask: ask)
        XCTAssertEqual(api.calls.last, "comment r1 parent=c")
        do {
            try await store.create(title: "Cancel", body: "", ask: ask)
            XCTFail("Cancel must stop submission")
        } catch is CancellationError {}
        XCTAssertTrue(choices.isEmpty)
        XCTAssertEqual(api.consents, [nil, "r1", nil, "r1"])
    }

    func testProviderOrRevisionChangeWhileAskingStopsSubmission() async throws {
        for changed in [RequestsConfig.Moderation(provider: "Other", revision: "r1"),
                        .init(provider: "Acme", revision: "r2")] {
            store.moderation = .init(provider: "Acme", revision: "r1")
            do {
                try await store.addComment(to: "r1", body: "Yes", replyingTo: nil) { _ in
                    self.store.moderation = changed
                    return .share
                }
                XCTFail("A stale prompt must not authorize a post")
            } catch is CancellationError {}
        }
        XCTAssertTrue(api.calls.isEmpty)
    }

    func testCommentsAttachOneLevelDeepAndCount() async throws {
        api.details["r1"] = RequestDetail(request: FeatureRequest(id: "r1", title: "Dark mode", votes: 10, comments: 2), comments: [
            RequestComment(id: "c1", body: "Yes"), RequestComment(id: "c2", parentId: "c1", body: "Agreed", author: RequestAuthor(name: "Jacob")),
        ])
        await store.load(key)
        await store.loadDetail("r1")
        XCTAssertEqual(store.detail("r1").comments.count, 2)
        let reply = try XCTUnwrap(store.detail("r1").comments.last)
        try await store.addComment(to: "r1", body: "Me too", replyingTo: reply)
        XCTAssertEqual(api.calls.last, "comment r1 parent=c1", "a reply to a reply goes to the reply's parent")
        XCTAssertEqual(store.detail("r1").comments.count, 3)
        XCTAssertEqual(store.byId["r1"]?.comments, 3)
        XCTAssertEqual(store.requests(key).first?.comments, 3, "the list row counts it too")

    }

    func testDeletingMyCommentKeepsItsRepliesAsTopLevelComments() async {
        // What the Worker does (deleteCommentSql): the replies' parent becomes null, the comment goes,
        // and the count is the live comments that are left.
        api.details["r1"] = RequestDetail(request: FeatureRequest(id: "r1", title: "Dark mode", votes: 10, comments: 3), comments: [
            RequestComment(id: "c1", body: "Mine", author: RequestAuthor(you: true)),
            RequestComment(id: "c2", parentId: "c1", body: "Agreed", author: RequestAuthor(name: "Jacob")),
            RequestComment(id: "c3", body: "Another"),
            RequestComment(id: "c4", parentId: "c1", body: "Waiting for review", author: RequestAuthor(you: true), pending: true),
        ])
        await store.load(key)
        await store.loadDetail("r1")
        let done = await store.delete(.comment("c1"), in: "r1")
        XCTAssertTrue(done)
        XCTAssertEqual(store.detail("r1").comments.map(\.id), ["c2", "c3", "c4"])
        XCTAssertEqual(store.detail("r1").comments.map(\.parentId), [nil, nil, nil], "its replies are top-level now")
        XCTAssertEqual(CommentThread.build(store.detail("r1").comments).map(\.id), ["c2", "c3", "c4"])
        XCTAssertEqual(store.byId["r1"]?.comments, 2, "one comment fewer, not the whole thread")
        XCTAssertEqual(store.requests(key).first?.comments, 2)

        // Deleting a comment that still waits for review was never counted.
        _ = await store.delete(.comment("c4"), in: "r1")
        XCTAssertEqual(store.byId["r1"]?.comments, 2)

        // Hiding a person is different: the replies under their comment leave the screen with it.
        api.details["r2"] = RequestDetail(request: FeatureRequest(id: "r2", title: "Widgets", votes: 4, comments: 2), comments: [
            RequestComment(id: "d1", body: "Spam", author: RequestAuthor(name: "Jacob")), RequestComment(id: "d2", parentId: "d1", body: "Reply"),
        ])
        await store.loadDetail("r2")
        api.holdReads = true   // before the reload that follows a hide answers
        let hidden = await store.hideAuthor(of: .comment("d1"), in: "r2")
        XCTAssertTrue(hidden)
        XCTAssertTrue(store.detail("r2").comments.isEmpty)
        XCTAssertEqual(store.byId["r2"]?.comments, 0)
    }

    func testHidingAPersonRemovesTheirPostAtOnce() async {
        await store.load(key)
        // The server no longer returns Jacob's request.
        api.pages["open|votes||"] = RequestsPage(requests: [FeatureRequest(id: "r1", title: "Dark mode", votes: 10)], counts: RequestCounts(open: 1, done: 1))
        api.holdVotes = false
        let hidden = await store.hideAuthor(of: .request("r2"), in: "r2")
        XCTAssertTrue(hidden)
        XCTAssertEqual(store.requests(key).map(\.id), ["r1"], "gone before the list reloads")
        XCTAssertNil(store.byId["r2"])
        XCTAssertTrue(api.calls.contains("hide request(\"r2\")"))
        await settle()
        XCTAssertEqual(store.counts?.open, 1)
        XCTAssertEqual(RequestsCache.load(from: store.cacheURL).lists["open|votes"]?.map(\.id), ["r1"], "and not kept on disk")
    }

    func testAFailedHideOrDeleteLeavesThePost() async {
        await store.load(key)
        api.failing = true
        let hidden = await store.hideAuthor(of: .request("r2"), in: "r2")
        let deleted = await store.delete(.request("r1"), in: "r1")
        XCTAssertFalse(hidden)
        XCTAssertFalse(deleted)
        XCTAssertEqual(store.requests(key).count, 2)
        XCTAssertEqual(store.notice?.text, L10n.text("requestsOffline"))
    }

    func testAGoneRequestLeavesTheList() async {
        await store.load(key)
        await store.loadDetail("r2")   // the fake has no detail for it: 404
        XCTAssertTrue(store.detail("r2").gone)
        XCTAssertEqual(store.requests(key).map(\.id), ["r1"])
    }

    func testAMergedRequestShowsTheOneItWasMergedInto() async {
        await store.load(key)
        api.details["r2"] = RequestDetail(request: FeatureRequest(id: "r1", title: "Dark mode", votes: 14), comments: [RequestComment(id: "c1", body: "Merged")])
        await store.loadDetail("r2")
        XCTAssertEqual(store.resolved("r2"), "r1")
        XCTAssertEqual(store.detail("r2").comments.map(\.id), ["c1"])
        XCTAssertEqual(store.byId["r1"]?.votes, 14)
        XCTAssertEqual(store.requests(key).map(\.id), ["r1"], "the old one leaves the list")
    }

    func testSigningOutForgetsTheBoard() async {
        await store.load(key)
        store.reset()
        XCTAssertTrue(store.requests(key).isEmpty)
        XCTAssertNil(store.counts)
        XCTAssertEqual(RequestsCache.load(from: store.cacheURL), RequestsCache())
    }

    func testAListAskedForBeforeTheSessionLoadsOnceItStarts() async {
        var reconnects = 0
        store.reconnect = { reconnects += 1 }
        api.failing = true
        api.failure = APIError(status: 401, message: "Chat is still connecting")
        await store.load(key)
        XCTAssertEqual(reconnects, 1)
        XCTAssertFalse(store.state(key).loaded)
        api.failing = false
        store.sessionStarted()
        await settle()
        XCTAssertEqual(store.requests(key).map(\.id), ["r1", "r2"])
    }

    // MARK: the board belongs to one person

    private let mine = RequestsPage(requests: [
        FeatureRequest(id: "r1", title: "Dark mode", votes: 11, voted: true),
        FeatureRequest(id: "r9", title: "My private idea", mine: true, pending: true, author: RequestAuthor(you: true)),
    ], counts: RequestCounts(open: 1, done: 0))

    func testAnAnswerOnItsWayWhenThePersonSignsOutIsDropped() async {
        // The last person's board: their vote, and a request only they can see.
        api.pages["open|votes||"] = mine
        api.details["r9"] = RequestDetail(request: mine.requests[1], comments: [RequestComment(id: "c1", body: "Private", author: RequestAuthor(you: true), pending: true)])
        api.holdReads = true
        let list = Task { await store.load(key) }
        await settle()
        let gate = api.readGate
        let detail = Task { await store.loadDetail("r9") }
        await settle()
        let detailGate = api.readGate
        XCTAssertEqual(api.calls.count, 2)

        store.reset()
        // Asked for in the gap, while the token is still the last person's: nothing goes out.
        await store.load(key)
        await store.loadDetail("r9")
        await store.loadMore(key)
        let similar = await store.similar(to: "Dark mode")
        store.toggleVote("r1")
        XCTAssertTrue(similar.isEmpty)
        XCTAssertEqual(api.calls.count, 2, "no call between reset() and the new session")
        do {
            try await store.create(title: "From nobody", body: "")
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error.localizedDescription, L10n.text("requestsOffline"))
        }

        // The old answers land now.
        gate?.resume()
        detailGate?.resume()
        await list.value
        await detail.value
        XCTAssertTrue(store.requests(key).isEmpty)
        XCTAssertTrue(store.byId.isEmpty)
        XCTAssertFalse(store.state(key).loaded, "still to be loaded for the new person")
        XCTAssertTrue(store.detail("r9").comments.isEmpty)
        XCTAssertFalse(store.detail("r9").loaded)
        XCTAssertNil(store.counts)
        XCTAssertEqual(RequestsCache.load(from: store.cacheURL), RequestsCache(), "and nothing of theirs went back to disk")

        // The new session: the board as the next person sees it.
        api.holdReads = false
        api.pages["open|votes||"] = RequestsPage(requests: [FeatureRequest(id: "r1", title: "Dark mode", votes: 11)], counts: RequestCounts(open: 1, done: 0))
        api.details["r9"] = nil
        store.sessionStarted()
        await settle()
        XCTAssertEqual(store.requests(key).map(\.id), ["r1"])
        XCTAssertEqual(store.byId["r1"]?.voted, false)
        XCTAssertNil(store.byId["r9"])
        XCTAssertTrue(store.detail("r9").gone)
        XCTAssertEqual(RequestsCache.load(from: store.cacheURL).lists["open|votes"]?.map(\.id), ["r1"])
    }

    func testAVoteOrCommentOnItsWayAtSignOutChangesNothing() async throws {
        api.details["r1"] = RequestDetail(request: FeatureRequest(id: "r1", title: "Dark mode", votes: 10, comments: 2), comments: [])
        await store.load(key)
        await store.loadDetail("r1")
        api.holdVotes = true
        store.toggleVote("r1")
        await settle()
        store.reset()
        api.voteGate?.resume()
        await settle()
        XCTAssertTrue(store.byId.isEmpty)
        XCTAssertNil(store.notice)
        XCTAssertEqual(RequestsCache.load(from: store.cacheURL), RequestsCache())
    }

    func testIdentifyingAsADifferentUserEmptiesTheBoardLikeReset() async {
        // An install nobody signed in to keeps its board when its user signs in.
        await store.load(key)
        store.adopt(owner: "user_1")
        XCTAssertEqual(store.requests(key).count, 2)
        store.adopt(owner: "user_1")
        XCTAssertEqual(store.requests(key).count, 2, "the same user again, as every launch does")
        let saved = RequestsCache.load(from: store.cacheURL)
        XCTAssertEqual(saved.owner, RequestsCache.mark("user_1"))
        XCTAssertFalse(try! String(contentsOf: XCTUnwrap(store.cacheURL)).contains("user_1"), "the id itself is not on disk")

        // Another user, with no reset() in between.
        store.adopt(owner: "user_2")
        XCTAssertTrue(store.requests(key).isEmpty)
        XCTAssertTrue(RequestsCache.load(from: store.cacheURL).lists.isEmpty)
        let before = api.calls.count
        await store.load(key)
        XCTAssertEqual(api.calls.count, before, "held until user_2's session")
        store.sessionStarted()
        await settle()
        XCTAssertEqual(store.requests(key).count, 2)
        XCTAssertEqual(RequestsCache.load(from: store.cacheURL).owner, RequestsCache.mark("user_2"))

        // The next launch as someone else again: the saved copy never shows.
        let next = makeStore()
        next.adopt(owner: "user_3")
        await next.load(key)
        XCTAssertTrue(next.requests(key).isEmpty)
        // And signing out through identify (no user id) is a different person too.
        let later = makeStore()
        later.adopt(owner: "user_2")
        later.adopt(owner: nil)
        XCTAssertTrue(RequestsCache.load(from: later.cacheURL).lists.isEmpty)
    }

    func testResetWithTheBoardOnScreenLoadsItAgainForTheNewSession() async {
        api.details["r1"] = RequestDetail(request: FeatureRequest(id: "r1", title: "Dark mode", votes: 10, comments: 2), comments: [RequestComment(id: "c1", body: "Yes")])
        let done = RequestsListKey(tab: .done)
        let list = UUID(), detail = UUID(), closed = UUID()
        // An embedded board on its Open tab with a request open; the Done tab was looked at and left.
        store.watch(done, by: closed)
        await store.load(done)
        store.unwatch(closed)
        store.watch(key, by: list)
        await store.load(key)
        store.watch(detail: "r1", by: detail)
        await store.loadDetail("r1")
        let before = api.calls.count

        store.reset()
        XCTAssertFalse(store.state(key).loaded)
        XCTAssertNil(store.state(key).failed, "loading bars, not an error")
        XCTAssertEqual(api.calls.count, before)
        store.sessionStarted()
        await settle()
        XCTAssertTrue(store.state(key).loaded, "nothing on screen asks again, so the store does")
        XCTAssertEqual(store.requests(key).map(\.id), ["r1", "r2"])
        XCTAssertTrue(store.detail("r1").loaded)
        XCTAssertEqual(store.detail("r1").comments.map(\.id), ["c1"])
        XCTAssertEqual(Set(api.calls.dropFirst(before)), ["list open votes q= cursor=-", "get r1"], "only what is on screen")
    }

    func testAScreenWaitingForASessionThatFailsOffersARetry() async {
        var reconnects = 0
        store.reconnect = { reconnects += 1 }
        store.watch(key, by: UUID())
        await store.load(key)
        store.reset()
        store.sessionFailed()
        XCTAssertNotNil(store.state(key).failed)
        await store.load(key)   // Retry
        XCTAssertEqual(reconnects, 1)
        XCTAssertNil(store.state(key).failed)
        store.sessionStarted()
        await settle()
        XCTAssertEqual(store.requests(key).count, 2)
    }

    // MARK: a load the screen dropped

    func testALoadDroppedByATabSwitchIsNotAFailure() async {
        // Open → Done → Open: `.task(id:)` cancels the Done load on its way.
        let done = RequestsListKey(tab: .done)
        api.failing = true
        for dropped in [URLError(.cancelled) as Error, CancellationError()] {
            api.failure = dropped
            await store.load(done)
            XCTAssertNil(store.state(done).failed, "\(dropped)")
            XCTAssertFalse(store.state(done).loading)
            XCTAssertFalse(store.state(done).loaded, "so it loads when the tab is shown again")
            await store.loadDetail("r1")
            XCTAssertNil(store.detail("r1").failed, "\(dropped)")
            XCTAssertFalse(store.detail("r1").loading)
            XCTAssertFalse(store.detail("r1").gone)
        }
        XCTAssertNil(store.notice)

        // A real failure is one, and the next load starts clean instead of carrying it.
        api.failure = URLError(.notConnectedToInternet)
        await store.load(done)
        XCTAssertNotNil(store.state(done).failed)
        api.failing = false
        api.holdReads = true
        let again = Task { await store.load(done) }
        await settle()
        XCTAssertNil(store.state(done).failed, "cleared when the load starts")
        XCTAssertTrue(store.state(done).loading)
        api.readGate?.resume()
        await again.value
        XCTAssertTrue(store.state(done).loaded)
    }

    // MARK: quick taps on a vote

    func testTwoQuickTapsSendOneCallAtATimeAndEndOnWhatIsShown() async {
        await store.load(key)
        api.holdVotes = true
        store.toggleVote("r1")
        await settle()
        store.toggleVote("r1")   // changed their mind while the first call is out
        await settle()
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("vote") }, ["vote r1 true"], "the second waits for the first")
        XCTAssertEqual(store.byId["r1"]?.voted, false)
        XCTAssertEqual(store.byId["r1"]?.votes, 10)

        api.voteGate?.resume()   // the server: voted, 11
        await settle()
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("vote") }, ["vote r1 true", "vote r1 false"], "the server is not where the button is: send again")
        XCTAssertEqual(store.byId["r1"]?.voted, false, "the button never flickers back")
        api.voteGate?.resume()   // the server: not voted, 10
        await settle()
        XCTAssertEqual(store.byId["r1"]?.voted, false)
        XCTAssertEqual(store.byId["r1"]?.votes, 10)
        XCTAssertNil(store.notice)

        // Three taps: voted, not, voted. One call out, and no second one since the server already
        // has what is shown.
        store.toggleVote("r1")
        await settle()
        store.toggleVote("r1")
        store.toggleVote("r1")
        api.voteGate?.resume()
        await settle()
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("vote") }.count, 3)
        XCTAssertEqual(store.byId["r1"]?.voted, true)
        XCTAssertEqual(store.byId["r1"]?.votes, 11)

        // Nothing is left holding the row: the next list takes the server's counts again.
        api.holdVotes = false
        api.pages["open|votes||"] = RequestsPage(requests: [FeatureRequest(id: "r1", title: "Dark mode", votes: 25, voted: true)])
        await store.load(key)
        XCTAssertEqual(store.byId["r1"]?.votes, 25)
        XCTAssertEqual(RequestsCache.load(from: store.cacheURL).lists["open|votes"]?.first?.votes, 25)
    }

    func testAVoteOnARowThatWasMergedReplacesTheRow() async {
        await store.load(key)
        // r2 was merged into r1 since this list loaded. The server counts the vote on r1 and answers
        // with r1's count; asking for r2 answers with r1.
        api.voteAnswer = { _, voted in (voted ? 15 : 14, voted) }
        api.details["r2"] = RequestDetail(request: FeatureRequest(id: "r1", title: "Dark mode", votes: 15, comments: 2, voted: true), comments: [])
        api.holdReads = true
        store.toggleVote("r2")
        XCTAssertEqual(store.byId["r2"]?.votes, 5)
        await settle()
        XCTAssertEqual(store.byId["r2"]?.votes, 5, "r1's count never shows on r2's row")
        api.readGate?.resume()
        await settle()
        XCTAssertEqual(store.resolved("r2"), "r1")
        XCTAssertNil(store.byId["r2"])
        XCTAssertEqual(store.requests(key).map(\.id), ["r1"], "the old row is gone")
        XCTAssertEqual(store.byId["r1"]?.votes, 15)
        XCTAssertEqual(store.byId["r1"]?.voted, true)
        XCTAssertNil(store.notice)
    }
}
