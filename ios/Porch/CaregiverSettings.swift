import UIKit
import AVFoundation
import PorchCore

extension Notification.Name {
    /// Caregiver settings changed, here or from another caregiver. The object is the `FamilyAdminViewController` they belong to.
    static let porchCaregiverChanged = Notification.Name("porch.caregiver.changed")
}

/// Caregiver settings, by what they're about. The bedside has every page but Voice, which it keeps in Display & voice.
/// Caregiver mode on a family phone has the ones kept on the server, and About, and lists the rest as set on the bedside.
enum CaregiverPage: String, CaseIterable {
    case people, calls, dropIn, messages, voice, display, privacy, caregivers, device, about

    /// `voices`: the server offers announcement voices, which a phone chooses on its Voice page.
    static func pages(onBedside: Bool, voices: Bool = false) -> [CaregiverPage] {
        onBedside ? allCases.filter { $0 != .voice } : [.people, .calls, .dropIn, .messages] + (voices ? [.voice] : []) + [.privacy, .caregivers, .about]
    }
    func title(onBedside: Bool) -> String {
        switch self {
        case .people: return onBedside ? "People" : "Family"
        case .calls: return "Calls"
        case .dropIn: return "Drop-in"
        case .messages: return "Messages"
        case .voice: return "Voice"
        case .display: return "Display & voice"
        case .privacy: return "Privacy"
        case .caregivers: return onBedside ? "Caregivers & PIN" : "Caregivers"
        case .device: return UIDevice.current.userInterfaceIdiom == .phone ? "This iPhone" : "This iPad"
        case .about: return "About"
        }
    }
    var symbol: String {
        switch self {
        case .people: return "person.2.fill"
        case .calls: return "phone.fill"
        case .dropIn: return "waveform"
        case .messages: return "envelope.fill"
        case .voice: return "speaker.wave.2.fill"
        case .display: return "sun.and.horizon.fill"
        case .privacy: return "hand.raised.fill"
        case .caregivers: return "lock.fill"
        case .device: return UIDevice.current.userInterfaceIdiom == .phone ? "iphone" : "ipad"
        case .about: return "info.circle.fill"
        }
    }
}

/// Caregiver mode on a bedside iPad: the list of pages beside the one that's open.
final class CaregiverSplitViewController: UISplitViewController, UISplitViewControllerDelegate {
    init(home: FamilyAdminViewController) {
        super.init(style: .doubleColumn)
        delegate = self
        overrideUserInterfaceStyle = .light
        modalPresentationStyle = .fullScreen
        preferredDisplayMode = .oneBesideSecondary
        preferredSplitBehavior = .tile
        displayModeButtonVisibility = .never
        presentsWithGesture = false
        preferredPrimaryColumnWidthFraction = 0.34
        minimumPrimaryColumnWidth = 280
        maximumPrimaryColumnWidth = 360
        home.currentPage = .people
        setViewController(PorchStyle.navigation(home), for: .primary)
        setViewController(PorchStyle.navigation(home.controller(for: .people)), for: .secondary)
    }
    required init?(coder: NSCoder) { fatalError("Use init(home:)") }
    /// A narrow window starts from the list, as on a phone.
    func splitViewController(_ svc: UISplitViewController, topColumnForCollapsingToProposedTopColumn proposedTopColumn: UISplitViewController.Column) -> UISplitViewController.Column { .primary }
}

