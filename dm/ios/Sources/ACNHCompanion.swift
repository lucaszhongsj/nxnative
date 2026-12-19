// Native Apple presentation of Eden Duo's live ACNH module outputs.
import SwiftUI
import Combine
import CoreGraphics
#if os(iOS)
import UIKit
#endif

func companionText(_ key: String) -> String {
    let main = Bundle.main
    // The panel is Chinese only: the games it accompanies are played in Chinese, so its own words do not follow DM_LANG or the system
    // language. In the shared shell the panel lives in a game framework, and Bundle.main is the shell app, which has no Companion.strings:
    // ask the framework's own bundle first, then the app's.
    for base in [Bundle(for: CompanionModel.self), main] {
        var bundle = base
        if let path = base.path(forResource: "zh-Hans", ofType: "lproj"), let translated = Bundle(path: path) { bundle = translated }
        let text = bundle.localizedString(forKey: key, value: "", table: "Companion")
        if !text.isEmpty { return text }
    }
    return key
}
enum CompanionPage: Int, CaseIterable {
    case map = 1, bag, critters, diy, today, phone
    var title: String { companionText(["Map", "Pockets", "Critterpedia", "DIY", "Today", "NookPhone"][rawValue - 1]) }
}
@MainActor final class CompanionModel: ObservableObject {
    @Published var values: [String: Any] = [:]
    @Published var page = CompanionPage.map
    @Published var pageId = "waiting"        // the page_binds' page name: also the special pages (waiting, version, error, title)
    @Published var pageFade: Double = 0      // the page bind's fade transition: 0 at rest, rising to 1 after a page change
    @Published var pageFadeMs = 160          // the current page bind's duration_ms
    private var pendingPage: CompanionPage?   // a pick the adapter has not confirmed yet: its page's keys are not in the snapshot until it does
    // The manifest's page_binds (§3.8), read from the same bundle source the renderer's EdenManifest loads:
    // a point's value picks the page, and a page change fades over the bind's duration_ms.
    private let pageBinds:[[String:Any]] = {
        for b in [Bundle(for:CompanionModel.self),Bundle.main] {
            guard let u=b.url(forResource:"companion-ui",withExtension:"json",subdirectory:"dm"),
                  let root=(try? JSONSerialization.jsonObject(with:Data(contentsOf:u)) as? [String:Any]) ?? nil,
                  let binds=root["page_binds"] as? [[String:Any]] else { continue }
            return binds
        }
        return []
    }()
    private var pendingPageId: String?       // the same pick, as the page_binds name (kept until the adapter confirms it)
    @Published var externalController = false
    @Published var dockInsets = EdgeInsets()
    @Published private(set) var presented = true
    private let read: () -> [String: Any]
    private let send: (String, Int64) -> Void
    let load: (String, @escaping (Data?, Int, Int) -> Void) -> Void
    private var timer: Timer?
    private var interactionSamples: AnyCancellable?
    // The module's adapter, reached through the C bridge in companion_apple.h. This file joins the target only where the profile has
    // companion.json (build_ipa.sh), which is also the only build that links the adapter.
    private let native: UnsafeMutableRawPointer?
    init() {
        let engine: UnsafeMutableRawPointer? = dm_companion_engine()
        native = engine
        read = { engine.map { dm_companion_engine_snapshot($0) as? [String: Any] ?? [:] } ?? [:] }
        send = { name, value in if let engine { dm_companion_engine_action(engine, name, value) } }
        load = { key, completion in
            guard let engine else { completion(nil, 0, 0); return }
            dm_companion_engine_image(engine, key) { data, w, h in completion(data, Int(w), Int(h)) }
        }
        if engine != nil {
            interactionSamples = NotificationCenter.default.publisher(for: Notification.Name("DmCompanionInteractionSampled"))
                .sink { [weak self] _ in Task { @MainActor in self?.poll() } }
        }
        if let engine { dm_companion_engine_start(engine) }
        poll()
        schedulePolling()
    }
    private func schedulePolling() {
        timer?.invalidate();timer=nil
        guard presented else { return }
        let interval:TimeInterval = [.map,.bag,.phone].contains(page) ? 0.2 : 0.5
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in Task { @MainActor in self?.poll() } }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }
    deinit { timer?.invalidate() }
    func poll() {
        guard presented else { return }
        let next = read()
        if !(next as NSDictionary).isEqual(to: values) { values = next }
        // A page pick takes effect when the adapter reports it: until then the snapshot still holds the old page's keys, and
        // drawing the new page would show empty fields.
        if let pending = pendingPage, (next["ui.page"] as? NSNumber)?.intValue == pending.rawValue {
            pendingPage = nil
            pendingPageId = nil
            if page != pending { page = pending; schedulePolling() }
        }
        applyPageBinds(next)
    }
    // The manifest's page_binds: each point's value picks the page; a change fades the surface in
    // over the bind's duration_ms (§3.8). ready_bind keeps a not-yet-ready module on its bind's page.
    private func applyPageBinds(_ snapshot:[String: Any]) {
        guard !pageBinds.isEmpty else { return }
        // A local page pick (a tab tap) owns the page until the adapter reports it: the snapshot
        // still carries the old ui.page, which must not pull the panel back to the old page.
        if pendingPageId != nil { return }
        // The binds point at derived values too (ui.pg = scene.title ? 9 : acnh.ready ? ui.page : 0):
        // evaluate them through the same derived table the renderer uses, not raw snapshot keys.
        let b=EdenBindings(snapshot,["@flag:theme":Double(UserDefaults.standard.integer(forKey:"DmCompanionTheme"))],EdenManifest.shared)
        var target:String?, targetMs=160
        // Several binds can hold at once (a failed module reads as build_ok 0 and module_error 1):
        // the later entry wins, the way the runtime's edge order lands on the newest state.
        for bind in pageBinds {
            guard let point=bind["point"] as? String,
                  let equals=(bind["equals"] as? NSNumber)?.doubleValue else { continue }
            guard b.number(point) == equals else { continue }
            if let ready=bind["ready_bind"] as? String, b.number(ready) == 0 { continue }
            guard let when=bind["when_equal"] as? [String:Any], let name=when["page"] as? String else { continue }
            target=name
            targetMs=(when["duration_ms"] as? NSNumber)?.intValue ?? 160
        }
        guard let target, target != pageId else { return }
        pageFadeMs=targetMs
        pageFade=0
        pageId=target
        let mapped:[String:Int]=["map":1,"bag":2,"critters":3,"diy":4,"today":5,"phone":6]
        if let np=(mapped[target]).flatMap({CompanionPage(rawValue:$0)}) {
            if page != np { page=np; schedulePolling() }
        } else {
            // A special page (waiting, version, error, title): the renderer draws it from
            // the manifest by pageId; the polling interval stays at its resting cadence.
            schedulePolling()
        }
    }
    func visible(_ value: Bool) {
        if !value && page == .bag { action("bag_cancel", 0) }
        presented=value
        if let native { dm_companion_engine_set_visible(native, value) }
        schedulePolling();if value {poll()}
    }
    func setPresentation(physicalController: Bool, presented: Bool) {
        if externalController != physicalController { externalController = physicalController }
        // The root controller reports presentation independently of SwiftUI appearance.
        // Route transitions through the owner of polling and native visibility.
        if self.presented != presented { visible(presented) }
    }
    func select(_ next: CompanionPage) {
        if page == .bag && next != .bag { action("bag_cancel", 0) }
        pendingPage = next
        pendingPageId=["map","bag","critters","diy","today","phone"][next.rawValue-1]
        action("ui_open", next.rawValue);schedulePolling();poll()
    }
    func action(_ name: String, _ value: Int) { send(name, Int64(value)) }
    func pocketToken(_ slot: Int) -> String { text("bag.\(slot).token") }
    private func validToken(_ token: String) -> Bool { token.utf8.count == 16 && token.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
    func movePocket(from: Int, to: Int, expected: String) -> Bool {
        let fresh = read()
        let slots = min(40, max(0, (fresh["bag.slots"] as? NSNumber)?.intValue ?? 0))
        guard from >= 0, to >= 0, from < slots, to < slots,
              (fresh["bag.can_write"] as? NSNumber)?.boolValue == true,
              (fresh["bag.busy"] as? NSNumber)?.boolValue != true,
              validToken(expected), fresh["bag.\(from).token"] as? String == expected,
              let target = fresh["bag.\(to).token"] as? String, validToken(target) else { return false }
        send("bag_move_checked_" + expected + "_" + target, Int64(from * 64 + to));return true
    }
    func text(_ key: String, _ fallback: String = "") -> String {
        let value = values[key] as? String ?? fallback
        // The native text sits beside decoded app/item icons. Nintendo's private icon
        // codepoints have no glyph in the system font and must not become empty squares.
        return String(String.UnicodeScalarView(value.unicodeScalars.filter { $0.properties.generalCategory != .privateUse }))
    }
    func number(_ key: String) -> Int { (values[key] as? NSNumber)?.intValue ?? 0 }
    func count(_ key: String, max limit: Int = 1000) -> Int { min(max(0, number(key)), limit) }
    var ready: Bool { number("acnh.ready") != 0 }
}

