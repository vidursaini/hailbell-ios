import SwiftUI
import UIKit
import XCTest
@testable import Hailbell

// The public profile (Profile.swift): what `Hailbell.setProfile` keeps and sends, what the server's
// answers may carry, and that the rules about posting anonymously still hold around it.

private let owlPhoto = "https://cdn.example.com/u/night-owl-42.jpg"

final class ProfileDecodingTests: XCTestCase {
    private func requests(_ json: String) throws -> RequestsConfig? {
        let session = #"{"token":"t","conversationId":"c","unread":0,"appName":"Slow Read","requests":\#(json)}"#
        return try JSONDecoder().decode(Session.self, from: Data(session.utf8)).requests
    }

    private func author(_ json: String) throws -> RequestAuthor {
        try JSONDecoder().decode(RequestAuthor.self, from: Data(json.utf8))
    }

    func testTheProfileIsTidiedAsItIsSet() {
        let owl = PublicProfile(name: "  Night Owl 42 \n", photoURL: URL(string: owlPhoto))
        XCTAssertEqual(owl.name, "Night Owl 42")
        XCTAssertEqual(owl.photoUrl, owlPhoto)
        XCTAssertFalse(owl.isEmpty)
        // A blank name is no name, and only https is a picture.
        XCTAssertTrue(PublicProfile(name: "   ", photoURL: nil).isEmpty)
        for refused in ["http://cdn.example.com/u/42.jpg", "ftp://cdn.example.com/42.jpg", "file:///tmp/42.jpg",
                        "data:image/png;base64,AAAA", "cdn.example.com/42.jpg", "https://"] {
            XCTAssertNil(PublicProfile(name: "Night Owl 42", photoURL: URL(string: refused)).photoUrl, refused)
        }
        XCTAssertEqual(PublicProfile(name: nil, photoURL: URL(string: "HTTPS://cdn.example.com/42.jpg")).photoUrl, "HTTPS://cdn.example.com/42.jpg")
        // The server's limit is 500 characters.
        let long = "https://cdn.example.com/" + String(repeating: "a", count: 500)
        XCTAssertNil(PublicProfile(name: nil, photoURL: URL(string: long)).photoUrl)
    }

