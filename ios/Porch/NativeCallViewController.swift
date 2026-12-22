import UIKit
import AVFoundation
import AVKit
import LiveKit
import PorchCore

/// One video-first layout for foreground calls and CallKit-owned sessions.
@MainActor enum CallScreenLayout {
    static func configure(_ button: UIButton, title: String, symbol: String, isEnd: Bool = false) {
        var configuration = UIButton.Configuration.filled()
        configuration.title = title
        configuration.image = UIImage(systemName: symbol)
        configuration.imagePlacement = .top
        configuration.imagePadding = 6
        configuration.titleAlignment = .center
        configuration.baseBackgroundColor = isEnd
            ? PorchStyle.danger : PorchStyle.nightSurface
        configuration.baseForegroundColor = .white
        configuration.cornerStyle = .large
        configuration.contentInsets = .init(top: 12, leading: 8, bottom: 12, trailing: 8)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = PorchStyle.centeredTextAttributes(attributes)
            attributes.font = PorchStyle.systemFont(16, weight: .semibold)
            return attributes
        }
        configuration.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { PorchStyle.centeredTextAttributes($0) }
        button.configuration = configuration
        button.titleLabel?.numberOfLines = 0
        button.titleLabel?.textAlignment = .center
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 64).isActive = true
    }

    /// Several accessories stacked above the buttons; nil when there are none.
    static func accessories(_ views: [UIView?]) -> UIView? {
        let present = views.compactMap { $0 }
        guard present.count > 1 else { return present.first }
        let stack = UIStackView(arrangedSubviews: present)
        stack.axis = .vertical; stack.spacing = 8
        return stack
    }

    /// `video` fills the screen: a `VideoView`, or a `CallVideoStage` when more than one person may join.
    /// `accessory` sits above the buttons, such as an added phone's status and controls. `previewButton` sits in the
    /// self view's corner and shows only while the self view does, such as `CallCameraSwitch`'s.
    static func install(in view: UIView, video: UIView, preview: VideoView? = nil, previewButton: UIButton? = nil,
                        placeholder: UILabel? = nil, title: UILabel, status: UILabel,
                        hint: UILabel? = nil, photo: UIImageView? = nil, accessory: UIView? = nil, buttons: [UIButton]) {
        view.backgroundColor = .black
        (video as? VideoView)?.layoutMode = .fill
        video.clipsToBounds = true
        video.accessibilityIdentifier = "call.remoteVideo"
        video.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(video)
        // The video extends behind the safe areas; only the overlays are inset.
        NSLayoutConstraint.activate([
            video.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            video.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            video.topAnchor.constraint(equalTo: view.topAnchor),
            video.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        // Normally the overlays sit at opposite edges. If large text needs more
        // height, scroll the overlays together without shrinking the video.
        let scroll = CallOverlays()
        scroll.accessibilityIdentifier = "call.overlays"
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        let content = scroll.contentLayoutGuide
        let frame = scroll.frameLayoutGuide
        let fittedHeight = content.heightAnchor.constraint(equalTo: frame.heightAnchor)
        fittedHeight.priority = .defaultLow
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            content.widthAnchor.constraint(equalTo: frame.widthAnchor),
            content.heightAnchor.constraint(greaterThanOrEqualTo: frame.heightAnchor), fittedHeight,
        ])

        title.textAlignment = .center
        status.textAlignment = .center
        hint?.textAlignment = .center
        placeholder?.textAlignment = .center
        var headingViews: [UIView] = [title, status]
        if let photo, let image = photo.image {
            let avatar = RecipientAppearance.photoView(nil)
            avatar.image = image; avatar.layer.cornerRadius = 12
            NSLayoutConstraint.activate([avatar.widthAnchor.constraint(equalToConstant: 64), avatar.heightAnchor.constraint(equalToConstant: 64)])
            let identity = UIStackView(arrangedSubviews: [avatar, title])
            identity.spacing = 16; identity.alignment = .center
            headingViews = [identity, status]
        }
        let heading = UIStackView(arrangedSubviews: headingViews)
        heading.axis = .vertical
        heading.spacing = 4
        heading.accessibilityIdentifier = "call.heading"
        let row = CallButtonRows(buttons)
        let controls = UIStackView(arrangedSubviews: (accessory.map { [$0] } ?? []) + (hint.map { [$0 as UIView] } ?? []) + [row])
        controls.axis = .vertical
        controls.spacing = 8
        controls.accessibilityIdentifier = "call.controls"
        for overlay in [heading, controls] {
            overlay.backgroundColor = UIColor.black.withAlphaComponent(0.65)
            overlay.layer.cornerRadius = 16
            overlay.isLayoutMarginsRelativeArrangement = true
            overlay.directionalLayoutMargins = .init(top: 10, leading: 10, bottom: 10, trailing: 10)
            overlay.translatesAutoresizingMaskIntoConstraints = false
            scroll.addSubview(overlay)
            let width = overlay.widthAnchor.constraint(equalTo: frame.widthAnchor, constant: -24)
            width.priority = .defaultHigh
            NSLayoutConstraint.activate([
                overlay.centerXAnchor.constraint(equalTo: content.centerXAnchor),
                overlay.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 12),
                overlay.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -12),
                overlay.widthAnchor.constraint(lessThanOrEqualToConstant: 560), width,
            ])
        }
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: content.topAnchor, constant: 8),
            controls.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            controls.topAnchor.constraint(greaterThanOrEqualTo: heading.bottomAnchor, constant: 16),
        ])
        // The person's photo and name sit in this space. With a self view, the overlays keep them clear of it.
        var identityLayout: (space: UILayoutGuide, stack: UIStackView, label: UILabel)?
        if let placeholder {
            let space = UILayoutGuide()
            scroll.addLayoutGuide(space)
            let identity = UIStackView(arrangedSubviews: (photo.map { [$0 as UIView] } ?? []) + [placeholder])
            identity.axis = .vertical; identity.alignment = .center; identity.spacing = 16
            identity.translatesAutoresizingMaskIntoConstraints = false
            scroll.addSubview(identity)
            identityLayout = (space, identity, placeholder)
            if preview == nil {
                NSLayoutConstraint.activate([
                    space.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -12),
                    placeholder.widthAnchor.constraint(equalTo: identity.widthAnchor),
                ])
            }
            NSLayoutConstraint.activate([
                space.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 12),
                identity.centerXAnchor.constraint(equalTo: content.centerXAnchor),
                identity.centerYAnchor.constraint(equalTo: space.centerYAnchor),
                identity.widthAnchor.constraint(equalTo: frame.widthAnchor, constant: -48),
                identity.topAnchor.constraint(greaterThanOrEqualTo: space.topAnchor),
                identity.bottomAnchor.constraint(lessThanOrEqualTo: space.bottomAnchor),
            ])
            if let photo {
                let width = photo.widthAnchor.constraint(equalTo: identity.widthAnchor, multiplier: 0.85)
                // Fit ordinary calls on screen before growing the scrollable
                // overlays; the image's intrinsic size must not force overflow.
                // It also gives way to the self view.
                width.priority = UILayoutPriority(248)
                photo.setContentCompressionResistancePriority(.fittingSizeLevel, for: .horizontal)
                photo.setContentCompressionResistancePriority(.fittingSizeLevel, for: .vertical)
                NSLayoutConstraint.activate([
                    photo.widthAnchor.constraint(lessThanOrEqualTo: identity.widthAnchor),
                    photo.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
                    photo.heightAnchor.constraint(equalTo: photo.widthAnchor), width,
                ])
            }
        }
        if let preview {
            preview.layoutMode = .fill
            preview.clipsToBounds = true
            preview.layer.cornerRadius = 12
            preview.accessibilityIdentifier = "call.localPreview"
            preview.translatesAutoresizingMaskIntoConstraints = false
            scroll.addSubview(preview)
            // The overlays set its size and shape. Fit ordinary calls on screen before growing the scrollable overlays.
            let width = preview.widthAnchor.constraint(equalToConstant: 64)
            width.priority = UILayoutPriority(249)
            var upright = [preview.heightAnchor.constraint(equalTo: preview.widthAnchor, multiplier: 4 / 3)]
            var sideways = [preview.widthAnchor.constraint(equalTo: preview.heightAnchor, multiplier: 4 / 3)]
            var columnConstraints: [NSLayoutConstraint] = []
            // Used once the camera will not appear, so the photo can use the corner a voice call already gives it.
            var absent: [NSLayoutConstraint] = []
            if let (space, stack, label) = identityLayout {
                // Upright, the photo and name sit above the self view. Sideways, they sit in a centered column that
                // ends before it, which narrows them only when the screen is close to square.
                let column = UILayoutGuide()
                scroll.addLayoutGuide(column)
                columnConstraints = [
                    column.centerXAnchor.constraint(equalTo: content.centerXAnchor),
                    column.trailingAnchor.constraint(equalTo: preview.leadingAnchor, constant: -12),
                ]
                upright += [space.bottomAnchor.constraint(equalTo: preview.topAnchor, constant: -12),
                            label.widthAnchor.constraint(equalTo: stack.widthAnchor)]
                sideways += [space.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -12),
                             label.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor)]
                    + (photo.map { [$0.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor)] } ?? [])
                absent = [
                    space.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -12),
                    label.widthAnchor.constraint(equalTo: stack.widthAnchor),
                ]
            }
            let holding = [
                preview.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
                preview.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -12),
                preview.topAnchor.constraint(greaterThanOrEqualTo: heading.bottomAnchor, constant: 12),
                preview.widthAnchor.constraint(greaterThanOrEqualToConstant: 64), width,
            ]
            if let previewButton {
                previewButton.translatesAutoresizingMaskIntoConstraints = false
                scroll.addSubview(previewButton)
                NSLayoutConstraint.activate([
                    previewButton.trailingAnchor.constraint(equalTo: preview.trailingAnchor, constant: -6),
                    previewButton.bottomAnchor.constraint(equalTo: preview.bottomAnchor, constant: -6),
                ])
            }
            scroll.adopt(.init(preview: preview, button: previewButton, width: width, upright: upright, sideways: sideways, holding: holding, column: columnConstraints, absent: absent))
        }
    }

    /// The camera will not appear (the call became a phone call, or it never connected). Give the photo the room a
    /// voice call already has. Hiding the preview is not enough: its constraints would keep the hole.
    static func releaseSelfView(in view: UIView) {
        (view.subviews.first { $0.accessibilityIdentifier == "call.overlays" } as? CallOverlays)?.releaseSelfView()
    }
}

