import UIKit
import AVFoundation
import PorchCore

/// Calls to and from the bedside. Ringing, screening and call history are kept with the household, so caregiver mode
/// on a family phone has them too. Phone fallback, leaving a message and hanging up after silence are the bedside's own.
/// Changes apply right away.
final class CallSettingsViewController: CaregiverPageViewController {
    private let defaults: UserDefaults
    private let testTone = PorchTonePlayer()
    private let testAnnouncement = PorchIncomingAudio()
    private let soundStatus = PorchStyle.label("", size: 15)
    private var soundTimer: Timer?

    init(admin: FamilyAdminViewController, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init(admin: admin)
    }
    required init?(coder: NSCoder) { fatalError("Use init(admin:defaults:)") }
    override func viewDidLoad() { super.viewDidLoad(); title = "Calls" }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); stopSoundTests() }

    override func build(_ admin: FamilyAdminViewController, _ state: FamilyAdminState?) {
        let name = admin.lovedOne
        let screening = state?.callScreening
        content.addArrangedSubview(group("Calls to \(name)", rows: [awayRow(admin, state)] + (admin.onBedside ? [voicemailRow(admin)] : []) + [blockRow(admin, screening), blockedRow(screening)]))
        guard admin.onBedside else {
            content.addArrangedSubview(group(rows: [historyRow(admin)]))
            return
        }
        content.addArrangedSubview(group("Calls from \(name)", rows: [fallbackRow(), leaveMessageRow()]))
        var all = [silenceToggle()]
        if CallPreferences.disconnectAfterSilence(in: defaults) { all.append(silenceRow()) }
        content.addArrangedSubview(group("All calls", rows: all + [historyRow(admin), soundsRow()]))
    }

    static func duration(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds) sec" : seconds % 60 == 0 ? "\(seconds / 60) min" : "\(seconds / 60) min \(seconds % 60) sec"
    }

    /// Where calls go while the bedside's person is away: Off, until when, or On until someone ends it.
    private func awayRow(_ admin: FamilyAdminViewController, _ state: FamilyAdminState?) -> UIView {
        let away = state?.away
        let row = linkRow("Away", value: away.map { AwayText.until($0.until) ?? "On" } ?? "Off", symbol: "clock",
                          valueColor: away == nil ? nil : PhoneOutStyle.title) { [weak self, weak admin] in
            guard let self, let admin else { return }
            self.push(AwayViewController(admin: admin))
        }
        row.accessibilityIdentifier = "calls.away"
        row.isEnabled = state != nil
        return row
    }
    /// The household's wait, which needs the pairing and a connection to load.
    private func voicemailRow(_ admin: FamilyAdminViewController) -> UIView {
        let saved = FamilyCoordinator.shared.state.map { $0.ringSeconds ?? CallPreferences.defaultVoicemailSeconds }
        let stepper = UIStepper()
        stepper.minimumValue = Double(CallPreferences.voicemailRange.lowerBound)
        stepper.maximumValue = Double(CallPreferences.voicemailRange.upperBound)
        stepper.stepValue = 5
        stepper.value = Double(saved ?? CallPreferences.defaultVoicemailSeconds)
        // One change once the caregiver lets go, rather than one per step.
        stepper.isContinuous = false
        stepper.isEnabled = saved != nil
        stepper.accessibilityIdentifier = "calls.voicemailWait"
        let value = PorchStyle.label(saved.map { Self.duration($0) } ?? "–")
        let row = stepperRow("Ring before voicemail", value: value, stepper)
        stepper.addAction(UIAction { [weak admin, weak stepper, weak value] _ in
            guard let admin, let stepper else { return }
            let chosen = Int(stepper.value)
            // What the page showed before this tap. The control has already moved.
            let previous = FamilyCoordinator.shared.state.map { $0.ringSeconds ?? CallPreferences.defaultVoicemailSeconds }
            value?.text = Self.duration(chosen); stepper.accessibilityValue = value?.text
            // Waits for this change to save before taking the next, which the page then shows as saved.
            stepper.isEnabled = false
            Task { [weak stepper, weak value] in
                let saved = await admin.perform("setRingSeconds", ["seconds": chosen])
                // A save that never started doesn't redraw the page, so the stepper would stay stuck on the unsaved time.
                guard !saved, let stepper, stepper.superview != nil else { return }
                if let previous {
                    stepper.value = Double(previous)
                    value?.text = CallSettingsViewController.duration(previous)
                    stepper.accessibilityValue = value?.text
                }
                stepper.isEnabled = FamilyCoordinator.shared.state != nil
            }
        }, for: .valueChanged)
        return row
    }
    private func blockRow(_ admin: FamilyAdminViewController, _ screening: CallScreening?) -> UIView {
        let block = UISwitch(); block.isOn = screening?.enabled == true
        block.isEnabled = screening != nil
        block.accessibilityIdentifier = "calls.blockUnknown"
        block.addAction(UIAction { [weak admin, weak block] _ in
            guard let admin, let block else { return }
            Task { await admin.perform("setBlockUnknownCallers", ["enabled": block.isOn]) }
        }, for: .valueChanged)
        let detail = screening == nil ? "Not available on this Porch's server yet."
            : screening?.enabled == true ? "Only keypad contacts and numbers you allow can ring." : nil
        return toggleRow("Block unknown callers", detail: detail, block)
    }
    private func blockedRow(_ screening: CallScreening?) -> UIView {
        let blocked = screening?.blocked ?? [], allowed = screening?.allowed ?? []
        let text = UIStackView(arrangedSubviews: [PorchStyle.label("Blocked numbers", size: 18, color: PorchStyle.ink)])
        text.axis = .vertical; text.spacing = 2
        if !allowed.isEmpty { text.addArrangedSubview(PorchStyle.label("\(allowed.count) allowed", size: 15)) }
        let count = FamilyAdminViewController.singleLine(PorchStyle.label(blocked.isEmpty ? "None" : "\(blocked.count)", size: 18))
        let list = PorchListRow([text, count], label: blocked.isEmpty ? "Blocked numbers, none" : "Blocked numbers, \(blocked.count)") { [weak self] in
            guard let self, let admin = self.admin else { return }
            self.push(BlockedCallersViewController(admin: admin))
        }
        list.accessibilityIdentifier = "calls.blockedNumbers"
        list.isEnabled = screening != nil
        return list
    }
    private func fallbackRow() -> UIView {
        let stepper = UIStepper()
        stepper.minimumValue = Double(CallPreferences.fallbackRange.lowerBound)
        stepper.maximumValue = Double(CallPreferences.fallbackRange.upperBound)
        stepper.stepValue = 5
        stepper.value = Double(CallPreferences.fallbackSeconds(in: defaults))
        stepper.accessibilityIdentifier = "calls.fallbackWait"
        let value = PorchStyle.label(Self.duration(Int(stepper.value)))
        let row = stepperRow("Try their phone after", value: value, stepper)
        stepper.addAction(UIAction { [weak self, weak stepper, weak value] _ in
            guard let self, let stepper else { return }
            CallPreferences.saveFallbackSeconds(Int(stepper.value), in: self.defaults)
            value?.text = Self.duration(Int(stepper.value)); stepper.accessibilityValue = value?.text
        }, for: .valueChanged)
        return row
    }
    private func leaveMessageRow() -> UIView {
        let leave = UISwitch(); leave.isOn = CallPreferences.leaveMessageWhenUnanswered(in: defaults)
        leave.accessibilityIdentifier = "calls.leaveMessage"
        leave.addAction(UIAction { [weak self, weak leave] _ in
            guard let self, let leave else { return }
            CallPreferences.saveLeaveMessageWhenUnanswered(leave.isOn, in: self.defaults)
        }, for: .valueChanged)
        return toggleRow("Leave a message if no one answers", leave)
    }
    private func silenceToggle() -> UIView {
        let silence = UISwitch(); silence.isOn = CallPreferences.disconnectAfterSilence(in: defaults)
        silence.accessibilityIdentifier = "calls.silence"
        silence.addAction(UIAction { [weak self, weak silence] _ in
            guard let self, let silence else { return }
            CallPreferences.saveSilence(enabled: silence.isOn, seconds: CallPreferences.silenceSeconds(in: self.defaults), in: self.defaults)
            self.render()
        }, for: .valueChanged)
        return toggleRow("End calls after silence", silence)
    }
    /// Whole minutes. A time saved in seconds by an older version shows as it is until it's changed,
    /// and the first + or − then moves one minute from that time.
    private func silenceRow() -> UIView {
        let seconds = CallPreferences.silenceSeconds(in: defaults)
        let minimumMinutes = 1
        let maximumMinutes = CallPreferences.silenceRange.upperBound / 60
        let stepper = UIStepper()
        stepper.stepValue = 1
        stepper.maximumValue = Double(maximumMinutes)
        stepper.accessibilityIdentifier = "calls.silenceMinutes"
        // Park a leftover on the minute below it, with room to step down. Under a minute,
        // park below the minimum so the first + lands on one minute.
        let partial = seconds % 60 != 0
        let floorMinutes = seconds / 60
        if partial && floorMinutes >= minimumMinutes {
            stepper.minimumValue = Double(floorMinutes - 1)
            stepper.value = Double(floorMinutes)
        } else if partial {
            stepper.minimumValue = 0
            stepper.value = 0
        } else {
            stepper.minimumValue = Double(minimumMinutes)
            stepper.value = Double(min(maximumMinutes, max(minimumMinutes, seconds / 60)))
        }
        let value = PorchStyle.label(Self.duration(seconds))
        let row = stepperRow("After no one talks for", value: value, stepper)
        var pending = seconds
        var applying = false
        stepper.addAction(UIAction { [weak self, weak stepper, weak value] _ in
            guard let self, let stepper, !applying else { return }
            applying = true
            defer { applying = false }
            let next = CallPreferences.silenceSeconds(choosing: Int(stepper.value.rounded()), from: pending)
            CallPreferences.saveSilence(enabled: true, seconds: next, in: self.defaults)
            pending = CallPreferences.silenceSeconds(in: self.defaults)
            // Snapping the control back onto whole minutes can itself change its value.
            stepper.minimumValue = Double(minimumMinutes)
            stepper.maximumValue = Double(maximumMinutes)
            stepper.value = Double(pending / 60)
            value?.text = Self.duration(pending); stepper.accessibilityValue = value?.text
        }, for: .valueChanged)
        return row
    }
    private func historyRow(_ admin: FamilyAdminViewController) -> UIView {
        let history = linkRow("Call history", symbol: "clock.arrow.circlepath") { [weak self, weak admin] in
            guard let self, let admin else { return }
            self.push(CallHistoryViewController(remote: admin.remote))
        }
        history.accessibilityIdentifier = "calls.history"
        return history
    }
    private func soundsRow() -> UIView {
        let ring = PorchStyle.button("Ringing", symbol: "speaker.wave.2", filled: false)
        let announcement = PorchStyle.button("Drop-in announcement", symbol: "person.wave.2", filled: false)
        ring.accessibilityIdentifier = "calls.testRinging"; announcement.accessibilityIdentifier = "calls.testAnnouncement"
        ring.accessibilityLabel = "Test ringing"; announcement.accessibilityLabel = "Test drop-in announcement"
        ring.addTarget(self, action: #selector(testRing), for: .touchUpInside)
        announcement.addTarget(self, action: #selector(testVoice), for: .touchUpInside)
        let buttons = UIStackView(arrangedSubviews: [ring, announcement])
        buttons.spacing = 8; buttons.distribution = .fillEqually
        soundStatus.isHidden = soundStatus.text?.isEmpty != false
        let stack = UIStackView(arrangedSubviews: [PorchStyle.label("Test sounds", size: 18, color: PorchStyle.ink), buttons, soundStatus])
        stack.axis = .vertical; stack.spacing = 8
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = .init(top: 12, leading: 16, bottom: 12, trailing: 16)
        return stack
    }

    private func stopSoundTests() { soundTimer?.invalidate(); soundTimer = nil; testTone.stop(); testAnnouncement.stop() }
    private func outputDescription() -> String {
        let session = AVAudioSession.sharedInstance()
        let output = session.currentRoute.outputs.map(\.portName).joined(separator: ", ")
        return "Output: \(output.isEmpty ? "system default" : output) · Media volume: \(Int(session.outputVolume * 100))%"
    }
    private func showSound(_ text: String) { soundStatus.text = text; soundStatus.isHidden = false }
    @objc private func testRing() {
        stopSoundTests()
        let started = testTone.play(.incoming)
        showSound(started ? "Playing a three-second ringing test.\n\(outputDescription())" : "Couldn't play the sound. Check the iPad's volume and try again.")
        soundTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in Task { @MainActor [weak self] in self?.testTone.stop() } }
    }
    @objc private func testVoice() {
        stopSoundTests()
        let language = BedsidePreferences.load().language
        showSound("Playing the drop-in announcement in the bedside language.\n\(outputDescription())")
        testAnnouncement.announce(name: language.text("A family member"), video: true, language: language) { [weak self] success in
            self?.showSound(success ? "Announcement finished. No call was placed." : "Couldn't play the announcement. Check the iPad's volume.")
        }
    }
}