    func testTheSessionBodyCarriesTheProfileOnlyWhenThereIsOne() async throws {
        let client = Client(appId: "app_test", baseURL: URL(string: "https://api.example.com")!)
        let who = Identity(userId: "emma", name: "Emma Johnson")

        let plain = try await client.sessionBody(identity: who)
        XCTAssertNil(plain["profile"], "no profile: the body a server before 1.10 always got")
        XCTAssertEqual(plain["name"] as? String, "Emma Johnson")
        XCTAssertEqual((plain["metadata"] as? [String: String])?["hailbellSdk"], Hailbell.sdkVersion, "the server reads the version to decide what to send")

        let with = try await client.sessionBody(identity: who, profile: PublicProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto)))
        XCTAssertEqual(try json(with["profile"]), #"{"name":"Night Owl 42","photoUrl":"https:\/\/cdn.example.com\/u\/night-owl-42.jpg"}"#)
        XCTAssertEqual(with["name"] as? String, "Emma Johnson", "the name from identify still goes as it did")

        // One field cleared goes as null beside the other, and a cleared profile as two nulls.
        let nameOnly = try await client.sessionBody(identity: Identity(), profile: PublicProfile(name: "Night Owl 42"))
        XCTAssertEqual(try json(nameOnly["profile"]), #"{"name":"Night Owl 42","photoUrl":null}"#)
        let cleared = try await client.sessionBody(identity: Identity(), profile: PublicProfile())
        XCTAssertEqual(try json(cleared["profile"]), #"{"name":null,"photoUrl":null}"#)
    }

    private func json(_ value: Any?) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: try XCTUnwrap(value), options: [.sortedKeys])
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }

    func testAnAuthorsPictureIsReadLeniently() throws {
        let owl = try author(#"{"name":"Night Owl 42","photoUrl":"\#(owlPhoto)","team":false,"you":false}"#)
        XCTAssertEqual(owl, RequestAuthor(name: "Night Owl 42", photoUrl: owlPhoto))
        XCTAssertEqual(owl.photo, owlPhoto)

        // What production sends today, and every odd value: no picture, and the rest as before.
        XCTAssertEqual(try author(#"{"name":"Emma","team":false,"you":true}"#), RequestAuthor(name: "Emma", you: true))
        for none in ["null", #""""#, #""  ""#, "7", "true", #"{"url":"\#(owlPhoto)"}"#, #"["\#(owlPhoto)"]"#,
                     #""http://cdn.example.com/u/42.jpg""#, #""//cdn.example.com/u/42.jpg""#, #""/files/42.jpg""#, #""javascript:alert(1)""#] {
            let a = try author(#"{"name":"Emma","photoUrl":\#(none),"team":false,"you":false}"#)
            XCTAssertEqual(a, RequestAuthor(name: "Emma"), none)
            XCTAssertNil(a.photo, none)
        }
        // An anonymous post has neither.
        XCTAssertEqual(try author(#"{"name":null,"photoUrl":null,"team":false,"you":false}"#), RequestAuthor())
        // The team keeps its badge and shows no picture.
        let team = try author(#"{"name":"Slow Read","photoUrl":"\#(owlPhoto)","team":true,"you":false}"#)
        XCTAssertTrue(team.team)
        XCTAssertNil(team.photo)
    }

    func testARequestAndACommentCarryThePictureAndABadOneLosesNothing() throws {
        let page = try JSONDecoder().decode(RequestsPage.self, from: Data(#"""
        {"requests":[
          {"id":"r1","title":"Offline mode","votes":3,"author":{"name":"Night Owl 42","photoUrl":"\#(owlPhoto)","team":false,"you":false}},
          {"id":"r2","title":"Widgets","votes":1,"author":{"name":"Emma","photoUrl":42,"team":false,"you":false}},
          {"id":"r3","title":"Dark icons","author":{"name":"Liam","team":false,"you":false}}
        ]}
        """#.utf8))
        XCTAssertEqual(page.requests.map(\.id), ["r1", "r2", "r3"])
        XCTAssertEqual(page.requests.map(\.author.photoUrl), [owlPhoto, nil, nil])
        XCTAssertEqual(page.requests.map(\.author.name), ["Night Owl 42", "Emma", "Liam"])

        let detail = try JSONDecoder().decode(RequestDetail.self, from: Data(#"""
        {"request":{"id":"r1","title":"Offline mode","author":{"name":"Night Owl 42","photoUrl":"\#(owlPhoto)"}},
         "comments":[
          {"id":"c1","body":"Yes please","author":{"name":"Night Owl 42","photoUrl":"\#(owlPhoto)","team":false,"you":true}},
          {"id":"c2","parentId":"c1","body":"Same","author":{"name":"Emma","photoUrl":"http://cdn.example.com/emma.jpg"}}
         ]}
        """#.utf8))
        XCTAssertEqual(detail.comments.map(\.author.photoUrl), [owlPhoto, nil])
        XCTAssertEqual(detail.comments.map(\.body), ["Yes please", "Same"])

        // The board kept on the phone keeps the picture, and reads a board saved before pictures.
        let cache = RequestsCache(lists: ["open|votes": page.requests])
        let again = try JSONDecoder().decode(RequestsCache.self, from: try JSONEncoder().encode(cache))
        XCTAssertEqual(again, cache)
        let old = #"{"lists":{"open|votes":[{"id":"r1","title":"Offline mode","body":"","status":"planned","votes":3,"comments":0,"voted":false,"mine":false,"pending":false,"team":false,"author":{"name":"Emma","team":false,"you":false},"createdAt":0}]}}"#
        XCTAssertEqual(try JSONDecoder().decode(RequestsCache.self, from: Data(old.utf8)).lists["open|votes"]?.first?.author, RequestAuthor(name: "Emma"))
    }

    func testTheNamesSettingTakesProfileAndAnyValueAddedLater() throws {
        let profile = try requests(#"{"mode":"requests_first","names":"profile","postAs":"Night Owl 42","postAsPhoto":"\#(owlPhoto)"}"#)
        XCTAssertEqual(profile, RequestsConfig(mode: .requestsFirst, names: "profile", postAs: "Night Owl 42", postAsPhoto: owlPhoto))
        // A name with no picture: the first name of someone who set no profile.
        XCTAssertEqual(try requests(#"{"mode":"requests_first","names":"profile","postAs":"Emma","postAsPhoto":null}"#),
                       RequestsConfig(mode: .requestsFirst, names: "profile", postAs: "Emma"))
        // A value this SDK has never heard of, or the wrong kind: the board still opens.
        let later = try requests(#"{"mode":"chat_first","names":"initials","postAs":"E. J."}"#)
        XCTAssertEqual(later, RequestsConfig(mode: .chatFirst, names: "initials", postAs: "E. J."))
        XCTAssertEqual(try requests(#"{"mode":"chat_first","names":7}"#), RequestsConfig(mode: .chatFirst))
        // What production sends today is read exactly as before.
        XCTAssertEqual(try requests(#"{"mode":"requests_first","names":"first","postAs":"Emma"}"#),
                       RequestsConfig(mode: .requestsFirst, names: "first", postAs: "Emma"))
    }

    func testThePictureOnTheFormIsReadLeniently() throws {
        for none in ["null", "7", "true", #""""#, #"{"url":"x"}"#, #""http://cdn.example.com/u/42.jpg""#] {
            let config = try requests(#"{"mode":"requests_first","names":"profile","postAs":"Night Owl 42","postAsPhoto":\#(none)}"#)
            XCTAssertEqual(config?.postAs, "Night Owl 42", none)
            XCTAssertNil(config?.postAsPhoto, none)
        }
        // A picture with no name to put it beside is dropped: there is no "Shown as" line.
        XCTAssertNil(try requests(#"{"mode":"requests_first","names":"profile","postAsPhoto":"\#(owlPhoto)"}"#)?.postAsPhoto)
        XCTAssertNil(RequestsConfig(mode: .requests, postAs: "Night Owl 42", postAsPhoto: owlPhoto).withoutName.postAsPhoto)
    }

    func testTheNameAndPictureAreNotKeptWithTheBoardsSettings() throws {
        let suite = "hailbell-profile-config-tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        RequestsConfig.save(RequestsConfig(mode: .requestsFirst, names: "profile", postAs: "Night Owl 42", postAsPhoto: owlPhoto), appId: "app_x", in: defaults)
        let raw = try XCTUnwrap(String(data: try XCTUnwrap(defaults.data(forKey: RequestsConfig.key("app_x"))), encoding: .utf8))
        XCTAssertFalse(raw.contains("Night Owl"))
        XCTAssertFalse(raw.contains("cdn.example.com"))
        XCTAssertEqual(RequestsConfig.saved(appId: "app_x", in: defaults), RequestsConfig(mode: .requestsFirst, names: "profile"))
    }
}

@MainActor
final class ProfileTests: XCTestCase {
    private var api: FakeRequestsAPI!
    private var store: RequestsStore!
    private var folder: URL!
    private var defaults: UserDefaults!
    private let suite = "hailbell-profile-tests"
    private let hailbell = Hailbell.shared

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("hailbell-profile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        hailbell.profileDefaults = defaults
        api = FakeRequestsAPI()
        store = RequestsStore()
        store.defaults = defaults
        store.attach(appId: "app_test", cacheFolder: folder)
        store.api = { [weak self] in self?.api }
        Haptics.played = { _ in }
        forgetEveryone()
    }

    override func tearDown() async throws {
        forgetEveryone()
        Haptics.played = nil
        hailbell.profileDefaults = .standard
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
    }

    private func forgetEveryone() {
        Hailbell.reset()
        hailbell.sessionDown = false
        hailbell.applyRequests(nil, appId: "app_profile", defaults: defaults)
        PublicProfile.save(nil, in: defaults)
    }

    /// The session's answer for whoever is here now.
    private func answer(_ name: String?, photo: String? = nil) {
        hailbell.applyRequests(RequestsConfig(mode: .requestsFirst, names: "profile", postAs: name, postAsPhoto: photo), appId: "app_profile", defaults: defaults)
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 30_000_000)
    }

    func testTheProfileIsRememberedOnThePhone() throws {
        XCTAssertNil(hailbell.profileToSend, "nothing set: the session says nothing about a profile")
        Hailbell.setProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto))
        XCTAssertEqual(hailbell.profileToSend, PublicProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto)))
        // As after the app restarts: read from the phone, not from memory.
        XCTAssertEqual(PublicProfile.saved(in: try XCTUnwrap(UserDefaults(suiteName: suite))),
                       PublicProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto)))
        // Set before anyone was named: it is theirs once they sign in.
        Hailbell.identify(userId: "emma", name: "Emma Johnson")
        XCTAssertEqual(hailbell.profileToSend?.name, "Night Owl 42")
        // Every session carries it, so it also reaches the account that signs in later.
        hailbell.profileSent(hailbell.profileToSend)
        XCTAssertEqual(hailbell.profileToSend?.name, "Night Owl 42")
    }

    // MARK: another person without reset()

    /// The bug: `identify(userId: "ben")` after Emma left Emma's profile in place, and Ben's next
    /// session sent it, so Ben could post as "Night Owl 42" with Emma's picture.
    func testIdentifyingAnotherPersonClearsTheLastPersonsProfile() {
        let owl = PublicProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto))
        Hailbell.identify(userId: "emma", name: "Emma Johnson")
        Hailbell.setProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto))

        // The same person again, as apps do each time they come to the front: kept, whatever
        // else about them changed.
        Hailbell.identify(userId: "emma", name: "Emma Johnson")
        Hailbell.identify(userId: "emma", name: "Emma J.", email: "emma@example.com", identityToken: "jwt")
        XCTAssertEqual(hailbell.profileToSend, owl)

        // Another user id: forgotten exactly as reset() does, and Ben's session says nothing
        // about a profile, so the one Ben set on another phone stays.
        Hailbell.identify(userId: "ben", name: "Ben Lee")
        XCTAssertNil(hailbell.profileToSend)

        // What the app sets for the new person afterwards is theirs and stays.
        Hailbell.setProfile(name: "Early Bird 7", photoURL: nil)
        Hailbell.identify(userId: "ben", name: "Ben Lee")
        XCTAssertEqual(hailbell.profileToSend, PublicProfile(name: "Early Bird 7"))

        // Signed out through identify (no user id) instead of reset(): also another person.
        Hailbell.identify(name: "Guest")
        XCTAssertNil(hailbell.profileToSend)
    }

    func testAFirebaseSignInReplacingAUserIdOneAndTheOtherWayRoundClearsIt() {
        Hailbell.identify(userId: "emma", name: "Emma Johnson")
        Hailbell.setProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto))
        Hailbell.identify(name: "Ben Lee", firebaseIdToken: { "firebase-token" })
        XCTAssertNil(hailbell.profileToSend, "a Firebase user replaced Emma")

        Hailbell.setProfile(name: "Early Bird 7", photoURL: nil)
        // The same call again (apps repeat it): the SDK cannot tell one Firebase user from
        // another here, so the profile stays.
        Hailbell.identify(name: "Ben Lee", firebaseIdToken: { "firebase-token" })
        XCTAssertEqual(hailbell.profileToSend, PublicProfile(name: "Early Bird 7"))

        Hailbell.identify(userId: "emma", name: "Emma Johnson")
        XCTAssertNil(hailbell.profileToSend, "a user id replaced the Firebase user")
    }

    func testAnIdentifyThatClearsNothingSaysNothing() {
        // No profile was ever set: a change of person leaves the session body as it always was.
        Hailbell.identify(userId: "emma", name: "Emma Johnson")
        Hailbell.identify(userId: "ben", name: "Ben Lee")
        XCTAssertNil(hailbell.profileToSend)
    }

    func testItCanBeSetBeforeIdentifyAndWithNobodySignedIn() {
        Hailbell.setProfile(name: "Night Owl 42", photoURL: nil)
        XCTAssertEqual(hailbell.profileToSend, PublicProfile(name: "Night Owl 42"))
        Hailbell.identify(userId: "emma", name: "Emma Johnson")
        XCTAssertEqual(hailbell.profileToSend, PublicProfile(name: "Night Owl 42"))
    }

    func testNilClearsAFieldAndTheServerHearsAClearedProfileOnce() {
        Hailbell.setProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto))
        Hailbell.setProfile(name: "Night Owl 42", photoURL: nil)
        XCTAssertEqual(hailbell.profileToSend, PublicProfile(name: "Night Owl 42"), "the picture is cleared, the name stays")
        Hailbell.setProfile(name: nil, photoURL: URL(string: owlPhoto))
        XCTAssertEqual(hailbell.profileToSend, PublicProfile(photoURL: URL(string: owlPhoto)))

        Hailbell.setProfile(name: nil, photoURL: nil)
        XCTAssertEqual(hailbell.profileToSend, PublicProfile(), "an empty profile waits to be sent: that is how the server hears it")
        // A session that failed, or one for an older profile, leaves it waiting.
        hailbell.profileSent(nil)
        hailbell.profileSent(PublicProfile(name: "Night Owl 42"))
        XCTAssertEqual(hailbell.profileToSend, PublicProfile())
        // The session that carried it is the last to mention a profile.
        hailbell.profileSent(PublicProfile())
        XCTAssertNil(hailbell.profileToSend)
        // Clearing what was never set says nothing at all.
        Hailbell.setProfile(name: "  ", photoURL: URL(string: "http://cdn.example.com/42.jpg"))
        XCTAssertNil(hailbell.profileToSend)
    }

    func testAProfileSetWhileAClearWasOnItsWayIsNotLost() {
        Hailbell.setProfile(name: "Night Owl 42", photoURL: nil)
        Hailbell.setProfile(name: nil, photoURL: nil)
        let onItsWay = hailbell.profileToSend
        Hailbell.setProfile(name: "Early Bird 7", photoURL: nil)
        hailbell.profileSent(onItsWay)
        XCTAssertEqual(hailbell.profileToSend, PublicProfile(name: "Early Bird 7"))
    }

    func testResetAndDeleteDataForgetItAndSayNothing() {
        Hailbell.setProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto))
        Hailbell.reset()
        XCTAssertNil(hailbell.profileToSend, "forgotten here, and the next session says nothing about it")
        Hailbell.reset()
        XCTAssertNil(hailbell.profileToSend)

        Hailbell.setProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto))
        hailbell.dataDeleted()   // what deleteData() does once the server has answered
        XCTAssertNil(hailbell.profileToSend)

        // A clear the server has not heard yet was the last person's too.
        Hailbell.setProfile(name: "Night Owl 42", photoURL: nil)
        Hailbell.setProfile(name: nil, photoURL: nil)
        XCTAssertEqual(hailbell.profileToSend, PublicProfile())
        Hailbell.reset()
        XCTAssertNil(hailbell.profileToSend)
    }

    /// Many apps set the profile at every launch. The same values start no session and leave the
    /// form's switch alone; a change makes the name "not known" until the session answers.
    func testTheSameValuesAgainDoNothingAndAChangeWaitsForTheSession() {
        Hailbell.setProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto))
        XCTAssertFalse(hailbell.postNameKnown)
        answer("Night Owl 42", photo: owlPhoto)
        XCTAssertTrue(hailbell.postNameKnown)
        let before = defaults.data(forKey: PublicProfile.key)

        Hailbell.setProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto))
        Hailbell.setProfile(name: " Night Owl 42 ", photoURL: URL(string: owlPhoto))
        XCTAssertTrue(hailbell.postNameKnown, "nothing changed: no new session to wait for")
        XCTAssertEqual(hailbell.requestsConfig?.postAs, "Night Owl 42")
        XCTAssertEqual(hailbell.requestsConfig?.postAsPhoto, owlPhoto)
        XCTAssertEqual(defaults.data(forKey: PublicProfile.key), before)

        Hailbell.setProfile(name: "Early Bird 7", photoURL: URL(string: owlPhoto))
        XCTAssertFalse(hailbell.postNameKnown)
        XCTAssertNil(hailbell.requestsConfig?.postAs, "the form never offers the name that was just replaced")
        XCTAssertNil(hailbell.requestsConfig?.postAsPhoto)
        answer("Early Bird 7", photo: owlPhoto)
        XCTAssertEqual(hailbell.requestsConfig?.postAs, "Early Bird 7")

        // Only the picture changed: still a new answer to wait for.
        Hailbell.setProfile(name: "Early Bird 7", photoURL: nil)
        XCTAssertFalse(hailbell.postNameKnown)
        XCTAssertNil(hailbell.requestsConfig?.postAsPhoto)
    }

    // MARK: the 1.9.0 rules about posting anonymously

    /// The profile changed and the session has not answered: Post waits, then sends what the
    /// switch says, as it does after a change of person.
    func testAPostAfterAProfileChangeWaitsForTheNameAndKeepsTheChoice() async throws {
        let hailbell = self.hailbell
        let store = try XCTUnwrap(self.store)
        answer("Emma")
        Hailbell.setProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto))
        let post = Task { try await NewRequestView.post(title: "Offline mode", details: "", anonymous: true,
                                                        name: { try await hailbell.postName() }, store: store) }
        await settle()
        XCTAssertEqual(api.calls, [], "nothing is sent while the name is not known")
        answer("Night Owl 42", photo: owlPhoto)
        try await post.value
        XCTAssertEqual(api.anonymous, [true], "the switch was on: the public name is hidden too")

        // Switch off: the request goes without the flag and shows the public name.
        try await NewRequestView.post(title: "Widgets", details: "", anonymous: false,
                                      name: { try await hailbell.postName() }, store: store)
        XCTAssertEqual(api.anonymous, [true, false])
    }

    func testWithNoNameToShowTheSwitchIsNotSentWhateverThePictureSays() async throws {
        let hailbell = self.hailbell
        // An anonymous board, or nobody named: known to have no name, so no flag and no waiting.
        answer(nil, photo: owlPhoto)
        XCTAssertNil(hailbell.requestsConfig?.postAs)
        try await NewRequestView.post(title: "More fonts", details: "", anonymous: true,
                                      name: { try await hailbell.postName() }, store: try XCTUnwrap(store))
        XCTAssertEqual(api.anonymous, [false])
    }

    func testAPostWhoseSessionCannotStartAfterAProfileChangeSendsNothing() async throws {
        let hailbell = self.hailbell
        let store = try XCTUnwrap(self.store)
        answer("Emma")
        Hailbell.setProfile(name: "Night Owl 42", photoURL: nil)
        let post = Task { try await NewRequestView.post(title: "Landscape", details: "", anonymous: true,
                                                        name: { try await hailbell.postName() }, store: store) }
        await settle()
        hailbell.sessionDown = true
        do {
            try await post.value
            XCTFail("there was no session to learn the name from")
        } catch {
            XCTAssertEqual(error.localizedDescription, L10n.text("requestsOffline"))
        }
        XCTAssertEqual(api.calls, [])
    }

    func testIdentifyingThePersonAlreadyHereKeepsTheirPublicNameAndPicture() {
        Hailbell.identify(userId: "emma", name: "Emma Johnson")
        answer("Night Owl 42", photo: owlPhoto)
        Hailbell.identify(userId: "emma", name: "Emma Johnson")
        XCTAssertTrue(hailbell.postNameKnown)
        XCTAssertEqual(hailbell.requestsConfig?.postAsPhoto, owlPhoto)
        // Another person is never offered them.
        Hailbell.identify(userId: "ben", name: "Ben Lee")
        XCTAssertNil(hailbell.requestsConfig?.postAs)
        XCTAssertNil(hailbell.requestsConfig?.postAsPhoto)
    }
}