/// Caregiver mode's home: who this Porch is for, and the settings pages. On a bedside iPad it's the sidebar beside the
/// open page. It also keeps the household as caregiver mode sees it, and makes every change, for the pages it opens.
final class FamilyAdminViewController: CaregiverFormViewController {
    /// Set when caregiver mode was opened from a family phone; nil on the bedside.
    let remote: FamilyCredential?
    private var remoteState: FamilyAdminState?
    /// The bedside's keypad, which only the bedside can change. Nil in caregiver mode on a family phone.
    private(set) var slots: CallSlots?
    /// Saves a changed keypad on the bedside.
    var onSaveSlots: ((CallSlots) throws -> Void)?
    /// The page beside this list, while they're side by side.
    var currentPage: CaregiverPage?
    private let list = UIStackView()
    private var busy = false
    private var appeared = false
    private var locked = false
    private var displayed: FamilyAdminState?
    /// Family photos on this device when the pages were last drawn, so one that finishes downloading is shown.
    private var displayedPhotos: Set<String> = []
    /// The Porch number as the list last showed it, so one that's just been set up is shown.
    private var displayedNumber: String?
    private var wasBeside: Bool?
    private var credential: FamilyCredential? { remote ?? PorchDevice.credential(for: .bedside) }
    var onBedside: Bool { remote == nil }
    var myID: String? { credential?.credential.split(separator: ".").first.map { String($0) } }
    var current: FamilyAdminState? {
        if remote != nil { return remoteState }
        return FamilyCoordinator.shared.state.map { FamilyAdminState(householdName: $0.householdName, dropInEnabled: $0.dropInEnabled, people: $0.people.filter { $0.role == .family }, messagesEnabled: $0.messagesEnabled, messages: $0.messages, texts: $0.texts, phoneDropIns: $0.phoneDropIns, invitations: $0.invitations, callScreening: $0.callScreening, shareAttendance: $0.shareAttendance, everyCall: $0.everyCall, away: $0.away) }
    }
    /// The bedside's name for headings, such as Calls to Mom.
    var lovedOne: String { current?.householdName ?? "your loved one" }
    /// What the bedside is: iPad, or tablet for an Android one.
    var bedsideDevice: String {
        guard remote != nil else { return UIDevice.current.userInterfaceIdiom == .phone ? "iPhone" : "iPad" }
        return snapshot?.people.first { $0.role == .bedside }?.platform == "android" ? "tablet" : "iPad"
    }
    init(remote: FamilyCredential? = nil, state: FamilyAdminState? = nil, slots: CallSlots? = nil) {
        self.remote = remote; remoteState = state
        self.slots = remote == nil ? slots ?? (try? CallSlots.load()) : nil
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("Use init(remote:state:slots:)") }
    override func viewDidLoad() {
        super.viewDidLoad(); title = "Caregiver mode"
        hideKeyboardControl()
        navigationItem.rightBarButtonItem = remote == nil
            ? UIBarButtonItem(title: "Back to clock", style: .done, target: self, action: #selector(backToClock))
            : UIBarButtonItem(title: "Done", style: .done, target: self, action: #selector(leaveCaregiverMode))
        list.axis = .vertical; list.spacing = 24
        form.addArrangedSubview(list)
        NotificationCenter.default.addObserver(self, selector: #selector(familyChanged), name: .porchFamilyChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(returnedToForeground), name: UIApplication.willEnterForegroundNotification, object: nil)
        refresh()
    }
    deinit { NotificationCenter.default.removeObserver(self) }
    @objc private func familyChanged() {
        if let remote {
            // Polls every few seconds: withdrawn approval, a removed device or the idle timeout locks right away.
            let link = FamilyCoordinator.shared.link(for: remote)
            if link?.accessRemoved == true || link?.state?.me.caregiver == false {
                lock(FamilyServiceError(message: "Caregiver mode is no longer available on this phone.", status: 403))
            } else if !RemoteCaregiverSession.shared.isActive { lock(nil) }
            // A poll is not a reason to redraw. A photo that just finished downloading is: the open
            // person page and the people list both start that download and otherwise keep the placeholder.
            else if !busy, displayedPhotos != photosOnHand() || displayedNumber != numberSummary() { refresh() }
            return
        }
        guard !busy else { return }
        if displayed != current || displayedPhotos != photosOnHand() || displayedNumber != numberSummary() { refresh() }
    }
    @objc private func returnedToForeground() { if remote != nil && !RemoteCaregiverSession.shared.isActive { lock(nil) } }
    @objc private func leaveCaregiverMode() { RemoteCaregiverSession.shared.end(); navigationController?.popToRootViewController(animated: true) }
    @objc private func backToClock() { view.endEditing(true); dismiss(animated: true) }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if remote == nil && PorchDevice.credential(for: .bedside) != nil { refresh() }
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        #if DEBUG
        preview()
        #endif
        guard remote != nil else { return }
        guard RemoteCaregiverSession.shared.isActive else { lock(nil); return }
        // The unlock already returned fresh details; later returns (from an invitation) reload them.
        if appeared || remoteState == nil { Task { await self.perform("verifyPIN") } }
        appeared = true
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if remote != nil && isMovingFromParent { RemoteCaregiverSession.shared.end() }
    }
    /// Marks the open page only while it's beside this list.
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        if wasBeside != isBeside { renderList() }
    }
    private var isBeside: Bool { splitViewController.map { !$0.isCollapsed } == true }
    /// Ends a phone's caregiver session and returns to family mode.
    private func lock(_ error: Error?) {
        RemoteCaregiverSession.shared.end()
        guard !locked, let navigation = navigationController, let home = navigation.viewControllers.first else { return }
        locked = true
        CATransaction.begin()
        CATransaction.setCompletionBlock { if let error { showPorchError(error, on: home) } }
        navigation.popToRootViewController(animated: true)
        CATransaction.commit()
    }
    private func photosOnHand() -> Set<String> {
        Set((current?.people ?? []).compactMap(\.photoID).filter { FamilyPhotos.shared.store.contains($0) })
    }
    /// Redraws this list and every open page.
    func refresh() {
        displayed = current
        displayedPhotos = photosOnHand()
        displayedNumber = numberSummary()
        // Shows family members' current names and photos on their keys. Saving the keypad keeps them.
        if remote == nil, var updated = slots, let state = FamilyCoordinator.shared.state { try? updated.reconcile(with: state); slots = updated }
        renderList()
        NotificationCenter.default.post(name: .porchCaregiverChanged, object: self)
    }
    /// Takes the household as the server returned it with a change made on another screen.
    func adopt(_ state: FamilyAdminState?) {
        if remote != nil, let state { remoteState = state }
        refresh()
    }
    private func renderList() {
        wasBeside = isBeside
        list.arrangedSubviews.forEach { list.removeArrangedSubview($0); $0.removeFromSuperview() }
        // This iPad's own settings work before setup finishes; family settings need it.
        if credential == nil { list.addArrangedSubview(PorchStyle.label("Go back to the clock and open caregiver mode to finish setup.")) }
        let state = current
        let name = state?.householdName ?? "Your loved one"
        let household = PorchListRow([Self.avatar(name, size: 52), PorchStyle.label(name, size: 20, color: PorchStyle.ink, weight: .semibold)],
                                     label: "\(name). Change the name family see") { [weak self] in
            guard let self else { return }
            self.show(HouseholdNameViewController(admin: self))
        }
        household.accessibilityIdentifier = "caregiver.household"
        list.addArrangedSubview(group(rows: [household] + (numberRow().map { [$0] } ?? [])))
        let rows = CaregiverPage.pages(onBedside: onBedside, voices: state?.speech != nil).map { page -> UIView in
            let row = linkRow(page.title(onBedside: onBedside), value: value(for: page, state), symbol: page.symbol,
                              valueColor: page == .dropIn && state?.dropInChoice == .everyCall ? PorchStyle.danger : nil) { [weak self] in self?.open(page) }
            row.accessibilityIdentifier = "caregiver.page.\(page.rawValue)"
            row.isCurrent = isBeside && page == currentPage
            return row
        }
        list.addArrangedSubview(group(rows: rows))
        guard remote != nil else { return }
        let bedsideOnly = ["Keypad", "Display & voice", "Caregiver PIN"].map { title -> UIView in
            let lock = UIImageView(image: UIImage(systemName: "lock.fill")); lock.tintColor = PorchStyle.secondary
            lock.contentMode = .scaleAspectFit
            lock.setContentHuggingPriority(.required, for: .horizontal)
            lock.widthAnchor.constraint(equalToConstant: 26).isActive = true
            let row = listRow([lock, PorchStyle.label(title, size: 18)])
            row.isAccessibilityElement = true; row.accessibilityLabel = "\(title), set on the bedside iPad"
            return row
        }
        list.addArrangedSubview(group("On the bedside iPad", rows: bedsideOnly))
    }
    private var snapshot: FamilySnapshot? { remote.map { FamilyCoordinator.shared.state(for: $0) } ?? FamilyCoordinator.shared.state }
    /// The household's Porch number, or how getting one is going.
    private func numberSummary() -> String? {
        guard let snapshot else { return nil }
        if let number = snapshot.porchNumber { return PorchNumber.display(number) }
        // A setup that stopped before the number step finishes it from here.
        guard let setUp = snapshot.phoneSetup else { return onBedside ? "Not set up" : nil }
        // Only the bedside can choose; number actions run as the iPad.
        return setUp.needsChoice == true ? (onBedside ? "Choose an area code" : "Choose an area code on the iPad") : "Getting it…"
    }
    /// Who can call the household on its own number, with the number under its heading so it fits beside the pages. On
    /// the bedside, a number that isn't ready opens the number screen, where another area code can be tried.
    private func numberRow() -> UIView? {
        guard let summary = numberSummary() else { return nil }
        let icon = UIImageView(image: UIImage(systemName: "phone.fill")); icon.tintColor = PorchStyle.accent
        icon.contentMode = .scaleAspectFit
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.widthAnchor.constraint(equalToConstant: 26).isActive = true
        let value = PorchStyle.label(summary, size: 18, color: PorchStyle.ink, weight: .semibold)
        // A number stays on one line; what's happening with one that isn't ready can wrap.
        if snapshot?.porchNumber != nil { value.numberOfLines = 1; value.adjustsFontSizeToFitWidth = true; value.minimumScaleFactor = 0.7 }
        let text = UIStackView(arrangedSubviews: [PorchStyle.label("Porch number", size: 15), value])
        text.axis = .vertical; text.spacing = 2
        let row: UIView
        if snapshot?.porchNumber == nil, onBedside {
            row = PorchListRow([icon, text], label: "Porch number, \(summary)") { [weak self] in self?.openNumber() }
        } else {
            row = listRow([icon, text]); row.isAccessibilityElement = true; row.accessibilityLabel = "Porch number, \(summary)"
        }
        row.accessibilityIdentifier = "caregiver.porchNumber"
        return row
    }
    private func openNumber() {
        let screen = SetupNumberViewController(BedsideSetup())
        screen.onContinue = { [weak screen] in screen?.navigationController?.popViewController(animated: true) }
        show(screen)
    }
    /// What a page is set to, beside its name.
    private func value(for page: CaregiverPage, _ state: FamilyAdminState?) -> String? {
        guard let state else { return nil }
        switch page {
        case .people: return state.people.isEmpty ? nil : "\(state.people.count)"
        case .dropIn:
            switch state.dropInChoice { case .off: return "Off"; case .approved: return "On"; case .everyCall: return "Every call" }
        case .messages:
            let texts = state.texts ?? [], waiting = (state.messages ?? []).count + texts.count
            let held = (state.messages ?? []).filter { $0.held == true }.count + texts.filter(\.held).count
            return held > 0 ? "\(held) need\(held == 1 ? "s" : "") OK" : waiting > 0 ? "\(waiting) waiting" : state.messagesEnabled == false ? "Off" : nil
        case .caregivers:
            let count = state.people.filter { $0.caregiver == true }.count
            return count == 0 ? nil : "\(count)"
        case .voice:
            // The chosen voice's name; one of a family voice is theirs.
            guard let choices = state.announcementVoices else { return nil }
            guard let selected = choices.selected else { return "Built-in" }
            return choices.voices.first { $0.id == selected }?.name
        case .calls, .display, .privacy, .device, .about: return nil
        }
    }
    func controller(for page: CaregiverPage) -> UIViewController {
        switch page {
        case .people: return PeopleSettingsViewController(admin: self)
        case .calls: return CallSettingsViewController(admin: self)
        case .dropIn: return DropInSettingsViewController(admin: self)
        case .messages: return MessageSettingsViewController(admin: self)
        case .voice: return VoiceSettingsViewController(admin: self)
        case .display: return BedsideDisplaySettingsViewController()
        case .privacy: return PrivacySettingsViewController(admin: self)
        case .caregivers: return CaregiverAccessViewController(admin: self)
        case .device: return DeviceSettingsViewController()
        case .about: return AboutViewController()
        }
    }
    /// Shows a page beside this list on a wide iPad, or on its own otherwise.
    func open(_ page: CaregiverPage) {
        let controller = controller(for: page)
        if let split = splitViewController {
            currentPage = page; renderList()
            split.setViewController(PorchStyle.navigation(controller), for: .secondary)
            if split.isCollapsed { split.show(.secondary) }
        } else { navigationController?.pushViewController(controller, animated: true) }
    }
    /// Opens a screen over the page beside this list, or from this list on a phone.
    func show(_ controller: UIViewController) {
        if let split = splitViewController, let detail = split.viewController(for: .secondary) as? UINavigationController ?? split.viewController(for: .secondary)?.navigationController {
            detail.pushViewController(controller, animated: true)
            if split.isCollapsed { split.show(.secondary) }
        } else { navigationController?.pushViewController(controller, animated: true) }
    }
    #if DEBUG
    private var previewed = false
    private func preview() {
        guard !previewed else { return }
        previewed = true
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "--preview-caregiver-page"), args.indices.contains(index + 1), let page = CaregiverPage(rawValue: args[index + 1]) { open(page) }
        if let index = args.firstIndex(of: "--preview-caregiver-key"), args.indices.contains(index + 1), let digit = CallSlots.digit(forSymbol: args[index + 1]) {
            if let group = slots?.group(for: digit) { show(GroupKeyViewController(admin: self, draft: GroupKeyDraft(key: digit, existing: group))) }
            else { show(PersonViewController(admin: self, slot: digit)) }
        }
        if args.contains("--preview-family-person"), let person = current?.people.first { show(PersonViewController(admin: self, memberID: person.id)) }
    }
    #endif