/// Away, opened from Calls: who takes the bedside's calls while its person is in hospital or on a trip, and until when.
/// Calls to the bedside, by phone or Porch, ring that family member instead, and drop-ins are off (lib/family/away.ts).
/// Starting or changing it needs the PIN; ending it doesn't.
final class AwayViewController: CaregiverPageViewController {
    /// When it ends: 9 AM tomorrow, 9 AM a week from today, 9 AM on a chosen day, or when someone ends it.
    enum Until: Equatable { case tomorrow, week, day, open }
    /// Sends a change and says whether it was made. Tests stand in for the server here.
    private let send: @MainActor (String, [String: Any]) async -> Bool
    private let now: () -> Date
    private var memberID: String?
    private var until = Until.tomorrow
    /// 9 AM on the chosen day, or the end Away has if it isn't one of the others.
    private var day: Date?
    /// The calendar for choosing a day is open.
    private var choosingDay = false
    private var saving = false
    /// What the choices were last reset to, so a change another caregiver makes shows here.
    private var shown: FamilyAway??

    init(admin: FamilyAdminViewController, now: @escaping () -> Date = Date.init, send: (@MainActor (String, [String: Any]) async -> Bool)? = nil) {
        self.now = now
        self.send = send ?? { [weak admin] action, values in
            guard let admin else { return false }
            return action == "endAway" ? await admin.endAway() : await admin.perform(action, values)
        }
        super.init(admin: admin)
    }
    required init?(coder: NSCoder) { fatalError("Use init(admin:)") }
    override func viewDidLoad() { super.viewDidLoad(); title = "Away" }

