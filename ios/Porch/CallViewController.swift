import UIKit
import PorchCore

extension UIKey {
    /// The keypad key this press means, if any: a digit, * or #. Command, Control and Option presses never are.
    var keypadDigit: Int? {
        guard modifierFlags.isDisjoint(with: [.command, .control, .alternate]) else { return nil }
        return CallTrigger.slot(for: Int(keyCode.rawValue), characters: characters, shift: modifierFlags.contains(.shift))
    }
}

final class CallViewController: UIViewController {
    private var slots = CallSlots()
    private var trigger = CallTrigger()
    private var opening = false
    private var cancelOpening = false
    /// Who a call that's opening is for, said aloud. The call screen takes it over once it appears.
    private var announcement: OutgoingCallAnnouncement?
    /// Plays waiting messages when someone sits down in front of the iPad, unless a caregiver turned it off.
    /// If a caregiver lets family see that someone is at the iPad, it also looks for them now and then.
    private let presence = BedsidePresence()
    /// While a look for someone at the iPad is under way, when it ends. One starts every `BedsideAttendance.lookInterval`.
    private var attendanceLookEnds: Date?
    private var attendanceTimer: Timer?
    private var notice: MessageNoticeView?
    /// True while the camera is being released before something covers the clock. Presence must not
    /// start again until that present has either appeared or been abandoned.
    private var presenceSuppressed = false
    private var cameraReleaseWaiters: [() -> Void] = []
    /// The screen waiting for that release, and whether the receiver was put back meanwhile.
    /// The receiver can't repeat a hang-up, so that screen gets it once it has appeared.
    private weak var awaitingPresentation: UIViewController?
    private var hangUpAwaitingPresentation = false
    /// The container skips a new incoming call until this is false, then checks again.
    var isReleasingCamera: Bool { presenceSuppressed }
    /// After Not now or Stop: the messages that were waiting, left alone until then unless a new one arrives.
    private var snooze: (until: Date, ids: Set<String>)?
    private let phoneKeypadStatus = UILabel()
    private var phoneKeypadStatusTimer: Timer?
    private var displayedPhoneKeypadStatus: String?
    private var loadError: String?
    private let sceneView = BedsideSceneView()
    private let clock = UIStackView()
    private let clockArea = UILayoutGuide()
    private var callHeight: NSLayoutConstraint!
    private let contextLabel = UILabel()
    private let weekdayLabel = UILabel()
    private let timeLabel = UILabel()
    private var clockFont = UIFont.monospacedDigitSystemFont(ofSize: 360, weight: .regular)
    private let dateLabel = UILabel()
    private let statusLabel = UILabel()
    private var statusTimer: Timer?
    /// While the bedside is away: where its calls go, and until when. Unlike `statusLabel`, which pausing and coming back
    /// clear, it stays until Away ends.
    private let awayView = UIStackView()
    private let awayPill = UIView()
    private let awayLine = UILabel()
    private let awayUntil = UILabel()
    /// What the Away lines say now, so a check-in that changes nothing doesn't refit the clock.
    private var displayedAway: [String] = []
    private let caregiver = UIButton(type: .system)
    private let callButton = PorchStyle.systemButton("Call someone", symbol: "phone.fill")
    /// A quiet notice when family messages are waiting; tapping it plays them.
    private let messagesButton = PorchStyle.systemButton("", symbol: "envelope.fill")
    private var clockTop: NSLayoutConstraint!
    private var clockTimer: Timer?
    private var timeFormatter = DateFormatter()
    private var weekdayFormatter = DateFormatter()
    private var dateFormatter = DateFormatter()
    private var typographySize = CGSize.zero
    private var appliedDisplayStyle: Int?
    #if DEBUG
    private var previewShown = false
    /// Preview people live only in memory, so a family update must not swap them for the saved list.
    private var previewSlots: CallSlots?
    #endif