    // MARK: Keypad

    /// Changes the keypad and saves it, keeping family members' current names and photos on their keys.
    func saveSlots(_ change: (inout CallSlots) throws -> Void) throws {
        guard var updated = slots else { return }
        try change(&updated)
        // Invites may be accepted while the caregiver is editing.
        if let state = FamilyCoordinator.shared.state { try updated.reconcile(with: state) }
        try onSaveSlots?(updated)
        slots = updated
        refresh()
    }
    /// The key that calls this family member, if any.
    func key(for person: FamilyPerson) -> Int? {
        CallSlots.digits.first { digit in slots?.contact(for: digit).map { Self.contact($0, isFor: person) } == true }
    }
    static func contact(_ contact: CallContact, isFor person: FamilyPerson) -> Bool {
        (contact.invitationID != nil && contact.invitationID == person.invitationID) || (contact.familyMemberID != nil && contact.familyMemberID == person.id)
    }

    // MARK: Changes

    /// Where an error shows: over whatever caregiver screen is open.
    private var presenter: UIViewController {
        var top: UIViewController = splitViewController ?? navigationController ?? self
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
    func showError(_ error: Error) { showPorchError(error, on: presenter) }
    func requestMedia(video: Bool) async -> Bool {
        let microphone = await AVCaptureDevice.requestAccess(for: .audio)
        let camera = video ? await AVCaptureDevice.requestAccess(for: .video) : true
        guard microphone && camera else {
            showError(FamilyServiceError(message: "Allow microphone\(video ? " and camera" : "") access in iPad Settings before enabling drop-in.", status: 403))
            return false
        }
        return true
    }
    /// The PIN for the next caregiver request; nil (and locked) once a phone's caregiver session has ended.
    func caregiverPIN() -> String? {
        guard remote != nil else { return NativeCallSettings.caregiverCode }
        guard let active = RemoteCaregiverSession.shared.activePIN else { lock(nil); return nil }
        return active
    }
    /// Makes a change with the caregiver PIN. `typedPIN` is one the caregiver just entered again, such as to let every
    /// call drop in; it's sent instead of the one caregiver mode keeps, and a wrong one is only shown, not locked out.
    /// Too many tries still ends a phone's session, as it does anywhere else.
    @discardableResult func perform(_ action: String, _ values: [String: Any] = [:], typedPIN: String? = nil) async -> Bool {
        do { return try await request(action, values, typedPIN: typedPIN) != nil }
        catch { showError(error); return false }
    }
    /// Makes a change as `perform` does, but returns the server's response and leaves a failure for the page to show,
    /// such as beside the voice it was about. Nil when nothing was sent: another change is still going, or caregiver
    /// mode just locked (and said why). `timeout` is for actions that wait on another service, such as making a voice.
    func request(_ action: String, _ values: [String: Any] = [:], typedPIN: String? = nil, timeout: TimeInterval = 12) async throws -> FamilyResponse? {
        guard !busy, let credential, let kept = caregiverPIN() else { return nil }
        busy = true; defer { busy = false }
        do {
            let response = try await FamilyService(credential).send(action, values, pin: typedPIN ?? kept, timeout: timeout)
            FamilyCoordinator.shared.update(response)
            if let admin = response.admin { remoteState = admin }
            refresh()
            return response
        } catch {
            // A changed PIN, withdrawn approval or lockout ends a phone's caregiver session. A PIN just typed wrong doesn't.
            // (The server answers an action's own daily limit with 409, not 429, so it shows like any other answer.)
            let ends: Set<Int> = typedPIN != nil ? [401, 429] : [401, 403, 429]
            if remote != nil, let failure = error as? FamilyServiceError, ends.contains(failure.status) { lock(error); return nil }
            refresh()
            throw error
        }
    }
    /// Ends Away, so calls ring the bedside again. The server answers without caregiver details, since the person taking
    /// the calls can end it too, so a phone's copy of them forgets it here.
    @discardableResult func endAway() async -> Bool {
        do {
            guard try await request("endAway") != nil else { return false }
            if remote != nil { remoteState?.away = nil; refresh() }
            return true
        } catch { showError(error); return false }
    }
    /// Uploads a photo a caregiver chose for a family member, then shows it in place of theirs.
    @discardableResult func chooseOverridePhoto(_ data: Data, for memberID: String) async -> Bool {
        guard !busy, let credential, let pin = caregiverPIN() else { return false }
        busy = true
        let photo: [String: String]
        do { photo = try await FamilyPhotos.shared.upload(data, action: "overridePhotoUpload", values: ["memberID": memberID], credential: credential, pin: pin); busy = false }
        catch {
            busy = false
            if remote != nil, let failure = error as? FamilyServiceError, [401, 403, 429].contains(failure.status) { lock(error) }
            else { showError(error) }
            return false
        }
        return await perform("setMemberOverride", ["memberID": memberID, "photo": photo])
    }
    /// The bedside downloads everyone's photo itself; a caregiver's phone fetches one when it's shown.
    func loadPhoto(of person: FamilyPerson) {
        guard let remote, let id = person.photoID, !FamilyPhotos.shared.store.contains(id), let pin = RemoteCaregiverSession.shared.activePIN else { return }
        FamilyPhotos.shared.load(id, action: "caregiverProfilePhoto", values: ["memberID": person.id], credential: remote, pin: pin)
    }
    func inviteScreen() -> FamilyInviteViewController {
        let invite = FamilyInviteViewController(); invite.remote = remote
        invite.onAdminChanged = { [weak self] admin in self?.adopt(admin) }
        return invite
    }
    func phoneDropInScreen() -> PhoneDropInViewController {
        let approve = PhoneDropInViewController(); approve.remote = remote
        approve.onSaved = { [weak self] admin in self?.adopt(admin) }
        return approve
    }

    // MARK: Shared views

    /// Keeps a short trailing label or button on one line at its natural width.
    static func singleLine<View: UIView>(_ view: View) -> View {
        (view as? UILabel)?.numberOfLines = 1
        (view as? UIButton)?.titleLabel?.numberOfLines = 1
        view.setContentHuggingPriority(.required, for: .horizontal)
        view.setContentCompressionResistancePriority(.required, for: .horizontal)
        return view
    }
    /// Their photo, or initials, in a fixed circle. It never stretches, so a row's text column takes the spare width.
    /// Up to two initials, from words that start with a letter: "Ethan & David" is "ED".
    static func initials(_ name: String) -> String {
        name.split(separator: " ").filter { $0.first?.isLetter == true }.prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
    static func avatar(_ name: String, photo: Data? = nil, size: CGFloat = 44) -> UIView {
        let initials = initials(name)
        let badge = circle(size: size)
        if let image = RecipientAppearance.photo(photo) {
            let view = UIImageView(image: image)
            view.contentMode = .scaleAspectFill; view.clipsToBounds = true; view.layer.cornerRadius = size / 2
            view.translatesAutoresizingMaskIntoConstraints = false
            badge.addSubview(view)
            NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: badge.leadingAnchor), view.trailingAnchor.constraint(equalTo: badge.trailingAnchor),
                                         view.topAnchor.constraint(equalTo: badge.topAnchor), view.bottomAnchor.constraint(equalTo: badge.bottomAnchor)])
            return badge
        }
        let label = UILabel()
        label.text = initials
        label.font = PorchFonts.sans(size * 0.36, weight: .semibold)
        label.textColor = PorchStyle.ink
        center(label, in: badge)
        return badge
    }
    /// A symbol in the same circle, for a key with a control on it.
    static func symbolBadge(_ symbol: String, size: CGFloat = 44, empty: Bool = false) -> UIView {
        let badge = circle(size: size)
        if empty { badge.backgroundColor = nil; badge.layer.borderWidth = 1.5; badge.layer.borderColor = PorchStyle.border.cgColor }
        let icon = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.38, weight: .semibold)))
        icon.tintColor = empty ? PorchStyle.secondary : PorchStyle.accent
        center(icon, in: badge)
        return badge
    }
    static func circle(size: CGFloat) -> UIView {
        let circle = UIView()
        // Honey, as a placeholder photo on the website and on Android.
        circle.backgroundColor = PorchStyle.honey
        circle.layer.cornerRadius = size / 2
        circle.isAccessibilityElement = false
        NSLayoutConstraint.activate([circle.widthAnchor.constraint(equalToConstant: size), circle.heightAnchor.constraint(equalToConstant: size)])
        circle.setContentHuggingPriority(.required, for: .horizontal)
        return circle
    }
    static func center(_ view: UIView, in circle: UIView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        circle.addSubview(view)
        NSLayoutConstraint.activate([view.centerXAnchor.constraint(equalTo: circle.centerXAnchor), view.centerYAnchor.constraint(equalTo: circle.centerYAnchor)])
    }
    /// A name over one or two lines about it, for list rows.
    static func text(_ title: String, _ details: [String?], titleColor: UIColor = PorchStyle.ink) -> UIStackView {
        let text = UIStackView(arrangedSubviews: [PorchStyle.label(title, size: 18, color: titleColor, weight: .medium)] + details.compactMap { $0 }.map { PorchStyle.label($0, size: 15) })
        text.axis = .vertical; text.spacing = 2
        return text
    }
}