// MARK: - what the session really sends

/// The server, for `Hailbell.refreshSession`. It stands in at the HTTP request, so the SDK's own
/// `sessionBody` (which asks the app's Firebase token closure) and `startSession` run as they do
/// in an app. It notes the body of each session and answers when the test lets it, with a
/// session or with an error.
private final class FakeSessionClient: Client {
    enum Answer { case session, failure(Error) }
    /// What each session sent, in the order they were sent.
    private(set) var bodies: [[String: Any]] = []
    /// The profile each carried: nil when the body had no `profile` field.
    var profiles: [PublicProfile?] { bodies.map(Self.profile) }
    /// The profile the server has stored for each account: that of the session that reached it
    /// last. Sessions travel separately, so that is the one the test answers last, not the one
    /// sent last.
    private var accounts: [String: PublicProfile] = [:]
    /// The chat the server answers with for an account, when it is not the usual `c_<account>`:
    /// the server does move a person to another chat (a signed-out chat merged into the account,
    /// a contact deleted in the dashboard and made again).
    var chats: [String: String] = [:]
    private var gates: [(body: [String: Any], gate: CheckedContinuation<Answer, Never>)] = []
    /// Sessions asked for and not answered yet.
    var waiting: Int { gates.count }

    init() { super.init(appId: "app_profile_session", baseURL: URL(string: "https://api.hailbell.invalid")!) }

    /// The account a session is for: the user id, the Firebase or identity token, or this install.
    static func account(_ body: [String: Any]) -> String {
        (body["userId"] as? String) ?? (body["firebaseIdToken"] as? String) ?? (body["identityToken"] as? String) ?? "install"
    }

    static func profile(_ body: [String: Any]) -> PublicProfile? {
        guard let sent = body["profile"] as? [String: Any] else { return nil }
        return PublicProfile(name: sent["name"] as? String, photoURL: (sent["photoUrl"] as? String).flatMap(URL.init(string:)))
    }

    /// What the server has for `account`. Nil when it has no profile.
    func stored(_ account: String = "install") -> PublicProfile? { accounts[account] }

    /// As if set from another phone.
    func store(_ profile: PublicProfile, for account: String) { accounts[account] = profile }

    /// Answers the oldest session still waiting.
    func answer(_ answer: Answer) { self.answer(answer, at: 0) }

    /// The session at `index` among those waiting reaches the server and is answered. One that
    /// says nothing about a profile leaves the stored one alone, and a failure never arrived.
    func answer(_ answer: Answer, at index: Int) {
        let held = gates.remove(at: index)
        if case .session = answer, let profile = Self.profile(held.body) {
            accounts[Self.account(held.body)] = profile.isEmpty ? nil : profile
        }
        held.gate.resume(returning: answer)
    }

    /// A session waits for the test; deleting the person's data works; this server has nothing else.
    override func request<T: Decodable>(_ method: String, _ path: String, body: [String: Any]? = nil, authorized: Bool = true) async throws -> T {
        if method == "DELETE", path == "/v1/me" { return try JSONDecoder().decode(T.self, from: Data("{}".utf8)) }
        guard method == "POST", path == "/v1/session", let body else { throw APIError(status: 404, message: "Not found") }
        bodies.append(body)
        switch await withCheckedContinuation({ gates.append((body, $0)) }) {
        case .session:
            let account = Self.account(body)
            return try JSONDecoder().decode(T.self, from: Data(#"{"token":"t","conversationId":"\#(chats[account] ?? "c_\(account)")","unread":0,"appName":"Slow Read"}"#.utf8))
        case .failure(let error):
            throw error
        }
    }
}

@MainActor
final class ProfileSessionTests: XCTestCase {
    private var server: FakeSessionClient!
    private var defaults: UserDefaults!
    private let suite = "hailbell-profile-session-tests"
    private let hailbell = Hailbell.shared

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        hailbell.profileDefaults = defaults
        Haptics.played = { _ in }
        Hailbell.reset()
        // reset() asks for a session of its own: let it find no client before the fake is in place.
        await settle()
        PublicProfile.save(nil, in: defaults)
        server = FakeSessionClient()
        hailbell.client = server
    }

    override func tearDown() async throws {
        // Let go of any session still held, so no task is left waiting on this test.
        while server.waiting > 0 { server.answer(.failure(APIError(status: 400, message: "over"))) }
        await settle()
        hailbell.client = nil
        Hailbell.reset()
        hailbell.sessionDown = false
        hailbell.applyRequests(nil, appId: "app_profile_session")
        hailbell.profileDefaults = .standard
        Haptics.played = nil
        defaults.removePersistentDomain(forName: suite)
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 30_000_000)
    }