    override var canBecomeFirstResponder: Bool { presentedViewController == nil }
    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = PorchStyle.night
        do { slots = try CallSlots.load() } catch { loadError = error.localizedDescription }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--preview-contact") || ProcessInfo.processInfo.arguments.contains("--preview-six") {
            slots = CallSlots()
            let names: [String]
            switch BedsideText.language {
            case .traditionalChinese, .cantonese: names = ["家人", "陳先生", "林小姐", "王阿姨", "李叔叔", "朋友"]
            case .simplifiedChinese: names = ["家人", "陈先生", "林小姐", "王阿姨", "李叔叔", "朋友"]
            case .spanish: names = ["María", "José", "Ana", "Carlos", "Isabel", "David"]
            case .tagalog: names = ["Anak", "Ate Rosa", "Kuya Jun", "Tita Linda", "Tito Ben", "Lola Nena"]
            case .korean: names = ["가족", "김민수", "이지은", "박영희", "최준호", "친구"]
            case .hebrew: names = ["המשפחה", "דוד כהן", "שרה לוי", "סבתא רחל", "יוסי", "מיכל"]
            case .english: names = ProcessInfo.processInfo.arguments.contains("--preview-six") ? ["David", "Maria", "James", "Sarah", "Michael", "Anna"] : ["David"]
            }
            for (index, name) in names.enumerated() {
                let colors = ["D8AD58", "8ABBC8", "B8A0CE", "91B49C", "D49C87", "9FAEC6"]
                var photo: Data?
                if ProcessInfo.processInfo.arguments.contains("--preview-photos") {
                    photo = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600)).image { context in
                        RecipientAppearance.color(hex: colors[index]).setFill(); context.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
                        UIImage(systemName: "person.crop.square.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 450))?.withTintColor(PorchStyle.ink, renderingMode: .alwaysOriginal).draw(in: CGRect(x: 50, y: 50, width: 500, height: 500))
                    }.jpegData(compressionQuality: 0.8)
                }
                try? slots.setContact(CallContact(name: name, nativeCall: NativeCall(room: "preview-person-\(index + 1)", mode: .video), familyMemberID: String(format: "00000000-0000-4000-8000-%012d", index + 1), buttonColorHex: photo == nil ? nil : colors[index], photoData: photo), for: index + 1)
            }
            previewSlots = slots
        }
        #endif
        sceneView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(sceneView)
        NSLayoutConstraint.activate([sceneView.leadingAnchor.constraint(equalTo: view.leadingAnchor), sceneView.trailingAnchor.constraint(equalTo: view.trailingAnchor), sceneView.topAnchor.constraint(equalTo: view.topAnchor), sceneView.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
        contextLabel.textColor = PorchStyle.nightText; contextLabel.textAlignment = .center
        contextLabel.font = PorchStyle.systemFont(32, weight: .semibold)
        contextLabel.accessibilityIdentifier = "clock.context"
        contextLabel.adjustsFontSizeToFitWidth = true; contextLabel.minimumScaleFactor = 0.5
        weekdayLabel.font = PorchStyle.systemFont(72, weight: .medium)
        timeLabel.font = clockFont
        timeLabel.adjustsFontSizeToFitWidth = true
        timeLabel.minimumScaleFactor = 0.28
        timeLabel.numberOfLines = 1
        timeLabel.accessibilityIdentifier = "clock.time"
        weekdayLabel.accessibilityIdentifier = "clock.weekday"
        dateLabel.accessibilityIdentifier = "clock.date"
        dateLabel.font = PorchStyle.systemFont(58)
        for label in [weekdayLabel, dateLabel] {
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.5
        }
        for label in [weekdayLabel, timeLabel, dateLabel] {
            label.textColor = label === timeLabel ? PorchStyle.nightText : PorchStyle.nightSecondary
            label.textAlignment = .center
            label.adjustsFontForContentSizeCategory = true
        }
        timeLabel.accessibilityTraits.insert(.updatesFrequently)
        [contextLabel, weekdayLabel, timeLabel, dateLabel].forEach { clock.addArrangedSubview($0) }
        awayLine.numberOfLines = 0; awayLine.textAlignment = .center
        awayUntil.numberOfLines = 0; awayUntil.textAlignment = .center
        awayLine.translatesAutoresizingMaskIntoConstraints = false
        awayPill.addSubview(awayLine)
        NSLayoutConstraint.activate([
            awayLine.leadingAnchor.constraint(equalTo: awayPill.leadingAnchor, constant: 24), awayLine.trailingAnchor.constraint(equalTo: awayPill.trailingAnchor, constant: -24),
            awayLine.topAnchor.constraint(equalTo: awayPill.topAnchor, constant: 10), awayLine.bottomAnchor.constraint(equalTo: awayPill.bottomAnchor, constant: -10),
        ])
        awayView.axis = .vertical; awayView.alignment = .center; awayView.spacing = 6
        [awayPill, awayUntil].forEach { awayView.addArrangedSubview($0) }
        awayView.isHidden = true
        awayView.isAccessibilityElement = true
        awayView.accessibilityIdentifier = "clock.away"
        clock.addArrangedSubview(awayView)
        phoneKeypadStatus.font = PorchStyle.systemFont(16)
        phoneKeypadStatus.textColor = PorchStyle.nightSecondary
        phoneKeypadStatus.textAlignment = .center
        phoneKeypadStatus.numberOfLines = 1
        phoneKeypadStatus.adjustsFontSizeToFitWidth = true
        phoneKeypadStatus.minimumScaleFactor = 0.75
        phoneKeypadStatus.accessibilityIdentifier = "clock.cell2jack"
        phoneKeypadStatus.isHidden = true
        NotificationCenter.default.addObserver(self, selector: #selector(updatePhoneKeypadStatus), name: .cell2JackKeypadChanged, object: nil)
        updatePhoneKeypadStatus()
        clock.axis = .vertical
        clock.spacing = 24
        clock.isAccessibilityElement = false
        clock.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(clock)

        // viewDidLayoutSubviews sizes the button again for the space the clock has, and on every change of it.
        let regularWidth = traitCollection.horizontalSizeClass == .regular
        var callConfig = callButton.configuration!
        callConfig.baseBackgroundColor = PorchStyle.nightSurface
        callConfig.baseForegroundColor = PorchStyle.nightText
        callConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = PorchStyle.centeredTextAttributes(attributes); attributes.font = PorchStyle.systemFont(regularWidth ? 48 : 32, weight: .semibold); return attributes
        }
        callConfig.contentInsets = .init(top: 24, leading: 24, bottom: 24, trailing: 24)
        callConfig.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: regularWidth ? 40 : 28, weight: .semibold)
        callConfig.imagePadding = 20
        callConfig.titleAlignment = .center
        callConfig.titleLineBreakMode = .byWordWrapping
        callButton.configuration = callConfig
        callButton.accessibilityIdentifier = "clock.call"
        callButton.addTarget(self, action: #selector(showPeople), for: .touchUpInside)
        caregiver.layer.cornerRadius = 32
        caregiver.setImage(UIImage(systemName: "gearshape", withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .regular)), for: .normal)
        caregiver.tintColor = PorchStyle.nightSecondary
        caregiver.accessibilityLabel = "Caregiver mode"
        caregiver.accessibilityHint = "Tap or hold to manage contacts and settings."
        caregiver.accessibilityIdentifier = "clock.caregiver"
        caregiver.accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Open caregiver mode", target: self, selector: #selector(accessibleSetup))]
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(heldSetup(_:)))
        hold.minimumPressDuration = 0.5
        hold.allowableMovement = 30
        caregiver.addGestureRecognizer(hold)
        caregiver.addTarget(self, action: #selector(tappedSetup), for: .touchUpInside)
        statusLabel.font = PorchStyle.systemFont(17)
        statusLabel.textColor = PorchStyle.nightSecondary
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.accessibilityIdentifier = "clock.feedback"
        var messageConfig = messagesButton.configuration!
        messageConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = PorchStyle.centeredTextAttributes(attributes); attributes.font = PorchStyle.systemFont(26, weight: .semibold); return attributes
        }
        messageConfig.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold)
        messageConfig.cornerStyle = .capsule
        messagesButton.configuration = messageConfig
        messagesButton.accessibilityIdentifier = "clock.messages"
        messagesButton.isHidden = true
        messagesButton.addTarget(self, action: #selector(playMessages), for: .touchUpInside)
        [callButton, caregiver, statusLabel, messagesButton, phoneKeypadStatus].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; view.addSubview($0) }
        let guide = view.safeAreaLayoutGuide
        view.addLayoutGuide(clockArea)
        clockTop = clockArea.topAnchor.constraint(equalTo: guide.topAnchor, constant: 16)
        callHeight = callButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 124)
        callHeight.isActive = true
        NSLayoutConstraint.activate([
            clockArea.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            clockArea.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            clockTop,
            messagesButton.topAnchor.constraint(equalTo: guide.topAnchor, constant: 12),
            messagesButton.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            messagesButton.trailingAnchor.constraint(lessThanOrEqualTo: caregiver.leadingAnchor, constant: -16),
            messagesButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 64),
            clockArea.bottomAnchor.constraint(equalTo: callButton.topAnchor, constant: -48),
            clock.centerYAnchor.constraint(equalTo: clockArea.centerYAnchor),
            clock.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            clock.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: 32),
            clock.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -32),
            caregiver.topAnchor.constraint(equalTo: guide.topAnchor, constant: 12),
            caregiver.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            caregiver.widthAnchor.constraint(equalToConstant: 64),
            caregiver.heightAnchor.constraint(equalToConstant: 64),
            callButton.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            callButton.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -36),
            callButton.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: 24),
            callButton.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -24),
            callButton.widthAnchor.constraint(lessThanOrEqualToConstant: 760),
            phoneKeypadStatus.topAnchor.constraint(equalTo: callButton.bottomAnchor, constant: 8),
            phoneKeypadStatus.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            phoneKeypadStatus.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: 24),
            phoneKeypadStatus.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -24),
            phoneKeypadStatus.bottomAnchor.constraint(lessThanOrEqualTo: guide.bottomAnchor, constant: -2),
            statusLabel.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -24),
            statusLabel.bottomAnchor.constraint(equalTo: callButton.topAnchor, constant: -16)
        ])
        let callWidth = callButton.widthAnchor.constraint(equalTo: guide.widthAnchor, constant: -48)
        callWidth.priority = .defaultHigh; callWidth.isActive = true
        let width = clock.widthAnchor.constraint(equalTo: guide.widthAnchor, constant: -64)
        width.priority = .defaultHigh; width.isActive = true
        NotificationCenter.default.addObserver(self, selector: #selector(resetClock), name: UIApplication.significantTimeChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resetClock), name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateDisplay), name: .porchBedsideDisplayChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadSlots), name: .porchFamilyChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateAway), name: .porchFamilyChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(restyleDisplay), name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateMessages), name: .porchMessagesReady, object: nil)
        BedsideMessages.shared.start()
        BedsideOutbox.shared.start()
        presence.onPresent = { [weak self] in self?.presenceDetected() }
        presence.onSighting = { [weak self] in self?.someoneSeen() }
        NotificationCenter.default.addObserver(self, selector: #selector(refreshPresence), name: .porchFamilyChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshPresence), name: .porchMessageAutoplayChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshPresence), name: .porchAttendanceCameraChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(thermalStateChanged), name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        updateDisplay(); resetClock()
    }

    deinit { statusTimer?.invalidate(); phoneKeypadStatusTimer?.invalidate(); clockTimer?.invalidate(); attendanceTimer?.invalidate(); NotificationCenter.default.removeObserver(self) }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        resume()
        if let error = loadError { loadError = nil; showError("Couldn't load your people", message: error) }
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard !previewShown, presentedViewController == nil else { return }
        previewShown = true
        if args.contains("--preview-outgoing-call"), let person = slots.contact(for: 1), let call = person.nativeCall {
            let server = try! NativeCallServer(url: "https://example.invalid", accessCode: "static-preview-only")
            present(NativeCallViewController(contact: person, call: call, server: server), animated: false)
        } else if args.contains("--preview-incoming-call"), let person = slots.contact(for: 1), let caller = person.familyMemberID {
            let data = try! JSONSerialization.data(withJSONObject: ["id": UUID().uuidString, "from": caller, "to": "preview-bedside", "mode": "video", "kind": "call", "state": "pending", "createdAt": 1, "expiresAt": 90, "callerName": person.name])
            let call = try! JSONDecoder().decode(FamilyCallRecord.self, from: data)
            let snapshotData = try! JSONSerialization.data(withJSONObject: ["householdID": "preview", "householdName": "Preview", "dropInEnabled": false,
                "me": ["id": "preview-bedside", "name": "Pat", "role": "bedside", "permissions": ["audio": false, "video": false], "online": true],
                "people": [["id": caller, "name": person.name, "role": "family", "permissions": ["audio": false, "video": false], "online": true]], "busy": false, "serverTime": 1])
            let snapshot = try! JSONDecoder().decode(FamilySnapshot.self, from: snapshotData)
            present(IncomingFamilyCallViewController(call: call, credential: FamilyCredential(origin: URL(string: "https://example.invalid")!, credential: "preview", role: .bedside), snapshot: snapshot, slots: slots), animated: false)
        } else if args.contains("--preview-incoming-video") {
            let id = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
            let data = try! JSONSerialization.data(withJSONObject: ["id": id, "from": id, "to": id, "mode": "video", "kind": "dropIn", "state": "pending", "createdAt": 1, "expiresAt": 90, "callerName": BedsideText.string("A family member")])
            let call = try! JSONDecoder().decode(FamilyCallRecord.self, from: data)
            present(IncomingFamilyCallViewController(call: call, credential: FamilyCredential(origin: URL(string: "https://example.invalid")!, credential: "preview", role: .bedside)), animated: false)
        } else if args.contains("--preview-caregiver") { showUnlockedSetup() }
        else if args.contains("--preview-family-settings") { present(PorchStyle.navigation(FamilyAdminViewController()), animated: false) }
        else if args.contains("--preview-pin-setup") { present(BedsideSetup.start { _ in }, animated: false) }
        else if args.contains("--preview-setup") { showSetup() }
        else if args.contains("--preview-people") { showPeople() }
        else if args.contains("--preview-display-settings") { present(PorchStyle.navigation(BedsideDisplaySettingsViewController()), animated: false) }
        else if args.contains("--preview-voicemail"), let person = slots.contact(for: 1) {
            present(BedsideVoicemailViewController(contact: person, memberID: UUID().uuidString, mode: args.contains("--preview-video") ? .video : .voice, reason: .unanswered, staticPreview: true), animated: false)
        } else if args.contains("--preview-text") {
            // An English text from the first keypad contact, as the bedside's language shows it. --preview-long sends one
            // that needs to scroll, as written.
            let long = args.contains("--preview-long")
            let body = long ? String(repeating: "Hi Mom! The doctor moved your appointment to Tuesday at 10, so I'll pick you up at 9:15. ", count: 12)
                : "Hi Mom! I'll come by on Sunday at 2 with the kids. Love you."
            let translations: [BedsideLanguage: String] = [.traditionalChinese: "媽，妳好！我星期天下午兩點會帶孩子們過去看妳。愛妳。", .simplifiedChinese: "妈，你好！我星期天下午两点会带孩子们过去看你。爱你。",
                .cantonese: "媽，你好！我星期日下晝兩點會帶埋啲細路過嚟探你。愛你。", .spanish: "¡Hola, mamá! Paso el domingo a las 2 con los niños. Te quiero.",
                .tagalog: "Hi Ma! Dadaan ako sa Linggo nang alas-dos kasama ang mga bata. Mahal kita.",
                .korean: "엄마, 안녕하세요! 일요일 오후 2시에 아이들 데리고 갈게요. 사랑해요.",
                .hebrew: "היי אמא! נבוא ביום ראשון בשתיים עם הילדים. אוהבים אותך."]
            let language = BedsideText.language, translation = long ? nil : translations[language]
            let text = ReceivedText(id: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb", from: slots.contact(for: 1)?.phoneNumbers.first ?? "+14155550123", sentAt: Date().timeIntervalSince1970 - 600, body: body,
                                    pictures: args.contains("--preview-picture") ? 1 : nil, attachments: args.contains("--preview-attachment") ? 1 : nil, language: language.rawValue, text: translation ?? body, translated: translation != nil, sourceLanguage: "en")
            present(MessagePlayerViewController(messages: [], texts: [text], slots: slots), animated: false)
        }
        #endif
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        clockTimer?.invalidate(); clockTimer = nil
        attendanceTimer?.invalidate(); attendanceTimer = nil; attendanceLookEnds = nil
        displayStatus(nil)
        // The present that covered us already waited for the camera. A removal just stops it.
        presence.stop()
        notice?.end(); notice = nil
        resignFirstResponder()
    }
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        // The camera's frames follow the iPad's orientation.
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.refreshPresence() }
    }
    // Calls, the message player and recording all need the camera or the screen.
    override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        awaitingPresentation = viewControllerToPresent; hangUpAwaitingPresentation = false
        releaseCamera { [weak self] in self?.presentNow(viewControllerToPresent, animated: flag, completion: completion) }
    }
    private func presentNow(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        var heldHangUp = false
        if awaitingPresentation === viewControllerToPresent {
            heldHangUp = hangUpAwaitingPresentation
            awaitingPresentation = nil; hangUpAwaitingPresentation = false
        }
        super.present(viewControllerToPresent, animated: flag) {
            completion?()
            guard heldHangUp, let screen = viewControllerToPresent as? Cell2JackDigitReceiving else { return }
            Cell2JackKeypad.shared.record(["kind": "heldHangUp", "outcome": screen.receiveCell2JackHangUp()])
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.safeAreaLayoutGuide.layoutFrame.size
        guard size != typographySize, size.width > 0, size.height > 0 else { return }
        typographySize = size
        let large = size.width >= 600 && size.height >= 500
        let fontSize: CGFloat = large ? 48 : size.width < 400 ? 28 : 32
        callHeight.constant = large ? 124 : size.height < 500 ? 80 : 96
        callButton.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = PorchStyle.centeredTextAttributes(attributes); attributes.font = PorchStyle.systemFont(fontSize, weight: .semibold); return attributes
        }
        callButton.configuration?.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: large ? 40 : 24, weight: .semibold)
        callButton.configuration?.contentInsets = .init(top: 20, leading: 16, bottom: 20, trailing: 16)
        callButton.configuration?.imagePadding = large ? 20 : 12
        // Fit the clock to the iPad, rather than capping it at phone-sized text.
        // Reserve the bottom area for calling and allow long localized dates to fit.
        let width = max(200, size.width - 64)
        var height = max(80, size.height - callHeight.constant - 132 - clockTop.constant + 16)
        // Where calls go while away sits under the date, so the clock makes room for it.
        let lineSize = min(34, max(22, height * 0.05)), untilSize = min(28, max(18, height * 0.04))
        awayPill.layer.cornerRadius = (lineSize * 1.2 + 20) / 2
        if !awayView.isHidden {
            height = max(80, height - (lineSize * 1.3 + 26 + (awayUntil.isHidden ? 0 : untilSize * 1.3) + min(24, height * 0.025)))
        }
        clock.spacing = min(24, height * 0.025)
        contextLabel.font = PorchStyle.systemFont(max(18, min(32, height * 0.07)), weight: .semibold)
        weekdayLabel.font = .systemFont(ofSize: min(width * 0.075, height * 0.13), weight: .medium)
        dateLabel.font = .systemFont(ofSize: min(width * 0.061, height * 0.11))
        clockFont = .monospacedDigitSystemFont(ofSize: min(width * 0.43, height * 0.48), weight: .medium)
        timeLabel.font = clockFont
        awayLine.font = PorchStyle.systemFont(lineSize, weight: .semibold)
        awayUntil.font = PorchStyle.systemFont(untilSize)
        displayedAway = []
        updateClock()
    }

    func resume() {
        trigger.resetKeys()
        // Permission dialogs, app switching and keyboard changes must never take focus
        // from a caregiver's text field or from an active call.
        guard isViewLoaded, presentedViewController == nil else { return }
        updateDisplay()
        displayStatus(nil)
        updateAway()
        refreshCallButton()
        resetClock()
        if clockTimer == nil {
            let timer = Timer(fire: nextMinute, interval: 60, repeats: true) { [weak self] _ in self?.updateClock(); self?.refreshPresence() }
            timer.tolerance = 0.1
            RunLoop.main.add(timer, forMode: .common)
            clockTimer = timer
        }
        if attendanceTimer == nil {
            let timer = Timer(timeInterval: BedsideAttendance.lookInterval, repeats: true) { [weak self] _ in self?.lookForSomeone() }
            timer.tolerance = 2
            RunLoop.main.add(timer, forMode: .common)
            attendanceTimer = timer
        }
        becomeFirstResponder()
        lookForSomeone()
        refreshPresence()
    }

    func pause() {
        displayStatus(nil)
        // Leaving the foreground. Stopping the camera waits on its own queue so this can return.
        presence.stop()
        notice?.end(); notice = nil
        trigger.resetKeys(); clockTimer?.invalidate(); clockTimer = nil
        attendanceTimer?.invalidate(); attendanceTimer = nil; attendanceLookEnds = nil
        if opening { cancelOpening = true; announcement?.stop() }
    }

    @objc private func resetClock() {
        for formatter in [timeFormatter, weekdayFormatter, dateFormatter] {
            formatter.timeZone = .autoupdatingCurrent
            formatter.calendar = .autoupdatingCurrent
            formatter.locale = BedsideText.language.locale
        }
        timeFormatter.dateStyle = .none; timeFormatter.timeStyle = .short
        weekdayFormatter.setLocalizedDateFormatFromTemplate("EEEE")
        dateFormatter.setLocalizedDateFormatFromTemplate("MMMMdyyyy")
        updateClock()
        clockTimer?.fireDate = nextMinute
    }

    private var nextMinute: Date {
        Date(timeIntervalSinceNow: 60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60) + 0.05)
    }

    private func updateClock() {
        var now = Date()
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--preview-hour"), args.count > i + 1, let hour = Int(args[i + 1]) {
            now = Calendar.current.date(bySettingHour: hour, minute: 30, second: 0, of: now) ?? now
        }
        #endif
        var clockColor = PorchStyle.nightText
        if !sceneView.isHidden {
            let scene = BedsideScene(date: now, preferences: BedsidePreferences.load())
            let palette = BedsideScenePalette(scene: scene)
            clockColor = palette.foreground
            let style = scene.isDay ? 1 : 2
            if appliedDisplayStyle != style {
                for label in [contextLabel, weekdayLabel, dateLabel] { label.textColor = palette.foreground }
                caregiver.tintColor = palette.controlForeground; caregiver.backgroundColor = palette.controlBackground
                // Let the hills and tree show through; Reduce Transparency keeps it solid.
                var config = callButton.configuration!
                config.baseBackgroundColor = palette.controlBackground.withAlphaComponent(UIAccessibility.isReduceTransparencyEnabled ? 1 : 0.6)
                config.baseForegroundColor = palette.controlForeground
                callButton.configuration = config
                messagesButton.configuration?.baseBackgroundColor = config.baseBackgroundColor
                messagesButton.configuration?.baseForegroundColor = config.baseForegroundColor
                statusLabel.textColor = palette.controlForeground
                statusLabel.backgroundColor = config.baseBackgroundColor
                statusLabel.layer.cornerRadius = 10; statusLabel.clipsToBounds = true
                awayPill.backgroundColor = config.baseBackgroundColor
                appliedDisplayStyle = style; displayedAway = []
            }
            contextLabel.text = "\(BedsideText.string(scene.period.rawValue)) · \(BedsideText.string(scene.season.rawValue))"
            // Switch the complete contrast treatment at a schedule boundary;
            // a crossfade between light and dark text would briefly lose contrast.
            if sceneView.window != nil && !UIAccessibility.isReduceMotionEnabled && sceneView.scene.isDay == scene.isDay && sceneView.scene != scene {
                UIView.transition(with: sceneView, duration: 1.5, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.sceneView.scene = scene }
            } else { sceneView.scene = scene }
        } else if appliedDisplayStyle != 0 {
            appliedDisplayStyle = 0
            contextLabel.textColor = PorchStyle.nightText
            for label in [weekdayLabel, dateLabel] { label.textColor = PorchStyle.nightSecondary }
            caregiver.tintColor = PorchStyle.nightSecondary; caregiver.backgroundColor = .clear
            var config = callButton.configuration!
            config.baseBackgroundColor = PorchStyle.nightSurface; config.baseForegroundColor = PorchStyle.nightText
            callButton.configuration = config
            messagesButton.configuration?.baseBackgroundColor = PorchStyle.nightSurface
            messagesButton.configuration?.baseForegroundColor = PorchStyle.nightText
            statusLabel.textColor = PorchStyle.nightSecondary; statusLabel.backgroundColor = .clear
            awayPill.backgroundColor = PorchStyle.honey.withAlphaComponent(0.12)
            displayedAway = []
        }
        let time = timeFormatter.string(from: now).replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
        let text = NSMutableAttributedString(string: time, attributes: [.font: clockFont, .foregroundColor: clockColor])
        // Flexible Chinese periods include 中午/凌晨, beyond the AM/PM symbols.
        let periods = try? NSRegularExpression(pattern: "[\\p{L}\\p{M}]+")
        for match in periods?.matches(in: time, range: NSRange(time.startIndex..., in: time)) ?? [] {
            text.addAttributes([.font: UIFont.systemFont(ofSize: clockFont.pointSize * 0.25, weight: .medium)], range: match.range)
        }
        timeLabel.attributedText = text
        weekdayLabel.text = weekdayFormatter.string(from: now)
        dateLabel.text = dateFormatter.string(from: now)
        // On the day Away ends, its weekday gives way to just the time.
        updateAway()
    }

    /// Where calls go while the bedside is away, in its language, and until when if Away ends by itself.
    @objc private func updateAway() {
        guard isViewLoaded else { return }
        let language = BedsideText.language
        let lines = FamilyCoordinator.shared.state.flatMap { state in state.me.role == .bedside ? state.away : nil }
            .map { AwayText.bedsideLines($0, language: language) } ?? []
        guard lines != displayedAway else { return }
        let shown = !awayView.isHidden, ending = !awayUntil.isHidden
        displayedAway = lines
        let dynamic = appliedDisplayStyle == 1 || appliedDisplayStyle == 2
        let palette = dynamic ? BedsideScenePalette(scene: sceneView.scene) : nil
        let lineColor = palette?.controlForeground ?? PorchStyle.honey
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.baseWritingDirection = language.isRightToLeft ? .rightToLeft : .natural
        if let first = lines.first {
            let font = awayLine.font ?? PorchStyle.systemFont(28, weight: .semibold)
            let line = NSMutableAttributedString()
            if let symbol = UIImage(systemName: "phone.arrow.up.right", withConfiguration: UIImage.SymbolConfiguration(font: font))?.withTintColor(lineColor, renderingMode: .alwaysOriginal) {
                line.append(NSAttributedString(attachment: NSTextAttachment(image: symbol)))
                line.append(NSAttributedString(string: " "))
            }
            line.append(NSAttributedString(string: first))
            line.addAttributes([.font: font, .foregroundColor: lineColor, .paragraphStyle: paragraph], range: NSRange(location: 0, length: line.length))
            awayLine.attributedText = line
        }
        awayUntil.attributedText = lines.count > 1 ? NSAttributedString(string: lines[1], attributes: [.font: awayUntil.font as Any,
            .foregroundColor: palette?.foreground ?? PorchStyle.rgb(0xCDBFAE), .paragraphStyle: paragraph]) : nil
        awayUntil.isHidden = lines.count < 2
        awayView.isHidden = lines.isEmpty
        awayView.accessibilityLabel = lines.joined(separator: ". ")
        awayView.accessibilityLanguage = language.speechLanguage
        // Showing or hiding a line refits the clock around them.
        if shown != !awayView.isHidden || ending != !awayUntil.isHidden { typographySize = .zero; view.setNeedsLayout() }
    }

    @objc private func updateDisplay() {
        guard isViewLoaded else { return }
        var dynamic = BedsidePreferences.load().appearance == .dynamic
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--preview-dynamic") { dynamic = true }
        #endif
        sceneView.isHidden = !dynamic; contextLabel.isHidden = !dynamic
        callButton.configuration?.title = BedsideText.string("Call someone")
        caregiver.accessibilityLabel = BedsideText.string("Caregiver mode")
        caregiver.accessibilityHint = BedsideText.string("Tap or hold to manage contacts and settings.")
        updateMessages()
        BedsideText.applyAccessibilityLanguage(to: view)
        resetClock()
    }
    @objc private func updateMessages() {
        guard isViewLoaded else { return }
        defer { refreshPresence() }
        // Texts count as messages here; they show after the recordings.
        let count = BedsideMessages.shared.waitingCount
        messagesButton.configuration?.title = count == 1 ? BedsideText.string("Play 1 message") : BedsideText.string("Play %d messages", count)
        messagesButton.accessibilityLanguage = BedsideText.language.speechLanguage
        guard messagesButton.isHidden != (count == 0) else { return }
        messagesButton.isHidden = count == 0
        // Keep the clock clear of the notice; the typography refits on the next layout.
        clockTop.constant = count == 0 ? 16 : 92
        typographySize = .zero; view.setNeedsLayout()
    }
    @objc private func playMessages() {
        guard !presenceSuppressed, presentedViewController == nil, !opening, view.window?.windowScene?.activationState == .foregroundActive else { return }
        let ready = BedsideMessages.shared.ready, texts = BedsideMessages.shared.readyTexts
        guard !ready.isEmpty || !texts.isEmpty else { displayStatus(BedsideText.string("No new messages."), temporary: true); return }
        displayStatus(nil)
        let player = MessagePlayerViewController(messages: ready, texts: texts, slots: slots)
        let started = BedsideMessages.shared.waitingIDs
        player.onFinish = { [weak self, weak player] in
            // Stop leaves what was already waiting. A message that arrived during playback still
            // starts on its own, and a call that takes over is not Stop.
            if player?.interrupted != true {
                let deferred = MessageAutoplay.deferredMessageIDs(startedWith: started, stillReady: BedsideMessages.shared.waitingIDs)
                if !deferred.isEmpty { self?.snooze = (Date().addingTimeInterval(MessageAutoplay.snoozeSeconds), deferred) }
            }
            self?.resume()
        }
        present(player, animated: true)
    }

    /// The camera runs only while the clock is showing and idle, nothing else needs the camera and the iPad isn't hot.
    private var cameraAvailable: Bool {
        guard !presenceSuppressed, !SystemIncomingCalls.shared.reservesFrontCamera, isViewLoaded, view.window != nil, presentedViewController == nil, parent?.presentedViewController == nil,
              notice == nil, !opening, UIApplication.shared.applicationState == .active,
              PorchDevice.experience == .bedside, FamilyCoordinator.shared.state?.busy != true,
              ProcessInfo.processInfo.thermalState != .serious, ProcessInfo.processInfo.thermalState != .critical else { return false }
        return true
    }
    /// It watches for messages only while it could start them right away: downloaded messages are waiting,
    /// it's within the caregiver's hours, and Mom hasn't just said not now.
    private var presenceAllowed: Bool {
        let ready = BedsideMessages.shared.waitingIDs
        guard cameraAvailable, !ready.isEmpty, MessageAutoplay.load().allows(Date()) else { return false }
        if let snooze, Date() < snooze.until, ready.allSatisfy({ snooze.ids.contains($0) }) { return false }
        return true
    }
    @objc private func refreshPresence() {
        let messages = presenceAllowed
        // Watching for messages sees anyone there anyway, so a separate look waits until it stops.
        let looking = !messages && attendanceLookEnds.map { Date() < $0 } == true && cameraAvailable && attendanceCameraOn
        if messages || looking { presence.start(orientation: view.window?.windowScene?.interfaceOrientation ?? .landscapeLeft, messages: messages) }
        else { presence.stop() }
    }
    /// A caregiver lets family see someone is at the iPad, and lets the camera check.
    private var attendanceCameraOn: Bool { BedsideAttendance.cameraEnabled() && FamilyCoordinator.shared.state?.shareAttendance == true }
    /// A few seconds of looking for someone at the iPad, if a caregiver lets family see that.
    private func lookForSomeone() {
        guard attendanceCameraOn else { return }
        let ends = Date().addingTimeInterval(BedsideAttendance.lookSeconds)
        attendanceLookEnds = ends
        refreshPresence()
        DispatchQueue.main.asyncAfter(deadline: .now() + BedsideAttendance.lookSeconds) { [weak self] in
            guard let self, self.attendanceLookEnds == ends else { return }
            self.attendanceLookEnds = nil; self.refreshPresence()
        }
    }
    /// A face close by. Family hear of it only if a caregiver turned that on: starting messages alone tells no one.
    private func someoneSeen() {
        guard attendanceCameraOn else { return }
        AttendanceTracker.shared.noticed()
        // Seen, so this look can stop early.
        if attendanceLookEnds != nil { attendanceLookEnds = nil; refreshPresence() }
    }
    /// Posted off the main thread on some iOS versions. Presence state is main-thread only.
    @objc private func thermalStateChanged() {
        if Thread.isMainThread { refreshPresence() } else { DispatchQueue.main.async { [weak self] in self?.refreshPresence() } }
    }
    /// Stops the message-presence camera, then calls `done` on the main queue.
    /// Does not present another screen or start presence again.
    func stopPresenceCamera(then done: @escaping () -> Void) {
        presence.stopThen { DispatchQueue.main.async(execute: done) }
    }
    /// Before anything else covers the clock or needs the camera. Nothing is snoozed.
    /// `done` runs on the main thread after the capture session has stopped, without blocking
    /// until then: blocking here deadlocks start and stop, which need the main thread themselves.
    func releaseCamera(then done: @escaping () -> Void) {
        presenceSuppressed = true
        notice?.end(); notice = nil
        cameraReleaseWaiters.append(done)
        guard cameraReleaseWaiters.count == 1 else { return }
        presence.stopThen { [weak self] in
            guard let self else { return }
            let waiters = self.cameraReleaseWaiters
            self.cameraReleaseWaiters = []
            waiters.forEach { $0() }
            guard self.cameraReleaseWaiters.isEmpty else { return }
            self.presenceSuppressed = false
            guard self.view.window != nil, self.parent != nil else { return }
            (self.parent as? PorchContainerViewController)?.reevaluateIncoming()
            guard self.cameraReleaseWaiters.isEmpty, !self.presenceSuppressed else { return }
            self.refreshPresence()
        }
    }
    private func presenceDetected() {
        presence.stop()
        guard presenceAllowed else { return }
        let notice = MessageNoticeView(count: BedsideMessages.shared.waitingCount)
        notice.onNotNow = { [weak self] in self?.declineNotice() }
        notice.onFinished = { [weak self] in self?.notice = nil; self?.playMessages() }
        notice.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(notice)
        NSLayoutConstraint.activate([notice.leadingAnchor.constraint(equalTo: view.leadingAnchor), notice.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                                     notice.topAnchor.constraint(equalTo: view.topAnchor), notice.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
        self.notice = notice
        notice.begin()
    }
    private func declineNotice() {
        notice?.end(); notice = nil
        snooze = (Date().addingTimeInterval(MessageAutoplay.snoozeSeconds), Set(BedsideMessages.shared.waitingIDs))
        refreshPresence()
    }
    @objc private func restyleDisplay() { appliedDisplayStyle = nil; updateClock() }
    @objc private func reloadSlots() {
        #if DEBUG
        // Without a family, every return to the app posts a family update before or after a preview screen opens.
        if let previewSlots { slots = previewSlots; return }
        #endif
        do { slots = try CallSlots.load() } catch { displayStatus(error.localizedDescription) }
    }
    private func refreshCallButton() { callButton.isEnabled = !opening }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses {
            guard presentedViewController == nil, let key = press.key, let slot = key.keypadDigit else {
                unhandled.insert(press); continue
            }
            if trigger.keyDown(Int(key.keyCode.rawValue)) { call(slot: slot) }
        }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        for press in presses { if let key = press.key { trigger.keyUp(Int(key.keyCode.rawValue)) } }
        super.pressesEnded(presses, with: event)
    }
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        trigger.resetKeys(); super.pressesCancelled(presses, with: event)
    }

    @objc private func showPeople() {
        guard !presenceSuppressed, presentedViewController == nil else { return }
        let picker = PeoplePickerViewController(slots: slots)
        picker.onCall = { [weak self, weak picker] number in
            picker?.dismiss(animated: true) { self?.call(slot: number) }
        }
        present(picker, animated: true)
    }

    private func call(slot: Int) {
        // The camera is still stopping for a screen that's about to appear. Ignore the key until it does.
        guard !presenceSuppressed else { return }
        // Any key answers the messages notice: the messages and call keys mean Not now; a person's key calls them instead.
        if let notice {
            let action = slots.action(for: slot)
            notice.notNow()
            if action == .messages || action == .callControl { return }
        }
        guard !opening, presentedViewController == nil,
              view.window?.windowScene?.activationState == .foregroundActive else { return }
        let action = slots.action(for: slot)
        if action == .messages { playMessages(); return }
        if action == .callControl || action == .toggleVideo {
            displayStatus(BedsideText.string(action == .callControl ? "Use this key to answer or end a call." : "Use this key to turn your camera off or on during a video call."), temporary: true)
            return
        }
        if let group = slots.group(for: slot) {
            // Only people still on Porch are rung. Until the first check-in, the server decides.
            let people = FamilyCoordinator.shared.state.map { state in group.memberIDs.filter { id in state.people.contains { $0.id == id } } } ?? group.memberIDs
            guard !people.isEmpty else {
                showError("Finish Porch setup", message: "Open caregiver mode and choose people on Porch for this key."); return
            }
            startFamilyCall(RecipientAppearance.groupContact(group), memberID: nil, mode: group.mode, group: people)
            return
        }
        // A key with no action has no one to call either.
        guard let contact = slots.contact(for: slot) else {
            displayStatus(BedsideText.string("No one is assigned to %@.\nPlease choose another number.", CallSlots.symbol(for: slot)), temporary: true)
            return
        }
        guard let native = contact.nativeCall else {
            showError("Finish Porch setup", message: "Open caregiver mode and invite this person to Porch or add their phone number."); return
        }
        startFamilyCall(contact, memberID: contact.familyMemberID, mode: native.mode)
    }

    private func displayStatus(_ text: String?, temporary: Bool = false) {
        statusTimer?.invalidate(); statusTimer = nil
        statusLabel.text = text
        guard temporary, text != nil else { return }
        statusLabel.accessibilityLanguage = BedsideText.language.speechLanguage
        UIAccessibility.post(notification: .announcement, argument: text)
        let timer = Timer(timeInterval: 5, repeats: false) { [weak self] timer in
            guard let self, self.statusTimer === timer else { return }
            self.statusLabel.text = nil
            self.statusTimer = nil
        }
        statusTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /// `group`: the people a group key rings at once, who all get the message if no one answers.
    private func startFamilyCall(_ contact: CallContact, memberID: String?, mode: NativeCall.Mode, group: [String]? = nil) {
        guard PorchDevice.credential(for: .bedside) != nil, !opening else {
            showError("Porch isn't ready", message: "Check People and Drop-in in caregiver mode, then try again."); return
        }
        guard trigger.allowLaunch(at: ProcessInfo.processInfo.systemUptime) else { return }
        cancelOpening = false
        Cell2JackKeypad.shared.record(["kind": "callStartRequested", "digitSource": "shared touch/keyboard/USB handler"])
        opening = true; refreshCallButton(); refreshPresence()
        // Said while the call is set up, so whoever pressed the key hears straight away who they're calling.
        let announcement = OutgoingCallAnnouncement(calling: contact.name)
        self.announcement = announcement
        Task { [weak self] in
            guard let self else { return }
            defer { self.opening = false; self.announcement = nil; self.refreshCallButton(); self.refreshPresence() }
            do {
                let session: FamilyCallSession
                if let group { session = try await FamilyCoordinator.shared.startGroupCall(memberIDs: group, name: contact.name, mode: mode) }
                else { session = try await FamilyCoordinator.shared.startCall(targetID: memberID, name: contact.name, mode: mode, dropIn: false, waitSeconds: contact.phoneNumber == nil ? 45 : CallPreferences.fallbackSeconds()) }
                if self.cancelOpening {
                    await session.end()
                    Cell2JackKeypad.shared.record(["kind": "pendingCallCancelled"])
                    return
                }
                Cell2JackKeypad.shared.record(["kind": "callSessionCreated"])
                guard self.presentedViewController == nil, UIApplication.shared.applicationState == .active else { announcement.stop(); await session.end(); return }
                let screen = try NativeCallViewController.paired(session, contact: contact)
                if let recipients = group ?? memberID.map({ [$0] }) { screen.onUnanswered = { [weak self] in self?.leaveMessage(for: contact, memberIDs: recipients, mode: mode, reason: .unanswered) } }
                screen.announcement = announcement
                self.present(screen, animated: true)
            } catch {
                if self.cancelOpening { return }
                Cell2JackKeypad.shared.record(["kind": "callStartFailed", "error": error.localizedDescription])
                // They're on Do Not Disturb on their phone: never their regular phone either. A message, as when their
                // Porch can't ring, or else just that they aren't available.
                if (error as? FamilyServiceError)?.code == "doNotDisturb" {
                    // A group key's message goes to both, and "didn't answer" reads right for two people.
                    if let recipients = group ?? memberID.map({ [$0] }), CallPreferences.leaveMessageWhenUnanswered() {
                        await announcement.finished()
                        if self.cancelOpening { return }
                        self.leaveMessage(for: contact, memberIDs: recipients, mode: mode, reason: group == nil ? .unavailable : .unanswered)
                    } else { announcement.stop(); self.displayStatus(BedsideText.string("%@ isn't available right now.", contact.name), temporary: true) }
                // A lost response may still have created a Porch call. Only a
                // confirmed offline result permits an unpaired phone handoff.
                } else if contact.phoneNumber != nil, (error as? FamilyServiceError)?.code == "offline", UIApplication.shared.applicationState == .active, self.presentedViewController == nil {
                    do {
                        let screen = try NativeCallViewController.phoneFallback(contact)
                        screen.announcement = announcement
                        self.present(screen, animated: true)
                    } catch { announcement.stop(); self.showError(BedsideText.string("Couldn't call %@", contact.name), message: error.localizedDescription) }
                } else if let recipients = group ?? memberID.map({ [$0] }), (error as? FamilyServiceError)?.code == "offline", CallPreferences.leaveMessageWhenUnanswered() {
                    // Their Porch app can't ring and there's no phone to try: leave a message, as for a missed call.
                    // The message screen says they aren't available, so it waits for who was called to be said.
                    // A group's "didn't answer" reads right for two people.
                    await announcement.finished()
                    if self.cancelOpening { return }
                    self.leaveMessage(for: contact, memberIDs: recipients, mode: mode, reason: group == nil ? .unavailable : .unanswered)
                } else { announcement.stop(); self.showError(BedsideText.string("Couldn't call %@", contact.name), message: error.localizedDescription) }
            }
        }
    }

    /// A Porch call that wasn't answered, and didn't ring through to a regular phone, records a message.
    private func leaveMessage(for contact: CallContact, memberIDs: [String], mode: NativeCall.Mode, reason: BedsideVoicemailViewController.Reason) {
        guard !presenceSuppressed, CallPreferences.leaveMessageWhenUnanswered(), presentedViewController == nil,
              view.window?.windowScene?.activationState == .foregroundActive else { return }
        let screen = BedsideVoicemailViewController(contact: contact, memberIDs: memberIDs, mode: mode, reason: reason)
        screen.onFinish = { [weak self] in self?.resume() }
        present(screen, animated: true)
    }

    @objc private func heldSetup(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began { UIImpactFeedbackGenerator(style: .light).impactOccurred(); showSetup() }
    }
    @objc private func tappedSetup() { showSetup() }
    @objc private func accessibleSetup() -> Bool { showSetup(); return true }

    /// `replacing` sets up a new Porch in place of this one, from a setup link opened here and confirmed.
    func showSetup(replacing: Bool = false) {
        guard !presenceSuppressed, presentedViewController == nil else { return }
        trigger.resetKeys(); resignFirstResponder()
        // Until this iPad is set up, the caregiver button sets it up, ending at the keypad if they choose.
        guard let profile = PorchDevice.credential(for: .bedside), !replacing else {
            present(BedsideSetup.start(replacing: replacing) { [weak self] keypad in if keypad { self?.showUnlockedSetup() } }, animated: true); return
        }
        let gate = CaregiverPINViewController(profile: profile)
        gate.onUnlock = { [weak self] in
            // A setup that stopped after its PIN goes on from its number.
            guard BedsideSetup.unfinished else { self?.showUnlockedSetup(); return }
            self?.present(BedsideSetup.resume { [weak self] keypad in if keypad { self?.showUnlockedSetup() } }, animated: true)
        }
        present(PorchStyle.navigation(gate), animated: true)
    }

    private func showUnlockedSetup() {
        guard !presenceSuppressed, presentedViewController == nil else { return }
        trigger.resetKeys()
        resignFirstResponder()
        let home = FamilyAdminViewController(slots: slots)
        home.onSaveSlots = { [weak self] updated in
            try updated.save()
            self?.slots = updated
            FamilyCoordinator.shared.reportKeypad(updated)
        }
        // With room, the settings pages show beside their list.
        present(traitCollection.horizontalSizeClass == .regular ? CaregiverSplitViewController(home: home) : PorchStyle.navigation(home), animated: true)
    }

    private func showError(_ title: String, message: String) {
        let alert = UIAlertController(title: BedsideText.string(title), message: BedsideText.error(message), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: BedsideText.string("OK"), style: .default))
        present(alert, animated: true)
    }
}