extension FamilyPerson {
    var status: String { doNotDisturb == true ? "Do Not Disturb is on" : online ? "Porch is open on their device" : canReceiveCalls == true ? "Porch calls can ring while their device is locked" : "Their device is offline" }
    var shortStatus: String { doNotDisturb == true ? "Do Not Disturb" : online ? "Porch is open" : canReceiveCalls == true ? "Can ring while locked" : "Offline" }
    var dropInModes: String? {
        permissions.audio && permissions.video ? "Audio and video" : permissions.audio ? "Audio" : permissions.video ? "Video" : nil
    }
    /// A one-line summary for the family list; nil when they can only make ordinary calls.
    var access: String? {
        let parts = [dropInModes.map { "\($0) drop-in" }, caregiver == true ? "Caregiver" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    var firstName: String { name.split(separator: " ").first.map(String.init) ?? name }
}

/// One page of caregiver settings. It's redrawn after every change, made here or by another caregiver.
class CaregiverPageViewController: CaregiverFormViewController {
    private(set) weak var admin: FamilyAdminViewController?
    let content = UIStackView()
    init(admin: FamilyAdminViewController) { self.admin = admin; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("Use init(admin:)") }
    override func viewDidLoad() {
        super.viewDidLoad()
        hideKeyboardControl()
        content.axis = .vertical; content.spacing = 28
        form.addArrangedSubview(content)
        NotificationCenter.default.addObserver(self, selector: #selector(changed), name: .porchCaregiverChanged, object: admin)
        render()
    }
    deinit { NotificationCenter.default.removeObserver(self) }
    @objc private func changed() { render() }
    func render() {
        guard isViewLoaded else { return }
        content.arrangedSubviews.forEach { content.removeArrangedSubview($0); $0.removeFromSuperview() }
        guard let admin else { return }
        build(admin, admin.current)
    }
    /// Adds this page's settings to `content`.
    func build(_ admin: FamilyAdminViewController, _ state: FamilyAdminState?) {}
    /// A line under the page title that says what the page is about.
    func introduction(_ text: String) -> UILabel { PorchStyle.label(text, size: 17) }
    func push(_ controller: UIViewController) { navigationController?.pushViewController(controller, animated: true) }
}

/// The name family see for the bedside, such as Mom.
final class HouseholdNameViewController: CaregiverFormViewController {
    private weak var admin: FamilyAdminViewController?
    private let name = UITextField()
    init(admin: FamilyAdminViewController) { self.admin = admin; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("Use init(admin:)") }
    override func viewDidLoad() {
        super.viewDidLoad(); title = "Name"
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Save", style: .done, target: self, action: #selector(save))
        name.text = admin?.current?.householdName
        name.accessibilityIdentifier = "caregiver.householdName"
        form.addArrangedSubview(field(name, title: "Who is this Porch for?", placeholder: "Your loved one"))
        // `field` resets capitalization. The name family see is capitalized word by word.
        name.autocapitalizationType = .words
    }
    @objc private func save() {
        view.endEditing(true)
        guard let admin else { return }
        navigationItem.rightBarButtonItem?.isEnabled = false
        Task {
            defer { self.navigationItem.rightBarButtonItem?.isEnabled = true }
            if await admin.perform("setHouseholdName", ["name": self.name.text ?? ""]) { self.finishSave() }
        }
    }
}

/// Who's on the keypad and who's in the family. On a family phone, just the family.
final class PeopleSettingsViewController: CaregiverPageViewController {
    override func viewDidLoad() { super.viewDidLoad(); title = admin?.onBedside == false ? "Family" : "People" }
    override func build(_ admin: FamilyAdminViewController, _ state: FamilyAdminState?) {
        if let slots = admin.slots {
            let keypad = UIStackView(arrangedSubviews: heading("Keypad") + [grid(slots, admin: admin)])
            keypad.axis = .vertical; keypad.spacing = 10
            content.addArrangedSubview(keypad)
        }
        content.addArrangedSubview(familyGroup(admin, state))
    }
    /// The keypad as it's laid out: 1 2 3, 4 5 6, 7 8 9, * 0 #.
    private func grid(_ slots: CallSlots, admin: FamilyAdminViewController) -> UIView {
        let order = [1, 2, 3, 4, 5, 6, 7, 8, 9, CallSlots.star, 0, CallSlots.pound]
        let grid = UIStackView(); grid.axis = .vertical; grid.spacing = 10
        for start in stride(from: 0, to: order.count, by: 3) {
            let row = UIStackView(arrangedSubviews: order[start..<start + 3].map { tile($0, slots: slots, admin: admin) })
            row.spacing = 10; row.distribution = .fillEqually; row.alignment = .fill
            grid.addArrangedSubview(row)
        }
        return grid
    }
    private func tile(_ digit: Int, slots: CallSlots, admin: FamilyAdminViewController) -> UIView {
        let key = CallSlots.symbol(for: digit)
        let action = slots.action(for: digit) ?? .unassigned
        let contact = slots.contact(for: digit)
        let groupKey = slots.group(for: digit)
        let title: String, detail: String?, badge: UIView
        switch action {
        case .group:
            title = groupKey?.name ?? ""
            badge = FamilyAdminViewController.avatar(title, photo: groupKey.flatMap { $0.photoData ?? RecipientAppearance.groupPhoto($0) })
            // Someone who has left Porch can't be rung: the caregiver chooses again.
            let people = admin.current?.people
            let missing = groupKey?.memberIDs.contains { id in people.map { !$0.contains { $0.id == id } } ?? false } ?? true
            detail = missing ? "Finish setup" : groupKey?.mode == .voice ? "Group · Voice" : "Group · Video"
        case .person:
            title = contact?.name ?? ""
            badge = FamilyAdminViewController.avatar(contact?.name ?? key, photo: contact?.photoData)
            detail = contact.map { self.detail(for: $0, state: admin.current) }
        case .unassigned: title = "Add"; detail = nil; badge = FamilyAdminViewController.symbolBadge("plus", empty: true)
        case .callControl: title = "Answer / hang up"; detail = "Hold to decline"; badge = FamilyAdminViewController.symbolBadge("phone.fill")
        case .toggleVideo: title = "Video on / off"; detail = nil; badge = FamilyAdminViewController.symbolBadge("video.fill")
        case .messages: title = "Messages"; detail = nil; badge = FamilyAdminViewController.symbolBadge("envelope.fill")
        }
        let tile = KeypadTile(key: key, title: title, detail: detail, badge: badge, empty: action == .unassigned) { [weak self, weak admin] in
            guard let self, let admin else { return }
            if action == .person, contact != nil { self.push(PersonViewController(admin: admin, slot: digit)); return }
            if let groupKey { self.push(GroupKeyViewController(admin: admin, draft: GroupKeyDraft(key: digit, existing: groupKey))); return }
            // An empty key asks who goes on it. A key with a control on it can change what it does, or take someone.
            if action == .unassigned { self.push(AddWhoViewController(admin: admin, draft: AddSomeoneDraft(key: digit, fromKeyTile: true))); return }
            self.push(KeyActionViewController(admin: admin, key: digit, offersSomeone: true))
        }
        tile.accessibilityIdentifier = "keypad.key.\(key)"
        tile.accessibilityLabel = "Key \(key), \(contact?.name ?? groupKey?.name ?? action.title)"
        tile.accessibilityValue = detail
        return tile
    }
    private func detail(for contact: CallContact, state: FamilyAdminState?) -> String {
        guard let call = contact.nativeCall else { return "Finish setup" }
        let mode = call.mode == .video ? "Video" : "Voice"
        if contact.familyMemberID != nil, state?.people.contains(where: { $0.id == contact.familyMemberID }) != false { return "Porch app · \(mode)" }
        if let invitation = contact.invitationID, state?.invitations?.contains(where: { $0.id == invitation }) == true { return "Invite sent" }
        return contact.phoneNumber == nil ? "Finish setup" : "Phone"
    }
    /// Everyone with access and everyone invited, so a pending invitation sits beside the people it will join.
    private func familyGroup(_ admin: FamilyAdminViewController, _ state: FamilyAdminState?) -> UIView {
        var rows: [UIView] = (state?.people ?? []).map { person in
            let name = person.id == admin.myID ? "\(person.name) (this phone)" : person.name
            let access = person.access ?? "Calls only"
            let photo = FamilyPhotos.shared.data(for: person.photoID)
            if photo == nil { admin.loadPhoto(of: person) }
            var views: [UIView] = [FamilyAdminViewController.avatar(person.name, photo: photo), FamilyAdminViewController.text(name, ["\(person.shortStatus) · \(access)"])]
            let key = admin.key(for: person).map { CallSlots.symbol(for: $0) }
            if let key { views.append(FamilyAdminViewController.singleLine(PorchStyle.label("Key \(key)", size: 15))) }
            let row = PorchListRow(views, label: "\(name). \(person.shortStatus). \(access)." + (key.map { " Key \($0)." } ?? "")) { [weak self, weak admin] in
                guard let self, let admin else { return }
                self.push(PersonViewController(admin: admin, memberID: person.id))
            }
            row.accessibilityIdentifier = "family.person.\(person.id)"
            return row
        }
        // Invitations last a day, so the expiry needs its day ("Tomorrow, 3:14 PM").
        let time = DateFormatter(); time.dateStyle = .short; time.timeStyle = .short; time.doesRelativeDateFormatting = true
        rows += (state?.invitations ?? []).map { invitation in
            let name = invitation.name ?? "Invitation"
            let clock = FamilyAdminViewController.symbolBadge("clock", empty: true)
            let text = FamilyAdminViewController.text(name, ["Invited · expires \(time.string(from: Date(timeIntervalSince1970: invitation.expiresAt)))"])
            let cancel = PorchStyle.button("Cancel", filled: false)
            cancel.configuration?.baseForegroundColor = .systemRed
            cancel.configuration?.contentInsets = .init(top: 10, leading: 12, bottom: 10, trailing: 4)
            cancel.accessibilityLabel = "Cancel invitation for \(name)"
            cancel.addAction(UIAction { [weak admin] _ in Task { await admin?.perform("cancelInvite", ["inviteID": invitation.id]) } }, for: .touchUpInside)
            let invited = UIStackView(arrangedSubviews: [clock, text]); invited.alignment = .center; invited.spacing = 12
            return listRow(invited, trailing: FamilyAdminViewController.singleLine(cancel))
        }
        // The bedside adds someone step by step, onto the first free key. A phone, which can't change the keypad, invites.
        if admin.onBedside, admin.slots != nil {
            let add = actionRow("Add someone", symbol: "person.badge.plus") { [weak self, weak admin] in
                guard let self, let admin else { return }
                self.push(AddWhoViewController(admin: admin, draft: AddSomeoneDraft(key: admin.slots.flatMap(AddSomeoneDraft.firstFreeKey), fromKeyTile: false)))
            }
            add.accessibilityIdentifier = "family.addSomeone"
            rows.append(add)
        } else {
            rows.append(actionRow("Invite someone", symbol: "person.badge.plus") { [weak self, weak admin] in
                guard let self, let admin else { return }
                self.push(admin.inviteScreen())
            })
        }
        return group(admin.slots == nil ? nil : "Family on Porch", rows: rows)
    }
}

/// One key on the People page's keypad: what it does, or who it calls.
final class KeypadTile: UIControl {
    init(key: String, title: String, detail: String?, badge: UIView, empty: Bool, action: @escaping () -> Void) {
        super.init(frame: .zero)
        backgroundColor = empty ? nil : PorchStyle.surface
        layer.cornerRadius = 16
        if empty { layer.borderWidth = 1.5; layer.borderColor = PorchStyle.border.cgColor }
        let number = PorchStyle.label(key, size: 17, color: PorchStyle.accent, weight: .bold)
        number.numberOfLines = 1
        let name = PorchStyle.label(title, size: 16, color: empty ? PorchStyle.secondary : PorchStyle.ink, weight: .medium)
        name.textAlignment = .center; name.numberOfLines = 2
        let views: [UIView] = [badge, name] + (detail.map { text -> [UIView] in
            let label = PorchStyle.label(text, size: 13); label.textAlignment = .center; label.numberOfLines = 2; return [label]
        } ?? [])
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = .vertical; stack.alignment = .center; stack.spacing = 6
        for view in [number, stack] { view.isUserInteractionEnabled = false; view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        NSLayoutConstraint.activate([
            number.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            number.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.topAnchor.constraint(equalTo: number.bottomAnchor, constant: 2),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -12),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 150),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        addAction(UIAction { _ in action() }, for: .touchUpInside)
    }
    required init?(coder: NSCoder) { fatalError("Use init(key:title:detail:badge:empty:action:)") }
    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }
}

/// Who can drop in: no one, the people and numbers caregivers approve, or every call. Every call asks for the PIN again.
final class DropInSettingsViewController: CaregiverPageViewController {
    override func viewDidLoad() { super.viewDidLoad(); title = "Drop-in" }
    override func build(_ admin: FamilyAdminViewController, _ state: FamilyAdminState?) {
        let choice = state?.dropInChoice
        let people = state?.people ?? []
        // Every call lets anyone drop in with video, so the iPad needs its camera too.
        let video = choice == .everyCall || people.contains { $0.permissions.video }
        var rows: [UIView] = DropInChoice.allCases.map { option in
            choiceRow(option, chosen: option == choice, state: state, enabled: state != nil) { [weak self, weak admin] in
                guard let self, let admin, option != admin.current?.dropInChoice else { return }
                self.choose(option, admin)
            }
        }
        // A drop-in answers on this iPad, so it needs the microphone and, for video, the camera.
        if admin.onBedside, choice != .off, AVCaptureDevice.authorizationStatus(for: .audio) == .denied || (video && AVCaptureDevice.authorizationStatus(for: .video) == .denied) {
            rows.append(listRow([PorchStyle.label("Allow the microphone\(video ? " and camera" : "") in Settings → Porch, or drop-ins can't connect.", size: 16, color: .systemRed)]))
        }
        let choices = group("Who can drop in?", rows: rows)
        choices.accessibilityIdentifier = "dropIn.choices"
        content.addArrangedSubview(choices)
        let ink = choice == .approved ? PorchStyle.ink : PorchStyle.secondary
        var can: [UIView] = people.filter { $0.permissions.audio || $0.permissions.video }.map { person in
            let modes = person.dropInModes ?? ""
            return PorchListRow([FamilyAdminViewController.avatar(person.name, photo: FamilyPhotos.shared.data(for: person.photoID), size: 36),
                                 FamilyAdminViewController.text(person.name, [modes], titleColor: ink)],
                                label: "\(person.name), Porch app, \(modes)") { [weak self, weak admin] in
                guard let self, let admin else { return }
                self.push(PersonViewController.dropInScreen(admin: admin, memberID: person.id))
            }
        }
        can += (state?.phoneDropIns ?? []).map { approval in
            let remove = PorchStyle.button("Remove", symbol: "minus.circle", filled: false)
            remove.configuration?.baseForegroundColor = .systemRed
            remove.configuration?.contentInsets = .init(top: 10, leading: 12, bottom: 10, trailing: 4)
            remove.accessibilityLabel = "Remove phone drop-in for \(approval.name)"
            remove.addAction(UIAction { [weak admin] _ in
                Task { await admin?.perform("setPhoneDropIn", ["number": approval.number, "enabled": false]) }
            }, for: .touchUpInside)
            let phone = FamilyAdminViewController.symbolBadge("phone.fill", size: 36)
            let text = UIStackView(arrangedSubviews: [phone, FamilyAdminViewController.text(approval.name, ["\(PhoneNumberNormalization.display(approval.number)) · By phone"], titleColor: ink)])
            text.alignment = .center; text.spacing = 12
            return listRow(text, trailing: FamilyAdminViewController.singleLine(remove))
        }
        if can.isEmpty { can.append(listRow([PorchStyle.label("No one yet.", size: 16)])) }
        can.append(actionRow("Add a phone number", symbol: "phone.badge.plus") { [weak self, weak admin] in
            guard let self, let admin else { return }
            self.push(admin.phoneDropInScreen())
        })
        // While every call drops in, these approvals wait for it to be turned off.
        content.addArrangedSubview(group(choice == .everyCall ? "Saved approvals" : "Can drop in", rows: can))
        let cannot = people.filter { !$0.permissions.audio && !$0.permissions.video }.map { person -> UIView in
            let off = FamilyAdminViewController.singleLine(PorchStyle.label("Off", size: 17))
            return PorchListRow([FamilyAdminViewController.avatar(person.name, photo: FamilyPhotos.shared.data(for: person.photoID), size: 36),
                                 FamilyAdminViewController.text(person.name, []), off],
                                label: "\(person.name), can't drop in") { [weak self, weak admin] in
                guard let self, let admin else { return }
                self.push(PersonViewController.dropInScreen(admin: admin, memberID: person.id))
            }
        }
        if !cannot.isEmpty { content.addArrangedSubview(group("Can't drop in", rows: cannot)) }
    }
    /// One answer: its name, and a checkmark on the one in force. Every call also says when it was turned on, or that it
    /// needs the PIN, and when chosen, is red.
    private func choiceRow(_ option: DropInChoice, chosen: Bool, state: FamilyAdminState?, enabled: Bool, action: @escaping () -> Void) -> UIView {
        let red = option == .everyCall && chosen
        let title: String, detail: UIView?
        switch option {
        case .off: title = "No one"; detail = nil
        case .approved: title = "People you approve"; detail = nil
        case .everyCall:
            title = "Every call"
            if chosen, let on = state?.everyCall, let admin {
                detail = PorchStyle.label("On · \(on.who(bedsideDevice: admin.bedsideDevice)), \(Self.time(on.at))", size: 15, color: Self.darkRed)
            } else {
                let lock = UIImageView(image: UIImage(systemName: "lock.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)))
                lock.tintColor = PorchStyle.secondary
                lock.setContentHuggingPriority(.required, for: .horizontal)
                let line = UIStackView(arrangedSubviews: [lock, PorchStyle.label("Needs the PIN", size: 15)])
                line.spacing = 5; line.alignment = .center
                detail = line
            }
        }
        let text = UIStackView(arrangedSubviews: [PorchStyle.label(title, size: 18, color: red ? Self.darkRed : PorchStyle.ink, weight: red ? .bold : .regular)] + (detail.map { [$0] } ?? []))
        text.axis = .vertical; text.spacing = 2; text.alignment = .leading
        let check = UIImageView(image: chosen ? UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .bold)) : nil)
        check.tintColor = red ? PorchStyle.danger : PorchStyle.accent
        check.contentMode = .center
        check.widthAnchor.constraint(equalToConstant: 24).isActive = true
        let accessibilityDetail = option == .everyCall && !chosen ? "Needs the PIN" : (detail as? UILabel)?.text
        let row = PorchListRow([text, check], label: [title, accessibilityDetail].compactMap { $0 }.joined(separator: ", "), chevron: false, action: action)
        row.accessibilityIdentifier = "dropIn.choice.\(option.rawValue)"
        row.isEnabled = enabled
        if chosen { row.accessibilityTraits.insert(.selected) }
        guard red else { return row }
        // The row's own color is for being pressed, so the red sits behind it.
        let tint = UIView(); tint.backgroundColor = Self.redTint
        row.translatesAutoresizingMaskIntoConstraints = false
        tint.addSubview(row)
        NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: tint.leadingAnchor), row.trailingAnchor.constraint(equalTo: tint.trailingAnchor),
                                     row.topAnchor.constraint(equalTo: tint.topAnchor), row.bottomAnchor.constraint(equalTo: tint.bottomAnchor)])
        return tint
    }
    private func choose(_ option: DropInChoice, _ admin: FamilyAdminViewController) {
        let state = admin.current
        Task { [weak self] in
            switch option {
            case .off: await admin.perform("setDropInMode", ["mode": "off"])
            case .approved:
                // Turning drop-ins back on answers on this iPad, as the switch did.
                if admin.onBedside, state?.dropInChoice == .off {
                    guard await admin.requestMedia(video: state?.people.contains { $0.permissions.video } == true) else { return }
                }
                await admin.perform("setDropInMode", ["mode": "approved"])
            case .everyCall:
                if admin.onBedside { guard await admin.requestMedia(video: true) else { return } }
                self?.confirmEveryCall(admin, unknownNumbers: state?.callScreening?.enabled != true)
            }
        }
    }
    /// The warning first; Continue opens the PIN page.
    private func confirmEveryCall(_ admin: FamilyAdminViewController, unknownNumbers: Bool) {
        let alert = UIAlertController(title: "Let every call drop in?",
                                      message: "Anyone who calls will connect without \(admin.lovedOne) answering\(unknownNumbers ? ", unknown numbers too" : "").",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Continue", style: .destructive) { [weak self, weak admin] _ in
            guard let self, let admin else { return }
            self.push(EveryCallPINViewController(admin: admin, unknownNumbers: unknownNumbers))
        })
        present(alert, animated: true)
    }
    static let redTint = UIColor(red: 0xFB / 255, green: 0xE3 / 255, blue: 0xDD / 255, alpha: 1)
    static let darkRed = UIColor(red: 0x8E / 255, green: 0x2A / 255, blue: 0x22 / 255, alpha: 1)
    /// When it was turned on, by this device's clock, such as 3:12 PM.
    static func time(_ serverTime: TimeInterval) -> String {
        let date = Date(timeIntervalSince1970: serverTime)
        return Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}