    override func build(_ admin: FamilyAdminViewController, _ state: FamilyAdminState?) {
        let people = (state?.people ?? []).filter { $0.role == .family }
        let away = state?.away
        if shown != .some(away) { reset(to: away, people: people) }
        var who: [UIView] = people.map { personRow($0, admin: admin) }
        if who.isEmpty { who.append(listRow([PorchStyle.label("Invite someone to Porch first.", size: 16)])) }
        let ring = group("Calls ring", rows: who)
        ring.accessibilityIdentifier = "away.people"
        content.addArrangedSubview(ring)
        var ends: [UIView] = [choiceRow("Tomorrow, 9 AM", chosen: until == .tomorrow, identifier: "away.until.tomorrow") { [weak self] in self?.choose(.tomorrow) },
                              choiceRow("In a week", chosen: until == .week, identifier: "away.until.week") { [weak self] in self?.choose(.week) },
                              choiceRow(day.map { AwayText.dayLabel($0, now: now()) } ?? "Choose a day", chosen: until == .day, identifier: "away.until.day") { [weak self] in self?.chooseDay() }]
        if until == .day && choosingDay { ends.append(calendar()) }
        ends.append(choiceRow("Until you turn it off", chosen: until == .open, identifier: "away.until.open") { [weak self] in self?.choose(.open) })
        let when = group("Until", rows: ends)
        when.accessibilityIdentifier = "away.until"
        content.addArrangedSubview(when)
        content.addArrangedSubview(actions(on: away != nil, name: admin.lovedOne, changed: changed(from: away)))
    }