final class PeoplePickerViewController: UIViewController {
    var onCall: ((Int) -> Void)?
    private let slots: CallSlots
    private let grid = UIStackView()
    private let heading = PorchStyle.systemLabel(BedsideText.string("Who would you like to call?"), size: 40, color: PorchStyle.nightText, weight: .semibold)
    private let back = PorchStyle.systemButton(BedsideText.string("Back to clock"), symbol: "clock", filled: false)
    private var trigger = CallTrigger()
    private var columns = 0
    private var gridWidth: CGFloat = 0
    private var choosing = false
    init(slots: CallSlots) {
        self.slots = slots
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }
    required init?(coder: NSCoder) { fatalError("Use init(slots:)") }
    override var canBecomeFirstResponder: Bool { true }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = PorchStyle.night
        heading.textAlignment = .center
        back.configuration?.baseForegroundColor = PorchStyle.nightText
        applyTextSizes()
        back.configuration?.baseBackgroundColor = PorchStyle.nightSurface
        back.configuration?.background.backgroundColor = PorchStyle.nightSurface
        back.configuration?.contentInsets = .init(top: 20, leading: 24, bottom: 20, trailing: 24)
        back.configuration?.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 32)
        back.accessibilityIdentifier = "people.back"
        back.heightAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true
        back.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        grid.axis = .vertical; grid.spacing = 16
        let scroll = UIScrollView()
        let stack = UIStackView(arrangedSubviews: [heading, grid])
        stack.axis = .vertical; stack.spacing = 24
        [stack, scroll, back].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        view.addSubview(scroll); view.addSubview(back); scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: back.topAnchor, constant: -16),
            back.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            back.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            back.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 48),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -32),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -64)
        ])
        BedsideText.applyAccessibilityLanguage(to: view)
    }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); becomeFirstResponder() }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass { applyTextSizes() }
    }
    /// Larger words when the window is wide, as on a full-screen iPad.
    private func applyTextSizes() {
        let regularWidth = traitCollection.horizontalSizeClass == .regular
        heading.font = PorchStyle.systemFont(regularWidth ? 60 : 40, weight: .semibold)
        back.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = PorchStyle.centeredTextAttributes(attributes); attributes.font = PorchStyle.systemFont(regularWidth ? 40 : 30, weight: .semibold); return attributes
        }
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The grid fills the safe area, which a side bar can narrow without changing the view's size.
        let width = view.safeAreaLayoutGuide.layoutFrame.width
        let count = traitCollection.preferredContentSizeCategory.isAccessibilityCategory || width < 600 ? 1 : 2
        guard columns != count || abs(gridWidth - width) > 1 else { return }
        columns = count; gridWidth = width
        let cardWidth = (width - 64 - CGFloat(count - 1) * 16) / CGFloat(count)
        let nameSize = max(54, min(88, cardWidth * 0.18))
        let numberSize = max(36, min(48, cardWidth * 0.10))
        grid.arrangedSubviews.forEach { grid.removeArrangedSubview($0); $0.removeFromSuperview() }
        let people = CallSlots.digits.compactMap { index in (slots.contact(for: index) ?? slots.group(for: index).map(RecipientAppearance.groupContact)).map { (index, $0) } }
        if people.isEmpty {
            grid.addArrangedSubview(PorchStyle.systemLabel(BedsideText.string("Your caregiver can add people using the settings icon on the clock screen."), size: 24, color: PorchStyle.nightText))
        }
        for start in stride(from: 0, to: people.count, by: columns) {
            let row = UIStackView(); row.spacing = 16; row.distribution = .fillEqually
            for index in start..<min(start + columns, people.count) {
                let (number, person) = people[index]
                let button = PorchStyle.systemButton(person.name)
                button.configuration?.subtitle = BedsideText.string("Press %@", CallSlots.symbol(for: number))
                button.configuration?.image = RecipientAppearance.cardPhoto(person.photoData, width: cardWidth - 40)
                button.configuration?.imagePlacement = .top
                button.configuration?.imagePadding = 20
                button.configuration?.titleAlignment = .center
                button.configuration?.titleLineBreakMode = .byWordWrapping
                button.configuration?.subtitleLineBreakMode = .byWordWrapping
                button.configuration?.titlePadding = 12
                button.configuration?.contentInsets = .init(top: 28, leading: 20, bottom: 28, trailing: 20)
                let color = RecipientAppearance.color(hex: person.buttonColorHex)
                let foreground = RecipientAppearance.foreground(on: color)
                button.configuration?.cornerStyle = .fixed
                button.configuration?.background.cornerRadius = 24
                button.configuration?.baseBackgroundColor = color
                button.configuration?.baseForegroundColor = foreground
                button.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                    var attributes = PorchStyle.centeredTextAttributes(attributes); attributes.font = PorchStyle.systemFont(nameSize, weight: .semibold); return attributes
                }
                button.configuration?.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                    var attributes = PorchStyle.centeredTextAttributes(attributes); attributes.font = PorchStyle.systemFont(numberSize, weight: .medium); attributes.foregroundColor = foreground; return attributes
                }
                button.accessibilityIdentifier = "people.person.\(CallSlots.symbol(for: number))"
                button.accessibilityLanguage = BedsideText.language.speechLanguage
                button.accessibilityLabel = BedsideText.string("Call %@, key %@", person.name, CallSlots.symbol(for: number))
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: max(200, nameSize * 3.5)).isActive = true
                button.addAction(UIAction { [weak self] _ in self?.choose(number) }, for: .touchUpInside)
                row.addArrangedSubview(button)
            }
            for _ in row.arrangedSubviews.count..<columns { row.addArrangedSubview(UIView()) }
            grid.addArrangedSubview(row)
        }
    }
    private func choose(_ number: Int) {
        guard !choosing, slots.contact(for: number) != nil || slots.group(for: number) != nil else { return }
        choosing = true; view.isUserInteractionEnabled = false; onCall?(number)
    }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses {
            guard let key = press.key, let number = key.keypadDigit else { unhandled.insert(press); continue }
            if trigger.keyDown(Int(key.keyCode.rawValue)) { choose(number) }
        }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        for press in presses { if let key = press.key { trigger.keyUp(Int(key.keyCode.rawValue)) } }
        super.pressesEnded(presses, with: event)
    }
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        trigger.resetKeys(); super.pressesCancelled(presses, with: event)
    }
}