    /// Waits until the SDK has asked for `count` sessions in all.
    private func asked(_ count: Int, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<100 where server.profiles.count < count { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(server.profiles.count, count, "sessions asked for", file: file, line: line)
    }

    func testAClearedProfileIsSentUntilASessionCarriesItAndThenNoMore() async {
        Hailbell.setProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto))
        await asked(1)
        XCTAssertEqual(server.profiles.last, PublicProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto)))
        server.answer(.session)
        await settle()
        XCTAssertNotNil(hailbell.profileToSend, "a profile is sent with every session, not once")

        Hailbell.setProfile(name: nil, photoURL: nil)
        await asked(2)
        XCTAssertEqual(server.profiles.last, PublicProfile(), "the cleared profile goes as two nulls")

        // That session fails (a refusal, so nothing is retried behind the test's back): the
        // server has not heard, and the next session says it again.
        server.answer(.failure(APIError(status: 400, message: "Bad request")))
        await settle()
        XCTAssertEqual(hailbell.profileToSend, PublicProfile(), "still waiting to be said")
        await hailbell.refreshSessionForTest(server) { $0.answer(.session) }
        XCTAssertEqual(server.profiles.count, 3)
        XCTAssertEqual(server.profiles.last, PublicProfile())

        // It was carried: from here sessions leave the field out, so a profile set on another
        // device is not overwritten.
        XCTAssertNil(hailbell.profileToSend)
        await hailbell.refreshSessionForTest(server) { $0.answer(.session) }
        XCTAssertEqual(server.profiles.count, 4)
        XCTAssertEqual(server.profiles.last, PublicProfile?.none, "nothing about a profile")
    }

    /// Two sessions overlap, as at launch. The older one carried the cleared profile but was
    /// superseded, so its answer is thrown away, and with it the proof that the server heard.
    func testASupersededSessionDoesNotCountAsHavingSaidIt() async {
        Hailbell.setProfile(name: "Night Owl 42", photoURL: nil)
        await asked(1)
        server.answer(.session)
        await settle()

        Hailbell.setProfile(name: nil, photoURL: nil)   // session 2 carries the clear
        await asked(2)
        Hailbell.setMetadata(["plan": "pro"])            // session 3 supersedes it
        await asked(3)
        XCTAssertEqual(server.profiles.suffix(2), [PublicProfile(), PublicProfile()])

        server.answer(.session)                          // the older one answers first
        await settle()
        XCTAssertEqual(hailbell.profileToSend, PublicProfile(), "an answer nobody listens to proves nothing")
        server.answer(.session)                          // the newest one
        await settle()
        XCTAssertNil(hailbell.profileToSend, "the session in force carried it")
    }

    /// A profile set while the session carrying the clear was on its way wins, and is sent.
    func testAProfileSetWhileTheClearWasOnItsWayIsSentNext() async {
        Hailbell.setProfile(name: "Night Owl 42", photoURL: nil)
        await asked(1)
        server.answer(.session)
        await settle()
        Hailbell.setProfile(name: nil, photoURL: nil)
        await asked(2)
        Hailbell.setProfile(name: "Early Bird 7", photoURL: nil)
        await settle()
        server.answer(.session)                          // the clear arrives first
        await asked(3)
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.profiles.last, PublicProfile(name: "Early Bird 7"))
        XCTAssertEqual(server.stored(), PublicProfile(name: "Early Bird 7"))
        XCTAssertEqual(hailbell.profileToSend, PublicProfile(name: "Early Bird 7"))
    }

    /// `configure` at launch starts a session with the profile remembered from last time, and the
    /// app sets a new one a moment later, once it has loaded its user. The two requests travel
    /// separately: if the older one reached the server last, the server would keep the old name
    /// while the form says "Shown as" the new one.
    func testASessionWithANewProfileWaitsForTheOlderOneStillOnItsWay() async {
        PublicProfile.save(PublicProfile(name: "Night Owl 42"), in: defaults)
        let launch = Task { await hailbell.refreshSession() }   // session A, with last launch's profile
        await asked(1)
        Hailbell.setProfile(name: "Early Bird 7", photoURL: nil) // session B
        await settle()
        XCTAssertEqual(server.profiles.count, 1, "the new profile is not sent while the old one is on its way")
        server.answer(.session)
        await asked(2)
        server.answer(.session)
        await launch.value
        await settle()
        XCTAssertEqual(server.profiles, [PublicProfile(name: "Night Owl 42"), PublicProfile(name: "Early Bird 7")])
        XCTAssertEqual(server.stored(), PublicProfile(name: "Early Bird 7"), "the server ends with the newest profile")
        XCTAssertEqual(hailbell.profileToSend, PublicProfile(name: "Early Bird 7"))
        XCTAssertTrue(hailbell.sessionLive)
    }

    /// Another person signs in while the last person's profile is still on its way. Their
    /// session carries no profile, so it changes none and has nothing to wait for; the one on
    /// its way was made as Emma and reaches Emma's account only.
    func testASessionForANewPersonDoesNotWaitForTheLastPersonsProfile() async {
        Hailbell.identify(userId: "emma", name: "Emma Johnson")
        await asked(1)
        server.answer(.session)
        await settle()
        Hailbell.setProfile(name: "Night Owl 42", photoURL: nil)
        await asked(2)
        Hailbell.identify(userId: "ben", name: "Ben Lee")
        await asked(3)
        XCTAssertEqual(server.waiting, 2, "both on their way at once")
        XCTAssertNil(server.bodies[2]["profile"])
        server.answer(.session, at: 1)                   // Ben's arrives first
        await settle()
        server.answer(.session)                          // then Emma's
        await settle()
        XCTAssertEqual(server.stored("emma"), PublicProfile(name: "Night Owl 42"))
        XCTAssertNil(server.stored("ben"))
        XCTAssertTrue(hailbell.sessionLive)
    }

    /// The wait ends however the older session ends: here it fails, and the new one still goes.
    func testTheWaitEndsWhenTheOlderSessionFails() async {
        Hailbell.setProfile(name: "Night Owl 42", photoURL: nil)
        await asked(1)
        Hailbell.setProfile(name: "Early Bird 7", photoURL: nil)
        await settle()
        XCTAssertEqual(server.profiles.count, 1)
        server.answer(.failure(APIError(status: 400, message: "Bad request")))
        await asked(2)
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.stored(), PublicProfile(name: "Early Bird 7"))
        XCTAssertTrue(hailbell.sessionLive)
        XCTAssertFalse(hailbell.sessionDown)
    }

    /// Of several changes made while one session is on its way, only the last is sent.
    func testOnlyTheLastOfSeveralProfilesSetMeanwhileIsSent() async {
        Hailbell.setProfile(name: "Night Owl 42", photoURL: nil)
        await asked(1)
        Hailbell.setProfile(name: "Early Bird 7", photoURL: nil)
        Hailbell.setProfile(name: "Lark 9", photoURL: nil)
        await settle()
        XCTAssertEqual(server.profiles.count, 1)
        server.answer(.session)
        await asked(2)
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.profiles, [PublicProfile(name: "Night Owl 42"), PublicProfile(name: "Lark 9")])
        XCTAssertEqual(server.stored(), PublicProfile(name: "Lark 9"))
    }

    /// Sessions that carry the same profile overlap as they always did, and an app that never
    /// sets a profile waits for nothing.
    func testSessionsWithTheSameProfileOrNoneDoNotWait() async {
        Hailbell.identify(userId: "emma", name: "Emma Johnson")
        await asked(1)
        Hailbell.setMetadata(["plan": "pro"])
        await asked(2)
        XCTAssertEqual(server.waiting, 2, "no profile: both on their way at once")
        server.answer(.session)
        server.answer(.session)
        await settle()
        Hailbell.setProfile(name: "Night Owl 42", photoURL: nil)
        await asked(3)
        Hailbell.setMetadata(["plan": "free"])
        await asked(4)
        XCTAssertEqual(server.waiting, 2, "the same profile: both on their way at once")
    }

    /// Two sessions asked for in the same instant, as at launch: the older one has not been sent
    /// yet when the newer one replaces it, so only the newer one goes.
    func testASessionReplacedBeforeItIsSentIsNotSent() async {
        Hailbell.identify(userId: "emma", name: "Emma Johnson")
        Hailbell.setMetadata(["plan": "pro"])
        await asked(1)
        await settle()
        XCTAssertEqual(server.bodies.count, 1)
        XCTAssertEqual((server.bodies[0]["metadata"] as? [String: String])?["plan"], "pro", "the one sent has everything the app said")
        XCTAssertEqual(FakeSessionClient.account(server.bodies[0]), "emma")
        server.answer(.session)
        await settle()
        XCTAssertTrue(hailbell.sessionLive)
    }

    // MARK: a change of person sends nothing about the profile

    /// Emma signed in with a profile, and both sessions were answered.
    private func emmaIsHereAsNightOwl() async {
        Hailbell.identify(userId: "emma", name: "Emma Johnson")
        await asked(1)
        Hailbell.setProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto))
        await asked(2)
        server.answer(.session)
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.stored("emma"), PublicProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto)))
    }

    /// The session at `index` was for `account` and had no `profile` field at all.
    private func assertNoProfile(_ index: Int, for account: String, file: StaticString = #filePath, line: UInt = #line) {
        guard server.bodies.indices.contains(index) else { return XCTFail("no session \(index)", file: file, line: line) }
        XCTAssertEqual(FakeSessionClient.account(server.bodies[index]), account, file: file, line: line)
        XCTAssertNil(server.bodies[index]["profile"], "a profile field here would change \(account)'s profile", file: file, line: line)
    }

    /// The bug: `reset()` saved an empty profile, which rode on the next session. Ben signing in
    /// on this phone then had the profile Ben set on another phone wiped.
    func testResetLeavesTheNextSessionsWithNoProfileField() async {
        await emmaIsHereAsNightOwl()
        server.store(PublicProfile(name: "Early Bird 7"), for: "ben")

        Hailbell.reset()
        await asked(3)
        assertNoProfile(2, for: "install")
        server.answer(.session)
        await settle()
        Hailbell.identify(userId: "ben", name: "Ben Lee")
        await asked(4)
        assertNoProfile(3, for: "ben")
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.stored("ben"), PublicProfile(name: "Early Bird 7"), "what Ben set on another phone stays")
        XCTAssertEqual(server.stored("emma"), PublicProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto)), "Emma keeps hers on her account")
        XCTAssertNil(hailbell.profileToSend)
    }

    /// The same when the sign-out happened offline: the session after `reset()` never reached
    /// the server, and the sign-in comes later.
    func testResetOfflineAndASignInLaterSendsNoProfileField() async {
        await emmaIsHereAsNightOwl()
        server.store(PublicProfile(name: "Early Bird 7"), for: "ben")

        Hailbell.reset()
        await asked(3)
        server.answer(.failure(APIError(status: 400, message: "Bad request")))   // it never arrived
        await settle()
        Hailbell.identify(userId: "ben", name: "Ben Lee")
        await asked(4)
        assertNoProfile(3, for: "ben")
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.stored("ben"), PublicProfile(name: "Early Bird 7"))
    }

    func testDeletingDataLeavesTheNextSessionWithNoProfileField() async throws {
        await emmaIsHereAsNightOwl()
        let deletion = Task { try await Hailbell.deleteData() }
        await asked(3)
        assertNoProfile(2, for: "install")
        server.answer(.session)
        try await deletion.value
        XCTAssertNil(hailbell.profileToSend)
    }

    func testIdentifyingAnotherPersonLeavesTheirSessionWithNoProfileField() async {
        await emmaIsHereAsNightOwl()
        server.store(PublicProfile(name: "Early Bird 7"), for: "ben")
        Hailbell.identify(userId: "ben", name: "Ben Lee")
        await asked(3)
        assertNoProfile(2, for: "ben")
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.stored("ben"), PublicProfile(name: "Early Bird 7"))
        XCTAssertNil(hailbell.profileToSend)
    }

    /// Emma cleared her profile and the server has not heard (the session failed). The clear was
    /// hers: it is not carried on Ben's session.
    func testAClearTheServerHasNotAnsweredDoesNotReachTheNextPerson() async {
        await emmaIsHereAsNightOwl()
        server.store(PublicProfile(name: "Early Bird 7"), for: "ben")
        Hailbell.setProfile(name: nil, photoURL: nil)
        await asked(3)
        XCTAssertEqual(server.profiles[2], PublicProfile(), "Emma's own clear goes as two nulls")
        server.answer(.failure(APIError(status: 400, message: "Bad request")))
        await settle()

        Hailbell.identify(userId: "ben", name: "Ben Lee")
        await asked(4)
        assertNoProfile(3, for: "ben")
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.stored("ben"), PublicProfile(name: "Early Bird 7"))
    }

    /// The same with the clear still on its way when Ben signs in: it reaches Emma's account,
    /// and Ben's session says nothing.
    func testAClearStillOnItsWayReachesOnlyThePersonWhoMadeIt() async {
        await emmaIsHereAsNightOwl()
        server.store(PublicProfile(name: "Early Bird 7"), for: "ben")
        Hailbell.setProfile(name: nil, photoURL: nil)
        await asked(3)
        Hailbell.identify(userId: "ben", name: "Ben Lee")
        await asked(4)
        assertNoProfile(3, for: "ben")
        server.answer(.session, at: 1)
        server.answer(.session)
        await settle()
        XCTAssertNil(server.stored("emma"), "Emma's clear reached Emma")
        XCTAssertEqual(server.stored("ben"), PublicProfile(name: "Early Bird 7"))
        XCTAssertNil(hailbell.profileToSend)
    }

    /// Emma set a profile and the server has not heard. It was hers: Ben's session carries
    /// neither it nor a clear.
    func testASetTheServerHasNotAnsweredDoesNotReachTheNextPerson() async {
        Hailbell.identify(userId: "emma", name: "Emma Johnson")
        await asked(1)
        server.answer(.session)
        await settle()
        server.store(PublicProfile(name: "Early Bird 7"), for: "ben")
        Hailbell.setProfile(name: "Night Owl 42", photoURL: nil)
        await asked(2)
        server.answer(.failure(APIError(status: 400, message: "Bad request")))
        await settle()

        Hailbell.identify(userId: "ben", name: "Ben Lee")
        await asked(3)
        assertNoProfile(2, for: "ben")
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.stored("ben"), PublicProfile(name: "Early Bird 7"))
        // A later session of Ben's (the app came to the front) still says nothing.
        await hailbell.refreshSessionForTest(server) { $0.answer(.session) }
        assertNoProfile(3, for: "ben")
    }

    /// Signing in is not a change of person: the profile set while nobody was signed in is the
    /// same person's, and goes with them to their account.
    func testSigningInFromSignedOutKeepsTheProfile() async {
        Hailbell.setProfile(name: "Night Owl 42", photoURL: nil)
        await asked(1)
        server.answer(.session)
        await settle()
        Hailbell.identify(userId: "emma", name: "Emma Johnson")
        await asked(2)
        XCTAssertEqual(FakeSessionClient.account(server.bodies[1]), "emma")
        XCTAssertEqual(server.profiles[1], PublicProfile(name: "Night Owl 42"))
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.stored("emma"), PublicProfile(name: "Night Owl 42"))
        XCTAssertEqual(hailbell.profileToSend, PublicProfile(name: "Night Owl 42"))
    }

    // MARK: the app restarts

    /// The next launch: a new SDK over what the phone kept, with nobody named yet.
    private func relaunch() -> Hailbell {
        let next = Hailbell()
        next.profileDefaults = defaults
        next.requests.defaults = defaults
        next.client = server
        return next
    }

    private let owl = PublicProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto))

    /// The bug: the saved profile did not say whose it was, and the check for "another person"
    /// looked at who was named in this launch, which is nobody at the start. Emma's app was
    /// closed without `reset()`, and Ben's first session after the restart carried her profile.
    func testAfterARestartIdentifyingAnotherUserSendsNoProfile() async {
        await emmaIsHereAsNightOwl()
        server.store(PublicProfile(name: "Early Bird 7"), for: "ben")

        let next = relaunch()
        // `configure` starts a session before the app has said who is here: it is for nobody,
        // and says nothing about the profile of the person signed in last time.
        let launch = Task { await next.refreshSession() }
        await asked(3)
        assertNoProfile(2, for: "install")
        server.answer(.session)
        await launch.value

        next.setIdentity(userId: "ben", name: "Ben Lee", email: nil, identityToken: nil)
        await asked(4)
        assertNoProfile(3, for: "ben")
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.stored("ben"), PublicProfile(name: "Early Bird 7"), "what Ben set on another phone stays")
        XCTAssertNil(server.stored("install"))
        XCTAssertEqual(server.stored("emma"), owl, "Emma keeps hers on her account")
        XCTAssertNil(PublicProfile.saved(in: defaults), "forgotten on the phone")
        // A later session of Ben's still says nothing.
        await next.refreshSessionForTest(server) { $0.answer(.session) }
        assertNoProfile(4, for: "ben")
    }

    func testAfterARestartIdentifyingTheSameUserKeepsAndSendsTheProfile() async {
        await emmaIsHereAsNightOwl()
        let next = relaunch()
        next.setIdentity(userId: "emma", name: "Emma Johnson", email: nil, identityToken: nil)
        await asked(3)
        XCTAssertEqual(FakeSessionClient.account(server.bodies[2]), "emma")
        XCTAssertEqual(server.profiles[2], owl)
        server.answer(.session)
        await settle()
        XCTAssertEqual(next.profileToSend, owl)
        XCTAssertEqual(server.stored("emma"), owl)
    }

    /// A profile set while nobody was signed in is the same person's when they sign in, also
    /// when the app restarted in between.
    func testAfterARestartASignedOutProfileGoesWithTheSignIn() async {
        Hailbell.setProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto))
        await asked(1)
        server.answer(.session)
        await settle()

        let next = relaunch()
        let launch = Task { await next.refreshSession() }
        await asked(2)
        XCTAssertEqual(FakeSessionClient.account(server.bodies[1]), "install")
        XCTAssertEqual(server.profiles[1], owl, "still nobody signed in: sent as before")
        server.answer(.session)
        await launch.value
        next.setIdentity(userId: "emma", name: "Emma Johnson", email: nil, identityToken: nil)
        await asked(3)
        XCTAssertEqual(FakeSessionClient.account(server.bodies[2]), "emma")
        XCTAssertEqual(server.profiles[2], owl)
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.stored("emma"), owl)

        // From here it is Emma's: the next restart with Ben forgets it.
        let later = relaunch()
        later.setIdentity(userId: "ben", name: "Ben Lee", email: nil, identityToken: nil)
        await asked(4)
        assertNoProfile(3, for: "ben")
    }

    /// A profile saved by a build that recorded no owner counts as set while signed out.
    func testAProfileSavedWithoutAnOwnerIsKeptThroughASignIn() async {
        defaults.set(Data(#"{"name":"Night Owl 42"}"#.utf8), forKey: PublicProfile.key)
        let next = relaunch()
        next.setIdentity(userId: "emma", name: "Emma Johnson", email: nil, identityToken: nil)
        await asked(1)
        XCTAssertEqual(server.profiles[0], PublicProfile(name: "Night Owl 42"))
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.stored("emma"), PublicProfile(name: "Night Owl 42"))
    }

    // MARK: the app sets the profile at every launch, before identify

    /// The sessions sent for the install's signed-out chat that carried a profile.
    private var signedOutProfiles: [PublicProfile] {
        server.bodies.filter { FakeSessionClient.account($0) == "install" }.compactMap(FakeSessionClient.profile)
    }

    /// The bug: at the next launch `setProfile` with the saved values, called before `identify`
    /// (a very common order), found a profile owned by Emma while nobody was named yet. It saved
    /// the profile again as a signed-out one and started a session, which carried Emma's profile
    /// to the install's signed-out chat.
    func testAfterARestartTheSameValuesBeforeIdentifyChangeNothing() async {
        await emmaIsHereAsNightOwl()
        let before = defaults.data(forKey: PublicProfile.key)

        let next = relaunch()
        let launch = Task { await next.refreshSession() }   // `configure`
        await asked(3)
        assertNoProfile(2, for: "install")
        server.answer(.session)
        await launch.value
        XCTAssertTrue(next.sessionLive)

        next.updateProfile(owl)
        XCTAssertEqual(defaults.data(forKey: PublicProfile.key), before, "nothing written: it is still Emma's")
        XCTAssertTrue(next.sessionLive, "the session in hand stands")
        await settle()
        XCTAssertEqual(server.bodies.count, 3, "no session for values the phone already has")

        next.setIdentity(userId: "emma", name: "Emma Johnson", email: nil, identityToken: nil)
        await asked(4)
        XCTAssertEqual(FakeSessionClient.account(server.bodies[3]), "emma")
        XCTAssertEqual(server.profiles[3], owl)
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.bodies.count, 4)
        XCTAssertEqual(signedOutProfiles, [])
        XCTAssertNil(server.stored("install"))
        XCTAssertEqual(defaults.data(forKey: PublicProfile.key), before)
    }

    /// The same with a Firebase sign-in, whose user the phone never learns.
    func testAfterARestartTheSameValuesBeforeAFirebaseIdentifyChangeNothing() async {
        await anaIsHereAsNightOwl()
        let before = defaults.data(forKey: PublicProfile.key)

        let next = relaunch()
        let launch = Task { await next.refreshSession() }
        await asked(3)
        assertNoProfile(2, for: "install")
        server.answer(.session)
        await launch.value

        next.updateProfile(owl)
        XCTAssertEqual(defaults.data(forKey: PublicProfile.key), before)
        XCTAssertTrue(next.sessionLive)
        await settle()
        XCTAssertEqual(server.bodies.count, 3)

        next.setIdentity(name: "Ana Diaz", email: nil, firebaseIdToken: { "firebase-ana" })
        await asked(4)
        XCTAssertEqual(FakeSessionClient.account(server.bodies[3]), "firebase-ana")
        XCTAssertEqual(server.profiles[3], owl)
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.bodies.count, 4)
        XCTAssertEqual(signedOutProfiles, [])
        XCTAssertEqual(clearsSent, 0)
    }

    /// `configure` and `setProfile` in one go at launch, and `identify` only later (the app
    /// waits for its own sign-in to load): nothing about the profile goes out signed out.
    func testAfterARestartNoSignedOutSessionCarriesTheProfileWhileIdentifyIsLate() async {
        await emmaIsHereAsNightOwl()
        let next = relaunch()
        let launch = Task { await next.refreshSession() }
        next.updateProfile(owl)
        await asked(3)
        server.answer(.session)
        await launch.value
        await settle()
        XCTAssertEqual(server.bodies.count, 3)
        XCTAssertEqual(signedOutProfiles, [])

        // Another user id after all: forgotten as designed, and still nothing was sent.
        next.setIdentity(userId: "ben", name: "Ben Lee", email: nil, identityToken: nil)
        await asked(4)
        assertNoProfile(3, for: "ben")
        XCTAssertNil(PublicProfile.saved(in: defaults))
        XCTAssertEqual(signedOutProfiles, [])
    }

    /// New values before `identify`, on a phone whose saved profile was Emma's: they wait for
    /// `identify` and go with that person's session, not with a signed-out one in between.
    func testAfterARestartNewValuesBeforeIdentifyWaitForIt() async {
        await emmaIsHereAsNightOwl()
        let early = PublicProfile(name: "Early Bird 7")

        let next = relaunch()
        let launch = Task { await next.refreshSession() }
        next.updateProfile(early)
        await asked(3)
        assertNoProfile(2, for: "install")
        server.answer(.session)
        await launch.value
        await settle()
        XCTAssertEqual(server.bodies.count, 3, "no session of its own while nobody is named")
        XCTAssertTrue(next.sessionLive)

        next.setIdentity(userId: "ben", name: "Ben Lee", email: nil, identityToken: nil)
        await asked(4)
        XCTAssertEqual(FakeSessionClient.account(server.bodies[3]), "ben")
        XCTAssertEqual(server.profiles[3], early, "set in this launch: it is whoever signs in next")
        server.answer(.session)
        await settle()
        XCTAssertEqual(signedOutProfiles, [])
        XCTAssertEqual(server.stored("emma"), owl, "Emma keeps hers on her account")
    }

    /// If nobody signs in during that launch, the next one sends it as a signed-out profile.
    func testNewValuesThatWaitedForAnIdentifyThatNeverCameGoOutAtTheNextLaunch() async {
        await emmaIsHereAsNightOwl()
        let early = PublicProfile(name: "Early Bird 7")
        let next = relaunch()
        next.updateProfile(early)
        await next.refreshSessionForTest(server) { $0.answer(.session) }
        assertNoProfile(2, for: "install")

        let later = relaunch()
        await later.refreshSessionForTest(server) { $0.answer(.session) }
        XCTAssertEqual(FakeSessionClient.account(server.bodies[3]), "install")
        XCTAssertEqual(server.profiles[3], early)
    }

    /// `reset()` at every launch while nobody is signed in writes nothing when there is no
    /// profile to remove.
    func testForgettingWithNothingSavedWritesNothing() {
        XCTAssertNil(defaults.object(forKey: PublicProfile.key))
        Hailbell.reset()
        XCTAssertNil(defaults.object(forKey: PublicProfile.key))
        // Something unreadable under the key still goes.
        defaults.set(Data("not a profile".utf8), forKey: PublicProfile.key)
        Hailbell.reset()
        XCTAssertNil(defaults.object(forKey: PublicProfile.key))
    }

    // MARK: one Firebase or identity-token user after another, without reset()

    /// Ana signed in with Firebase and set a profile; both sessions were answered.
    private func anaIsHereAsNightOwl() async {
        Hailbell.identify(name: "Ana Diaz", firebaseIdToken: { "firebase-ana" })
        await asked(1)
        server.answer(.session)
        await settle()
        Hailbell.setProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto))
        await asked(2)
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.stored("firebase-ana"), owl)
    }

    private var clearsSent: Int { server.profiles.filter { $0 == PublicProfile() }.count }

    /// A documented limit: the phone sees only a token closure, so it cannot tell that Ben is
    /// not Ana. The profile stays and goes to Ben's account until the app sets Ben's. Nothing
    /// is forgotten and no clear is sent, here or after a restart.
    func testAnotherFirebaseUserWithoutResetKeepsTheProfileUntilTheAppSetsTheirs() async {
        await anaIsHereAsNightOwl()
        Hailbell.identify(name: "Ben Lee", firebaseIdToken: { "firebase-ben" })
        // The same values for the new person change nothing and start no session.
        Hailbell.setProfile(name: "Night Owl 42", photoURL: URL(string: owlPhoto))
        await asked(3)
        XCTAssertEqual(server.profiles[2], owl)
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.bodies.count, 3, "no session of the SDK's own follows the answer")
        XCTAssertEqual(server.stored("firebase-ben"), owl)
        XCTAssertEqual(server.stored("firebase-ana"), owl, "Ana keeps hers on her account")
        XCTAssertEqual(hailbell.profileToSend, owl)

        let next = relaunch()
        next.setIdentity(name: "Cal Roe", email: nil, firebaseIdToken: { "firebase-cal" })
        await asked(4)
        XCTAssertEqual(server.profiles[3], owl)
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.bodies.count, 4)
        XCTAssertEqual(clearsSent, 0)

        // The cure: the app sets the new person's profile after `identify`.
        next.updateProfile(PublicProfile(name: "Early Bird 7"))
        await asked(5)
        XCTAssertEqual(FakeSessionClient.account(server.bodies[4]), "firebase-cal")
        XCTAssertEqual(server.profiles[4], PublicProfile(name: "Early Bird 7"))
    }

    /// The bug: the chat a session answered with stood for the person, and another chat meant
    /// "another person": the profile was forgotten and a clear sent. But the server moves one
    /// person to another chat (a signed-out chat merged into the account at sign-in, a contact
    /// deleted in the dashboard and made again), so Ana's own profile was removed from her account.
    func testAFirebaseUserWhoseChatChangesKeepsTheirProfileAndNoClearIsSent() async {
        await anaIsHereAsNightOwl()
        server.chats["firebase-ana"] = "c_merged"
        // The app comes to the front and names Ana again.
        Hailbell.identify(name: "Ana Diaz", firebaseIdToken: { "firebase-ana" })
        await asked(3)
        XCTAssertEqual(server.profiles[2], owl)
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.bodies.count, 3, "no session carrying a clear follows")
        XCTAssertEqual(PublicProfile.saved(in: defaults), owl)

        await hailbell.refreshSessionForTest(server) { $0.answer(.session) }
        XCTAssertEqual(server.profiles[3], owl)
        XCTAssertEqual(server.stored("firebase-ana"), owl)
        XCTAssertEqual(clearsSent, 0)
        XCTAssertTrue(hailbell.sessionLive)
    }

    /// The same for an identity token with no user id beside it.
    func testAnIdentityTokenUserWhoseChatChangesKeepsTheirProfile() async {
        Hailbell.identify(name: "Ana Diaz", identityToken: "jwt-ana")
        await asked(1)
        server.answer(.session)
        await settle()
        Hailbell.setProfile(name: "Night Owl 42", photoURL: nil)
        await asked(2)
        server.answer(.session)
        await settle()

        server.chats["jwt-ana"] = "c_merged"
        Hailbell.identify(name: "Ana Diaz", identityToken: "jwt-ana")
        await asked(3)
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.bodies.count, 3)
        XCTAssertEqual(server.stored("jwt-ana"), PublicProfile(name: "Night Owl 42"))
        XCTAssertEqual(hailbell.profileToSend, PublicProfile(name: "Night Owl 42"))
        XCTAssertEqual(clearsSent, 0)
    }

    /// The same Firebase user again, here or after a restart: nothing is forgotten or cleared.
    func testTheSameFirebaseUserAgainKeepsTheProfile() async {
        await anaIsHereAsNightOwl()
        Hailbell.identify(name: "Ana Diaz", firebaseIdToken: { "firebase-ana" })
        await asked(3)
        server.answer(.session)
        await settle()
        let next = relaunch()
        next.setIdentity(name: "Ana Diaz", email: nil, firebaseIdToken: { "firebase-ana" })
        await asked(4)
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.profiles.suffix(2), [owl, owl])
        XCTAssertEqual(next.profileToSend, owl)
        XCTAssertEqual(server.stored("firebase-ana"), owl)
        XCTAssertEqual(clearsSent, 0)
    }

    /// The app set a profile after the second `identify`: it is the new person's, and stays.
    func testAProfileSetAfterIdentifyBelongsToTheNewFirebaseUser() async {
        await anaIsHereAsNightOwl()
        Hailbell.identify(name: "Ben Lee", firebaseIdToken: { "firebase-ben" })
        await asked(3)
        Hailbell.setProfile(name: "Early Bird 7", photoURL: nil)   // waits for the one on its way
        await settle()
        server.answer(.session)
        await asked(4)
        XCTAssertEqual(FakeSessionClient.account(server.bodies[3]), "firebase-ben")
        XCTAssertEqual(server.profiles[3], PublicProfile(name: "Early Bird 7"))
        server.answer(.session)
        await settle()
        XCTAssertEqual(server.stored("firebase-ben"), PublicProfile(name: "Early Bird 7"))
        XCTAssertEqual(hailbell.profileToSend, PublicProfile(name: "Early Bird 7"))

        // Ben is its owner now: his later sessions carry it, and nothing is ever cleared.
        await hailbell.refreshSessionForTest(server) { $0.answer(.session) }
        XCTAssertEqual(server.profiles[4], PublicProfile(name: "Early Bird 7"))
        XCTAssertEqual(server.stored("firebase-ben"), PublicProfile(name: "Early Bird 7"))
        XCTAssertEqual(clearsSent, 0)
    }

    /// A profile that comes back after `reset()` (the app was killed before the removal was
    /// written) still names its owner, and is not sent for anyone else.
    func testAProfileThatComesBackAfterResetIsNotSentForAnyoneElse() async {
        await emmaIsHereAsNightOwl()
        let kept = defaults.data(forKey: PublicProfile.key)
        Hailbell.reset()
        await asked(3)
        server.answer(.session)
        await settle()
        defaults.set(kept, forKey: PublicProfile.key)   // as if the removal never reached the disk

        let next = relaunch()
        let launch = Task { await next.refreshSession() }
        await asked(4)
        assertNoProfile(3, for: "install")
        server.answer(.session)
        await launch.value
        next.setIdentity(userId: "ben", name: "Ben Lee", email: nil, identityToken: nil)
        await asked(5)
        assertNoProfile(4, for: "ben")
        XCTAssertNil(PublicProfile.saved(in: defaults))
    }

    // MARK: the app's Firebase token closure

    /// The app's token closure, which never returns the first time it is asked (until `release`)
    /// and answers at once after that.
    private final class Tokens: @unchecked Sendable {
        private let lock = NSLock()
        private var calls = 0
        private var held: CheckedContinuation<Void, Never>?

        var asked: Int { lock.withLock { calls } }

        func token() async -> String? {
            let first = lock.withLock { calls += 1; return calls == 1 }
            if first { await withCheckedContinuation { c in lock.withLock { held = c } } }
            return "firebase-token"
        }

        func release() {
            let c = lock.withLock { let c = held; held = nil; return c }
            c?.resume()
        }
    }

    /// The bug: a session counted as "on its way" from before the token closure was asked. A
    /// closure that never returned left it there for good, and every later session with another
    /// profile waited for it: no chat, board or push until the app restarted.
    func testATokenClosureThatNeverReturnsDoesNotHoldUpANewerSession() async {
        Hailbell.setProfile(name: "Night Owl 42", photoURL: nil)
        await asked(1)
        server.answer(.session)
        await settle()

        let tokens = Tokens()
        Hailbell.identify(name: "Emma Johnson", firebaseIdToken: { await tokens.token() })
        for _ in 0..<100 where tokens.asked < 1 { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(tokens.asked, 1)
        await settle()
        XCTAssertEqual(server.bodies.count, 1, "that session is still waiting for its token")

        // The app sets another profile. Its session asks for a token of its own and goes.
        Hailbell.setProfile(name: "Early Bird 7", photoURL: nil)
        await asked(2)
        XCTAssertEqual(server.profiles[1], PublicProfile(name: "Early Bird 7"))
        server.answer(.session)
        await settle()
        XCTAssertTrue(hailbell.sessionLive)
        XCTAssertEqual(server.stored("firebase-token"), PublicProfile(name: "Early Bird 7"))

        // The first closure returns after all. Its session was replaced meanwhile, so it is
        // never sent: it cannot reach the server last and put "Night Owl 42" back.
        tokens.release()
        await settle()
        XCTAssertEqual(server.bodies.count, 2)
        XCTAssertEqual(server.stored("firebase-token"), PublicProfile(name: "Early Bird 7"))
    }

    /// The same after a sign-out: the session for nobody starts at once.
    func testASignOutStartsItsSessionWhileATokenClosureHangs() async {
        Hailbell.setProfile(name: "Night Owl 42", photoURL: nil)
        await asked(1)
        server.answer(.session)
        await settle()
        let tokens = Tokens()
        Hailbell.identify(name: "Emma Johnson", firebaseIdToken: { await tokens.token() })
        for _ in 0..<100 where tokens.asked < 1 { try? await Task.sleep(nanoseconds: 10_000_000) }
        await settle()

        Hailbell.reset()
        await asked(2)
        assertNoProfile(1, for: "install")
        server.answer(.session)
        await settle()
        XCTAssertTrue(hailbell.sessionLive)
        tokens.release()
        await settle()
        XCTAssertEqual(server.bodies.count, 2)
    }

    func testASessionStartingGivesFailedPicturesAnotherTry() async {
        let loader = PhotoLoader.shared
        let before = loader.fetch
        defer { loader.fetch = before }
        loader.fetch = { _ in throw URLError(.notConnectedToInternet) }
        _ = await loader.load("https://cdn.example.com/u/session-retry.jpg", side: 66)
        let round = loader.round
        await hailbell.refreshSessionForTest(server) { $0.answer(.session) }
        XCTAssertEqual(loader.round, round + 1)
    }
}