/// Every call needs the caregiver PIN typed again, even inside caregiver mode.
final class EveryCallPINViewController: CaregiverFormViewController {
    private weak var admin: FamilyAdminViewController?
    private let unknownNumbers: Bool
    private let pin = UITextField()
    private let turnOn = PorchStyle.button("Turn on")
    init(admin: FamilyAdminViewController, unknownNumbers: Bool) {
        self.admin = admin; self.unknownNumbers = unknownNumbers
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("Use init(admin:unknownNumbers:)") }
    override func viewDidLoad() {
        super.viewDidLoad(); title = "Every call"
        hideKeyboardControl()
        let icon = UIImageView(image: UIImage(systemName: "exclamationmark.triangle.fill"))
        icon.tintColor = PorchStyle.danger
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let warning = PorchStyle.label("Every call will drop in\(unknownNumbers ? ", unknown numbers too" : "").", size: 16, color: DropInSettingsViewController.darkRed, weight: .semibold)
        let line = UIStackView(arrangedSubviews: [icon, warning])
        line.spacing = 12; line.alignment = .center
        line.isLayoutMarginsRelativeArrangement = true
        line.directionalLayoutMargins = .init(top: 14, leading: 16, bottom: 14, trailing: 16)
        line.backgroundColor = DropInSettingsViewController.redTint
        line.layer.cornerRadius = 20
        line.layer.borderWidth = 1.5
        line.layer.borderColor = UIColor(red: 0xE7 / 255, green: 0xA8 / 255, blue: 0x9B / 255, alpha: 1).cgColor
        line.isAccessibilityElement = true; line.accessibilityLabel = warning.text
        pin.isSecureTextEntry = true; pin.keyboardType = .numberPad
        pin.accessibilityIdentifier = "everyCall.pin"
        turnOn.configuration?.baseBackgroundColor = PorchStyle.danger
        turnOn.accessibilityIdentifier = "everyCall.turnOn"
        turnOn.addTarget(self, action: #selector(save), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [line, field(pin, title: "Caregiver PIN", placeholder: "Six digits"), turnOn])
        stack.axis = .vertical; stack.spacing = 24
        form.addArrangedSubview(stack)
    }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); pin.becomeFirstResponder() }
    @objc private func save() {
        guard let admin else { return }
        let value = pin.text ?? ""
        guard value.range(of: "^[0-9]{6}$", options: .regularExpression) != nil else {
            showPorchError(FamilyServiceError(message: "Enter six digits.", status: 400), on: self); return
        }
        turnOn.isEnabled = false; view.endEditing(true)
        Task { [weak self] in
            let saved = await admin.perform("setDropInMode", ["mode": "everyCall"], typedPIN: value)
            guard let self else { return }
            self.turnOn.isEnabled = true
            if saved { self.pin.text = nil; self.navigationController?.popViewController(animated: true) }
        }
    }
}