extension UIViewController {
    /// Closes a call screen and anything it presented, such as the translation sheet or Add someone's menu. Called on a
    /// screen that has presented another, `dismiss` would close only that one and leave the ended call on screen.
    func closeCallScreen(animated: Bool, completion: (() -> Void)? = nil) {
        if let presenter = presentingViewController { presenter.dismiss(animated: animated, completion: completion) }
        else { dismiss(animated: animated, completion: completion) }
    }
}

/// A call's buttons, sharing one row while each button's longest word fits, and wrapping into even rows when they
/// don't, such as Translate joining Mute, Camera off, Add someone and End call on a phone: Mute, Camera off and
/// Translate, then Add someone and End call. Hidden buttons take no room.
final class CallButtonRows: UIStackView {
    private let buttons: [UIButton]
    private var rows: [[ObjectIdentifier]] = []
    private var observations: [NSKeyValueObservation] = []

    init(_ buttons: [UIButton]) {
        self.buttons = buttons
        super.init(frame: .zero)
        axis = .vertical
        spacing = 8
        regroup(width: .greatestFiniteMagnitude)
        observations = buttons.map { button in
            button.observe(\.isHidden) { [weak self] _, _ in Task { @MainActor [weak self] in self?.setNeedsLayout() } }
        }
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// After a button's words change, which may change how many fit in a row.
    static func relayout(containing button: UIButton) {
        var view = button.superview
        while let current = view, !(current is CallButtonRows) { view = current.superview }
        view?.setNeedsLayout()
    }

    override func layoutSubviews() {
        if bounds.width > 0 { regroup(width: bounds.width) }
        super.layoutSubviews()
    }

    private func regroup(width: CGFloat) {
        let visible = buttons.filter { !$0.isHidden }
        let narrowest = visible.map(Self.narrowest).max() ?? 0
        var perRow = max(visible.count, 1)
        while perRow > 1 && (width - CGFloat(perRow - 1) * spacing) / CGFloat(perRow) < narrowest { perRow -= 1 }
        // Even rows: five buttons that fit three to a row take three and two, four take two and two.
        let count = max(1, Int((Double(visible.count) / Double(perRow)).rounded(.up)))
        perRow = max(1, Int((Double(visible.count) / Double(count)).rounded(.up)))
        let grouped = stride(from: 0, to: visible.count, by: perRow).map { Array(visible[$0..<min($0 + perRow, visible.count)]) }
        let ids = grouped.map { $0.map(ObjectIdentifier.init) }
        guard ids != rows else { return }
        rows = ids
        for case let row as UIStackView in arrangedSubviews {
            for view in row.arrangedSubviews { row.removeArrangedSubview(view); view.removeFromSuperview() }
            row.removeFromSuperview()
        }
        // A stack keeps a hidden button at zero width with a constraint on the button itself, which stays when the
        // button leaves that stack. In its next row of equal widths it would squeeze every button to nothing.
        for button in buttons { NSLayoutConstraint.deactivate(button.constraints.filter { $0.identifier?.hasPrefix("UISV-") == true }) }
        for group in grouped {
            let row = UIStackView(arrangedSubviews: group)
            row.distribution = .fillEqually
            row.spacing = spacing
            addArrangedSubview(row)
        }
    }

    /// How narrow a button can be without breaking a word: its longest word in the call buttons' type, and its padding.
    private static func narrowest(_ button: UIButton) -> CGFloat {
        let font = PorchStyle.systemFont(16, weight: .semibold)
        let words = (button.configuration?.title ?? "").split(whereSeparator: \.isWhitespace)
        let longest = words.map { (String($0) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let insets = button.configuration.map { $0.contentInsets.leading + $0.contentInsets.trailing } ?? 16
        return ceil(longest) + insets + 2
    }
}

/// The button in the corner of a family phone's self view that turns its camera around, to show Mom the room or
/// what's in front of them, and back again. The bedside has none: its camera faces the person in bed. It turns the
/// camera the call already sends, so the side it faces stays through Camera off and on, and through leaving Porch.
@MainActor enum CallCameraSwitch {
    /// Nil where there's nothing to switch to: a device without both a front and a back camera, such as the simulator.
    static func makeButton() -> UIButton? {
        let positions: [AVCaptureDevice.Position] = [.front, .back]
        guard positions.allSatisfy({ AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: $0) != nil }) else { return nil }
        return button()
    }

    /// The button alone, also for layout tests on the simulator.
    static func button() -> UIButton {
        var configuration = UIButton.Configuration.filled()
        configuration.image = UIImage(systemName: "arrow.triangle.2.circlepath.camera",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
        configuration.baseBackgroundColor = UIColor.black.withAlphaComponent(0.55)
        configuration.baseForegroundColor = .white
        configuration.cornerStyle = .capsule
        configuration.contentInsets = .zero
        let button = UIButton(configuration: configuration)
        button.accessibilityLabel = "Switch camera"
        button.accessibilityIdentifier = "call.switchCamera"
        NSLayoutConstraint.activate([button.widthAnchor.constraint(equalToConstant: 40), button.heightAnchor.constraint(equalToConstant: 40)])
        return button
    }

    /// Turns around the camera that `track`, this device's own, comes from.
    static func flip(_ track: VideoTrack?) async throws {
        guard let capturer = (track as? LocalVideoTrack)?.capturer as? CameraCapturer else { return }
        try await capturer.switchCameraPosition()
    }
}

/// The overlays above a call's video. They size the self view as most calling apps do, about 30% of the screen's
/// short side and at most 200 points on an iPad, and turn it with the screen, as the camera's picture turns. The
/// person's photo and name move with it to stay uncovered.
private final class CallOverlays: UIScrollView {
    struct SelfView {
        let preview: UIView
        /// In the self view's corner, shown only while it is.
        let button: UIView?
        let width: NSLayoutConstraint
        let upright, sideways, holding, column, absent: [NSLayoutConstraint]
    }
    private var selfView: SelfView?
    private var previewShown: NSKeyValueObservation?

    func adopt(_ layout: SelfView) {
        selfView = layout
        NSLayoutConstraint.activate(layout.upright + layout.holding + layout.column)
        if let button = layout.button {
            button.isHidden = layout.preview.isHidden
            previewShown = layout.preview.observe(\.isHidden) { [weak button] preview, _ in
                Task { @MainActor [weak button, weak preview] in
                    guard let preview else { return }
                    button?.isHidden = preview.isHidden
                }
            }
        }
    }

    func releaseSelfView() {
        guard let selfView else { return }
        // Clear this before changing constraints so a nested layout cannot put the self view back.
        self.selfView = nil
        previewShown = nil
        NSLayoutConstraint.deactivate(selfView.upright + selfView.sideways + selfView.holding + selfView.column)
        NSLayoutConstraint.activate(selfView.absent)
        selfView.preview.removeFromSuperview()
        selfView.button?.removeFromSuperview()
    }

    override func layoutSubviews() {
        if let selfView {
            let isUpright = bounds.height >= bounds.width
            let shortSide = min(min(bounds.width, bounds.height) * 0.3, 200)
            let width = isUpright ? shortSide : shortSide * 4 / 3
            if selfView.width.constant != width { selfView.width.constant = width }
            if selfView.upright[0].isActive != isUpright {
                // Deactivate first: both layouts can't hold at once.
                NSLayoutConstraint.deactivate(isUpright ? selfView.sideways : selfView.upright)
                NSLayoutConstraint.activate(isUpright ? selfView.upright : selfView.sideways)
            }
        }
        super.layoutSubviews()
    }
}

/// The other people's video on a call. One person fills the screen. Two, such as Mom and a brother rung into the
/// call, share it: side by side when the screen is wide and stacked when it's tall. While the screen is shared, a
/// tile whose camera is off shows that person's photo or name; with one person, the call screen shows its own.
@MainActor final class CallVideoStage: UIView {
    struct Tile { let name: String; let track: VideoTrack?; var photo: UIImage? = nil }
    let primary = VideoView()
    private let secondary = VideoView()
    private let tiles = UIStackView()
    private let secondaryTile = UIView()
    private let standIns = [StandIn(), StandIn()]
    private(set) var isSplit = false

    private final class StandIn: UIStackView {
        let photo = UIImageView(), name = UILabel()
        init() {
            super.init(frame: .zero)
            axis = .vertical; alignment = .center; spacing = 12
            photo.contentMode = .scaleAspectFill; photo.clipsToBounds = true; photo.layer.cornerRadius = 16
            name.font = PorchStyle.systemFont(28, weight: .semibold); name.textColor = .white; name.textAlignment = .center
            name.numberOfLines = 2; name.adjustsFontForContentSizeCategory = true
            NSLayoutConstraint.activate([photo.widthAnchor.constraint(equalToConstant: 120), photo.heightAnchor.constraint(equalToConstant: 120)])
            addArrangedSubview(photo); addArrangedSubview(name)
        }
        required init(coder: NSCoder) { fatalError("Use init()") }
        func show(_ tile: Tile?) {
            isHidden = tile == nil || tile?.track != nil
            photo.image = tile?.photo; photo.isHidden = tile?.photo == nil; name.text = tile?.name
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        let primaryTile = UIView()
        for (tile, video, standIn) in [(primaryTile, primary, standIns[0]), (secondaryTile, secondary, standIns[1])] {
            video.layoutMode = .fill; video.clipsToBounds = true
            tile.backgroundColor = PorchStyle.night; tile.clipsToBounds = true
            for view in [standIn, video] as [UIView] { view.translatesAutoresizingMaskIntoConstraints = false; tile.addSubview(view) }
            NSLayoutConstraint.activate([
                video.leadingAnchor.constraint(equalTo: tile.leadingAnchor), video.trailingAnchor.constraint(equalTo: tile.trailingAnchor),
                video.topAnchor.constraint(equalTo: tile.topAnchor), video.bottomAnchor.constraint(equalTo: tile.bottomAnchor),
                standIn.centerXAnchor.constraint(equalTo: tile.safeAreaLayoutGuide.centerXAnchor), standIn.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
                standIn.widthAnchor.constraint(lessThanOrEqualTo: tile.safeAreaLayoutGuide.widthAnchor, constant: -24),
            ])
            tiles.addArrangedSubview(tile)
        }
        secondaryTile.isHidden = true
        standIns.forEach { $0.isHidden = true }
        tiles.distribution = .fillEqually; tiles.spacing = 2
        tiles.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tiles)
        NSLayoutConstraint.activate([
            tiles.leadingAnchor.constraint(equalTo: leadingAnchor), tiles.trailingAnchor.constraint(equalTo: trailingAnchor),
            tiles.topAnchor.constraint(equalTo: topAnchor), tiles.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    /// The people on Porch to show, the most important first. Only the first two are shown.
    func show(_ people: [Tile]) {
        isSplit = people.count > 1
        primary.track = people.first?.track
        secondary.track = isSplit ? people[1].track : nil
        secondaryTile.isHidden = !isSplit
        standIns[0].show(isSplit ? people[0] : nil)
        standIns[1].show(isSplit ? people[1] : nil)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        tiles.axis = bounds.width > bounds.height ? .horizontal : .vertical
    }
}

/// On a family member's video call, the person they're talking to, in a small floating window while Porch is behind
/// another app, as FaceTime does. iOS opens it as Porch leaves, and tapping it comes back to the call. The family
/// member's own camera is off meanwhile (`leftForeground`): iOS stops an app's camera once it leaves the screen.
@MainActor final class CallPictureInPicture: NSObject, AVPictureInPictureControllerDelegate, VideoViewDelegate {
    private let content = AVPictureInPictureVideoCallViewController()
    private let video = VideoView()
    private let standIn = UIStackView()
    /// Their name and how long the call has been on, along the bottom once it's connected.
    private let caption = UIStackView()
    private let captionName = UILabel()
    private let captionTime = UILabel()
    private var controller: AVPictureInPictureController?
    private var track: VideoTrack?

    /// `source` is the call screen's video, which the window grows from and shrinks back into.
    init?(source: UIView, name: String, photo: UIImage?) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return nil }
        super.init()
        content.view.backgroundColor = PorchStyle.night
        // The floating window can show a sample-buffer layer while Porch is in the background, unlike Metal.
        video.renderMode = .sampleBuffer
        video.layoutMode = .fill
        video.delegates.add(delegate: self)
        // Their photo, or their name, while their camera is off or before they answer.
        let picture = UIImageView(image: photo)
        picture.contentMode = .scaleAspectFill; picture.clipsToBounds = true; picture.layer.cornerRadius = 12
        picture.isHidden = photo == nil
        NSLayoutConstraint.activate([picture.widthAnchor.constraint(equalToConstant: 72), picture.heightAnchor.constraint(equalToConstant: 72)])
        let label = UILabel()
        label.text = name; label.textColor = .white; label.font = PorchStyle.systemFont(17, weight: .semibold)
        label.textAlignment = .center; label.numberOfLines = 2
        standIn.axis = .vertical; standIn.alignment = .center; standIn.spacing = 8
        standIn.addArrangedSubview(picture); standIn.addArrangedSubview(label)
        captionName.text = name; captionName.isHidden = true
        for text in [captionName, captionTime] {
            text.textColor = .white; text.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
            text.shadowColor = UIColor.black.withAlphaComponent(0.6); text.shadowOffset = CGSize(width: 0, height: 1)
        }
        captionName.lineBreakMode = .byTruncatingTail
        captionName.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        captionTime.setContentHuggingPriority(.required, for: .horizontal)
        caption.axis = .horizontal; caption.spacing = 8; caption.alignment = .lastBaseline
        caption.isLayoutMarginsRelativeArrangement = true
        caption.directionalLayoutMargins = .init(top: 14, leading: 10, bottom: 8, trailing: 10)
        caption.backgroundColor = UIColor.black.withAlphaComponent(0.4)
        caption.isHidden = true
        let gap = UIView()
        gap.setContentHuggingPriority(.defaultLow, for: .horizontal)
        [captionName, gap, captionTime].forEach(caption.addArrangedSubview)
        for view in [video, standIn, caption] as [UIView] { view.translatesAutoresizingMaskIntoConstraints = false; content.view.addSubview(view) }
        NSLayoutConstraint.activate([
            video.leadingAnchor.constraint(equalTo: content.view.leadingAnchor), video.trailingAnchor.constraint(equalTo: content.view.trailingAnchor),
            video.topAnchor.constraint(equalTo: content.view.topAnchor), video.bottomAnchor.constraint(equalTo: content.view.bottomAnchor),
            standIn.centerXAnchor.constraint(equalTo: content.view.centerXAnchor), standIn.centerYAnchor.constraint(equalTo: content.view.centerYAnchor),
            standIn.widthAnchor.constraint(lessThanOrEqualTo: content.view.widthAnchor, constant: -16),
            caption.leadingAnchor.constraint(equalTo: content.view.leadingAnchor), caption.trailingAnchor.constraint(equalTo: content.view.trailingAnchor),
            caption.bottomAnchor.constraint(equalTo: content.view.bottomAnchor),
        ])
        // The bedside stands sideways, so its picture is wide until a frame says otherwise.
        content.preferredContentSize = CGSize(width: 1280, height: 720)
        let controller = AVPictureInPictureController(contentSource: .init(activeVideoCallSourceView: source, contentViewController: content))
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.delegate = self
        self.controller = controller
        NotificationCenter.default.addObserver(self, selector: #selector(close), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    /// Whose video the window shows: the person called first. Nil shows their photo or name.
    func show(_ track: VideoTrack?) {
        guard controller != nil else { return }
        if self.track !== track { self.track = track; video.track = track }
        standIn.isHidden = track != nil
        // Over their video the caption names them; without it, the stand-in already does.
        captionName.isHidden = track == nil
        fitToVideo()
    }

    /// How long the call has been on, such as "4:12", once it's connected. Nil hides it.
    func showTime(_ text: String?) {
        guard controller != nil, captionTime.text != text else { return }
        captionTime.text = text
        caption.isHidden = text == nil
    }

    /// The call is over or no longer has video: the window closes and won't open again.
    func end() {
        controller?.canStartPictureInPictureAutomaticallyFromInline = false
        close()
        video.track = nil; track = nil; controller = nil
    }

    /// Porch is back, however the person returned, so the call screen shows the video again.
    @objc private func close() {
        if controller?.isPictureInPictureActive == true { controller?.stopPictureInPicture() }
    }

    private func fitToVideo() {
        guard let size = track?.dimensions, size.width > 0, size.height > 0 else { return }
        let fitted = CGSize(width: Int(size.width), height: Int(size.height))
        if content.preferredContentSize != fitted { content.preferredContentSize = fitted }
    }

    nonisolated func videoView(_ videoView: VideoView, didUpdate isRendering: Bool) {
        guard isRendering else { return }
        Task { @MainActor [weak self] in self?.fitToVideo() }
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        completionHandler(true)
    }
}

/// Foreground LiveKit media for paired calls, legacy rooms and phone fallback.
final class NativeCallViewController: UIViewController, RoomDelegate {
    private let contact: CallContact
    private let call: NativeCall
    private let server: NativeCallServer
    private(set) var room = Room()
    private let statusLabel = UILabel()
    private let keypadHint = PorchStyle.systemLabel("", size: 16, color: PorchStyle.nightSecondary)
    private let stage = CallVideoStage()
    private let localVideo = VideoView()
    private let placeholder = UILabel()
    private lazy var personPhoto = RecipientAppearance.photoView(contact.photoData)
    private let microphoneButton = UIButton(type: .system)
    private let cameraButton = UIButton(type: .system)
    private let endButton = UIButton(type: .system)
    /// Front to back and back again, on a family phone's video call.
    private var cameraSwitch: UIButton?
    private var connectionTask: Task<Void, Never>?
    private var waitTask: Task<Void, Never>?
    private var controlTask: Task<Void, Never>?
    private var fallbackTask: Task<Void, Never>?
    private var inactivityTask: Task<Void, Never>?
    /// Read once the call knows whose it is: `familySession` is set before the view loads.
    private lazy var inactivity = CallInactivityTimer(timeout: CallPreferences.silenceTimeout(as: familySession?.credential.role ?? .bedside))
    private var phoneControlToken: String?
    private var isPhoneCall = false
    private var isSwitchingToPhone = false
    private var cleanupBackgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var switchBackgroundTask: UIBackgroundTaskIdentifier = .invalid
    /// The camera Porch turned off when it left the foreground, which comes back on when Porch does.
    private var cameraWhenBack = false
    /// Turns the camera off and on as Porch leaves and comes back, in order, so a quick round trip can't leave it off.
    private var foregroundCameraTask: Task<Void, Never>?
    /// The approval to ring this person's phone, read as the call opens. The caregiver code and saved approvals are
    /// readable only while the device is unlocked, and the call can switch to their phone after it locks.
    private var phoneApproval: Task<String?, Never>?
    /// A family member's video call in a floating window while Porch is behind another app.
    private var pictureInPicture: CallPictureInPicture?
    private(set) var isEnding = false
    private var hasFailed = false
    private var hasConnectedPeer = false
    private var mediaReady = false { didSet { if mediaReady { soundStarted = true } } }
    /// The call's sound has been up, so it can go on in the background, including while it switches to a phone.
    private var soundStarted = false
    private let ringback = PorchRingback()
    private let connectionCue = PorchTonePlayer()
    private var connectionCuePlayed = false
    private let fallbackSeconds = CallPreferences.fallbackSeconds()
    private var familySession: FamilyCallSession?
    private var familyAccepted = false
    private var guests: CallGuestControls?
    private var translation: CallTranslation?
    /// Someone who left while the call went on, such as Ethan leaving Mom and David talking.
    private var leftNotice: String?
    private var leftNoticeTask: Task<Void, Never>?
    /// Ends the call if nobody is back a little while after this device rejoined it.
    private let rejoinGrace = CallRejoinGrace()
    /// How long the others get to come back, as their connection may have dropped too.
    var rejoinGraceSeconds: Double = 10
    /// Once the call is connected, the status's first line counts how long ago it was answered: "Video call · 4:12".
    private var connectedCall: ConnectedCall?
    /// That line as last shown. The count moves it on only while nothing else, such as Reconnecting…, has taken its place.
    private var connectedLine: String?
    /// When a Porch call was answered, in server time, so every screen on it shows the same time.
    private var answeredAt: TimeInterval?
    /// When this device saw a call connect that no server answered: a phone Porch dialed, or a legacy room.
    private var connectedHere: Date?
    private var clockTask: Task<Void, Never>?
    /// Runs after the screen closes when the other person never answered (declined, timed out
    /// or unreachable) and the caller didn't hang up first. Family phones offer voicemail here, and
    /// the bedside records a message. A call that rang through to a regular phone never does:
    /// that phone's own voicemail can answer instead.
    var onUnanswered: (() -> Void)?
    /// Who the bedside is calling, which may still be being said as this screen opens. Ringing waits for it.
    var announcement: OutgoingCallAnnouncement? {
        didSet { if let announcement { ringback.hold(until: announcement) } }
    }
    private var endedByCaller = false
    /// True while this close will offer that message. A receiver hang-up in this window
    /// cannot be pressed again once the message screen appears, so it cancels the handoff.
    private var willOfferUnansweredMessage = false
    private var skipUnansweredHandoff = false
    private var beginWithPhoneFallback = false
    private var keypad = CallTrigger()
    /// Everyone else on the call. The translator, when it's on, isn't one of them.
    private var people: [RemoteParticipant] { room.remoteParticipants.values.filter { $0.kind != .agent } }
    override var canBecomeFirstResponder: Bool { true }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated); keypad.resetKeys(); becomeFirstResponder()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--preview-outgoing-call") { return }
        #endif
        if !familyAccepted && !hasConnectedPeer && !isEnding && !hasFailed { ringback.start() }
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated); ScreenAwake.callShown(self, voice: call.mode == .voice || isPhoneCall)
    }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); keypad.resetKeys(); resignFirstResponder() }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); ScreenAwake.callDisappeared(self) }
    func performKeypadDigit(_ digit: Int) {
        guard UIApplication.shared.applicationState == .active, presentedViewController == nil,
              let action = (try? CallSlots.load())?.action(for: digit) else { return }
        switch action {
        case .callControl: endCall()
        case .toggleVideo:
            if call.mode == .video && !isPhoneCall && cameraButton.isEnabled { toggleCamera() }
        case .unassigned, .person, .group, .messages: break
        }
    }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses {
            guard let key = press.key, let digit = key.keypadDigit else { unhandled.insert(press); continue }
            if keypad.keyDown(Int(key.keyCode.rawValue)) { performKeypadDigit(digit) }
        }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        for press in presses { if let key = press.key { keypad.keyUp(Int(key.keyCode.rawValue)) } }
        super.pressesEnded(presses, with: event)
    }
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) { keypad.resetKeys(); super.pressesCancelled(presses, with: event) }

    init(contact: CallContact, call: NativeCall, server: NativeCallServer) {
        self.contact = contact
        self.call = call
        self.server = server
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        isModalInPresentation = true
    }

    static func paired(_ session: FamilyCallSession, contact original: CallContact? = nil) throws -> NativeCallViewController {
        let call = try NativeCall(room: "paired-\(session.call.id.prefix(8))", mode: session.call.mode)
        let saved = original ?? session.peerContact ?? FamilyCoordinator.shared.state(for: session.credential).flatMap { state in
            ((try? CallSlots.load()) ?? CallSlots()).incomingContact(for: session.call, in: state)
        }
        // Someone without a keypad number still shows the photo Porch has for them.
        let photo = saved?.photoData ?? (session.credential.role == .bedside && session.call.source != "phone" ? FamilyPhotos.shared.photo(forMember: session.peerID) : nil)
        let contact = try CallContact(name: session.peerName, nativeCall: call, phoneNumber: session.call.source == "phone" ? nil : saved?.phoneNumber,
            buttonColorHex: saved?.buttonColorHex, photoData: photo)
        let server = try NativeCallServer(url: session.credential.origin.absoluteString, accessCode: session.credential.credential)
        let controller = NativeCallViewController(contact: contact, call: call, server: server)
        controller.familySession = session
        controller.familyAccepted = session.call.state == "accepted"
        return controller
    }

    static func phoneFallback(_ contact: CallContact, server: NativeCallServer? = nil) throws -> NativeCallViewController {
        guard let call = contact.nativeCall else { throw CallError(message: "Choose a Porch contact.") }
        let configuration = try server ?? NativeCallSettings.loadForPhone()
        let controller = NativeCallViewController(contact: contact, call: call, server: configuration)
        controller.beginWithPhoneFallback = true
        controller.isPhoneCall = true
        return controller
    }

    required init?(coder: NSCoder) { fatalError("Use init(contact:call:server:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = PorchStyle.night
        room.add(delegate: self)
        let title = UILabel()
        title.text = contact.name
        title.font = PorchStyle.systemFont(40, weight: .semibold)
        title.textColor = PorchStyle.nightText
        title.textAlignment = .center
        title.numberOfLines = 0
        title.adjustsFontForContentSizeCategory = true
        statusLabel.text = BedsideText.string("Connecting…")
        // Even digits, so the call's time doesn't jiggle as it counts.
        statusLabel.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedDigitSystemFont(ofSize: 17, weight: .regular))
        statusLabel.textColor = PorchStyle.nightText
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.accessibilityTraits.insert(.updatesFrequently)

        localVideo.isHidden = true
        localVideo.accessibilityLabel = BedsideText.string("Your camera preview")
        placeholder.text = BedsideText.string(call.mode == .voice ? "Voice call\nCamera is off" : "Waiting for video")
        placeholder.textColor = .white
        placeholder.font = PorchStyle.systemFont(28)
        placeholder.textAlignment = .center
        placeholder.numberOfLines = 0
        placeholder.adjustsFontForContentSizeCategory = true
        configure(microphoneButton, title: "Mute", symbol: "mic.slash", action: #selector(toggleMicrophone))
        configure(cameraButton, title: "Camera off", symbol: "video.slash", action: #selector(toggleCamera))
        configure(endButton, title: "End call", symbol: "phone.down.fill", action: #selector(endCall))
        cameraButton.isHidden = call.mode == .voice
        microphoneButton.isEnabled = false
        cameraButton.isEnabled = false
        if call.mode == .video, !isPhoneCall, familySession?.credential.role == .family, let button = CallCameraSwitch.makeButton() {
            button.addTarget(self, action: #selector(switchCamera), for: .touchUpInside)
            button.isEnabled = false
            cameraSwitch = button
        }

        keypadHint.textAlignment = .center
        updateKeypadHint()
        // Family on a Porch call with the bedside can ring in another family member, and caregivers can add a phone. A call
        // forwarded while the bedside is away has no bedside on it, so nobody is added and there's nothing to translate.
        if let session = familySession, session.credential.role == .family, session.call.source != "phone", session.call.forwarded == nil {
            guests = CallGuestControls(host: self, credential: session.credential, callID: session.call.id, room: { [weak self] in self?.room }) {
                let state = FamilyCoordinator.shared.state(for: session.credential)
                return .init(call: state?.call?.id == session.call.id ? state?.call : nil, canAddPhone: state?.canAddPhoneGuests == true, family: state?.family ?? [])
            }
        }
        // On a Porch call between family and the bedside, the family member turns translation on when they need it,
        // and the bedside shows what the translator says to it.
        if let session = familySession, session.call.source != "phone", session.call.guest != true, session.call.forwarded == nil {
            translation = CallTranslation(bedside: session.credential.role == .bedside, credential: session.credential, callID: session.call.id,
                                          peerName: contact.name, room: { [weak self] in self?.room }) {
                FamilyCoordinator.shared.state(for: session.credential)?.call.flatMap { $0.id == session.call.id ? $0 : nil }
            }
        }
        #if DEBUG
        if translation == nil { translation = CallTranslation.preview(peerName: contact.name) }
        #endif
        CallScreenLayout.install(in: view, video: stage, preview: call.mode == .video && !isPhoneCall ? localVideo : nil,
                                 previewButton: cameraSwitch, placeholder: placeholder, title: title, status: statusLabel,
                                 hint: keypadHint, photo: personPhoto.image == nil ? nil : personPhoto,
                                 accessory: CallScreenLayout.accessories([translation?.panel, guests?.bar]),
                                 buttons: [microphoneButton, cameraButton] + [translation?.button].compactMap { $0 }
                                     + (guests.map { [$0.addButton] } ?? []) + [endButton])
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--preview-outgoing-call") {
            statusLabel.text = BedsideText.string("Calling %@ on Porch…", contact.name)
            // With `--preview-connected-call`: four minutes in, the time counting on.
            if ProcessInfo.processInfo.arguments.contains("--preview-connected-call") {
                connectedHere = Date(timeIntervalSinceNow: -252)
                statusLabel.text = connectedStatus(call.mode == .voice ? .voice : .video)
            }
            return // Static preview: never request media access or connect a call.
        }
        #endif
        // A call goes on when Porch leaves the foreground or the device locks, as a phone call does, with the camera off
        // until Porch is back. One whose sound hasn't started yet still ends (`leftForeground`).
        NotificationCenter.default.addObserver(self, selector: #selector(leftForeground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(returnedToForeground), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(familyChanged), name: .porchFamilyChanged, object: nil)
        // A family member keeps seeing the person they called while they use another app. The bedside stays in front.
        if call.mode == .video, !isPhoneCall, familySession?.credential.role == .family {
            pictureInPicture = CallPictureInPicture(source: stage, name: contact.name, photo: personPhoto.image)
        }
        BedsideText.applyAccessibilityLanguage(to: view)
        if inactivity.timeout != nil {
            inactivityTask = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                    guard let self, !self.isEnding, !self.hasFailed else { return }
                    self.checkInactivity()
                }
            }
        }
        if let phoneNumber = contact.phoneNumber, !NativeCallSettings.caregiverCode.isEmpty {
            let server = server
            phoneApproval = Task { try? await NativeCallSettings.authorizePhone(phoneNumber, server: server) }
        }
        connectionTask = Task { if beginWithPhoneFallback { await switchToPhone() } else { await connect() } }
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    private func configure(_ button: UIButton, title: String, symbol: String, action: Selector) {
        CallScreenLayout.configure(button, title: BedsideText.string(title), symbol: symbol, isEnd: button === endButton)
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    private struct JoinResponse: Decodable { let token: String; let serverUrl: String; let controlToken: String? }
    private struct ServerError: Decodable { let error: String }
    private struct CallError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private func connect() async {
        do {
            let join: JoinResponse
            if let session = familySession {
                let response = try await session.service.send("joinCall", ["callID": session.call.id])
                guard let token = response.token, let url = response.serverUrl else { throw CallError(message: "The call invitation is no longer valid.") }
                join = JoinResponse(token: token, serverUrl: url, controlToken: nil)
            } else {
            var request = URLRequest(url: server.tokenURL)
            request.httpMethod = "POST"
            request.timeoutInterval = 20
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(server.accessCode)", forHTTPHeaderField: "Authorization")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["room": call.room, "mode": call.mode.rawValue, "name": "Porch iPad"])
            // Ephemeral sessions don't retain call tokens in a disk cache.
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                let message = (try? JSONDecoder().decode(ServerError.self, from: data).error)
                    ?? "Couldn't reach the calling server. Check the server address and try again."
                throw CallError(message: message)
            }
            join = try JSONDecoder().decode(JoinResponse.self, from: data)
            }
            guard URL(string: join.serverUrl)?.scheme == "wss" else {
                throw CallError(message: "The calling server returned an invalid LiveKit address.")
            }
            try Task.checkCancellation()
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                throw CallError(message: "Allow microphone access in iPad Settings → Privacy & Security → Microphone to make calls.")
            }
            try Task.checkCancellation()
            if call.mode == .video {
                guard await AVCaptureDevice.requestAccess(for: .video) else {
                    throw CallError(message: "Allow camera access in iPad Settings → Privacy & Security → Camera, or choose Voice in this person's setup.")
                }
            }
            try Task.checkCancellation()
            // Joining switches the audio session to a call, which cuts the bedside's voice off mid-sentence.
            await announcement?.finished()
            try Task.checkCancellation()
            try await room.connect(url: join.serverUrl, token: join.token)
            try Task.checkCancellation()
            #if DEBUG && targetEnvironment(simulator)
            let microphoneEnabled = !ProcessInfo.processInfo.arguments.contains("--family-silent")
            #else
            let microphoneEnabled = true
            #endif
            try await room.localParticipant.setMicrophone(enabled: microphoneEnabled)
            microphoneButton.configuration?.title = BedsideText.string(microphoneEnabled ? "Mute" : "Unmute")
            try Task.checkCancellation()
            // Legacy rooms, the only calls without a family session, are the bedside's own.
            if call.mode == .video && CallPreferences.startVideoWithCamera(as: familySession?.credential.role ?? .bedside) {
                try await room.localParticipant.setCamera(enabled: true)
            }
            cameraButton.configuration?.title = BedsideText.string(room.localParticipant.isCameraEnabled() ? "Camera off" : "Camera on")
            try Task.checkCancellation()
            mediaReady = true
            microphoneButton.isEnabled = true
            cameraButton.isEnabled = true
            cameraSwitch?.isEnabled = true
            refresh()
            waitTask = Task { [weak self] in
                let seconds: UInt64 = self?.familyAccepted == true ? 30 : self?.contact.phoneNumber == nil ? (self?.familySession.map { UInt64($0.waitSeconds) } ?? 90) : UInt64(self?.fallbackSeconds ?? CallPreferences.defaultFallbackSeconds)
                do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) } catch { return }
                guard let self, !self.hasConnectedPeer else { return }
                if self.contact.phoneNumber != nil && !self.familyAccepted {
                    self.fallbackTask = Task { await self.switchToPhone() }
                } else {
                    self.finish(message: self.returning("No one joined."))
                }
            }
        } catch {
            if Task.isCancelled || isEnding { return }
            if contact.phoneNumber != nil, !hasConnectedPeer, !familyAccepted {
                fallbackTask = Task { await switchToPhone() }
                return
            }
            hasFailed = true
            ringback.stop(); announcement?.stop()
            pictureInPicture?.end()
            await room.disconnect()
            stage.show([])
            localVideo.track = nil
            localVideo.isHidden = true
            CallScreenLayout.releaseSelfView(in: view)
            statusLabel.text = BedsideText.string("Couldn't start the call.")
            placeholder.isHidden = false
            personPhoto.isHidden = false
            placeholder.text = BedsideText.error(error.localizedDescription)
            setControlsEnabled(false)
            endButton.configuration?.title = closeTitle
        }
    }

    /// The bedside's own calls and its calls with family. A family phone has no clock or keypad to mention, as on Android.
    private var onBedside: Bool { familySession?.credential.role != .family }
    /// "Call ended. Returning to the clock…" on the bedside, and "…to Porch" on a family phone.
    func returning(_ sentence: String) -> String {
        onBedside ? "\(sentence) Returning to the clock…" : "\(sentence) Returning to Porch…"
    }
    /// The end button once a failure keeps the screen up to explain it.
    var closeTitle: String { BedsideText.string(onBedside ? "Back to clock" : "Close") }
    /// The bedside's keys for this call. Nil on a family phone.
    func keypadHintText(loadSlots: () -> CallSlots) -> String? {
        guard onBedside else { return nil }
        let slots = loadSlots()
        let text = [slots.digit(for: .callControl).map { BedsideText.string("Key %@: hang up", CallSlots.symbol(for: $0)) }, call.mode == .video && !isPhoneCall && !beginWithPhoneFallback ? slots.digit(for: .toggleVideo).map { BedsideText.string("Key %@: video off / on", CallSlots.symbol(for: $0)) } : nil].compactMap { $0 }.joined(separator: " · ")
        return text.isEmpty ? nil : text
    }

    private func updateKeypadHint() {
        keypadHint.text = keypadHintText { (try? CallSlots.load()) ?? CallSlots() }
        keypadHint.isHidden = keypadHint.text == nil
    }
    private func refresh(source: Room? = nil) {
        // While LiveKit rejoins, the room looks empty. The screen keeps saying Reconnecting… until it's back.
        guard !isEnding, !hasFailed, source == nil || source === room, room.connectionState != .reconnecting else { return }
        defer { checkInactivity() }
        updateKeypadHint()
        guests?.refresh()
        translation?.refresh()
        let peers = people
        if familySession?.call.source == "phone" {
            let status = peers.first?.attributes["sip.callStatus"]
            if status == "hangup" { finishPhoneCall(); return }
            if status == "active" {
                hasConnectedPeer = true; waitTask?.cancel(); ringback.stop(); playConnectionCue()
                statusLabel.text = connectedStatus(.phone)
            } else { statusLabel.text = BedsideText.string("Connecting audio…") }
            return
        }
        if isPhoneCall {
            let status = peers.first { $0.identity?.stringValue == "phone" }?.attributes["sip.callStatus"]
            if status == "hangup" { finishPhoneCall(); return }
            if status == "active" || status == "automation" {
                hasConnectedPeer = true
                waitTask?.cancel()
                ringback.stop()
                playConnectionCue()
                statusLabel.text = connectedStatus(.phone)
            } else {
                if mediaReady && !hasConnectedPeer { ringback.start() }
                statusLabel.text = hasConnectedPeer ? BedsideText.string("Reconnecting phone call…") : BedsideText.string("Calling %@'s phone…", contact.name)
            }
            return
        }
        if !peers.isEmpty { hasConnectedPeer = true; waitTask?.cancel(); ringback.stop() }
        else if mediaReady && !hasConnectedPeer && !isSwitchingToPhone && !familyAccepted { ringback.start() }
        statusLabel.text = peers.isEmpty
            ? BedsideText.string("Waiting for %@…", contact.name)
            : mediaReady ? connectedStatus(call.mode == .voice ? .voice : .video) : BedsideText.string("Connecting audio…")
        if peers.isEmpty, familySession != nil { statusLabel.text = familyAccepted ? BedsideText.string("Connecting with %@…", contact.name) : BedsideText.string("Calling %@ on Porch…", contact.name) }
        // While the bedside is away, its calls ring the family member taking them. Family phones are in English.
        if peers.isEmpty, let forwarded = familySession?.call.forwarded {
            statusLabel.text = familyAccepted ? "Connecting with \(forwarded.to)…" : "Calling \(forwarded.to) for \(forwarded.bedside)…"
        }
        if peers.isEmpty, contact.phoneNumber != nil, !familyAccepted {
            statusLabel.text = BedsideText.string("Calling %@ on Porch…", contact.name)
        }
        if call.mode == .video {
            let tiles = CallPeople.tiles(peers, first: familySession?.peerID)
            stage.show(tiles)
            pictureInPicture?.show(tiles.first?.track)
            let showing = stage.isSplit || tiles.first?.track != nil
            placeholder.isHidden = showing
            personPhoto.isHidden = showing
            localVideo.track = room.localParticipant.videoTracks.first { !$0.isMuted }?.track as? VideoTrack
            localVideo.isHidden = localVideo.track == nil
        }
        // People added to a call with the bedside: family rung in, or a phone a caregiver added, such as a bank.
        // The bedside says who they are. A family caller's own controls show their progress, so its status only
        // changes once the bedside leaves.
        if hasConnectedPeer, let session = familySession, session.call.source == "porch" {
            if session.credential.role == .bedside {
                let current = FamilyCoordinator.shared.state(for: session.credential)?.call.flatMap { $0.id == session.call.id ? $0 : nil }
                let lines = CallPeople.bedsideLines(peers, call: current) + (leftNotice.map { [$0] } ?? [])
                if !lines.isEmpty { statusLabel.text = ([statusLabel.text ?? ""] + lines).joined(separator: "\n") }
            } else if session.call.forwarded == nil, !peers.isEmpty, !peers.contains(where: { $0.identity?.stringValue == session.peerID }) {
                statusLabel.text = "\(contact.name) left the call."
                if !peers.contains(where: { $0.kind != .sip }) { placeholder.text = "Phone call" }
            }
        }
        if hasConnectedPeer && mediaReady { playConnectionCue() }
    }

    /// The connected line, with how long ago the call was answered once Porch knows. The first one starts the count.
    private func connectedStatus(_ kind: ConnectedCall) -> String {
        if connectedHere == nil { connectedHere = Date() }
        connectedCall = kind
        let line = kind.status(seconds: elapsedSeconds(), in: BedsideText.language)
        connectedLine = line
        if clockTask == nil {
            clockTask = Task { [weak self] in
                // A few times a second, so the count turns over close to each real second.
                while !Task.isCancelled {
                    do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
                    guard let self, !self.isEnding, !self.hasFailed else { return }
                    self.tickClock()
                }
            }
        }
        return line
    }

    /// How long ago the call was answered: by the server's clock for a Porch call, including one from a phone, so the
    /// bedside, family phones and caregivers' cards agree, and reopening Porch doesn't start it over. A call no server
    /// answered counts from when this device saw it connect.
    private func elapsedSeconds() -> TimeInterval? {
        guard let session = familySession else { return connectedHere.map { Date().timeIntervalSince($0) } }
        let link = FamilyCoordinator.shared.link(for: session.credential)
        if let call = link?.state?.call, call.id == session.call.id, let at = call.answeredAt { answeredAt = at }
        guard let at = answeredAt ?? session.call.answeredAt, let now = link?.serverNow() else { return nil }
        return now - at
    }

    /// Moves the count on, in the floating window too. The status line keeps whatever else has taken its place.
    private func tickClock() {
        let seconds = elapsedSeconds()
        pictureInPicture?.showTime(seconds.map(BedsideCall.duration))
        guard let kind = connectedCall, let shown = connectedLine, var lines = statusLabel.text?.components(separatedBy: "\n"),
              lines.first == shown else { return }
        let line = kind.status(seconds: seconds, in: BedsideText.language)
        guard line != shown else { return }
        lines[0] = line
        connectedLine = line
        statusLabel.text = lines.joined(separator: "\n")
    }

    private func playConnectionCue() {
        guard !connectionCuePlayed else { return }
        connectionCuePlayed = true; announcement?.stop(); connectionCue.play(.connected)
    }

    @objc private func familyChanged() {
        // A family phone in several families follows the one this call is in.
        guard let session = familySession, let state = FamilyCoordinator.shared.state(for: session.credential), !isEnding, !isSwitchingToPhone else { return }
        guard let call = state.call, call.id == session.call.id, call.state != "ended" else {
            finish(message: BedsideText.language != .english ? "Call ended. Returning to Porch…" : state.call?.reason ?? "Call ended. Returning to Porch…"); return
        }
        guests?.refresh()
        translation?.refresh()
        if session.credential.role == .bedside { refresh() }
        if call.state == "accepted", !familyAccepted {
            familyAccepted = true; waitTask?.cancel(); ringback.stop(); refresh()
            waitTask = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return }
                guard let self, !self.hasConnectedPeer else { return }
                self.finish(message: "Couldn't connect the call. Please try again.")
            }
        }
    }

    private func noteLeft(_ name: String) {
        leftNotice = BedsideText.string("%@ left the call", name); leftNoticeTask?.cancel()
        leftNoticeTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 6_000_000_000) } catch { return }
            self?.leftNotice = nil; self?.refresh()
        }
    }

    @objc private func toggleMicrophone() { changeMedia(camera: false) }
    @objc private func toggleCamera() { changeMedia(camera: true) }

    /// Mute, the camera and which way it faces change one at a time: a camera turned off while it's turning around
    /// could otherwise start again unseen.
    private func setControlsEnabled(_ enabled: Bool) {
        microphoneButton.isEnabled = enabled; cameraButton.isEnabled = enabled; cameraSwitch?.isEnabled = enabled
    }

    @objc private func switchCamera() {
        guard controlTask == nil, mediaReady, !isEnding, !isSwitchingToPhone, call.mode == .video, !isPhoneCall, let track = localVideo.track else { return }
        // The camera change Porch makes as it leaves, if one is already running. Captured before this task exists so
        // the two cannot wait on each other.
        let foreground = foregroundCameraTask
        setControlsEnabled(false)
        controlTask = Task {
            defer { controlTask = nil }
            await foreground?.value
            // Porch left, or the camera was turned off, before this switch began.
            guard !isEnding, !cameraWhenBack, UIApplication.shared.applicationState == .active, room.localParticipant.isCameraEnabled() else {
                if !isEnding { setControlsEnabled(true) }
                return
            }
            do { try await CallCameraSwitch.flip(track) } catch {
                if !isEnding { statusLabel.text = "Couldn't switch camera. Try again." }
            }
            // Flipping restarts the camera. Porch leaving in that moment has to win, or the picture comes back while
            // the phone is away and nobody is watching the self view.
            if !isEnding, UIApplication.shared.applicationState != .active {
                cameraWhenBack = true
                _ = try? await room.localParticipant.setCamera(enabled: false)
                cameraButton.configuration?.title = BedsideText.string(room.localParticipant.isCameraEnabled() ? "Camera off" : "Camera on")
                refresh()
            }
            if !isEnding { setControlsEnabled(true) }
        }
    }

    private func changeMedia(camera: Bool) {
        guard controlTask == nil, mediaReady, !isEnding, !isSwitchingToPhone, !camera || (call.mode == .video && !isPhoneCall) else { return }
        setControlsEnabled(false)
        controlTask = Task {
            defer { controlTask = nil }
            do {
                if camera {
                    try await room.localParticipant.setCamera(enabled: !room.localParticipant.isCameraEnabled())
                } else {
                    try await room.localParticipant.setMicrophone(enabled: !room.localParticipant.isMicrophoneEnabled())
                }
                guard !isEnding else { return }
                if camera && room.localParticipant.isCameraEnabled() { connectionCue.play(.connected) }
                microphoneButton.configuration?.title = BedsideText.string(room.localParticipant.isMicrophoneEnabled() ? "Mute" : "Unmute")
                cameraButton.configuration?.title = BedsideText.string(room.localParticipant.isCameraEnabled() ? "Camera off" : "Camera on")
                refresh()
            } catch {
                if !isEnding { statusLabel.text = BedsideText.string(camera ? "Couldn't change camera. Try again." : "Couldn't change microphone. Try again.") }
            }
            if !isEnding { setControlsEnabled(true) }
        }
    }

    private func checkInactivity(speaking: Bool = false) {
        let peers = people
        let inboundPhone = familySession?.call.source == "phone"
        let phoneStatus = (inboundPhone ? peers.first : peers.first { $0.identity?.stringValue == "phone" })?.attributes["sip.callStatus"]
        let connected = mediaReady && !isEnding && !hasFailed && !isSwitchingToPhone
            && room.connectionState == .connected && !peers.isEmpty
            && (!(isPhoneCall || inboundPhone) || phoneStatus == "active" || phoneStatus == "automation")
        // A bank's hold can be silent, so an added phone keeps the call from ending as quiet.
        let phoneGuest = familySession?.call.source == "porch" && peers.contains { $0.kind == .sip }
        let speech = speaking || phoneGuest || room.localParticipant.isSpeaking || peers.contains { $0.isSpeaking }
        if inactivity.update(at: ProcessInfo.processInfo.systemUptime, connected: connected, speaking: speech) {
            finish(message: returning("Call ended."))
        }
    }

    nonisolated func room(_ room: Room, didUpdateSpeakingParticipants participants: [Participant]) {
        // Snapshot before the SDK changes these participants again. Even a brief
        // utterance between timer ticks should restart the silence interval.
        let speaking = !participants.isEmpty
        Task { @MainActor [weak self] in
            guard let self, room === self.room else { return }
            self.checkInactivity(speaking: speaking)
        }
    }

    private func finishPhoneCall() {
        finish(message: hasConnectedPeer ? returning("Call ended.") : "The phone call ended before it was answered.")
    }

    @objc private func endCall() {
        Cell2JackKeypad.shared.record(["kind": "callEndRequested"])
        endedByCaller = true; finish()
    }

    /// Porch left the foreground, behind another app or with the device locked. A call whose sound is up goes on, kept
    /// running by the audio background mode, and its camera turns off until Porch is back, which iOS would do anyway.
    /// One still connecting ends, as every call did before: iOS doesn't let Porch start the microphone from the
    /// background. One that failed closes.
    @objc func leftForeground() {
        guard !isEnding else { return }
        guard !hasFailed, soundStarted else { endCall(); return }
        guard call.mode == .video, !isPhoneCall, room.localParticipant.isCameraEnabled() else { return }
        cameraWhenBack = true
        changeCameraForForeground(on: false)
    }

    /// Porch is back: the camera it turned off comes back on. One turned off during the call stays off.
    @objc func returnedToForeground() {
        guard cameraWhenBack else { return }
        cameraWhenBack = false
        guard !isEnding, !hasFailed, mediaReady, call.mode == .video, !isPhoneCall else { return }
        changeCameraForForeground(on: true)
    }

    private func changeCameraForForeground(on: Bool) {
        // A switch already under way restarts the camera on its own. Wait for it, or turning the camera off here
        // loses to that restart and the picture comes back while Porch is away.
        let previous = foregroundCameraTask, switching = controlTask, room = room
        foregroundCameraTask = Task { [weak self] in
            await previous?.value
            await switching?.value
            guard let self, !self.isEnding, room === self.room else { return }
            // Porch left again before the camera came back: it comes back next time instead.
            if on && UIApplication.shared.applicationState == .background { self.cameraWhenBack = true; return }
            _ = try? await room.localParticipant.setCamera(enabled: on)
            // Opening the camera takes a moment. Porch can leave in that moment, after the check above, and
            // `leftForeground` then sees the camera still off and does not ask again.
            if on, !self.isEnding, room === self.room, UIApplication.shared.applicationState == .background {
                self.cameraWhenBack = true
                _ = try? await room.localParticipant.setCamera(enabled: false)
            }
            guard !self.isEnding, room === self.room else { return }
            self.cameraButton.configuration?.title = BedsideText.string(room.localParticipant.isCameraEnabled() ? "Camera off" : "Camera on")
            self.refresh()
        }
    }

    #if DEBUG
    /// Tests: a call whose sound is up, without connecting one.
    func markMediaReadyForTesting() { mediaReady = true }
    #endif

    func finish(message: String? = nil) {
        guard !isEnding else { return }
        isEnding = true
        pictureInPicture?.end()
        skipUnansweredHandoff = false
        let unanswered = !endedByCaller && !hasConnectedPeer && !familyAccepted && !isPhoneCall && !isSwitchingToPhone ? onUnanswered : nil
        willOfferUnansweredMessage = unanswered != nil
        ringback.stop()
        announcement?.stop()
        connectionCue.stop()
        connectionTask?.cancel()
        fallbackTask?.cancel()
        waitTask?.cancel()
        inactivityTask?.cancel()
        rejoinGrace.cancel()
        clockTask?.cancel()
        controlTask?.cancel()
        setControlsEnabled(false)
        endButton.isEnabled = false
        // The message screen comes next, so don't say the call is returning to the clock.
        statusLabel.text = unanswered != nil ? BedsideText.string("%@ didn't answer.", familySession?.call.forwarded?.to ?? contact.name) : BedsideText.string(message ?? "Ending call…")
        // Disconnecting stops the call's sound, which is what keeps Porch running in the background. Telling the server
        // and any phone that the call is over comes after, so it asks for the time.
        if cleanupBackgroundTask == .invalid {
            cleanupBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "End Porch call") { [weak self] in
                self?.endCleanupBackgroundTask()
            }
        }
        Task {
            defer { endCleanupBackgroundTask() }
            await connectionTask?.value
            await fallbackTask?.value
            await controlTask?.value
            await room.disconnect()
            if let family = familySession, family.call.source == "phone" {
                do {
                    do { try await family.endConfirmed() }
                    catch { try await family.endConfirmed() }
                } catch {
                    hasFailed = true; isEnding = false; endButton.isEnabled = true
                    endButton.configuration?.title = BedsideText.string("Retry ending phone call")
                    statusLabel.text = BedsideText.string("Porch disconnected. Couldn't confirm the phone call ended. Check the internet connection and try again.")
                    return
                }
            } else { await familySession?.end() }
            familySession = nil
            stage.show([])
            localVideo.track = nil
            if let ticket = phoneControlToken {
                do {
                    // A separate uncancelled request hangs up the telephone leg.
                    do { try await phoneAction("end", ticket: ticket) }
                    catch { try await phoneAction("end", ticket: ticket) }
                    phoneControlToken = nil
                } catch {
                    hasFailed = true
                    isEnding = false
                    endButton.isEnabled = true
                    endButton.configuration?.title = BedsideText.string("Retry ending phone call")
                    statusLabel.text = BedsideText.string("Porch disconnected. Couldn't confirm the phone call ended. Check the internet connection and try again.")
                    return
                }
            }
            if message != nil { try? await Task.sleep(nanoseconds: 1_500_000_000) }
            closeCallScreen(animated: true) {
                Cell2JackKeypad.shared.record(["kind": "callScreenClosed"])
                // The call kept Porch checking in while Porch wasn't in front (PorchContainerViewController.pause).
                // Now it stops, as it does whenever Porch leaves.
                if UIApplication.shared.applicationState != .active { FamilyCoordinator.shared.pause() }
                // Read on the main queue, same as a receiver hang-up, after the disconnect wait.
                if self.skipUnansweredHandoff { self.skipUnansweredHandoff = false; return }
                unanswered?()
            }
        }
    }

    private func endCleanupBackgroundTask() {
        guard cleanupBackgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(cleanupBackgroundTask)
        cleanupBackgroundTask = .invalid
    }

    private func endSwitchBackgroundTask() {
        guard switchBackgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(switchBackgroundTask)
        switchBackgroundTask = .invalid
    }

    nonisolated func room(_ room: Room, participantDidConnect participant: RemoteParticipant) {
        Task { @MainActor [weak self] in
            guard let self, room === self.room else { return }
            self.translation?.peopleChanged(); self.refresh(source: room)
        }
    }

    nonisolated func room(_ room: Room, participantDidDisconnect participant: RemoteParticipant) {
        handleParticipantDisconnect(participant, in: room)
    }

    nonisolated func handleParticipantDisconnect(_ participant: Participant, in room: Room) {
        // Rejoining after a dropped connection reports everyone as leaving, though the call goes on.
        guard room.connectionState != .reconnecting else { return }
        // LiveKit resets participant state after this callback returns.
        let identity = participant.identity?.stringValue, name = participant.name, kind = participant.kind
        Task { @MainActor [weak self] in
            guard let self, room === self.room else { return }
            if self.isPhoneCall, identity == "phone" {
                self.finishPhoneCall()
                return
            }
            guard !self.isSwitchingToPhone, !self.isPhoneCall else { return }
            let bedside = self.isBedsidePorchCall
            self.translation?.peopleChanged()
            if self.hasConnectedPeer, !self.hasSomeoneToStayWith {
                self.finish(message: self.returning("Call ended."))
            } else {
                if bedside, self.hasConnectedPeer, kind != .sip, kind != .agent, let name, !name.isEmpty { self.noteLeft(name) }
                self.refresh()
            }
        }
    }

    private var isBedsidePorchCall: Bool { familySession?.credential.role == .bedside && familySession?.call.source == "porch" }

    /// The bedside is never left on with only a phone a family caregiver added, such as a bank. The caregiver stays on
    /// with it when the bedside leaves. The translator isn't someone to stay on the call with.
    private var hasSomeoneToStayWith: Bool { people.contains { !isBedsidePorchCall || $0.kind != .sip } }

    /// Whoever hung up while this device was rejoining is never reported as leaving.
    private func endIfNobodyComesBack() {
        rejoinGrace.schedule(for: room, seconds: rejoinGraceSeconds, currentRoom: { [weak self] in self?.room }) { [weak self] in
            guard let self, !self.isEnding, !self.hasFailed, !self.isSwitchingToPhone else { return }
            if self.isPhoneCall {
                if !self.people.contains(where: { $0.identity?.stringValue == "phone" }) { self.finishPhoneCall() }
            } else if self.hasConnectedPeer, !self.hasSomeoneToStayWith {
                self.finish(message: self.returning("Call ended."))
            }
        }
    }

    nonisolated func room(_ room: Room, participant: RemoteParticipant, didSubscribeTrack publication: RemoteTrackPublication) {
        Task { @MainActor [weak self] in
            guard let self, room === self.room else { return }
            // This screen owns the room, so it picks which translation track this side hears, translation controls or not.
            CallTranslationTracks.keepOwn(publication, of: participant, bedside: (self.familySession?.credential.role ?? .bedside) == .bedside)
            self.translation?.subscribed(publication, of: participant); self.refresh(source: room)
        }
    }

    nonisolated func room(_ room: Room, participant: RemoteParticipant?, didReceiveData data: Data, forTopic topic: String, encryptionType: EncryptionType) {
        Task { @MainActor [weak self] in
            guard let self, room === self.room else { return }
            self.translation?.receive(data, topic: topic, from: participant)
        }
    }

    nonisolated func room(_ room: Room, participant: RemoteParticipant, didUnsubscribeTrack publication: RemoteTrackPublication) {
        Task { @MainActor [weak self] in self?.refresh(source: room) }
    }

    nonisolated func room(_ room: Room, participant: LocalParticipant, didPublishTrack publication: LocalTrackPublication) {
        Task { @MainActor [weak self] in self?.refresh(source: room) }
    }

    nonisolated func room(_ room: Room, participant: Participant, trackPublication: TrackPublication, didUpdateIsMuted isMuted: Bool) {
        Task { @MainActor [weak self] in self?.refresh(source: room) }
    }

    nonisolated func room(_ room: Room, didUpdateConnectionState state: ConnectionState, from old: ConnectionState) {
        Task { @MainActor [weak self] in
            guard let self, room === self.room, !self.isEnding, !self.hasFailed else { return }
            if state != .connected { self.inactivity.reset() }
            if state == .reconnecting { self.statusLabel.text = BedsideText.string("Reconnecting…") }
            if state == .connected { self.refresh() }
        }
    }

    nonisolated func room(_ room: Room, didDisconnectWithError error: LiveKitError?) {
        Task { @MainActor [weak self] in
            guard let self, room === self.room, !self.isEnding, !self.isSwitchingToPhone, self.mediaReady else { return }
            self.finish(message: self.returning("The call disconnected."))
        }
    }

    nonisolated func room(_ room: Room, didStartReconnectWithMode mode: ReconnectMode) {
        Task { @MainActor [weak self] in
            guard let self, room === self.room, !self.isEnding, !self.hasFailed else { return }
            self.inactivity.reset()
            self.statusLabel.text = BedsideText.string("Reconnecting…")
        }
    }

    nonisolated func room(_ room: Room, didUpdateReconnectMode mode: ReconnectMode) {
        guard mode == .full else { return }
        Task { @MainActor [weak self] in
            guard let self, room === self.room else { return }
            self.rejoinGrace.cancel(); self.guests?.rejoining()
        }
    }

    nonisolated func room(_ room: Room, didCompleteReconnectWithMode mode: ReconnectMode) {
        Task { @MainActor [weak self] in
            guard let self, room === self.room, !self.isEnding, !self.hasFailed else { return }
            if mode == .full {
                self.translation?.reconnectCompleted(mode)
                self.translation?.peopleChanged()
                self.guests?.rejoined()
                self.endIfNobodyComesBack()
            }
            self.refresh()
        }
    }

    nonisolated func room(_ room: Room, participant: Participant, didUpdateAttributes attributes: [String: String]) {
        let identity = participant.identity?.stringValue
        let status = attributes["sip.callStatus"]
        Task { @MainActor [weak self] in
            guard let self, room === self.room else { return }
            if self.isPhoneCall, identity == "phone", status == "hangup" { self.finishPhoneCall() }
            else { self.refresh(source: room) }
        }
    }

    private func phoneRequest(_ action: String, body: [String: Any]) async throws -> Data {
        var request = URLRequest(url: server.baseURL.appendingPathComponent("api/calls/phone/\(action)"))
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(server.accessCode)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw CallError(message: (try? JSONDecoder().decode(ServerError.self, from: data).error)
                ?? "Couldn't reach the phone calling server. Check your connection and try again.")
        }
        return data
    }

    private func phoneAction(_ action: String, ticket: String) async throws {
        _ = try await phoneRequest(action, body: ["controlToken": ticket])
    }

    private func switchToPhone() async {
        guard let phoneNumber = contact.phoneNumber, !isEnding, !hasFailed, !hasConnectedPeer, !familyAccepted else { return }
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            hasFailed = true; ringback.stop(); announcement?.stop()
            statusLabel.text = BedsideText.string("Microphone access is required.")
            placeholder.text = BedsideText.string("Allow Porch's microphone in Settings to make a phone call.")
            endButton.configuration?.title = closeTitle
            localVideo.track = nil
            localVideo.isHidden = true
            CallScreenLayout.releaseSelfView(in: view)
            return
        }
        await controlTask?.value
        guard !Task.isCancelled, !isEnding, !hasConnectedPeer else { return }
        // Prefer a Porch answer delivered just as the fallback timer fires.
        guard people.isEmpty else { refresh(); return }
        if let session = familySession {
            isSwitchingToPhone = true
            do {
                let response = try await session.service.send("fallback", ["callID": session.call.id])
                familySession = nil
                FamilyCoordinator.shared.update(response)
            } catch {
                isSwitchingToPhone = false
                if (error as? FamilyServiceError)?.code == "answered" {
                    familyAccepted = true; waitTask?.cancel(); ringback.stop()
                    if !mediaReady { finish(message: "They answered Porch, but this device couldn't connect. Please try again.") }
                    else {
                        waitTask = Task { [weak self] in
                            do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return }
                            guard let self, !self.hasConnectedPeer else { return }
                            self.finish(message: "Couldn't finish connecting the Porch call.")
                        }
                    }
                } else {
                    hasFailed = true; ringback.stop(); announcement?.stop()
                    statusLabel.text = BedsideText.string("Couldn't switch to their phone.")
                    placeholder.text = BedsideText.error(error.localizedDescription)
                    endButton.configuration?.title = closeTitle
                    localVideo.track = nil
                    localVideo.isHidden = true
                    CallScreenLayout.releaseSelfView(in: view)
                }
                return
            }
        }
        guard !Task.isCancelled, !isEnding else { return }
        // With Porch in the background, the call's sound keeps it running, and it stops between the two rooms.
        if switchBackgroundTask == .invalid {
            switchBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Switch Porch call to phone") { [weak self] in
                self?.endSwitchBackgroundTask()
            }
        }
        defer { endSwitchBackgroundTask() }
        let microphoneEnabled = !mediaReady || room.localParticipant.isMicrophoneEnabled()
        isSwitchingToPhone = true
        ringback.stop()
        mediaReady = false
        setControlsEnabled(false)
        cameraButton.isHidden = true
        statusLabel.text = BedsideText.string("Porch wasn't answered. Trying %@'s phone…", contact.name)
        // Disconnect releases camera/mic before joining a separate voice room.
        // Late Porch joins cannot connect to the phone conversation.
        let porchRoom = room
        rejoinGrace.cancel()
        room = Room()
        room.add(delegate: self)
        await porchRoom.disconnect()
        if !isEnding && !Task.isCancelled { ringback.start() }
        let family = familySession; familySession = nil
        await family?.end()
        stage.show([])
        localVideo.track = nil
        localVideo.isHidden = true
        CallScreenLayout.releaseSelfView(in: view)
        placeholder.isHidden = false
        personPhoto.isHidden = false
        placeholder.text = BedsideText.string("Phone call\nCamera is off")
        isPhoneCall = true
        // Their phone's call is a new one, counted from when it picks up.
        connectedHere = nil; answeredAt = nil; connectedCall = nil
        pictureInPicture?.end()
        if viewIfLoaded?.window != nil { ScreenAwake.callShown(self, voice: true) }
        updateKeypadHint()
        do {
            try Task.checkCancellation()
            var details: [String: Any] = ["phoneNumber": phoneNumber, "name": contact.name, "localRingback": true]
            // The approval read as the call opened, or, if that failed, a new one, which says why it can't.
            if let approval = await phoneApproval?.value {
                details["contactAuthorization"] = approval
            } else if !NativeCallSettings.caregiverCode.isEmpty {
                details["contactAuthorization"] = try await NativeCallSettings.authorizePhone(phoneNumber, server: server)
            }
            try Task.checkCancellation()
            let data = try await phoneRequest("prepare", body: details)
            let join = try JSONDecoder().decode(JoinResponse.self, from: data)
            guard let ticket = join.controlToken, URL(string: join.serverUrl)?.scheme == "wss" else {
                throw CallError(message: "The calling server returned invalid phone call settings.")
            }
            phoneControlToken = ticket
            try Task.checkCancellation()
            await announcement?.finished()
            try Task.checkCancellation()
            try await room.connect(url: join.serverUrl, token: join.token)
            try Task.checkCancellation()
            try await room.localParticipant.setMicrophone(enabled: microphoneEnabled)
            try Task.checkCancellation()
            microphoneButton.configuration?.title = BedsideText.string(microphoneEnabled ? "Mute" : "Unmute")
            ringback.start()
            try await phoneAction("start", ticket: ticket)
            try Task.checkCancellation()
            isSwitchingToPhone = false
            mediaReady = true
            microphoneButton.isEnabled = true
            refresh()
            waitTask = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
                guard let self, !self.hasConnectedPeer else { return }
                self.finish(message: "Their phone didn't answer. Returning to the clock…")
            }
        } catch {
            if Task.isCancelled || isEnding { return }
            hasFailed = true
            ringback.stop(); announcement?.stop()
            pictureInPicture?.end()
            await room.disconnect()
            isSwitchingToPhone = false
            statusLabel.text = BedsideText.string("Couldn't connect their phone.")
            placeholder.text = BedsideText.error(error.localizedDescription)
            endButton.configuration?.title = closeTitle
            // End call also cleans up any telephone leg created before failure.
        }
    }
}

extension NativeCallViewController: Cell2JackDigitReceiving {
    func receiveCell2JackDigit(_ digit: Int) -> String {
        guard !isEnding else { return "call ending" }
        performKeypadDigit(digit)
        return "call key dispatched"
    }
    func receiveCell2JackHangUp() -> String {
        if isEnding {
            // The picture phone's keys work only with the receiver up, so this hang-up
            // will not arrive again on the message screen that is about to appear.
            let cancelled = willOfferUnansweredMessage
            if cancelled { skipUnansweredHandoff = true; willOfferUnansweredMessage = false }
            return cancelled ? "unanswered message cancelled" : "call ending"
        }
        endCall()
        return "call end requested"
    }
}