private extension Hailbell {
    /// One `refreshSession` from start to finish, answered by `answer` once it has asked.
    func refreshSessionForTest(_ server: FakeSessionClient, _ answer: (FakeSessionClient) -> Void) async {
        let asked = server.profiles.count
        let refresh = Task { await refreshSession() }
        for _ in 0..<100 where server.profiles.count == asked { try? await Task.sleep(nanoseconds: 10_000_000) }
        answer(server)
        await refresh.value
    }
}

// MARK: - the pictures

private func response(_ status: Int, _ url: URL) -> URLResponse {
    HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
}

/// A photo `width` x `height` pixels, as a JPEG.
private func photo(_ width: Int, _ height: Int) -> Data {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).jpegData(withCompressionQuality: 0.8) { context in
        UIColor.systemTeal.setFill()
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        UIColor.white.setFill()
        context.cgContext.fillEllipse(in: CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
    }
}

@MainActor
final class PhotoLoaderTests: XCTestCase {
    private let address = "https://cdn.example.com/u/night-owl-42.jpg"
    /// What the fake host does with each request, and how many it got.
    private var asked = 0
    private var answer: (URL) throws -> (Data, URLResponse) = { url in (Data(), response(404, url)) }

    private func loader() -> PhotoLoader {
        PhotoLoader(fetch: { [unowned self] url in
            try await MainActor.run {
                self.asked += 1
                return try self.answer(url)
            }
        })
    }