/// Family messages, the ones waiting to play, and on the bedside, playing them when someone sits down.
final class MessageSettingsViewController: CaregiverPageViewController {
    override func viewDidLoad() { super.viewDidLoad(); title = "Messages" }
    override func build(_ admin: FamilyAdminViewController, _ state: FamilyAdminState?) {
        let messagesOn = UISwitch(); messagesOn.isOn = state?.messagesEnabled != false
        messagesOn.accessibilityIdentifier = "messages.enabled"
        messagesOn.addAction(UIAction { [weak admin, weak messagesOn] _ in
            guard let admin, let messagesOn else { return }
            Task { await admin.perform("setMessages", ["enabled": messagesOn.isOn]) }
        }, for: .valueChanged)
        let waiting = state?.messages ?? [], texts = state?.texts ?? []
        let total = waiting.count + texts.count
        let held = waiting.filter { $0.held == true }.count + texts.filter(\.held).count
        let count = FamilyAdminViewController.singleLine(PorchStyle.label(total == 0 ? "None" : "\(total)", size: 18))
        let reviewText = UIStackView(arrangedSubviews: [PorchStyle.label("Waiting messages", size: 18, color: PorchStyle.ink)])
        reviewText.axis = .vertical; reviewText.spacing = 2
        // Phone voicemail and texts from numbers that aren't on the keypad wait for a caregiver's OK.
        if held > 0 { reviewText.addArrangedSubview(PorchStyle.label("\(held) need\(held == 1 ? "s" : "") your OK", size: 15, color: PorchStyle.accent, weight: .semibold)) }
        let review = PorchListRow([reviewText, count],
                                  label: total == 0 ? "No messages waiting" : held > 0 ? "Waiting messages, \(total), \(held) need\(held == 1 ? "s" : "") your OK" : "Waiting messages, \(total)") { [weak self, weak admin] in
            guard let self, let admin else { return }
            let queue = MessageQueueViewController(remote: admin.remote, messages: waiting, texts: texts)
            queue.onChange = { [weak admin] state in admin?.adopt(state) }
            self.push(queue)
        }
        review.accessibilityIdentifier = "messages.review"
        review.isEnabled = total > 0
        content.addArrangedSubview(group(rows: [toggleRow("Allow family messages", messagesOn), review]))
        // Starting messages when someone sits down uses this iPad's camera, so it's set on the iPad itself.
        guard admin.onBedside else { return }
        var settings = MessageAutoplay.load()
        if settings.enabled && cameraRefused {
            settings.enabled = false; settings.save()
            NotificationCenter.default.post(name: .porchMessageAutoplayChanged, object: nil)
        }
        var autoplay = [autoplayToggle(settings.enabled)]
        if settings.enabled { autoplay += [hourRow("Starting at", \.startHour), hourRow("Until", \.endHour)] }
        content.addArrangedSubview(group(rows: autoplay))
    }
    private func autoplayToggle(_ enabled: Bool) -> UIView {
        let on = UISwitch(); on.isOn = enabled
        on.accessibilityIdentifier = "messages.autoplay"
        on.addAction(UIAction { [weak self, weak on] _ in
            guard let self, let on else { return }
            Task { @MainActor in
                if on.isOn, !(await AVCaptureDevice.requestAccess(for: .video)) {
                    on.setOn(false, animated: true)
                    self.admin?.showError(FamilyServiceError(message: "Allow camera access in iPad Settings → Porch to start messages when someone is in front of the iPad.", status: 403))
                    return
                }
                var settings = MessageAutoplay.load(); settings.enabled = on.isOn; settings.save()
                NotificationCenter.default.post(name: .porchMessageAutoplayChanged, object: nil)
                self.render()
            }
        }, for: .valueChanged)
        return toggleRow("Play when someone is in front of the iPad", detail: "Uses the camera. Nothing is recorded.", on)
    }
    private func hourRow(_ title: String, _ hour: WritableKeyPath<MessageAutoplay, Int>) -> UIView {
        let stepper = UIStepper()
        stepper.minimumValue = Double(MessageAutoplay.hourRange.lowerBound); stepper.maximumValue = Double(MessageAutoplay.hourRange.upperBound)
        stepper.value = Double(MessageAutoplay.load()[keyPath: hour])
        let value = PorchStyle.label(Self.hourText(Int(stepper.value)))
        let row = stepperRow(title, value: value, stepper)
        stepper.accessibilityLabel = "Play messages \(title.lowercased())"
        stepper.addAction(UIAction { [weak stepper, weak value] _ in
            guard let stepper else { return }
            var settings = MessageAutoplay.load(); settings[keyPath: hour] = Int(stepper.value); settings.save()
            value?.text = Self.hourText(Int(stepper.value)); stepper.accessibilityValue = value?.text
            NotificationCenter.default.post(name: .porchMessageAutoplayChanged, object: nil)
        }, for: .valueChanged)
        return row
    }
    static func hourText(_ hour: Int) -> String {
        let formatter = DateFormatter(); formatter.setLocalizedDateFormatFromTemplate("j")
        return formatter.string(from: Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date())
    }
}