    /// The choices as Away is now: who and until when while it's on, or tomorrow morning for the only family member there is.
    private func reset(to away: FamilyAway?, people: [FamilyPerson]) {
        shown = .some(away); choosingDay = false; day = nil
        guard let away else { memberID = people.count == 1 ? people.first?.id : nil; until = .tomorrow; return }
        memberID = away.toID
        guard let end = away.until else { until = .open; return }
        if end == AwayText.nineAM(daysFromToday: 1, now: now()).timeIntervalSince1970 { until = .tomorrow }
        else if end == AwayText.nineAM(daysFromToday: 7, now: now()).timeIntervalSince1970 { until = .week }
        else { until = .day; day = Date(timeIntervalSince1970: end) }
    }
    /// When the choices end Away, in seconds since 1970, or nil for until someone ends it.
    private var untilSeconds: Int? {
        switch until {
        case .tomorrow: return Int(AwayText.nineAM(daysFromToday: 1, now: now()).timeIntervalSince1970)
        case .week: return Int(AwayText.nineAM(daysFromToday: 7, now: now()).timeIntervalSince1970)
        case .day: return day.map { Int($0.timeIntervalSince1970) }
        case .open: return nil
        }
    }
    private func changed(from away: FamilyAway?) -> Bool {
        guard let away else { return true }
        return memberID != away.toID || untilSeconds.map(TimeInterval.init) != away.until
    }