    private func pixels(_ outcome: PhotoLoader.Outcome) -> [Int]? {
        guard case .image(let image) = outcome, let cg = image.cgImage else { return nil }
        return [cg.width, cg.height]
    }

    /// A 12 megapixel photo beside 50 comments used to be decoded 50 times at full size.
    func testALargePhotoIsCutDownToTheCircleAndDecodedOnce() async {
        let large = photo(4000, 3000)
        answer = { url in (large, response(200, url)) }
        let loader = loader()
        // 22 points on a 3x screen: 66 pixels across the shorter edge, so the circle is filled.
        async let a = loader.load(address, side: 66)
        async let b = loader.load(address, side: 66)
        async let c = loader.load(address, side: 66)
        let all = await [a, b, c]
        XCTAssertEqual(all.map(pixels), [[88, 66], [88, 66], [88, 66]])
        XCTAssertEqual(asked, 1, "rows asking at the same moment share one download")
        // Every later row: from memory, at once, with nothing fetched.
        XCTAssertEqual(loader.cached(address, side: 66)?.cgImage?.width, 88)
        let later = await loader.load(address, side: 66)
        XCTAssertEqual(pixels(later), [88, 66])
        XCTAssertEqual(asked, 1)
    }

    func testTallAndSmallPicturesKeepTheirShape() {
        XCTAssertEqual(PhotoLoader.thumbnail(photo(600, 1200), side: 66)?.cgImage.map { [$0.width, $0.height] }, [66, 132])
        // Smaller than the circle: left as it is, not blown up.
        XCTAssertEqual(PhotoLoader.thumbnail(photo(40, 40), side: 66)?.cgImage.map { [$0.width, $0.height] }, [40, 40])
        // A very long strip is not decoded at its whole length.
        let strip = PhotoLoader.thumbnail(photo(3000, 100), side: 66)?.cgImage
        XCTAssertEqual(strip?.width, 264)
        XCTAssertNil(PhotoLoader.thumbnail(Data("<html>Not found</html>".utf8), side: 66))
        XCTAssertNil(PhotoLoader.thumbnail(Data(), side: 66))
    }