/// Camera access was refused or isn't allowed on this iPad. The camera switches are on by default, but the camera can't
/// look then, so opening their page turns them off, as Android does: allowing the camera later doesn't start one that
/// showed off. Turning one back on asks again, and says where to allow it.
private var cameraRefused: Bool { [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video)) }

/// What family learn about someone being at the iPad. Sharing it is a server setting, so a phone can change it too.
/// The camera check uses this iPad's own camera, so only the iPad shows that switch.
final class PrivacySettingsViewController: CaregiverPageViewController {
    override func viewDidLoad() { super.viewDidLoad(); title = "Privacy" }
    override func build(_ admin: FamilyAdminViewController, _ state: FamilyAdminState?) {
        let shared = state?.shareAttendance == true
        let share = UISwitch(); share.isOn = shared
        share.isEnabled = state?.shareAttendance != nil
        share.accessibilityIdentifier = "attendance.share"
        share.addAction(UIAction { [weak admin, weak share] _ in
            guard let admin, let share else { return }
            Task { await admin.perform("setShareAttendance", ["enabled": share.isOn]) }
        }, for: .valueChanged)
        let detail = state?.shareAttendance == nil ? "Not available on this Porch's server yet." : nil
        var rows = [toggleRow("Show family when someone is at the iPad", detail: detail, share)]
        if admin.onBedside { rows.append(cameraToggle(enabled: shared)) }
        content.addArrangedSubview(group(rows: rows))
        content.addArrangedSubview(textLink("Privacy policy", size: 15) { [weak self] in if let self { showPrivacyPolicy(on: self) } })
    }
    private func cameraToggle(enabled: Bool) -> UIView {
        if BedsideAttendance.cameraEnabled() && cameraRefused {
            BedsideAttendance.setCameraEnabled(false)
            NotificationCenter.default.post(name: .porchAttendanceCameraChanged, object: nil)
        }
        let on = UISwitch(); on.isOn = BedsideAttendance.cameraEnabled()
        on.isEnabled = enabled
        on.accessibilityIdentifier = "attendance.camera"
        on.addAction(UIAction { [weak self, weak on] _ in
            guard let self, let on else { return }
            Task { @MainActor in
                if on.isOn, !(await AVCaptureDevice.requestAccess(for: .video)) {
                    on.setOn(false, animated: true)
                    self.admin?.showError(FamilyServiceError(message: "Allow camera access in iPad Settings → Porch to tell family when someone is at the iPad.", status: 403))
                    return
                }
                BedsideAttendance.setCameraEnabled(on.isOn)
                NotificationCenter.default.post(name: .porchAttendanceCameraChanged, object: nil)
            }
        }, for: .valueChanged)
        return toggleRow("Check with the camera", detail: "Nothing is recorded.", on)
    }
}