extension CallViewController: Cell2JackDigitReceiving {
    @objc private func updatePhoneKeypadStatus() {
        displayPhoneKeypadStatus(Cell2JackKeypad.shared.status, enabled: Cell2JackKeypad.shared.enabled)
    }
    func displayPhoneKeypadStatus(_ status: String, enabled: Bool) {
        // Only the brief success confirmation belongs in the app UI.
        // Connection diagnostics stay in the local diagnostic files.
        let visibleStatus = enabled && status == "Phone keypad ready" ? status : nil
        // Duplicate status notifications must not restart the ready confirmation.
        guard visibleStatus != displayedPhoneKeypadStatus else { return }
        displayedPhoneKeypadStatus = visibleStatus
        phoneKeypadStatusTimer?.invalidate()
        phoneKeypadStatusTimer = nil
        phoneKeypadStatus.text = visibleStatus
        phoneKeypadStatus.isHidden = visibleStatus == nil
        if visibleStatus == "Phone keypad ready" {
            phoneKeypadStatusTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
                self?.phoneKeypadStatus.isHidden = true
                self?.phoneKeypadStatusTimer = nil
            }
        }
    }
    func receiveCell2JackDigit(_ digit: Int) -> String {
        guard presentedViewController == nil else { return "clock covered" }
        if opening {
            return slots.action(for: digit) == .callControl ? cancelPendingCall() : "call already opening"
        }
        call(slot: digit)
        return "clock key dispatched"
    }
    func receiveCell2JackHangUp() -> String {
        guard presentedViewController == nil else { return "no call to end" }
        if opening { return cancelPendingCall() }
        // A new call screen waits for the presence camera to stop before it appears.
        guard awaitingPresentation != nil else { return "no call to end" }
        hangUpAwaitingPresentation = true
        return "held for the screen that is opening"
    }
    private func cancelPendingCall() -> String {
        cancelOpening = true; announcement?.stop()
        displayStatus(BedsideText.string("Ending call…"))
        return "cancel pending call requested"
    }
}
extension PeoplePickerViewController: Cell2JackDigitReceiving {
    func receiveCell2JackDigit(_ digit: Int) -> String {
        choose(digit)
        return "people picker key dispatched"
    }
}