    /// The bug: any failure hid the picture until the app restarted. Opened offline, every
    /// picture failed and none came back.
    func testAPictureThatCouldNotBeReachedIsNotRememberedAsMissing() async {
        let loader = loader()
        for error in [URLError(.notConnectedToInternet), URLError(.timedOut), URLError(.cancelled), URLError(.networkConnectionLost)] {
            answer = { _ in throw error }
            guard case .unreachable = await loader.load(address, side: 66) else { return XCTFail("\(error.code)") }
            XCTAssertEqual(loader.missing, [], "\(error.code)")
            XCTAssertTrue(loader.holdsPlace(for: address, failedIn: nil), "the next row to show it tries again")
        }
        XCTAssertEqual(asked, 4)
        // Back online: it loads, with no refresh needed.
        let small = photo(96, 96)
        answer = { url in (small, response(200, url)) }
        let online = await loader.load(address, side: 66)
        XCTAssertEqual(pixels(online), [66, 66])
    }

    func testAnAddressWithNoPictureIsRememberedUntilTheNextRound() async {
        let loader = loader()
        let html = "https://cdn.example.com/u/page.html"
        answer = { url in url.absoluteString == html ? (Data("<html></html>".utf8), response(200, url)) : (Data(), response(404, url)) }
        guard case .missing = await loader.load(address, side: 66), case .missing = await loader.load(html, side: 66) else { return XCTFail() }
        XCTAssertEqual(loader.missing, [address, html])
        XCTAssertFalse(loader.holdsPlace(for: address, failedIn: nil), "a row drawn again holds no place for it")
        guard case .missing = await loader.load(address, side: 66) else { return XCTFail() }
        XCTAssertEqual(asked, 2, "and it is not asked for again")

        // A session starts or the board refreshes: the picture may have been fixed since.
        let round = loader.round
        let small = photo(96, 96)
        answer = { url in (small, response(200, url)) }
        loader.retry()
        XCTAssertEqual(loader.round, round + 1)
        XCTAssertEqual(loader.missing, [])
        XCTAssertTrue(loader.holdsPlace(for: address, failedIn: round), "the row that gave up last round tries again")
        let fixed = await loader.load(address, side: 66)
        XCTAssertEqual(pixels(fixed), [66, 66])
    }