/// Who can open caregiver mode from their phone, and on the bedside, its PIN.
final class CaregiverAccessViewController: CaregiverPageViewController {
    override func viewDidLoad() { super.viewDidLoad(); title = admin?.onBedside == false ? "Caregivers" : "Caregivers & PIN" }
    override func build(_ admin: FamilyAdminViewController, _ state: FamilyAdminState?) {
        var rows: [UIView] = (state?.people ?? []).map { person in
            let isMe = person.id == admin.myID
            let caregiver = UISwitch(); caregiver.isOn = person.caregiver == true
            caregiver.isEnabled = !isMe
            caregiver.addAction(UIAction { [weak admin, weak caregiver] _ in
                guard let admin, let caregiver else { return }
                Task { await admin.perform("setCaregiver", ["memberID": person.id, "enabled": caregiver.isOn]) }
            }, for: .valueChanged)
            let row = toggleRow(isMe ? "\(person.name) (this phone)" : person.name, detail: isMe ? "Another caregiver can change this." : nil, caregiver)
            caregiver.accessibilityLabel = "\(person.name) is a caregiver"
            return row
        }
        if rows.isEmpty { rows.append(listRow([PorchStyle.label("No family members yet.", size: 16)])) }
        content.addArrangedSubview(group(rows: rows))
        guard admin.onBedside else { return }
        content.addArrangedSubview(group(rows: [linkRow("Change caregiver PIN", symbol: "lock.rotation") { [weak self] in
            self?.push(ChangeCaregiverPINViewController())
        }]))
    }
}
