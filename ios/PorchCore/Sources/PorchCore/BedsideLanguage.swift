import Foundation

public enum BedsideLanguage: String, Codable, CaseIterable {
    case english = "en"
    case traditionalChinese = "zh-Hant"
    case simplifiedChinese = "zh-Hans"
    case cantonese = "yue-Hant"
    case spanish = "es"
    /// Tagalog as spoken in the Philippines. Apple, Android and ElevenLabs call it Filipino (`fil`).
    case tagalog = "tl"
    case korean = "ko"
    /// Hebrew as spoken in Israel, written right to left. Android still calls it `iw`.
    case hebrew = "he"

    public var displayName: String {
        switch self {
        case .english: return "English"
        case .traditionalChinese: return "繁體中文"
        case .simplifiedChinese: return "简体中文"
        case .cantonese: return "廣東話"
        case .spanish: return "Español"
        case .tagalog: return "Tagalog"
        case .korean: return "한국어"
        case .hebrew: return "עברית"
        }
    }
    /// The name in caregiver settings, which also says which language the Chinese choices speak, and names Korean and
    /// Hebrew for caregivers who don't read their scripts.
    public var choiceLabel: String {
        switch self {
        case .traditionalChinese, .simplifiedChinese: return "\(displayName) · Mandarin"
        case .cantonese: return "\(displayName) · Cantonese"
        case .korean: return "\(displayName) · Korean"
        case .hebrew: return "\(displayName) · Hebrew"
        case .english, .spanish, .tagalog: return displayName
        }
    }
    public var locale: Locale {
        switch self {
        case .english: return Locale(identifier: "en_US")
        case .traditionalChinese: return Locale(identifier: "zh_Hant_TW")
        case .simplifiedChinese: return Locale(identifier: "zh_Hans_CN")
        case .cantonese: return Locale(identifier: "zh_Hant_HK")
        case .spanish: return Locale(identifier: "es_ES")
        case .tagalog: return Locale(identifier: "fil_PH")
        case .korean: return Locale(identifier: "ko_KR")
        case .hebrew: return Locale(identifier: "he_IL")
        }
    }
    public var speechLanguage: String {
        switch self {
        case .english: return "en-US"
        case .traditionalChinese: return "zh-TW"
        case .simplifiedChinese: return "zh-CN"
        case .cantonese: return "zh-HK"
        case .spanish: return "es-ES"
        case .tagalog: return "fil-PH"
        case .korean: return "ko-KR"
        case .hebrew: return "he-IL"
        }
    }
    /// English/Spanish/Korean allow regional accents. Chinese choices retain their dialect/region. Tagalog and Hebrew take
    /// either of their codes; iPadOS has no Filipino voice today, so Tagalog announcements rely on natural voices.
    public func supportsSpeechVoice(language tag: String) -> Bool {
        let tag = tag.replacingOccurrences(of: "_", with: "-").lowercased()
        let base = tag.split(separator: "-").first.map(String.init)
        switch self {
        case .english: return base == "en"
        case .spanish: return base == "es"
        case .tagalog: return base == "fil" || base == "tl"
        case .korean: return base == "ko"
        case .hebrew: return base == "he" || base == "iw"
        case .traditionalChinese: return ["zh-tw", "zh-hant-tw", "cmn-tw", "cmn-hant-tw"].contains(tag)
        case .simplifiedChinese: return ["zh-cn", "zh-hans-cn", "cmn-cn", "cmn-hans-cn"].contains(tag)
        case .cantonese: return ["zh-hk", "zh-hant-hk", "yue-hk", "yue-hant-hk"].contains(tag)
        }
    }
    var translations: [String: String] {
        switch self {
        case .english: return [:]
        case .traditionalChinese: return Self.traditionalStrings
        case .simplifiedChinese: return Self.simplifiedStrings
        case .cantonese: return Self.cantoneseStrings
        case .spanish: return Self.spanishStrings
        case .tagalog: return Self.tagalogStrings
        case .korean: return Self.koreanStrings
        case .hebrew: return Self.hebrewStrings
        }
    }
    /// Hebrew reads right to left. The bedside keeps its layout, which follows the physical keypad, but aligns
    /// paragraphs of Hebrew text to the right.
    public var isRightToLeft: Bool { self == .hebrew }
    /// Whether a paragraph reads right to left, decided as the Unicode bidirectional algorithm does: by its first letter.
    /// Hebrew and Arabic letters read right to left, any other letter left to right. A received text may be in another
    /// language than the bedside's, so this goes by the words themselves.
    public static func readsRightToLeft(_ text: String) -> Bool {
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF: return true
            default: return false
            }
        }
        return false
    }
    public func text(_ english: String) -> String { translations[english] ?? english }
    public func format(_ english: String, arguments: [CVarArg]) -> String { String(format: text(english), locale: locale, arguments: arguments) }

    private static let simplifiedStrings: [String: String] = [
        "%@ didn't answer.": "%@没有接听。", "%@ isn't available right now.": "%@现在无法接听。",
        "Leave a message for %@": "给%@留言", "Speak after the beep.": "请在嘀声后说话。", "Recording your message…": "正在录制留言…",
        "Send message": "发送留言", "Don't send": "不发送", "Press %@ when you're finished.": "说完后请按 %@。",
        "Your message is on its way to %@.": "您的留言正在发送给%@。", "No message was recorded.": "没有录到留言。", "Message not sent.": "留言未发送。",
        "%@ didn't answer. Please leave a message after the beep.": "%@没有接听。请在嘀声后留言。",
        "%@ isn't available right now. Please leave a message after the beep.": "%@现在无法接听。请在嘀声后留言。",
        "Couldn't record a message.": "无法录制留言。",
        "Play 1 message": "播放 1 则留言", "Play %d messages": "播放 %d 则留言",
        "Message from %@": "%@的留言", "Voicemail from %@": "%@的语音留言",
        "Message from %@. Sent %@.": "%@的留言，发送于%@。", "Voicemail from %@. Sent %@.": "%@的语音留言，发送于%@。",
        "Text from %@": "%@发来的短信", "Text from %@. Sent %@.": "%@发来的短信，发送于%@。", "Translated from %@": "译自%@",
        "It came with a picture, which Porch can't show yet.": "这条短信附有一张图片，Porch 目前还无法显示。",
        "It came with %d pictures, which Porch can't show yet.": "这条短信附有 %d 张图片，Porch 目前还无法显示。",
        "It came with something Porch can't show yet.": "这条短信附有 Porch 目前还无法显示的内容。",
        "Sent %@": "发送于%@", "Stop": "停止", "No new messages.": "没有新留言。", "Unknown caller": "未知来电", "You have 1 new message.": "你有 1 则新留言。", "You have %d new messages.": "你有 %d 则新留言。", "Not now": "稍后",
        "Morning": "早上", "Afternoon": "下午", "Evening": "傍晚", "Night": "夜晚",
        "Spring": "春天", "Summer": "夏天", "Fall": "秋天", "Winter": "冬天",
        "Call someone": "打电话", "Caregiver mode": "照护者设置",
        "Tap or hold to manage contacts and settings.": "轻点或长按，即可管理联系人和设置。",
        "Who would you like to call?": "您想打给谁？",
        "Tap a name or press their number on the keypad.": "请轻点姓名，或按下键盘上对应的数字。",
        "Back to clock": "返回时钟", "Press %@": "按 %@",
        "Call %@, key %@": "打给%@，按 %@",
        "Your caregiver can add people using the settings icon on the clock screen.": "请照护者使用时钟画面的设置图标添加联系人。",
        "Use this key to answer or end a call.": "通话时，按此键即可接听或挂断。",
        "Use this key to turn your camera off or on during a video call.": "视频通话时，按此键即可开启或关闭摄像头。",
        "No one is assigned to %@.\nPlease choose another number.": "%@ 号尚未设置联系人。\n请选择其他号码。",
        "Finish Porch setup": "请完成 Porch 设置",
        "Open caregiver mode and invite this person to Porch or add their phone number.": "请照护者邀请这位联系人加入 Porch，或添加电话号码。",
        "Open caregiver mode and choose people on Porch for this key.": "请照护者为这个按键选择 Porch 上的家人。",
        "Porch isn't ready": "Porch 尚未准备好",
        "Check People and Drop-in in caregiver mode, then try again.": "请照护者检查家人与自动接听设置，再试一次。",
        "Couldn't call %@": "无法打给%@", "Please ask your caregiver for help, then try again.": "请照护者协助检查后，再试一次。",
        "OK": "好", "Connecting…": "正在连接…", "Your camera preview": "您的摄像头画面",
        "Voice call\nCamera is off": "语音通话\n摄像头已关闭", "Waiting for video": "正在等待视频画面",
        "Mute": "关闭麦克风", "Unmute": "开启麦克风", "Camera off": "关闭摄像头", "Camera on": "开启摄像头", "End call": "挂断",
        "Couldn't start the call.": "无法开始通话。", "Key %@: hang up": "按 %@：挂断",
        "Key %@: video off / on": "按 %@：关闭／开启摄像头", "Phone call connected": "电话已接通",
        "Translation on": "翻译已开启",
        "Reconnecting phone call…": "正在重新连接电话…", "Calling %@'s phone…": "正在拨打%@的电话…",
        "Voice call connected": "语音已接通", "Video call connected": "视频已接通", "Connecting audio…": "正在连接声音…",
        "Video call · %@": "视频通话 · %@", "Voice call · %@": "语音通话 · %@", "Phone call · %@": "电话 · %@",
        "Waiting for %@…": "正在等待%@…", "Connecting with %@…": "正在与%@连接…", "Calling %@ on Porch…": "正在通过 Porch 打给%@…",
        "Calling %@…": "正在呼叫%@…", "Calling %@.": "正在打给%@。", "%@ joined the call": "%@已加入通话", "%@ left the call": "%@已离开通话",
        "Trying %@ on Porch…\nTheir phone will ring if Porch isn't answered.": "正在通过 Porch 打给%@…\n若无人接听，将改拨电话。",
        "Couldn't connect the call. Please try again.": "无法接通，请再试一次。",
        "Couldn't change camera. Try again.": "无法切换摄像头，请再试一次。", "Couldn't change microphone. Try again.": "无法切换麦克风，请再试一次。",
        "Ending call…": "正在结束通话…", "Reconnecting…": "正在重新连接…",
        "Retry ending phone call": "重试挂断电话",
        "Porch disconnected. Couldn't confirm the phone call ended. Check the internet connection and try again.": "Porch 已断开，无法确认电话是否已挂断。请检查网络后再试一次。",
        "Call ended. Returning to the clock…": "通话已结束，正在返回时钟…", "Call ended. Returning to Porch…": "通话已结束，正在返回 Porch…",
        "No one joined. Returning to the clock…": "无人接听，正在返回时钟…",
        "The call disconnected. Returning to the clock…": "通话已断开，正在返回时钟…",
        "The phone call ended before it was answered.": "电话尚未接听就已结束。",
        "Microphone access is required.": "需要开启麦克风权限。",
        "Allow Porch's microphone in Settings to make a phone call.": "请照护者在 iPad 设置中允许 Porch 使用麦克风。",
        "Couldn't switch to their phone.": "无法改拨电话。", "Couldn't finish connecting the Porch call.": "无法完成 Porch 连接。",
        "They answered Porch, but this device couldn't connect. Please try again.": "对方已接听，但此设备无法连接。请再试一次。",
        "Porch wasn't answered. Trying %@'s phone…": "Porch 无人接听，正在改拨%@的电话…",
        "Phone call\nCamera is off": "电话通话\n摄像头已关闭", "Couldn't connect their phone.": "无法接通电话。",
        "Their phone didn't answer. Returning to the clock…": "电话无人接听，正在返回时钟…",
        "Answer": "接听", "Answer video call": "接听视频", "Answer audio call": "接听语音", "Don't connect": "不要接通", "Decline": "拒接",
        "Press %@ to stop this drop-in.": "按 %@ 即可取消自动接听。",
        "Tap %@ to answer. Hold %@ to decline.": "轻按 %@ 接听，长按 %@ 拒接。",
        "Video drop-in\nConnecting in %d…": "视频自动接听\n%d 秒后接通…",
        "Audio drop-in\nConnecting in %d…": "语音自动接听\n%d 秒后接通…",
        "Incoming video call": "有视频来电", "Incoming audio call": "有语音来电",
        "Announcing video drop-in…": "正在提示视频自动接听…", "Announcing audio drop-in…": "正在提示语音自动接听…",
        "%@ is dropping in with video. Connecting in five seconds.": "%@要和您视频通话，五秒后接通。",
        "%@ is dropping in with audio. Connecting in five seconds.": "%@要和您语音通话，五秒后接通。",
        "The sound couldn't play. Tap Answer to connect.": "无法播放提示音，请按接听以接通。",
        "Allow microphone access in iPad Settings → Privacy & Security → Microphone to make calls.": "请照护者在 iPad「设置」→「隐私与安全性」→「麦克风」中允许 Porch 使用麦克风。",
        "Allow camera access in iPad Settings → Privacy & Security → Camera, or choose Voice in this person's setup.": "请照护者在 iPad 设置中允许 Porch 使用相机，或改用语音通话。",
        "A family member": "家人",
        // Away: the clock while calls ring a family member instead.
        "Calls go to %@": "来电转给%@", "Until %@": "到%@为止"
    ]

    private static let cantoneseStrings: [String: String] = [
        "%@ didn't answer.": "%@冇接聽。", "%@ isn't available right now.": "%@而家未能接聽。",
        "Leave a message for %@": "留言畀%@", "Speak after the beep.": "請喺嘟一聲之後講。", "Recording your message…": "錄緊留言…",
        "Send message": "傳送留言", "Don't send": "唔傳送", "Press %@ when you're finished.": "講完請按 %@。",
        "Your message is on its way to %@.": "您嘅留言正傳送畀%@。", "No message was recorded.": "冇錄到留言。", "Message not sent.": "留言冇傳送。",
        "%@ didn't answer. Please leave a message after the beep.": "%@冇接聽。請喺嘟一聲之後留言。",
        "%@ isn't available right now. Please leave a message after the beep.": "%@而家未能接聽。請喺嘟一聲之後留言。",
        "Couldn't record a message.": "錄唔到留言。",
        "Play 1 message": "播放 1 個留言", "Play %d messages": "播放 %d 個留言",
        "Message from %@": "%@嘅留言", "Voicemail from %@": "%@嘅語音留言",
        "Message from %@. Sent %@.": "%@嘅留言，喺%@傳送。", "Voicemail from %@. Sent %@.": "%@嘅語音留言，喺%@傳送。",
        "Text from %@": "%@嘅短訊", "Text from %@. Sent %@.": "%@嘅短訊，喺%@傳送。", "Translated from %@": "譯自%@",
        "It came with a picture, which Porch can't show yet.": "呢個短訊附咗一張相，Porch 暫時未顯示到。",
        "It came with %d pictures, which Porch can't show yet.": "呢個短訊附咗 %d 張相，Porch 暫時未顯示到。",
        "It came with something Porch can't show yet.": "呢個短訊附咗啲 Porch 暫時未顯示到嘅嘢。",
        "Sent %@": "喺%@傳送", "Stop": "停止", "No new messages.": "冇新留言。", "Unknown caller": "未知來電", "You have 1 new message.": "你有 1 個新留言。", "You have %d new messages.": "你有 %d 個新留言。", "Not now": "遲啲先",
        "Morning": "朝早", "Afternoon": "下晝", "Evening": "黃昏", "Night": "夜晚",
        "Spring": "春天", "Summer": "夏天", "Fall": "秋天", "Winter": "冬天",
        "Call someone": "打電話", "Caregiver mode": "照顧者設定",
        "Tap or hold to manage contacts and settings.": "輕按或長按，就可以管理聯絡人同設定。",
        "Who would you like to call?": "您想打畀邊個？",
        "Tap a name or press their number on the keypad.": "請輕按姓名，或者按鍵盤上對應嘅數字。",
        "Back to clock": "返回時鐘", "Press %@": "按 %@",
        "Call %@, key %@": "打畀%@，按 %@",
        "Your caregiver can add people using the settings icon on the clock screen.": "請照顧者用時鐘畫面嘅設定圖示加入聯絡人。",
        "Use this key to answer or end a call.": "通話時，按呢個掣就可以接聽或者收線。",
        "Use this key to turn your camera off or on during a video call.": "視像通話時，按呢個掣就可以開關鏡頭。",
        "No one is assigned to %@.\nPlease choose another number.": "%@ 號未有設定聯絡人。\n請揀另一個號碼。",
        "Finish Porch setup": "請完成 Porch 設定",
        "Open caregiver mode and invite this person to Porch or add their phone number.": "請照顧者邀請呢位聯絡人加入 Porch，或者加入電話號碼。",
        "Open caregiver mode and choose people on Porch for this key.": "請照顧者幫呢個按鍵揀 Porch 上面嘅家人。",
        "Porch isn't ready": "Porch 仲未準備好",
        "Check People and Drop-in in caregiver mode, then try again.": "請照顧者檢查家人同自動接聽設定，再試一次。",
        "Couldn't call %@": "打唔到畀%@", "Please ask your caregiver for help, then try again.": "請照顧者幫手檢查，再試一次。",
        "OK": "好", "Connecting…": "連線中…", "Your camera preview": "您嘅鏡頭畫面",
        "Voice call\nCamera is off": "語音通話\n鏡頭已關閉", "Waiting for video": "等緊視像畫面",
        "Mute": "關閉咪高峰", "Unmute": "開啟咪高峰", "Camera off": "關閉鏡頭", "Camera on": "開啟鏡頭", "End call": "收線",
        "Couldn't start the call.": "開始唔到通話。", "Key %@: hang up": "按 %@：收線",
        "Key %@: video off / on": "按 %@：關閉／開啟鏡頭", "Phone call connected": "電話已接通",
        "Translation on": "已開咗翻譯",
        "Reconnecting phone call…": "重新接駁電話中…", "Calling %@'s phone…": "打緊畀%@嘅電話…",
        "Voice call connected": "語音已接通", "Video call connected": "視像已接通", "Connecting audio…": "接駁聲音中…",
        "Video call · %@": "視像通話 · %@", "Voice call · %@": "語音通話 · %@", "Phone call · %@": "電話 · %@",
        "Waiting for %@…": "等緊%@…", "Connecting with %@…": "同%@連線中…", "Calling %@ on Porch…": "用緊 Porch 打畀%@…",
        "Calling %@…": "打緊畀%@…", "Calling %@.": "打緊畀%@。", "%@ joined the call": "%@加入咗通話", "%@ left the call": "%@離開咗通話",
        "Trying %@ on Porch…\nTheir phone will ring if Porch isn't answered.": "用緊 Porch 打畀%@…\n如果冇人接聽，就會改打電話。",
        "Couldn't connect the call. Please try again.": "接唔通，請再試一次。",
        "Couldn't change camera. Try again.": "切換唔到鏡頭，請再試一次。", "Couldn't change microphone. Try again.": "切換唔到咪高峰，請再試一次。",
        "Ending call…": "結束通話中…", "Reconnecting…": "重新連線中…",
        "Retry ending phone call": "再試收線",
        "Porch disconnected. Couldn't confirm the phone call ended. Check the internet connection and try again.": "Porch 已斷線，確認唔到電話係咪已經收線。請檢查網絡，再試一次。",
        "Call ended. Returning to the clock…": "通話已結束，返回時鐘中…", "Call ended. Returning to Porch…": "通話已結束，返回 Porch 中…",
        "No one joined. Returning to the clock…": "冇人接聽，返回時鐘中…",
        "The call disconnected. Returning to the clock…": "通話已斷線，返回時鐘中…",
        "The phone call ended before it was answered.": "電話未接聽就已經結束。",
        "Microphone access is required.": "需要開啟咪高峰權限。",
        "Allow Porch's microphone in Settings to make a phone call.": "請照顧者喺 iPad 設定入面允許 Porch 使用咪高峰。",
        "Couldn't switch to their phone.": "改打唔到電話。", "Couldn't finish connecting the Porch call.": "完成唔到 Porch 連線。",
        "They answered Porch, but this device couldn't connect. Please try again.": "對方已接聽，但呢部裝置連唔到線。請再試一次。",
        "Porch wasn't answered. Trying %@'s phone…": "Porch 冇人接聽，改打%@嘅電話中…",
        "Phone call\nCamera is off": "電話通話\n鏡頭已關閉", "Couldn't connect their phone.": "打唔通電話。",
        "Their phone didn't answer. Returning to the clock…": "電話冇人接聽，返回時鐘中…",
        "Answer": "接聽", "Answer video call": "接聽視像", "Answer audio call": "接聽語音", "Don't connect": "唔好接通", "Decline": "拒接",
        "Press %@ to stop this drop-in.": "按 %@ 就可以取消自動接聽。",
        "Tap %@ to answer. Hold %@ to decline.": "輕按 %@ 接聽，長按 %@ 拒接。",
        "Video drop-in\nConnecting in %d…": "視像自動接聽\n%d 秒後接通…",
        "Audio drop-in\nConnecting in %d…": "語音自動接聽\n%d 秒後接通…",
        "Incoming video call": "有視像來電", "Incoming audio call": "有語音來電",
        "Announcing video drop-in…": "提示視像自動接聽中…", "Announcing audio drop-in…": "提示語音自動接聽中…",
        "%@ is dropping in with video. Connecting in five seconds.": "%@想同您視像通話，五秒後接通。",
        "%@ is dropping in with audio. Connecting in five seconds.": "%@想同您語音通話，五秒後接通。",
        "The sound couldn't play. Tap Answer to connect.": "播唔到提示聲，請按接聽嚟接通。",
        "Allow microphone access in iPad Settings → Privacy & Security → Microphone to make calls.": "請照顧者喺 iPad「設定」→「私隱與保安」→「咪高峰」入面允許 Porch 使用咪高峰。",
        "Allow camera access in iPad Settings → Privacy & Security → Camera, or choose Voice in this person's setup.": "請照顧者喺 iPad 設定入面允許 Porch 使用相機，或者改用語音通話。",
        "A family member": "屋企人",
        // Away: the clock while calls ring a family member instead.
        "Calls go to %@": "來電轉畀%@", "Until %@": "到%@為止"
    ]

    private static let spanishStrings: [String: String] = [
        "%@ didn't answer.": "%@ no ha contestado.", "%@ isn't available right now.": "%@ no está disponible ahora.",
        "Leave a message for %@": "Deje un mensaje para %@", "Speak after the beep.": "Hable después del pitido.", "Recording your message…": "Grabando su mensaje…",
        "Send message": "Enviar mensaje", "Don't send": "No enviar", "Press %@ when you're finished.": "Pulse %@ cuando termine.",
        "Your message is on its way to %@.": "Su mensaje se está enviando a %@.", "No message was recorded.": "No se ha grabado ningún mensaje.", "Message not sent.": "Mensaje no enviado.",
        "%@ didn't answer. Please leave a message after the beep.": "%@ no ha contestado. Deje un mensaje después del pitido.",
        "%@ isn't available right now. Please leave a message after the beep.": "%@ no está disponible ahora. Deje un mensaje después del pitido.",
        "Couldn't record a message.": "No se ha podido grabar el mensaje.",
        "Play 1 message": "Reproducir 1 mensaje", "Play %d messages": "Reproducir %d mensajes",
        "Message from %@": "Mensaje de %@", "Voicemail from %@": "Mensaje de voz de %@",
        "Message from %@. Sent %@.": "Mensaje de %@. Enviado %@.", "Voicemail from %@. Sent %@.": "Mensaje de voz de %@. Enviado %@.",
        "Text from %@": "Mensaje de texto de %@", "Text from %@. Sent %@.": "Mensaje de texto de %@. Enviado %@.", "Translated from %@": "Traducido del %@",
        "It came with a picture, which Porch can't show yet.": "Venía con una foto que Porch todavía no puede mostrar.",
        "It came with %d pictures, which Porch can't show yet.": "Venía con %d fotos que Porch todavía no puede mostrar.",
        "It came with something Porch can't show yet.": "Venía con algo que Porch todavía no puede mostrar.",
        "Sent %@": "Enviado %@", "Stop": "Detener", "No new messages.": "No hay mensajes nuevos.", "Unknown caller": "Número desconocido", "You have 1 new message.": "Tienes 1 mensaje nuevo.", "You have %d new messages.": "Tienes %d mensajes nuevos.", "Not now": "Ahora no",
        "Morning": "Mañana", "Afternoon": "Tarde", "Evening": "Atardecer", "Night": "Noche",
        "Spring": "Primavera", "Summer": "Verano", "Fall": "Otoño", "Winter": "Invierno",
        "Call someone": "Llamar a alguien", "Caregiver mode": "Ajustes del cuidador",
        "Tap or hold to manage contacts and settings.": "Toque o mantenga pulsado para gestionar contactos y ajustes.",
        "Who would you like to call?": "¿A quién quiere llamar?",
        "Tap a name or press their number on the keypad.": "Toque un nombre o pulse su número en el teclado.",
        "Back to clock": "Volver al reloj", "Press %@": "Pulse %@",
        "Call %@, key %@": "Llamar a %@, tecla %@",
        "Your caregiver can add people using the settings icon on the clock screen.": "Su cuidador puede añadir contactos con el icono de ajustes en la pantalla del reloj.",
        "Use this key to answer or end a call.": "Use esta tecla para contestar o colgar una llamada.",
        "Use this key to turn your camera off or on during a video call.": "Use esta tecla para apagar o encender la cámara durante una videollamada.",
        "No one is assigned to %@.\nPlease choose another number.": "No hay ningún contacto asignado al %@.\nElija otro número.",
        "Finish Porch setup": "Complete la configuración de Porch",
        "Open caregiver mode and invite this person to Porch or add their phone number.": "Pida a su cuidador que invite a esta persona a Porch o añada su número de teléfono.",
        "Open caregiver mode and choose people on Porch for this key.": "Pida a su cuidador que elija a las personas de Porch para esta tecla.",
        "Porch isn't ready": "Porch aún no está listo",
        "Check People and Drop-in in caregiver mode, then try again.": "Pida a su cuidador que revise los ajustes de familia y conexión automática e inténtelo de nuevo.",
        "Couldn't call %@": "No se pudo llamar a %@", "Please ask your caregiver for help, then try again.": "Pida ayuda a su cuidador e inténtelo de nuevo.",
        "OK": "Aceptar", "Connecting…": "Conectando…", "Your camera preview": "Vista de su cámara",
        "Voice call\nCamera is off": "Llamada de voz\nCámara apagada", "Waiting for video": "Esperando el vídeo",
        "Mute": "Silenciar", "Unmute": "Activar micrófono", "Camera off": "Apagar cámara", "Camera on": "Encender cámara", "End call": "Colgar",
        "Couldn't start the call.": "No se pudo iniciar la llamada.", "Key %@: hang up": "Tecla %@: colgar",
        "Key %@: video off / on": "Tecla %@: apagar / encender cámara", "Phone call connected": "Llamada telefónica conectada",
        "Translation on": "Traducción activada",
        "Reconnecting phone call…": "Reconectando la llamada telefónica…", "Calling %@'s phone…": "Llamando al teléfono de %@…",
        "Voice call connected": "Llamada de voz conectada", "Video call connected": "Videollamada conectada", "Connecting audio…": "Conectando el audio…",
        "Video call · %@": "Videollamada · %@", "Voice call · %@": "Llamada de voz · %@", "Phone call · %@": "Llamada telefónica · %@",
        "Waiting for %@…": "Esperando a %@…", "Connecting with %@…": "Conectando con %@…", "Calling %@ on Porch…": "Llamando a %@ por Porch…",
        "Calling %@…": "Llamando a %@…", "Calling %@.": "Llamando a %@.", "%@ joined the call": "%@ se unió a la llamada", "%@ left the call": "%@ salió de la llamada",
        "Trying %@ on Porch…\nTheir phone will ring if Porch isn't answered.": "Llamando a %@ por Porch…\nSi no contesta, sonará su teléfono.",
        "Couldn't connect the call. Please try again.": "No se pudo conectar la llamada. Inténtelo de nuevo.",
        "Couldn't change camera. Try again.": "No se pudo cambiar la cámara. Inténtelo de nuevo.", "Couldn't change microphone. Try again.": "No se pudo cambiar el micrófono. Inténtelo de nuevo.",
        "Ending call…": "Finalizando la llamada…", "Reconnecting…": "Reconectando…",
        "Retry ending phone call": "Intentar colgar de nuevo",
        "Porch disconnected. Couldn't confirm the phone call ended. Check the internet connection and try again.": "Porch se ha desconectado. No se pudo confirmar que la llamada haya terminado. Compruebe la conexión a internet e inténtelo de nuevo.",
        "Call ended. Returning to the clock…": "Llamada finalizada. Volviendo al reloj…", "Call ended. Returning to Porch…": "Llamada finalizada. Volviendo a Porch…",
        "No one joined. Returning to the clock…": "Nadie ha contestado. Volviendo al reloj…",
        "The call disconnected. Returning to the clock…": "Se ha desconectado la llamada. Volviendo al reloj…",
        "The phone call ended before it was answered.": "La llamada telefónica terminó antes de que contestaran.",
        "Microphone access is required.": "Se necesita acceso al micrófono.",
        "Allow Porch's microphone in Settings to make a phone call.": "Pida a su cuidador que permita a Porch usar el micrófono en los ajustes del iPad.",
        "Couldn't switch to their phone.": "No se pudo llamar a su teléfono.", "Couldn't finish connecting the Porch call.": "No se pudo completar la conexión de Porch.",
        "They answered Porch, but this device couldn't connect. Please try again.": "Han contestado en Porch, pero este dispositivo no pudo conectarse. Inténtelo de nuevo.",
        "Porch wasn't answered. Trying %@'s phone…": "No han contestado en Porch. Llamando al teléfono de %@…",
        "Phone call\nCamera is off": "Llamada telefónica\nCámara apagada", "Couldn't connect their phone.": "No se pudo conectar con su teléfono.",
        "Their phone didn't answer. Returning to the clock…": "No han contestado al teléfono. Volviendo al reloj…",
        "Answer": "Contestar", "Answer video call": "Contestar videollamada", "Answer audio call": "Contestar llamada de voz", "Don't connect": "No conectar", "Decline": "Rechazar",
        "Press %@ to stop this drop-in.": "Pulse %@ para cancelar esta conexión automática.",
        "Tap %@ to answer. Hold %@ to decline.": "Pulse %@ para contestar. Mantenga pulsado %@ para rechazar.",
        "Video drop-in\nConnecting in %d…": "Videollamada automática\nConexión en %d…",
        "Audio drop-in\nConnecting in %d…": "Llamada de voz automática\nConexión en %d…",
        "Incoming video call": "Videollamada entrante", "Incoming audio call": "Llamada de voz entrante",
        "Announcing video drop-in…": "Anunciando videollamada automática…", "Announcing audio drop-in…": "Anunciando llamada de voz automática…",
        "%@ is dropping in with video. Connecting in five seconds.": "%@ quiere hablar con usted por vídeo. La llamada se conectará en cinco segundos.",
        "%@ is dropping in with audio. Connecting in five seconds.": "%@ quiere hablar con usted por voz. La llamada se conectará en cinco segundos.",
        "The sound couldn't play. Tap Answer to connect.": "No se pudo reproducir el aviso. Toque Contestar para conectar.",
        "Allow microphone access in iPad Settings → Privacy & Security → Microphone to make calls.": "Pida a su cuidador que permita el acceso al micrófono en Ajustes del iPad → Privacidad y seguridad → Micrófono.",
        "Allow camera access in iPad Settings → Privacy & Security → Camera, or choose Voice in this person's setup.": "Pida a su cuidador que permita el acceso a la cámara en los ajustes del iPad o que elija una llamada de voz.",
        "A family member": "Un familiar",
        // Away: the clock while calls ring a family member instead.
        "Calls go to %@": "Las llamadas van a %@", "Until %@": "Hasta %@"
    ]

    private static let tagalogStrings: [String: String] = [
        "%@ didn't answer.": "Hindi po sumagot si %@.", "%@ isn't available right now.": "Hindi po makasagot si %@ ngayon.",
        "Leave a message for %@": "Mag-iwan ng mensahe para kay %@", "Speak after the beep.": "Magsalita po pagkatapos ng beep.", "Recording your message…": "Nire-record ang inyong mensahe…",
        "Send message": "Ipadala ang mensahe", "Don't send": "Huwag ipadala", "Press %@ when you're finished.": "Pindutin po ang %@ kapag tapos na kayo.",
        "Your message is on its way to %@.": "Ipinapadala na po ang inyong mensahe kay %@.", "No message was recorded.": "Walang na-record na mensahe.", "Message not sent.": "Hindi naipadala ang mensahe.",
        "%@ didn't answer. Please leave a message after the beep.": "Hindi po sumagot si %@. Mag-iwan po kayo ng mensahe pagkatapos ng beep.",
        "%@ isn't available right now. Please leave a message after the beep.": "Hindi po makasagot si %@ ngayon. Mag-iwan po kayo ng mensahe pagkatapos ng beep.",
        "Couldn't record a message.": "Hindi ma-record ang mensahe.",
        "Play 1 message": "I-play ang 1 mensahe", "Play %d messages": "I-play ang %d mensahe",
        "Message from %@": "Mensahe mula kay %@", "Voicemail from %@": "Voicemail mula kay %@",
        "Message from %@. Sent %@.": "Mensahe mula kay %@. Ipinadala %@.", "Voicemail from %@. Sent %@.": "Voicemail mula kay %@. Ipinadala %@.",
        "Text from %@": "Text mula kay %@", "Text from %@. Sent %@.": "Text mula kay %@. Ipinadala %@.", "Translated from %@": "Isinalin mula sa %@",
        "It came with a picture, which Porch can't show yet.": "May kasama itong litrato na hindi pa maipakita ng Porch.",
        "It came with %d pictures, which Porch can't show yet.": "May kasama itong %d litrato na hindi pa maipakita ng Porch.",
        "It came with something Porch can't show yet.": "May kasama itong hindi pa maipakita ng Porch.",
        "Sent %@": "Ipinadala %@", "Stop": "Itigil", "No new messages.": "Walang bagong mensahe.", "Unknown caller": "Hindi kilalang tumatawag", "You have 1 new message.": "May 1 po kayong bagong mensahe.", "You have %d new messages.": "May %d po kayong bagong mensahe.", "Not now": "Mamaya na",
        "Morning": "Umaga", "Afternoon": "Hapon", "Evening": "Dapithapon", "Night": "Gabi",
        "Spring": "Tagsibol", "Summer": "Tag-init", "Fall": "Taglagas", "Winter": "Taglamig",
        "Call someone": "Tumawag", "Caregiver mode": "Mga setting ng tagapag-alaga",
        "Tap or hold to manage contacts and settings.": "I-tap o pindutin nang matagal para ayusin ang mga contact at setting.",
        "Who would you like to call?": "Sino po ang gusto ninyong tawagan?",
        "Tap a name or press their number on the keypad.": "I-tap po ang pangalan, o pindutin ang numero nila sa keypad.",
        "Back to clock": "Bumalik sa orasan", "Press %@": "Pindutin ang %@",
        "Call %@, key %@": "Tawagan si %@, pindutin ang %@",
        "Your caregiver can add people using the settings icon on the clock screen.": "Makakapagdagdag ng mga tao ang inyong tagapag-alaga gamit ang icon ng setting sa screen ng orasan.",
        "Use this key to answer or end a call.": "Gamitin ang pindutang ito para sumagot o magbaba ng tawag.",
        "Use this key to turn your camera off or on during a video call.": "Gamitin ang pindutang ito para patayin o buksan ang kamera habang naka-video call.",
        "No one is assigned to %@.\nPlease choose another number.": "Wala pang nakatalaga sa %@.\nPumili po ng ibang numero.",
        "Finish Porch setup": "Tapusin ang setup ng Porch",
        "Open caregiver mode and invite this person to Porch or add their phone number.": "Ipakisuyo sa tagapag-alaga na imbitahan ang taong ito sa Porch o idagdag ang kanyang numero ng telepono.",
        "Open caregiver mode and choose people on Porch for this key.": "Ipakisuyo sa tagapag-alaga na pumili ng mga tao sa Porch para sa key na ito.",
        "Porch isn't ready": "Hindi pa handa ang Porch",
        "Check People and Drop-in in caregiver mode, then try again.": "Ipakisuyo sa tagapag-alaga na tingnan ang mga setting ng pamilya at awtomatikong pagsagot, saka subukang muli.",
        "Couldn't call %@": "Hindi matawagan si %@", "Please ask your caregiver for help, then try again.": "Humingi po ng tulong sa inyong tagapag-alaga, saka subukang muli.",
        "OK": "Sige", "Connecting…": "Kumokonekta…", "Your camera preview": "Ang nakikita ng inyong kamera",
        "Voice call\nCamera is off": "Voice call\nNakapatay ang kamera", "Waiting for video": "Hinihintay ang video",
        "Mute": "Patayin ang mikropono", "Unmute": "Buksan ang mikropono", "Camera off": "Patayin ang kamera", "Camera on": "Buksan ang kamera", "End call": "Ibaba ang tawag",
        "Couldn't start the call.": "Hindi masimulan ang tawag.", "Key %@: hang up": "Pindutan %@: ibaba ang tawag",
        "Key %@: video off / on": "Pindutan %@: patayin / buksan ang kamera", "Phone call connected": "Nakakonekta na ang tawag sa telepono",
        "Translation on": "Naka-on ang pagsasalin",
        "Reconnecting phone call…": "Ikinokonekta muli ang tawag sa telepono…", "Calling %@'s phone…": "Tinatawagan ang telepono ni %@…",
        "Voice call connected": "Nakakonekta na ang voice call", "Video call connected": "Nakakonekta na ang video call", "Connecting audio…": "Ikinokonekta ang tunog…",
        "Video call · %@": "Nasa video call · %@", "Voice call · %@": "Nasa voice call · %@", "Phone call · %@": "Nasa tawag sa telepono · %@",
        "Waiting for %@…": "Hinihintay si %@…", "Connecting with %@…": "Kumokonekta kay %@…", "Calling %@ on Porch…": "Tinatawagan si %@ sa Porch…",
        "Calling %@…": "Tinatawagan si %@…", "Calling %@.": "Tinatawagan si %@.", "%@ joined the call": "Sumali si %@ sa tawag", "%@ left the call": "Umalis si %@ sa tawag",
        "Trying %@ on Porch…\nTheir phone will ring if Porch isn't answered.": "Tinatawagan si %@ sa Porch…\nTatawagan ang kanyang telepono kung walang sumagot sa Porch.",
        "Couldn't connect the call. Please try again.": "Hindi maikonekta ang tawag. Pakisubukang muli.",
        "Couldn't change camera. Try again.": "Hindi mabago ang kamera. Subukang muli.", "Couldn't change microphone. Try again.": "Hindi mabago ang mikropono. Subukang muli.",
        "Ending call…": "Tinatapos ang tawag…", "Reconnecting…": "Kumokonekta muli…",
        "Retry ending phone call": "Subukang ibaba muli ang tawag",
        "Porch disconnected. Couldn't confirm the phone call ended. Check the internet connection and try again.": "Nawalan ng koneksyon ang Porch. Hindi matiyak kung natapos na ang tawag sa telepono. Tingnan ang koneksyon sa internet at subukang muli.",
        "Call ended. Returning to the clock…": "Tapos na ang tawag. Bumabalik sa orasan…", "Call ended. Returning to Porch…": "Tapos na ang tawag. Bumabalik sa Porch…",
        "No one joined. Returning to the clock…": "Walang sumagot. Bumabalik sa orasan…",
        "The call disconnected. Returning to the clock…": "Naputol ang tawag. Bumabalik sa orasan…",
        "The phone call ended before it was answered.": "Natapos ang tawag bago ito nasagot.",
        "Microphone access is required.": "Kailangan ng pahintulot sa mikropono.",
        "Allow Porch's microphone in Settings to make a phone call.": "Ipakisuyo sa tagapag-alaga na payagan ang Porch na gumamit ng mikropono sa Settings ng iPad.",
        "Couldn't switch to their phone.": "Hindi matawagan ang kanyang telepono.", "Couldn't finish connecting the Porch call.": "Hindi natapos ang pagkonekta ng tawag sa Porch.",
        "They answered Porch, but this device couldn't connect. Please try again.": "Sumagot sila sa Porch, pero hindi makakonekta ang device na ito. Pakisubukang muli.",
        "Porch wasn't answered. Trying %@'s phone…": "Walang sumagot sa Porch. Tinatawagan ang telepono ni %@…",
        "Phone call\nCamera is off": "Tawag sa telepono\nNakapatay ang kamera", "Couldn't connect their phone.": "Hindi maikonekta ang kanyang telepono.",
        "Their phone didn't answer. Returning to the clock…": "Walang sumagot sa telepono. Bumabalik sa orasan…",
        "Answer": "Sagutin", "Answer video call": "Sagutin ang video call", "Answer audio call": "Sagutin ang voice call", "Don't connect": "Huwag ikonekta", "Decline": "Tanggihan",
        "Press %@ to stop this drop-in.": "Pindutin po ang %@ para kanselahin ang awtomatikong pagsagot.",
        "Tap %@ to answer. Hold %@ to decline.": "I-tap ang %@ para sumagot. Pindutin nang matagal ang %@ para tumanggi.",
        "Video drop-in\nConnecting in %d…": "Awtomatikong video call\nKokonekta sa loob ng %d…",
        "Audio drop-in\nConnecting in %d…": "Awtomatikong voice call\nKokonekta sa loob ng %d…",
        "Incoming video call": "Papasok na video call", "Incoming audio call": "Papasok na voice call",
        "Announcing video drop-in…": "Ipinapaalam ang awtomatikong video call…", "Announcing audio drop-in…": "Ipinapaalam ang awtomatikong voice call…",
        "%@ is dropping in with video. Connecting in five seconds.": "Tumatawag po si %@ sa video call. Kokonekta ito sa loob ng limang segundo.",
        "%@ is dropping in with audio. Connecting in five seconds.": "Tumatawag po si %@ sa voice call. Kokonekta ito sa loob ng limang segundo.",
        "The sound couldn't play. Tap Answer to connect.": "Hindi ma-play ang tunog. I-tap ang Sagutin para kumonekta.",
        "Allow microphone access in iPad Settings → Privacy & Security → Microphone to make calls.": "Ipakisuyo sa tagapag-alaga na payagan ang mikropono sa Settings ng iPad → Privacy & Security → Microphone.",
        "Allow camera access in iPad Settings → Privacy & Security → Camera, or choose Voice in this person's setup.": "Ipakisuyo sa tagapag-alaga na payagan ang kamera sa Settings ng iPad, o piliin ang voice call para sa taong ito.",
        "A family member": "Kapamilya",
        // Away: the clock while calls ring a family member instead.
        "Calls go to %@": "Napupunta kay %@ ang mga tawag", "Until %@": "Hanggang %@"
    ]

    private static let koreanStrings: [String: String] = [
        "%@ didn't answer.": "%@에게서 응답이 없어요.", "%@ isn't available right now.": "지금은 %@에게 연결할 수 없어요.",
        "Leave a message for %@": "%@에게 메시지 남기기", "Speak after the beep.": "삐 소리가 나면 말씀하세요.", "Recording your message…": "메시지 녹음 중…",
        "Send message": "메시지 보내기", "Don't send": "보내지 않기", "Press %@ when you're finished.": "다 말씀하시면 %@ 키를 누르세요.",
        "Your message is on its way to %@.": "%@에게 메시지를 보내고 있어요.", "No message was recorded.": "녹음된 메시지가 없어요.", "Message not sent.": "메시지를 보내지 않았어요.",
        "%@ didn't answer. Please leave a message after the beep.": "%@에게서 응답이 없어요. 삐 소리가 나면 메시지를 남겨 주세요.",
        "%@ isn't available right now. Please leave a message after the beep.": "지금은 %@에게 연결할 수 없어요. 삐 소리가 나면 메시지를 남겨 주세요.",
        "Couldn't record a message.": "메시지를 녹음할 수 없어요.",
        "Play 1 message": "메시지 1개 재생", "Play %d messages": "메시지 %d개 재생",
        "Message from %@": "%@의 메시지", "Voicemail from %@": "%@의 음성 메시지",
        "Message from %@. Sent %@.": "%@의 메시지예요. %@에 보냈어요.", "Voicemail from %@. Sent %@.": "%@의 음성 메시지예요. %@에 보냈어요.",
        "Text from %@": "%@의 문자", "Text from %@. Sent %@.": "%@의 문자예요. %@에 보냈어요.", "Translated from %@": "%@에서 번역됨",
        "It came with a picture, which Porch can't show yet.": "사진 한 장이 함께 왔지만 Porch에서는 아직 보여 드릴 수 없어요.",
        "It came with %d pictures, which Porch can't show yet.": "사진 %d장이 함께 왔지만 Porch에서는 아직 보여 드릴 수 없어요.",
        "It came with something Porch can't show yet.": "Porch에서 아직 보여 드릴 수 없는 내용이 함께 왔어요.",
        "Sent %@": "%@에 보냄", "Stop": "중지", "No new messages.": "새 메시지가 없어요.", "Unknown caller": "알 수 없는 발신자", "You have 1 new message.": "새 메시지가 1개 있어요.", "You have %d new messages.": "새 메시지가 %d개 있어요.", "Not now": "나중에",
        "Morning": "아침", "Afternoon": "오후", "Evening": "저녁", "Night": "밤",
        "Spring": "봄", "Summer": "여름", "Fall": "가을", "Winter": "겨울",
        "Call someone": "전화 걸기", "Caregiver mode": "보호자 설정",
        "Tap or hold to manage contacts and settings.": "탭하거나 길게 눌러 연락처와 설정을 관리하세요.",
        "Who would you like to call?": "누구에게 전화하시겠어요?",
        "Tap a name or press their number on the keypad.": "이름을 누르거나 키패드에서 번호를 누르세요.",
        "Back to clock": "시계로 돌아가기", "Press %@": "%@ 누르기",
        "Call %@, key %@": "%@에게 전화, %@ 키",
        "Your caregiver can add people using the settings icon on the clock screen.": "보호자가 시계 화면의 설정 아이콘에서 연락처를 추가할 수 있어요.",
        "Use this key to answer or end a call.": "이 키로 전화를 받거나 끊을 수 있어요.",
        "Use this key to turn your camera off or on during a video call.": "영상통화 중에 이 키로 카메라를 끄거나 켤 수 있어요.",
        "No one is assigned to %@.\nPlease choose another number.": "%@번에는 연락처가 없어요.\n다른 번호를 골라 주세요.",
        "Finish Porch setup": "Porch 설정을 마쳐 주세요",
        "Open caregiver mode and invite this person to Porch or add their phone number.": "보호자에게 이분을 Porch에 초대하거나 전화번호를 추가해 달라고 하세요.",
        "Open caregiver mode and choose people on Porch for this key.": "보호자에게 이 버튼으로 연결할 Porch 가족을 골라 달라고 하세요.",
        "Porch isn't ready": "Porch가 아직 준비되지 않았어요",
        "Check People and Drop-in in caregiver mode, then try again.": "보호자에게 가족과 자동 연결 설정을 확인해 달라고 한 뒤 다시 시도하세요.",
        "Couldn't call %@": "%@에게 전화할 수 없어요", "Please ask your caregiver for help, then try again.": "보호자에게 도움을 요청한 뒤 다시 시도하세요.",
        "OK": "확인", "Connecting…": "연결 중…", "Your camera preview": "내 카메라 화면",
        "Voice call\nCamera is off": "음성 통화\n카메라 꺼짐", "Waiting for video": "영상 기다리는 중",
        "Mute": "마이크 끄기", "Unmute": "마이크 켜기", "Camera off": "카메라 끄기", "Camera on": "카메라 켜기", "End call": "통화 종료",
        "Couldn't start the call.": "통화를 시작할 수 없어요.", "Key %@: hang up": "%@ 키: 전화 끊기",
        "Key %@: video off / on": "%@ 키: 카메라 끄기 / 켜기", "Phone call connected": "전화가 연결됐어요",
        "Translation on": "번역 켜짐",
        "Reconnecting phone call…": "전화 다시 연결 중…", "Calling %@'s phone…": "%@의 휴대전화로 거는 중…",
        "Voice call connected": "음성 통화가 연결됐어요", "Video call connected": "영상통화가 연결됐어요", "Connecting audio…": "소리 연결 중…",
        "Video call · %@": "영상통화 · %@", "Voice call · %@": "음성 통화 · %@", "Phone call · %@": "전화 · %@",
        "Waiting for %@…": "%@ 기다리는 중…", "Connecting with %@…": "%@에게 연결 중…", "Calling %@ on Porch…": "Porch로 %@에게 거는 중…",
        "Calling %@…": "%@에게 거는 중…", "Calling %@.": "%@에게 전화를 걸고 있어요.", "%@ joined the call": "%@님이 통화에 참여했어요", "%@ left the call": "%@님이 통화에서 나갔어요",
        "Trying %@ on Porch…\nTheir phone will ring if Porch isn't answered.": "Porch로 %@에게 거는 중…\nPorch로 받지 않으면 휴대전화로 걸어요.",
        "Couldn't connect the call. Please try again.": "통화를 연결할 수 없어요. 다시 시도해 주세요.",
        "Couldn't change camera. Try again.": "카메라 설정을 바꿀 수 없어요. 다시 시도해 주세요.", "Couldn't change microphone. Try again.": "마이크 설정을 바꿀 수 없어요. 다시 시도해 주세요.",
        "Ending call…": "통화 종료 중…", "Reconnecting…": "다시 연결 중…",
        "Retry ending phone call": "전화 끊기 다시 시도",
        "Porch disconnected. Couldn't confirm the phone call ended. Check the internet connection and try again.": "Porch 연결이 끊겼어요. 전화가 끊겼는지 확인할 수 없어요. 인터넷 연결을 확인하고 다시 시도해 주세요.",
        "Call ended. Returning to the clock…": "통화가 끝났어요. 시계로 돌아가는 중…", "Call ended. Returning to Porch…": "통화가 끝났어요. Porch로 돌아가는 중…",
        "No one joined. Returning to the clock…": "아무도 받지 않았어요. 시계로 돌아가는 중…",
        "The call disconnected. Returning to the clock…": "통화가 끊겼어요. 시계로 돌아가는 중…",
        "The phone call ended before it was answered.": "전화를 받기 전에 끊겼어요.",
        "Microphone access is required.": "마이크 권한이 필요해요.",
        "Allow Porch's microphone in Settings to make a phone call.": "보호자에게 iPad 설정에서 Porch의 마이크 사용을 허용해 달라고 하세요.",
        "Couldn't switch to their phone.": "휴대전화로 전환할 수 없어요.", "Couldn't finish connecting the Porch call.": "Porch 통화 연결을 마치지 못했어요.",
        "They answered Porch, but this device couldn't connect. Please try again.": "상대방이 Porch로 받았지만 이 기기가 연결되지 않았어요. 다시 시도해 주세요.",
        "Porch wasn't answered. Trying %@'s phone…": "Porch로 받지 않아 %@의 휴대전화로 거는 중…",
        "Phone call\nCamera is off": "전화 통화\n카메라 꺼짐", "Couldn't connect their phone.": "휴대전화로 연결할 수 없어요.",
        "Their phone didn't answer. Returning to the clock…": "휴대전화로도 받지 않았어요. 시계로 돌아가는 중…",
        "Answer": "받기", "Answer video call": "영상통화 받기", "Answer audio call": "음성 통화 받기", "Don't connect": "연결하지 않기", "Decline": "거절",
        "Press %@ to stop this drop-in.": "자동 연결을 멈추려면 %@ 키를 누르세요.",
        "Tap %@ to answer. Hold %@ to decline.": "받으려면 %@ 키를 누르고, 거절하려면 %@ 키를 길게 누르세요.",
        "Video drop-in\nConnecting in %d…": "영상 자동 연결\n%d초 후 연결…",
        "Audio drop-in\nConnecting in %d…": "음성 자동 연결\n%d초 후 연결…",
        "Incoming video call": "영상통화가 왔어요", "Incoming audio call": "음성 통화가 왔어요",
        "Announcing video drop-in…": "영상 자동 연결 안내 중…", "Announcing audio drop-in…": "음성 자동 연결 안내 중…",
        "%@ is dropping in with video. Connecting in five seconds.": "%@에게서 영상통화가 왔어요. 5초 후에 연결돼요.",
        "%@ is dropping in with audio. Connecting in five seconds.": "%@에게서 음성 통화가 왔어요. 5초 후에 연결돼요.",
        "The sound couldn't play. Tap Answer to connect.": "안내 소리를 재생할 수 없어요. 받기를 눌러 연결하세요.",
        "Allow microphone access in iPad Settings → Privacy & Security → Microphone to make calls.": "보호자에게 iPad 설정 → 개인정보 보호 및 보안 → 마이크에서 Porch를 허용해 달라고 하세요.",
        "Allow camera access in iPad Settings → Privacy & Security → Camera, or choose Voice in this person's setup.": "보호자에게 iPad 설정에서 카메라 사용을 허용하거나 음성 통화로 바꿔 달라고 하세요.",
        "A family member": "가족",
        // Away: the clock while calls ring a family member instead.
        "Calls go to %@": "전화는 %@에게 연결돼요", "Until %@": "%@까지"
    ]

    private static let hebrewStrings: [String: String] = [
        "%@ didn't answer.": "השיחה אל %@ לא נענתה.", "%@ isn't available right now.": "אי אפשר להשיג את %@ כרגע.",
        "Leave a message for %@": "הודעה עבור %@", "Speak after the beep.": "דברו אחרי הצפצוף.", "Recording your message…": "ההודעה מוקלטת…",
        "Send message": "לשלוח את ההודעה", "Don't send": "לא לשלוח", "Press %@ when you're finished.": "בסיום, לחצו על %@.",
        "Your message is on its way to %@.": "ההודעה בדרך אל %@.", "No message was recorded.": "לא הוקלטה הודעה.", "Message not sent.": "ההודעה לא נשלחה.",
        "%@ didn't answer. Please leave a message after the beep.": "השיחה אל %@ לא נענתה. השאירו הודעה אחרי הצפצוף.",
        "%@ isn't available right now. Please leave a message after the beep.": "אי אפשר להשיג את %@ כרגע. השאירו הודעה אחרי הצפצוף.",
        "Couldn't record a message.": "לא הצלחנו להקליט הודעה.",
        "Play 1 message": "להשמיע הודעה אחת", "Play %d messages": "להשמיע %d הודעות",
        "Message from %@": "הודעה מאת %@", "Voicemail from %@": "הודעה קולית מאת %@",
        "Message from %@. Sent %@.": "הודעה מאת %@. נשלחה %@.", "Voicemail from %@. Sent %@.": "הודעה קולית מאת %@. נשלחה %@.",
        "Text from %@": "הודעת טקסט מאת %@", "Text from %@. Sent %@.": "הודעת טקסט מאת %@. נשלחה %@.", "Translated from %@": "תורגם מ%@",
        "It came with a picture, which Porch can't show yet.": "צורפה אליה תמונה. עדיין אי אפשר להציג תמונות ב-Porch.",
        "It came with %d pictures, which Porch can't show yet.": "צורפו אליה %d תמונות. עדיין אי אפשר להציג תמונות ב-Porch.",
        "It came with something Porch can't show yet.": "צורף אליה משהו שעדיין אי אפשר להציג ב-Porch.",
        "Sent %@": "נשלחה %@", "Stop": "לעצור", "No new messages.": "אין הודעות חדשות.", "Unknown caller": "מספר לא מזוהה", "You have 1 new message.": "יש הודעה חדשה אחת.", "You have %d new messages.": "יש %d הודעות חדשות.", "Not now": "לא עכשיו",
        "Morning": "בוקר", "Afternoon": "אחר הצהריים", "Evening": "ערב", "Night": "לילה",
        "Spring": "אביב", "Summer": "קיץ", "Fall": "סתיו", "Winter": "חורף",
        "Call someone": "להתקשר", "Caregiver mode": "הגדרות למטפלים",
        "Tap or hold to manage contacts and settings.": "הקשה או לחיצה ארוכה פותחות את אנשי הקשר וההגדרות.",
        "Who would you like to call?": "למי להתקשר?",
        "Tap a name or press their number on the keypad.": "געו בשם, או לחצו על המספר שלידו במקלדת.",
        "Back to clock": "חזרה לשעון", "Press %@": "מקש %@",
        "Call %@, key %@": "להתקשר אל %@, מקש %@",
        "Your caregiver can add people using the settings icon on the clock screen.": "אפשר להוסיף אנשים בהגדרות למטפלים, דרך סמל ההגדרות במסך השעון.",
        "Use this key to answer or end a call.": "במקש הזה עונים לשיחה ומסיימים אותה.",
        "Use this key to turn your camera off or on during a video call.": "במקש הזה מכבים ומדליקים את המצלמה בשיחת וידאו.",
        "No one is assigned to %@.\nPlease choose another number.": "אין איש קשר במקש %@.\nבחרו מספר אחר.",
        "Finish Porch setup": "הגדרת Porch לא הושלמה",
        "Open caregiver mode and invite this person to Porch or add their phone number.": "בהגדרות למטפלים, הזמינו את איש הקשר להצטרף אל Porch או הוסיפו את מספר הטלפון שלו.",
        "Open caregiver mode and choose people on Porch for this key.": "בהגדרות למטפלים, בחרו בני משפחה ב-Porch עבור המקש הזה.",
        "Porch isn't ready": "מערכת Porch עדיין לא מוכנה",
        "Check People and Drop-in in caregiver mode, then try again.": "בדקו בהגדרות למטפלים את האנשים ואת החיבור האוטומטי, ואז נסו שוב.",
        "Couldn't call %@": "לא הצלחנו להתקשר אל %@", "Please ask your caregiver for help, then try again.": "בקשו עזרה, ואז נסו שוב.",
        "OK": "אישור", "Connecting…": "מתחבר…", "Your camera preview": "התמונה מהמצלמה שלך",
        "Voice call\nCamera is off": "שיחה קולית\nהמצלמה כבויה", "Waiting for video": "ממתין לווידאו",
        "Mute": "השתקה", "Unmute": "ביטול השתקה", "Camera off": "כיבוי מצלמה", "Camera on": "הפעלת מצלמה", "End call": "סיום שיחה",
        "Couldn't start the call.": "לא הצלחנו להתחיל את השיחה.", "Key %@: hang up": "מקש %@: ניתוק",
        "Key %@: video off / on": "מקש %@: כיבוי / הפעלת מצלמה", "Phone call connected": "שיחת הטלפון מחוברת",
        "Translation on": "התרגום פועל",
        "Reconnecting phone call…": "שיחת הטלפון מתחברת מחדש…", "Calling %@'s phone…": "מתקשר לטלפון של %@…",
        "Voice call connected": "השיחה הקולית מחוברת", "Video call connected": "שיחת הווידאו מחוברת", "Connecting audio…": "מחבר את הקול…",
        "Video call · %@": "שיחת וידאו · %@", "Voice call · %@": "שיחה קולית · %@", "Phone call · %@": "שיחת טלפון · %@",
        "Waiting for %@…": "ממתין לתשובה של %@…", "Connecting with %@…": "מתחבר עם %@…", "Calling %@ on Porch…": "מתקשר אל %@ דרך Porch…",
        "Calling %@…": "מתקשר אל %@…", "Calling %@.": "מתקשר אל %@.", "%@ joined the call": "הצטרפות לשיחה: %@", "%@ left the call": "יציאה מהשיחה: %@",
        "Trying %@ on Porch…\nTheir phone will ring if Porch isn't answered.": "מתקשר אל %@ דרך Porch…\nאם אין מענה, השיחה תעבור לטלפון.",
        "Couldn't connect the call. Please try again.": "לא הצלחנו לחבר את השיחה. נסו שוב.",
        "Couldn't change camera. Try again.": "לא הצלחנו לשנות את המצלמה. נסו שוב.", "Couldn't change microphone. Try again.": "לא הצלחנו לשנות את המיקרופון. נסו שוב.",
        "Ending call…": "מסיים את השיחה…", "Reconnecting…": "מתחבר מחדש…",
        "Retry ending phone call": "לנסות שוב לנתק את שיחת הטלפון",
        "Porch disconnected. Couldn't confirm the phone call ended. Check the internet connection and try again.": "החיבור של Porch נותק, ולא הצלחנו לוודא ששיחת הטלפון הסתיימה. בדקו את החיבור לאינטרנט ונסו שוב.",
        "Call ended. Returning to the clock…": "השיחה הסתיימה. חוזרים לשעון…", "Call ended. Returning to Porch…": "השיחה הסתיימה. חוזרים אל Porch…",
        "No one joined. Returning to the clock…": "אין מענה. חוזרים לשעון…",
        "The call disconnected. Returning to the clock…": "השיחה נותקה. חוזרים לשעון…",
        "The phone call ended before it was answered.": "שיחת הטלפון הסתיימה לפני שנענתה.",
        "Microphone access is required.": "נדרשת גישה למיקרופון.",
        "Allow Porch's microphone in Settings to make a phone call.": "כדי להתקשר, אשרו ל-Porch גישה למיקרופון בהגדרות ה-iPad.",
        "Couldn't switch to their phone.": "לא הצלחנו לעבור לטלפון.", "Couldn't finish connecting the Porch call.": "לא הצלחנו לסיים לחבר את שיחת ה-Porch.",
        "They answered Porch, but this device couldn't connect. Please try again.": "השיחה נענתה ב-Porch, אבל המכשיר הזה לא הצליח להתחבר. נסו שוב.",
        "Porch wasn't answered. Trying %@'s phone…": "אין מענה ב-Porch. מתקשר לטלפון של %@…",
        "Phone call\nCamera is off": "שיחת טלפון\nהמצלמה כבויה", "Couldn't connect their phone.": "לא הצלחנו להתחבר לטלפון.",
        "Their phone didn't answer. Returning to the clock…": "אין מענה גם בטלפון. חוזרים לשעון…",
        "Answer": "לענות", "Answer video call": "לענות לשיחת וידאו", "Answer audio call": "לענות לשיחה קולית", "Don't connect": "לא לחבר", "Decline": "לדחות",
        "Press %@ to stop this drop-in.": "כדי לעצור את החיבור, לחצו על %@.",
        "Tap %@ to answer. Hold %@ to decline.": "כדי לענות, לחצו על %@. כדי לדחות, לחצו לחיצה ארוכה על %@.",
        "Video drop-in\nConnecting in %d…": "חיבור וידאו אוטומטי\nמתחבר בעוד %d…",
        "Audio drop-in\nConnecting in %d…": "חיבור קולי אוטומטי\nמתחבר בעוד %d…",
        "Incoming video call": "שיחת וידאו נכנסת", "Incoming audio call": "שיחה קולית נכנסת",
        "Announcing video drop-in…": "מודיע על חיבור וידאו…", "Announcing audio drop-in…": "מודיע על חיבור קולי…",
        "%@ is dropping in with video. Connecting in five seconds.": "שיחת וידאו מאת %@. מתחברים בעוד חמש שניות.",
        "%@ is dropping in with audio. Connecting in five seconds.": "שיחה קולית מאת %@. מתחברים בעוד חמש שניות.",
        "The sound couldn't play. Tap Answer to connect.": "לא הצלחנו להשמיע את ההודעה. כדי להתחבר, לחצו על \"לענות\".",
        "Allow microphone access in iPad Settings → Privacy & Security → Microphone to make calls.": "כדי להתקשר, אשרו גישה למיקרופון בהגדרות ה-iPad ← פרטיות ואבטחה ← מיקרופון.",
        "Allow camera access in iPad Settings → Privacy & Security → Camera, or choose Voice in this person's setup.": "אשרו גישה למצלמה בהגדרות ה-iPad ← פרטיות ואבטחה ← מצלמה, או בחרו שיחה קולית בהגדרות של איש הקשר.",
        "A family member": "מישהו מהמשפחה",
        // Away: the clock while calls ring a family member instead.
        "Calls go to %@": "השיחות מועברות אל %@", "Until %@": "עד %@"
    ]

    private static let traditionalStrings: [String: String] = [
        "%@ didn't answer.": "%@沒有接聽。", "%@ isn't available right now.": "%@現在無法接聽。",
        "Leave a message for %@": "留言給%@", "Speak after the beep.": "請在嗶聲後說話。", "Recording your message…": "正在錄製留言…",
        "Send message": "傳送留言", "Don't send": "不要傳送", "Press %@ when you're finished.": "說完後請按 %@。",
        "Your message is on its way to %@.": "您的留言正在傳送給%@。", "No message was recorded.": "沒有錄到留言。", "Message not sent.": "留言未傳送。",
        "%@ didn't answer. Please leave a message after the beep.": "%@沒有接聽。請在嗶聲後留言。",
        "%@ isn't available right now. Please leave a message after the beep.": "%@現在無法接聽。請在嗶聲後留言。",
        "Couldn't record a message.": "無法錄製留言。",
        "Play 1 message": "播放 1 則留言", "Play %d messages": "播放 %d 則留言",
        "Message from %@": "%@的留言", "Voicemail from %@": "%@的語音留言",
        "Message from %@. Sent %@.": "%@的留言，傳送於%@。", "Voicemail from %@. Sent %@.": "%@的語音留言，傳送於%@。",
        "Text from %@": "%@傳來的簡訊", "Text from %@. Sent %@.": "%@傳來的簡訊，傳送於%@。", "Translated from %@": "譯自%@",
        "It came with a picture, which Porch can't show yet.": "這則簡訊附有一張圖片，Porch 目前還無法顯示。",
        "It came with %d pictures, which Porch can't show yet.": "這則簡訊附有 %d 張圖片，Porch 目前還無法顯示。",
        "It came with something Porch can't show yet.": "這則簡訊附有 Porch 目前還無法顯示的內容。",
        "Sent %@": "傳送於%@", "Stop": "停止", "No new messages.": "沒有新留言。", "Unknown caller": "未知來電", "You have 1 new message.": "你有 1 則新留言。", "You have %d new messages.": "你有 %d 則新留言。", "Not now": "稍後",
        "A family member": "家人",
        "Morning": "早上", "Afternoon": "下午", "Evening": "傍晚", "Night": "夜晚",
        "Spring": "春天", "Summer": "夏天", "Fall": "秋天", "Winter": "冬天",
        "Call someone": "打電話", "Caregiver mode": "照顧者設定",
        "Tap or hold to manage contacts and settings.": "輕點或長按，即可管理聯絡人與設定。",
        "Who would you like to call?": "您想打給誰？",
        "Tap a name or press their number on the keypad.": "請輕點姓名，或按下按鍵板上對應的數字。",
        "Back to clock": "返回時鐘", "Press %@": "按 %@",
        "Call %@, key %@": "打給%@，按 %@",
        "Your caregiver can add people using the settings icon on the clock screen.": "請照顧者使用時鐘畫面的設定圖示新增聯絡人。",
        "Use this key to answer or end a call.": "通話時，按此鍵即可接聽或掛斷。",
        "Use this key to turn your camera off or on during a video call.": "視訊通話時，按此鍵即可開啟或關閉鏡頭。",
        "No one is assigned to %@.\nPlease choose another number.": "%@ 號尚未設定聯絡人。\n請選擇其他號碼。",
        "Finish Porch setup": "請完成 Porch 設定",
        "Open caregiver mode and invite this person to Porch or add their phone number.": "請照顧者邀請這位聯絡人加入 Porch，或新增電話號碼。",
        "Open caregiver mode and choose people on Porch for this key.": "請照顧者為這個按鍵選擇 Porch 上的家人。",
        "Porch isn't ready": "Porch 尚未準備好",
        "Check People and Drop-in in caregiver mode, then try again.": "請照顧者檢查家人與自動接聽設定，再試一次。",
        "Couldn't call %@": "無法打給%@", "Please ask your caregiver for help, then try again.": "請照顧者協助檢查後，再試一次。",
        "OK": "好", "Connecting…": "正在連線…", "Your camera preview": "您的鏡頭畫面",
        "Voice call\nCamera is off": "語音通話\n鏡頭已關閉", "Waiting for video": "正在等待視訊畫面",
        "Mute": "關閉麥克風", "Unmute": "開啟麥克風", "Camera off": "關閉鏡頭", "Camera on": "開啟鏡頭", "End call": "掛斷",
        "Couldn't start the call.": "無法開始通話。", "Key %@: hang up": "按 %@：掛斷",
        "Key %@: video off / on": "按 %@：關閉／開啟鏡頭", "Phone call connected": "電話已接通",
        "Translation on": "翻譯已開啟",
        "Reconnecting phone call…": "正在重新連接電話…", "Calling %@'s phone…": "正在撥打%@的電話…",
        "Voice call connected": "語音已接通", "Video call connected": "視訊已接通", "Connecting audio…": "正在連接聲音…",
        "Video call · %@": "視訊通話 · %@", "Voice call · %@": "語音通話 · %@", "Phone call · %@": "電話 · %@",
        "Waiting for %@…": "正在等待%@…", "Connecting with %@…": "正在與%@連線…", "Calling %@ on Porch…": "正在透過 Porch 打給%@…",
        "Calling %@…": "正在撥打給%@…", "Calling %@.": "正在打給%@。", "%@ joined the call": "%@已加入通話", "%@ left the call": "%@已離開通話",
        "Trying %@ on Porch…\nTheir phone will ring if Porch isn't answered.": "正在透過 Porch 打給%@…\n若無人接聽，將改撥電話。",
        "Couldn't connect the call. Please try again.": "無法接通，請再試一次。",
        "Couldn't change camera. Try again.": "無法切換鏡頭，請再試一次。", "Couldn't change microphone. Try again.": "無法切換麥克風，請再試一次。",
        "Ending call…": "正在結束通話…", "Reconnecting…": "正在重新連線…",
        "Retry ending phone call": "重試掛斷電話",
        "Porch disconnected. Couldn't confirm the phone call ended. Check the internet connection and try again.": "Porch 已中斷，無法確認電話是否已掛斷。請檢查網路後再試一次。",
        "Call ended. Returning to the clock…": "通話已結束，正在返回時鐘…", "Call ended. Returning to Porch…": "通話已結束，正在返回 Porch…",
        "No one joined. Returning to the clock…": "無人接聽，正在返回時鐘…",
        "The call disconnected. Returning to the clock…": "通話已中斷，正在返回時鐘…",
        "The phone call ended before it was answered.": "電話尚未接聽就已結束。",
        "Microphone access is required.": "需要開啟麥克風權限。",
        "Allow Porch's microphone in Settings to make a phone call.": "請照顧者在 iPad 設定中允許 Porch 使用麥克風。",
        "Couldn't switch to their phone.": "無法改撥電話。", "Couldn't finish connecting the Porch call.": "無法完成 Porch 連線。",
        "They answered Porch, but this device couldn't connect. Please try again.": "對方已接聽，但此裝置無法連線。請再試一次。",
        "Porch wasn't answered. Trying %@'s phone…": "Porch 無人接聽，正在改撥%@的電話…",
        "Phone call\nCamera is off": "電話通話\n鏡頭已關閉", "Couldn't connect their phone.": "無法接通電話。",
        "Their phone didn't answer. Returning to the clock…": "電話無人接聽，正在返回時鐘…",
        "Answer": "接聽", "Answer video call": "接聽視訊", "Answer audio call": "接聽語音", "Don't connect": "不要接通", "Decline": "拒接",
        "Press %@ to stop this drop-in.": "按 %@ 即可取消自動接聽。",
        "Tap %@ to answer. Hold %@ to decline.": "輕按 %@ 接聽，長按 %@ 拒接。",
        "Video drop-in\nConnecting in %d…": "視訊自動接聽\n%d 秒後接通…",
        "Audio drop-in\nConnecting in %d…": "語音自動接聽\n%d 秒後接通…",
        "Incoming video call": "有視訊來電", "Incoming audio call": "有語音來電",
        "Announcing video drop-in…": "正在提示視訊自動接聽…", "Announcing audio drop-in…": "正在提示語音自動接聽…",
        "%@ is dropping in with video. Connecting in five seconds.": "%@要和您視訊通話，五秒後接通。",
        "%@ is dropping in with audio. Connecting in five seconds.": "%@要和您語音通話，五秒後接通。",
        "The sound couldn't play. Tap Answer to connect.": "無法播放提示音，請按接聽以接通。",
        "Allow microphone access in iPad Settings → Privacy & Security → Microphone to make calls.": "請照顧者在 iPad「設定」→「隱私權與安全性」→「麥克風」中允許 Porch 使用麥克風。",
        "Allow camera access in iPad Settings → Privacy & Security → Camera, or choose Voice in this person's setup.": "請照顧者在 iPad 設定中允許 Porch 使用相機，或改用語音通話。",
        // Away: the clock while calls ring a family member instead.
        "Calls go to %@": "來電轉給%@", "Until %@": "到%@為止"
    ]
}