    /// What `AuthorPhoto` draws: a circle held for the picture, or nothing at all.
    func testARowHoldsAPlaceOnlyForAPictureThatMayStillCome() async {
        let loader = loader()
        XCTAssertFalse(loader.holdsPlace(for: nil, failedIn: nil), "no picture: the row as it was before pictures")
        XCTAssertFalse(loader.holdsPlace(for: "http://cdn.example.com/u/42.jpg", failedIn: nil))
        XCTAssertTrue(loader.holdsPlace(for: address, failedIn: nil), "held while it loads, so the name does not move")
        // This row failed to load it in this round (offline): it collapses, and stays so.
        XCTAssertFalse(loader.holdsPlace(for: address, failedIn: loader.round))
        // With nothing failed, a refresh starts no new round: rows are not redrawn for nothing.
        let round = loader.round
        loader.retry()
        XCTAssertEqual(loader.round, round)
        answer = { _ in throw URLError(.notConnectedToInternet) }
        _ = await loader.load(address, side: 66)
        loader.retry()
        XCTAssertEqual(loader.round, round + 1)
        XCTAssertTrue(loader.holdsPlace(for: address, failedIn: round))
    }

    /// The picture's host is chosen by another user's app: it gets none of this app's cookies or
    /// saved sign-ins, and nothing of it is kept on disk.
    func testPicturesAreAskedForWithoutCookiesOrCredentials() {
        let config = PhotoLoader.configuration()
        XCTAssertNil(config.httpCookieStorage)
        XCTAssertFalse(config.httpShouldSetCookies)
        XCTAssertEqual(config.httpCookieAcceptPolicy, .never)
        XCTAssertNil(config.urlCredentialStorage)
        XCTAssertNotEqual(PhotoLoader.shared.session, URLSession.shared)
        XCTAssertNil(PhotoLoader.shared.session.configuration.httpCookieStorage)
    }
}

/// The view itself, in a window: a circle while the picture may come, and no room taken once it
/// is known not to.
@MainActor
final class AuthorPhotoViewTests: XCTestCase {
    private func hosted(_ url: String?, _ loader: PhotoLoader) -> (UIWindow, UIHostingController<AuthorPhoto>) {
        let host = UIHostingController(rootView: AuthorPhoto(url: url, theme: ChatTheme(Appearance(), dark: false), loader: loader))
        // Measure the picture alone, not the room the status bar takes.
        if #available(iOS 16.4, *) { host.safeAreaRegions = [] }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        window.rootViewController = host
        window.isHidden = false
        return (window, host)
    }

    private func size(_ host: UIHostingController<AuthorPhoto>) -> CGSize {
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        return host.sizeThatFits(in: CGSize(width: 200, height: 200))
    }

    private func wait(_ what: String, until done: () -> Bool) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(done(), what)
    }

    func testAPictureThatFailsCollapsesToNothingAndComesBackOnTheNextRound() async {
        var online = false
        let small = photo(96, 96)
        let loader = PhotoLoader(fetch: { url in
            try await MainActor.run {
                guard online else { throw URLError(.notConnectedToInternet) }
                return (small, response(200, url))
            }
        })
        let address = "https://cdn.example.com/u/night-owl-42.jpg"
        let (window, host) = hosted(address, loader)
        defer { window.isHidden = true }
        XCTAssertEqual(size(host), CGSize(width: 22, height: 22), "the circle is held while it loads")
        await wait("offline: the row looks as it did before pictures") { size(host) == .zero }
        XCTAssertEqual(loader.missing, [])

        // Back online, and the board refreshes: the same row, still on screen, shows the picture.
        online = true
        loader.retry()
        await wait("the circle is back") { size(host) == CGSize(width: 22, height: 22) }
        await wait("with the picture in it") { loader.cached(address, side: Int((22 * host.traitCollection.displayScale).rounded(.up))) != nil }
    }

    func testNoPictureAndAMissingOneTakeNoRoom() async {
        let loader = PhotoLoader(fetch: { url in (Data(), response(404, url)) })
        let (none, noneHost) = hosted(nil, loader)
        defer { none.isHidden = true }
        XCTAssertEqual(size(noneHost), .zero)
        let (window, host) = hosted("https://cdn.example.com/u/gone.jpg", loader)
        defer { window.isHidden = true }
        await wait("a 404 collapses") { size(host) == .zero }
        // A second row for the same address never holds a place: no flicker as rows are drawn again.
        let (again, againHost) = hosted("https://cdn.example.com/u/gone.jpg", loader)
        defer { again.isHidden = true }
        XCTAssertEqual(size(againHost), .zero)
    }
}