struct ACNHCompanionView: View {
    @ObservedObject var model: CompanionModel
    var body: some View { EdenCompanionView(model: model) }
}

#if os(iOS)
@MainActor private weak var activeCompanionModel: CompanionModel?

// front_ios.m: whether a physical controller is in use and the band's presentation (the adapter stops
// sampling and releases the panel's holds while it is hidden). The front end owns these; the renderer only reacts to them.
@MainActor @_cdecl("dm_companion_ui_state")
public func dmCompanionUIState(_ physical: Int32, _ presented: Int32) {
    guard let model = activeCompanionModel else { return }
    model.setPresentation(physicalController: physical != 0, presented: presented != 0)
}

@MainActor @_cdecl("dm_companion_ui_dock_insets")
public func dmCompanionUIDockInsets(_ left: Double, _ right: Double, _ bottom: Double) {
    guard let model = activeCompanionModel else { return }
    let insets = EdgeInsets(top: 0, leading: left, bottom: bottom, trailing: right)
    if model.dockInsets != insets { model.dockInsets = insets }
}

// The front end embeds this hosting controller's view as the band under the picture (front_ios.m), with the touch pad floating above it. It inherits the
// game root's orientation policy; no canvas rotation is needed: the view is laid out by the root, not presented full screen.
@MainActor @_cdecl("dm_companion_view_controller")
public func dmCompanionViewController() -> UnsafeMutableRawPointer {
    let model = CompanionModel()
    activeCompanionModel = model
    // The band reaches the screen's bottom edge: the bar's background covers it, its text stays above the home indicator.
    let controller = DmHostingController(rootView: ACNHCompanionView(model: model).ignoresSafeArea(.container, edges: .bottom))
    controller.view.backgroundColor = .clear
    controller.view.clipsToBounds = true
    return Unmanaged.passRetained(controller).toOpaque()
}
#endif