    private func personRow(_ person: FamilyPerson, admin: FamilyAdminViewController) -> UIView {
        let photo = FamilyPhotos.shared.data(for: person.photoID)
        if photo == nil { admin.loadPhoto(of: person) }
        let chosen = person.id == memberID
        var views: [UIView] = [FamilyAdminViewController.avatar(person.name, photo: photo, size: 36), FamilyAdminViewController.text(person.name, [])]
        // On a caregiver's phone, which of them is this phone.
        let mine = !admin.onBedside && person.id == admin.myID
        if mine { views.append(Self.youTag()) }
        views.append(Self.check(chosen))
        let row = PorchListRow(views, label: mine ? "\(person.name), you" : person.name, chevron: false) { [weak self] in
            guard let self, self.memberID != person.id else { return }
            self.memberID = person.id; self.render()
        }
        row.accessibilityIdentifier = "away.person.\(person.id)"
        // After `isEnabled`, which sets the row's traits afresh.
        row.isEnabled = !saving
        if chosen { row.accessibilityTraits.insert(.selected) }
        return row
    }
    private func choiceRow(_ title: String, chosen: Bool, identifier: String, action: @escaping () -> Void) -> PorchListRow {
        let row = PorchListRow([PorchStyle.label(title, size: 18, color: PorchStyle.ink), Self.check(chosen)], label: title, chevron: false, action: action)
        row.accessibilityIdentifier = identifier
        row.isEnabled = !saving
        if chosen { row.accessibilityTraits.insert(.selected) }
        return row
    }
    private static func check(_ chosen: Bool) -> UIView {
        let check = UIImageView(image: chosen ? UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .bold)) : nil)
        check.tintColor = PorchStyle.accent
        check.contentMode = .center
        check.setContentHuggingPriority(.required, for: .horizontal)
        check.widthAnchor.constraint(equalToConstant: 24).isActive = true
        return check
    }
    /// A small "You" beside this phone's own name.
    private static func youTag() -> UIView {
        let label = PorchStyle.label("You", size: 13, color: PorchStyle.secondary, weight: .semibold)
        label.numberOfLines = 1
        let tag = UIView()
        tag.backgroundColor = PorchStyle.rgb(0xEFE5D6)
        tag.layer.cornerRadius = 10
        label.translatesAutoresizingMaskIntoConstraints = false
        tag.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: tag.leadingAnchor, constant: 8), label.trailingAnchor.constraint(equalTo: tag.trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: tag.topAnchor, constant: 2), label.bottomAnchor.constraint(equalTo: tag.bottomAnchor, constant: -2),
        ])
        tag.setContentHuggingPriority(.required, for: .horizontal)
        tag.setContentCompressionResistancePriority(.required, for: .horizontal)
        tag.isAccessibilityElement = false
        return FamilyAdminViewController.singleLine(tag)
    }
    /// The month to choose a day in, from the first day Away can end through 90 days ahead. Away ends at 9 AM on it.
    private func calendar() -> UIView {
        let range = AwayText.dayRange(now: now())
        let picker = UIDatePicker()
        picker.datePickerMode = .date
        picker.preferredDatePickerStyle = .inline
        picker.tintColor = PorchStyle.accent
        picker.minimumDate = AwayText.nineAM(daysFromToday: range.lowerBound, now: now())
        picker.maximumDate = AwayText.nineAM(daysFromToday: range.upperBound, now: now())
        if let day { picker.date = day }
        picker.accessibilityIdentifier = "away.calendar"
        picker.addAction(UIAction { [weak self, weak picker] _ in
            guard let self, let picker else { return }
            let today = Calendar.current.startOfDay(for: self.now())
            let days = Calendar.current.dateComponents([.day], from: today, to: Calendar.current.startOfDay(for: picker.date)).day ?? range.lowerBound
            self.day = AwayText.nineAM(daysFromToday: min(max(days, range.lowerBound), range.upperBound), now: self.now())
            self.render()
        }, for: .valueChanged)
        return padded([picker])
    }
    private func choose(_ choice: Until) {
        until = choice; choosingDay = false; render()
    }
    /// Opens the calendar, on the next free day after tomorrow if none is chosen yet. Tapping it again closes it.
    private func chooseDay() {
        if until == .day { choosingDay.toggle() } else { until = .day; choosingDay = true }
        if day == nil { day = AwayText.nineAM(daysFromToday: max(AwayText.dayRange(now: now()).lowerBound, 2), now: now()) }
        render()
    }

    /// Start while it's off; Save and End Away while it's on.
    private func actions(on: Bool, name: String, changed: Bool) -> UIView {
        var views: [UIView] = []
        let save = PorchStyle.button(on ? "Save" : "Start")
        save.accessibilityIdentifier = on ? "away.save" : "away.start"
        save.isEnabled = !saving && memberID != nil && changed && (until != .day || day != nil)
        save.configuration?.showsActivityIndicator = saving
        save.addAction(UIAction { [weak self] _ in self?.start() }, for: .touchUpInside)
        views.append(save)
        if on {
            let end = PorchStyle.button("End Away", filled: false)
            end.configuration?.baseForegroundColor = DropInSettingsViewController.darkRed
            end.configuration?.background.backgroundColor = PorchStyle.surface
            end.configuration?.background.strokeColor = PorchStyle.danger
            end.configuration?.background.strokeWidth = 1.5
            end.accessibilityIdentifier = "away.end"
            end.isEnabled = !saving
            end.addAction(UIAction { [weak self] _ in self?.end() }, for: .touchUpInside)
            views.append(end)
        } else {
            let hint = PorchStyle.label(until == .open ? "\(name)’s Porch won’t ring until you end it." : "\(name)’s Porch won’t ring. Then it rings again by itself.", size: 15)
            hint.textAlignment = .center
            hint.accessibilityIdentifier = "away.hint"
            views.append(hint)
        }
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = .vertical; stack.spacing = 12
        return stack
    }
    private func start() {
        guard !saving, let memberID else { return }
        let values: [String: Any] = ["memberID": memberID, "until": untilSeconds.map { $0 as Any } ?? NSNull()]
        run("setAway", values)
    }
    private func end() {
        guard !saving else { return }
        run("endAway", [:])
    }
    /// Back to Calls once it's made, which shows where calls go now.
    private func run(_ action: String, _ values: [String: Any]) {
        saving = true; render()
        Task { [weak self] in
            guard let self else { return }
            let made = await self.send(action, values)
            self.saving = false
            if made { self.shown = nil; self.finishSave() }
            self.render()
        }
    }
}

/// Local ringback for both the Porch wait and the SIP dialing stage.
/// Playback shares LiveKit's audio session; it never publishes an audio track.
@MainActor final class PorchRingback {
    private let player = PorchTonePlayer()
    private var ringing = false, held = false
    func start() { ringing = true; if !held { player.play(.ringback) } }
    func stop() { ringing = false; player.stop() }
    /// Rings once the bedside has said who it's calling, rather than over it.
    func hold(until announcement: OutgoingCallAnnouncement) {
        held = true
        announcement.then { [weak self] in
            guard let self else { return }
            self.held = false
            if self.ringing { self.player.play(.ringback) }
        }
    }
}
