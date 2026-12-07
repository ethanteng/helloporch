import Link from "next/link";
import { Contact, Defaults, Guide, guideMetadata, Path, Says, Screenshot, Setting, Tip, UI, type GuidePart } from "../_guide/parts";

export const metadata = guideMetadata(
  "Porch features and settings | HelloPorch",
  "Learn how Porch calls, messages and caregiver settings work on your loved one’s tablet and family phones.",
);

// Defaults come from household setup in lib/family/service.ts and from the apps' own settings.

const parts: GuidePart[] = [
  {
    id: "settings",
    title: "Open caregiver mode",
    body: (
      <>
        <p>
          <strong>Caregiver mode</strong> is where you change Porch’s settings. Open it using the six-digit
          PIN you chose during setup.
        </p>
        <ul>
          <li>
            <strong>On your loved one’s tablet:</strong> Tap the gear at the top right of the clock, enter
            your PIN and tap <UI>Open caregiver mode</UI>. Tap <UI>Back to clock</UI> when you’re done.
          </li>
          <li>
            <strong>On your phone:</strong> Tap <UI>You</UI>, then the family, then <UI>Caregiver mode</UI>.
            Enter your PIN. Tap <UI>Done</UI> to close it. It also locks automatically after 10 minutes
            of inactivity.
          </li>
        </ul>
        <Screenshot
          src="/pilot/screens/ipad-keypad.png"
          width={1600}
          height={1112}
          device="tablet"
          alt="Caregiver mode on the iPad. The menu on the left lists People, Calls, Drop-in, Messages, Display & voice, Privacy, Caregivers & PIN, This iPad and About, with People open on the right."
          caption="Caregiver mode on iPad. Choose a setting from the menu on the left."
        />
        <p>
          Some settings can only be changed on your loved one’s tablet. They’re marked <em>tablet only</em>{" "}
          in this guide. On your phone, these settings appear locked under <UI>On the bedside iPad</UI> or{" "}
          <UI>On the bedside tablet</UI>.
        </p>
        <p>
          In the instructions below, an Android tablet may show “tablet” where an iPad shows “iPad.”
        </p>
        <p>In buttons such as <UI>Send to [Name]</UI>, Porch shows your loved one’s name instead of [Name].</p>
        <Tip label="Return to the clock after changing settings">
          <p>
            Drop-in calls won’t connect while caregiver mode is open on the tablet. Tap{" "}
            <UI>Back to clock</UI> when you’re done.
          </p>
        </Tip>
      </>
    ),
  },
  {
    id: "defaults",
    title: "How Porch starts out",
    body: (
      <>
        <p>
          These are Porch’s starting settings. You can change them later. By default, people you
          invite are allowed to <a href="#drop-in">drop in</a> without your loved one answering.
          You can turn that off for each person.
        </p>
        <Defaults
          rows={[
            ["Who can drop in", "People you approve", <Path key="p" steps={["Drop-in"]} />],
            ["Approved for drop-in", "Everyone you invite, with audio and video", <>Each person’s page, or the invitation</>],
            ["Caregiver access for people you invite", "Off", <>Each person’s page</>],
            ["Calls from unknown numbers", "Blocked", <Path key="p" steps={["Calls", "Block unknown callers"]} />],
            ["How long calls ring", "45 seconds", <><Path steps={["Calls", "Ring before voicemail"]} />, tablet only</>],
            ["Try their regular phone after a missed app call", "After 20 seconds, if the key has a phone number", <><Path steps={["Calls", "Try their phone after"]} />, tablet only</>],
            ["Leave a message after an unanswered call", "Offered unless the call went to a regular phone", <><Path steps={["Calls", "Leave a message if no one answers"]} />, tablet only</>],
            ["End calls after silence", "On, after 2 minutes", <><Path steps={["Calls", "End calls after silence"]} />, tablet only</>],
            ["Family messages", "On", <Path key="p" steps={["Messages", "Allow family messages"]} />],
            ["Voicemail and texts from unknown numbers", "Held for a caregiver to review", <Path key="p" steps={["Messages", "Waiting messages"]} />],
            ["Play messages when someone is nearby", "On, from 8 AM until 9 PM", <><Path steps={["Messages", "Play when someone is in front of the iPad"]} />, tablet only</>],
            ["Show family when someone was at the tablet", "On, from touches and key presses", <Path key="p" steps={["Privacy", "Show family when someone is at the iPad"]} />],
            ["Check for someone using the camera", "On", <><Path steps={["Privacy", "Check with the camera"]} />, tablet only</>],
            ["Language", "English", <><Path steps={["Display & voice", "Bedside language"]} />, tablet only</>],
            ["Announcement voice", "Porch’s voice", <><Path steps={["Display & voice", "Announcement voice"]} /> on the tablet, or <UI>Voice</UI> on a caregiver’s phone</>],
            ["Clock", "Day & night", <><Path steps={["Display & voice", "Clock"]} />, tablet only</>],
            ["Keypad", "0 answers and hangs up, 9 turns video off and on, and the other keys are empty", <><Path steps={["People"]} />, tablet only</>],
            ["New keypad calls", "Start as video", <>Their page’s <UI>Porch app</UI>, then <UI>Calls start with</UI>, tablet only</>],
            ["Putting the receiver back hangs up", "On", <><Path steps={["This iPad", "Hang up when the receiver is put back"]} />, tablet only</>],
            ["Your camera at the start of video calls", "On", <>On your phone, <UI>You</UI>, then <UI>Start video calls with my camera on</UI></>],
          ]}
        />
      </>
    ),
  },
  {
    id: "keypad",
    title: "Set up the phone’s number keys",
    body: (
      <>
        <p>
          Once you’ve assigned people to the keypad, your loved one can lift the receiver and press
          their button to call. They can also tap <UI>Call someone</UI> on the tablet and choose a name.
        </p>
        <h3>Put someone on a key</h3>
        <ol>
          <li>
            On the tablet, open <Path steps={["People"]} /> and tap an empty key.
          </li>
          <li>
            Tap someone who has already joined under <UI>On Porch</UI>. Otherwise, enter their name or tap{" "}
            <UI>Choose from Contacts</UI>, then tap <UI>Next</UI>.
          </li>
          <li>
            Choose how your loved one reaches them: <UI>Phone</UI>, <UI>Porch app</UI> or both. With both, Porch
            rings the app first and <a href="#phone-fallback">their phone</a> if they miss it.
          </li>
          <li>
            Check the key. You can add a photo, pick a color, or tap <UI>Porch app</UI> to choose whether calls
            start with video and whether they can drop in. Tap <UI>Add to key 1</UI>.
          </li>
          <li>
            If you chose <UI>Porch app</UI>, send them the invite shown next. Porch switches the key to their app
            when they join.
          </li>
        </ol>
        <Screenshot
          src="/pilot/screens/ipad-check-key.png"
          width={1600}
          height={1103}
          device="tablet"
          alt="Check key 8 in caregiver mode on the iPad: Tom Reyes’s button as Rose’s screen will show it, with Press 8 and six colors, rows for Porch app, Phone and Key, and an Add to key 8 button."
          caption="Checking key 8 before adding Tom."
        />
        <p>
          <Path steps={["People", "Add someone"]} /> works the same way and starts on the first empty key.
        </p>
        <p>
          To move someone to a different button, open <UI>People</UI>, tap their key, then <UI>Key</UI>.
          Choose another key and tap <UI>Done</UI>, or tap <UI>Take off the keypad</UI>.
        </p>
        <p>
          Use the <Link href="/labels">phone button label maker</Link> to print photos and names for
          the physical buttons.
        </p>
        <h3>What else a key can do</h3>
        <p>
          Tap <UI>Use key 1 for something else</UI> on the first screen, or tap a key that already does
          one of these:
        </p>
        <ul>
          <li>
            <UI>Answer / hang up</UI> lets the button answer a call, stop a drop-in before
            it connects or hang up. To decline a ringing call, tap <UI>Decline</UI> on the screen.
          </li>
          <li>
            <UI>Video on / off</UI> controls the tablet’s camera during a video call.
          </li>
          <li>
            <UI>Play messages</UI> plays waiting messages. You can assign it to * or #.
          </li>
          <li>
            <UI>Nothing</UI> leaves the key unused.
          </li>
        </ul>
        <h3>Ring two people with one key</h3>
        <ol>
          <li>
            On the tablet, open <Path steps={["People"]} />, tap an empty key, then{" "}
            <UI>Use key 1 for something else</UI>.
          </li>
          <li>
            Tap <UI>Group call</UI>, choose two people on Porch and tap <UI>Next</UI>.
          </li>
          <li>
            Check the key: its name, photo, color and whether calls start with <UI>Video</UI> or <UI>Voice</UI>.
            Tap <UI>Add to key 1</UI>.
          </li>
        </ol>
        <p>
          Both phones ring. Whoever answers first talks with your loved one, and the other can still join. If
          no one answers, your loved one can leave one message for both. A group key doesn’t call regular phones.
        </p>
        <Setting
          rows={[
            ["Default", "Key 0 answers calls, stops drop-ins and hangs up. Key 9 turns the camera off and on. The other keys are empty."],
            ["Change it", <><Path key="p" steps={["People"]} />, then tap a key. Tablet only.</>],
            ["New keys", <>Calls start as video when you set up the key under <UI>People</UI>. If you assign a key from someone’s page using <UI>Key</UI>, their calls start as audio.</>],
          ]}
        />
      </>
    ),
  },
  {
    id: "phone-fallback",
    title: "Try a regular phone after a missed call",
    body: (
      <>
        <p>
          If someone doesn’t answer in the Porch app, Porch can call their regular phone after a short
          wait. That second call is voice-only and shows your loved one’s Porch number.
        </p>
        <h3>Add a phone number</h3>
        <ol>
          <li>
            On the tablet, open <Path steps={["People"]} /> and tap the person.
          </li>
          <li>
            Tap <UI>Phone</UI>. Type their number in <UI>Add a number</UI> and tap <UI>Add</UI>, or tap{" "}
            <UI>Choose from Contacts</UI>.
          </li>
          <li>
            Porch calls the number marked <UI>Porch calls</UI>. Tap another number to change it. You can
            save up to five numbers per person, and all of them can call your loved one.
          </li>
          <li>
            Tap <UI>Done</UI>.
          </li>
        </ol>
        <p>
          If someone has only a regular phone number on their key, Porch calls it right away.
          If they don’t answer, their phone’s voicemail may take a message.
        </p>
        <Setting
          rows={[
            ["Default", "Porch tries their phone after 20 seconds, for anyone whose key has a phone number."],
            ["Change the wait", <><Path key="p" steps={["Calls", "Try their phone after"]} />, from 5 seconds to 2 minutes. Tablet only.</>],
            ["Turn it off", <>For someone on the Porch app, remove their numbers under <UI>Phone</UI> on their page.</>],
          ]}
        />
      </>
    ),
  },
  {
    id: "calling",
    title: "Calling your loved one",
    body: (
      <>
        <ul>
          <li>
            In Porch on your phone, tap <UI>Call</UI> or <UI>Video</UI>.
          </li>
          <li>
            If you’re allowed to <a href="#drop-in">drop in</a> and the clock is showing on the tablet,
            your call connects automatically.
          </li>
          <li>
            Otherwise, the tablet rings. Your loved one can tap <UI>Answer video call</UI>, or lift
            the receiver and press 0. To decline, tap <UI>Decline</UI>.
          </li>
          <li>
            If nobody answers, Porch offers to <UI>Leave a message</UI>.
          </li>
          <li>Calls have no time limit.</li>
          <li>
            You can switch apps or lock your phone without ending the call. On a video call, your loved one
            stays in a small floating window. On iPhone, your camera turns off until you return to Porch.
          </li>
          <li>
            To show what’s in front of you, tap the switch-camera button in the corner of your own picture.
          </li>
        </ul>
        <p>
          People without the app can call your loved one’s <a href="#porch-number">Porch number</a> from a regular phone.
        </p>
        <Setting
          rows={[
            ["Default", "A call rings the tablet for 45 seconds. Your camera is on when a video call starts."],
            ["Change the ring time", <><Path key="p" steps={["Calls", "Ring before voicemail"]} />, from 15 seconds to 2 minutes. Tablet only. It also applies to calls from regular phones.</>],
            ["Start with your camera off", <>On your phone, tap <UI>You</UI> and turn off <UI>Start video calls with my camera on</UI>.</>],
          ]}
        />
      </>
    ),
  },
  {
    id: "drop-in",
    title: "Drop-in calls",
    body: (
      <>
        <p>
          A <strong>drop-in</strong> call connects without your loved one having to answer. Porch
          plays a chime, announces who’s calling and waits five seconds before connecting. Your loved one
          can stop it during that time.
        </p>
        <ul>
          <li>
            On your phone, tap <UI>Drop in</UI>. If both audio and video are approved, choose{" "}
            <UI>Drop in with audio</UI> or <UI>Drop in with video</UI>.
            If you have drop-in permission, <UI>Call</UI> and <UI>Video</UI> connect this way too while the
            clock is showing.
          </li>
          <li>
            Your loved one can stop it by tapping <UI>Don’t connect</UI> or pressing 0.
          </li>
          <li>Drop-ins only connect on their own while the clock is showing on the tablet.</li>
        </ul>
        <h3>Choose who may drop in</h3>
        <p>
          Open <UI>Drop-in</UI> and choose <UI>No one</UI>, <UI>People you approve</UI> or <UI>Every call</UI>.
        </p>
        <ul>
          <li>
            <UI>No one</UI> pauses all drop-in calls. Porch keeps each person’s permissions for when you choose{" "}
            <UI>People you approve</UI> again.
          </li>
          <li>
            To change access for one person, tap their name under <UI>Drop-in</UI>, or tap their name under{" "}
            <UI>People</UI> and then <UI>Drop-in</UI>. Turn <UI>Audio</UI> or <UI>Video</UI> on or off.
          </li>
          <li>
            <UI>Every call</UI> lets every call connect without your loved one answering, including calls to the
            Porch number. It asks for the PIN again. Caregivers can turn it off from the Call tab on their phones.
          </li>
          <li>
            For someone new, choose their drop-in permissions when you invite them, using the{" "}
            <UI>Approve drop-in</UI> switches.
          </li>
        </ul>
        <h3>Drop in from a regular phone</h3>
        <p>
          To allow someone to drop in from a regular phone, open{" "}
          <Path steps={["Drop-in", "Add a phone number"]} /> and turn on <UI>Approve audio drop-in</UI>.
          The call connects automatically only if the phone company verifies their caller ID. Otherwise,
          the tablet rings.
        </p>
        <Setting
          rows={[
            ["Default", "People you approve. Everyone you invite can drop in with audio or video, including your own phone from setup."],
            ["Change it", <><Path key="p" steps={["Drop-in"]} />, on the tablet or a caregiver’s phone.</>],
          ]}
        />
      </>
    ),
  },
  {
    id: "away",
    title: "When your loved one is away",
    body: (
      <>
        <p>
          If your loved one is in the hospital or staying somewhere else, <strong>Away</strong> sends their calls
          to one family member’s Porch app instead of ringing the tablet.
        </p>
        <ol>
          <li>
            Open <Path steps={["Calls", "Away"]} />, on the tablet or a caregiver’s phone.
          </li>
          <li>
            Under <UI>Calls ring</UI>, choose who takes the calls.
          </li>
          <li>
            Under <UI>Until</UI>, choose <UI>Tomorrow, 9 AM</UI>, <UI>In a week</UI>, <UI>Choose a day</UI> or{" "}
            <UI>Until you turn it off</UI>. Tap <UI>Start</UI>.
          </li>
        </ol>
        <ul>
          <li>
            Calls to the Porch number and Porch calls from the rest of the family ring that person. Calls from the
            tablet work as usual.
          </li>
          <li>No one can drop in while Away is on.</li>
          <li>
            Family phones show <UI>Calls go to [Name]</UI>. Caregivers and the person taking the calls can tap{" "}
            <UI>End</UI> there to end Away early.
          </li>
        </ul>
        <Setting
          rows={[
            ["Default", "Off."],
            ["Change it", <><Path key="p" steps={["Calls", "Away"]} />, on the tablet or a caregiver’s phone. A chosen day ends at 9 AM, up to 90 days ahead.</>],
          ]}
        />
      </>
    ),
  },
  {
    id: "messages",
    title: "Video and voice messages",
    body: (
      <>
        <h3>Send a message</h3>
        <ol>
          <li>
            In Porch on your phone, tap <UI>Messages</UI>, then your loved one, then{" "}
            <UI>Record a message for [Name]</UI>.
          </li>
          <li>
            Choose <UI>Record a video</UI> or <UI>Record audio</UI>. A message can be up to two minutes long.
          </li>
          <li>
            Tap <UI>Play it back</UI> to check it, then <UI>Send to [Name]</UI>.
          </li>
        </ol>
        <p>
          In the same conversation, you can see whether a message has been played.
          You can also <UI>Unsend</UI> one that hasn’t been played yet.
        </p>
        <h3>Play messages</h3>
        <ul>
          <li>
            On the clock screen, tap <UI>Play 1 message</UI>, or press a phone button assigned to{" "}
            <UI>Play / stop messages</UI>. Tap <UI>Stop</UI> to end playback.
          </li>
          <li>
            Porch says who each message is from and when it was sent.
          </li>
          <li>Messages that aren’t played within a week are removed.</li>
        </ul>
        <Setting
          rows={[
            ["Default", "On."],
            ["Change it", <><Path key="p" steps={["Messages", "Allow family messages"]} />, on the tablet or a caregiver’s phone.</>],
            ["When it’s off", <>Family phones hide <UI>Record a message</UI>, unanswered calls don’t offer one, and people calling the Porch number can’t leave voicemail.</>],
          ]}
        />
      </>
    ),
  },
  {
    id: "autoplay",
    title: "Play messages automatically",
    body: (
      <>
        <ul>
          <li>
            When <Path steps={["Messages", "Play when someone is in front of the iPad"]} /> is on,
            Porch checks whether someone is in front of the tablet. If so, it announces and plays
            waiting messages. It does not record video.
          </li>
          <li>
            Set the hours using <UI>Starting at</UI> and <UI>Until</UI>, so messages won’t play
            during the night.
          </li>
          <li>
            If your loved one taps <UI>Not now</UI> or <UI>Stop</UI>, Porch won’t try again
            for another 30 minutes.
          </li>
        </ul>
        <Setting
          rows={[
            ["Default", "On, from 8 AM until 9 PM."],
            ["Change it", "On the tablet only."],
            ["Android", <>The switch is <UI>Play when someone is in front of the tablet</UI>.</>],
          ]}
        />
      </>
    ),
  },
  {
    id: "no-answer",
    title: "When nobody answers",
    body: (
      <>
        <ul>
          <li>
            <strong>When your loved one calls someone:</strong> If nobody answers in Porch, the tablet
            asks them to speak after the beep. They press 0 when finished, then tap{" "}
            <UI>Send message</UI> or <UI>Don’t send</UI>. The message appears under{" "}
            <UI>Messages</UI> on the family member’s phone. If Porch called
            a regular phone instead, that phone’s voicemail may answer. If the person turned on{" "}
            <a href="#your-app">Do Not Disturb</a>, the tablet asks for a message right away and doesn’t call
            their regular phone.
          </li>
          <li>
            <strong>When you call your loved one:</strong> If they don’t answer, Porch asks{" "}
            <Says>Leave a message?</Says>. Tap <UI>Leave a message</UI> to record one or{" "}
            <UI>Not now</UI> to skip it.
          </li>
        </ul>
        <Setting
          rows={[
            ["Default", "On, both ways."],
            ["Change it", <>For calls from the tablet, <Path key="p" steps={["Calls", "Leave a message if no one answers"]} />, tablet only. For calls to it, <UI>Allow family messages</UI>.</>],
          ]}
        />
      </>
    ),
  },
  {
    id: "porch-number",
    title: "Your loved one’s Porch phone number",
    body: (
      <>
        <ul>
          <li>
            Porch gets its own US phone number during setup. Save it to your contacts so you
            recognize calls from your loved one.
          </li>
          <li>
            On a family phone, tap <UI>You</UI>, the family, then <UI>Porch number</UI>. Tap{" "}
            <UI>Add to Contacts</UI> or <UI>Share this number</UI>, which sends it by text with a contact card.
          </li>
          <li>
            People can call this number from a regular phone. The tablet rings, and if nobody
            answers, the caller may leave a voicemail.
          </li>
          <li>
            Porch <a href="#blocking">blocks unknown numbers</a> by default.
          </li>
        </ul>
        <Setting
          rows={[
            ["See it", <>At the top of caregiver mode, under <UI>Porch number</UI>, or on any family phone.</>],
          ]}
        />
      </>
    ),
  },
  {
    id: "blocking",
    title: "Block unknown callers",
    body: (
      <>
        <ul>
          <li>
            By default, Porch accepts calls from numbers on the keypad, numbers approved for drop-ins
            and numbers you’ve allowed. Calls with hidden numbers are blocked.
          </li>
          <li>
            To let a blocked number through, open <Path steps={["Calls", "Blocked numbers"]} /> and tap <UI>Allow</UI>{" "}
            next to the number.
          </li>
          <li>
            Allowed numbers are listed under <UI>Allowed</UI>, each with <UI>Remove</UI>.
          </li>
          <li>
            <UI>Clear this list</UI> clears the blocked-call list, but it doesn’t allow those
            callers through.
          </li>
        </ul>
        <Setting
          rows={[
            ["Default", "On."],
            ["Change it", <><Path key="p" steps={["Calls", "Block unknown callers"]} />, on the tablet or a caregiver’s phone. When it’s off, calls from unfamiliar numbers can ring.</>],
          ]}
        />
      </>
    ),
  },
  {
    id: "voicemail-texts",
    title: "Voicemail and texts to the Porch number",
    body: (
      <>
        <ul>
          <li>
            <strong>Voicemail:</strong> Messages from numbers on the keypad play on the tablet
            like family messages. Other voicemail waits for a caregiver to approve it.
          </li>
          <li>
            <strong>Texts:</strong> Messages from numbers on the keypad, numbers approved for
            drop-ins or numbers you’ve allowed appear on the tablet. Porch can read them aloud
            and translate them. It only receives texts; it doesn’t send replies.
            Texts from other numbers wait for a caregiver to review.
          </li>
          <li>
            When something needs approval, a caregiver’s phone shows{" "}
            <UI>1 needs your OK</UI> on that person’s card in Messages. Tap it and enter the PIN.
          </li>
          <li>
            For voicemail, tap <UI>Listen</UI>. Then choose <UI>Approve</UI> or <UI>Remove</UI>. On the
            tablet, review them in <Path steps={["Messages", "Waiting messages"]} />.
          </li>
          <li>Unread texts are removed after a week.</li>
        </ul>
        <Setting
          rows={[
            ["Default", "On. Porch holds messages from unknown numbers for review."],
            ["Turn it off", <>Turn off <UI>Allow family messages</UI> to stop family messages, voicemail and texts.</>],
          ]}
        />
      </>
    ),
  },
  {
    id: "three-way",
    title: "Add someone to a call",
    body: (
      <>
        <ol>
          <li>
            During a call with your loved one, tap <UI>Add someone</UI> on your phone.
          </li>
          <li>
            Choose a family member to call. Caregivers can also choose <UI>A phone number…</UI>,
            enter a name and number, and tap <UI>Call and add to this call</UI>.
          </li>
          <li>
            To disconnect someone, tap <UI>Hang up [their name]</UI>. If you end your own call,
            anyone you added by regular phone number is disconnected too.
          </li>
        </ol>
        <Setting
          rows={[
            ["Default", "Anyone in the family can add a family member. Only caregivers can add a phone number."],
            ["Limits", "You can add US and Canadian numbers, including toll-free numbers. Add people from your family phone."],
          ]}
        />
      </>
    ),
  },
  {
    id: "translation",
    title: "Translate a call",
    body: (
      <>
        <ol>
          <li>
            During a call with your loved one, tap <UI>Translate</UI> on your phone.
          </li>
          <li>
            Talk as you usually do, even mixing languages. Porch says your words in your loved one’s language
            and theirs in English. The tablet shows what Porch says.
          </li>
          <li>
            Tap <UI>Translating</UI> to change the language, see the conversation or tap{" "}
            <UI>Stop translating</UI>.
          </li>
        </ol>
        <p>
          If you’ve <a href="#your-voice">recorded your voice</a>, your loved one hears your words in it.
        </p>
        <Setting
          rows={[
            ["Default", "Off at the start of every call. Porch translates into the tablet’s language."],
            ["Privacy", "What’s said is translated as it happens and isn’t kept."],
          ]}
        />
      </>
    ),
  },
  {
    id: "abroad",
    title: "Call family in other countries",
    body: (
      <>
        <ul>
          <li>Porch-to-Porch calls work over the internet, including when family members are abroad.</li>
          <li>
            For a regular phone number outside the US, enter + followed by the country code and
            number. Porch checks it when you tap <UI>Save</UI>.
          </li>
          <li>
            If Porch says calling that country isn’t available yet, <Contact />. I can enable it.
          </li>
          <li>
            Calls from a regular phone abroad ring on the tablet. You can only add US and Canadian phone numbers to a
            call already in progress.
          </li>
        </ul>
        <Setting
          rows={[
            ["Regular phone calls", "US and Canadian numbers are enabled. Ask me to enable another country."],
          ]}
        />
      </>
    ),
  },
  {
    id: "language",
    title: "Language, voice and clock",
    body: (
      <>
        <ol>
          <li>
            On the tablet, open <Path steps={["Display & voice"]} />.
          </li>
          <li>
            Under <UI>Bedside language</UI>, choose English, Mandarin (traditional or simplified
            characters), Cantonese, Spanish, Tagalog, Korean or Hebrew.
          </li>
          <li>
            Under <UI>Announcement voice</UI>, choose one of Porch’s voices (marked Natural), a{" "}
            <a href="#your-voice">family member’s voice</a> or a voice on the tablet. Tap{" "}
            <UI>Preview announcement</UI> to listen.
          </li>
          <li>
            Under <UI>Clock</UI>, choose <UI>Dark</UI> or <UI>Day &amp; night</UI>. With <UI>Day &amp; night</UI>,
            you can set when the clock switches between the two.
          </li>
          <li>
            Tap <UI>Save</UI>.
          </li>
        </ol>
        <p>
          The language you choose also controls the voicemail greeting and the language Porch
          translates incoming texts into. Caregiver mode and the apps on family phones stay in English.
        </p>
        <Setting
          rows={[
            ["Default", "English, Porch’s voice and the Day & night clock."],
            ["Change it", <>Tablet only, except the voice: caregivers can also choose it under <UI>Voice</UI> on their phones.</>],
            ["Use a tablet voice", <>Choose <UI>System default</UI> or select a voice from the list.</>],
            ["Android", <>If Porch says no voice is available for a language, add one in Android’s <UI>Settings</UI>, under <UI>Accessibility</UI>, <UI>Text-to-speech output</UI>.</>],
          ]}
        />
      </>
    ),
  },
  {
    id: "your-voice",
    title: "Use your own voice",
    body: (
      <>
        <p>
          Caregivers can record their own voice. The tablet then makes its announcements in it, and on a{" "}
          <a href="#translation">translated call</a>, your loved one hears your words in your voice.
        </p>
        <ol>
          <li>
            On your phone, open caregiver mode, tap <UI>Voice</UI>, then <UI>Your voice</UI>.
          </li>
          <li>
            Somewhere quiet, tap <UI>Start</UI> and read the text aloud for about a minute. Tap <UI>Stop</UI>.
          </li>
          <li>
            Listen back, check <UI>This is my voice</UI>, and tap <UI>Use my voice</UI>.
          </li>
        </ol>
        <p>
          To change the announcement voice again, choose another one under <UI>Voice</UI>. To delete yours, tap{" "}
          <UI>Remove my voice</UI>.
        </p>
        <Setting
          rows={[
            ["Who can record", "Each caregiver, for their own voice only."],
            ["Privacy", <>The recording is deleted once the voice is made. See the <Link href="/privacy">privacy policy</Link>.</>],
          ]}
        />
      </>
    ),
  },
  {
    id: "presence",
    title: "See when someone is at the tablet",
    body: (
      <>
        <ul>
          <li>
            Family phones can show <UI>Someone is at the iPad</UI> or{" "}
            <UI>Someone was at the iPad 12 minutes ago</UI>. On Android, the message says
            “tablet” instead of “iPad”.
          </li>
          <li>The status updates when someone touches the screen or presses a phone button.</li>
          <li>
            With <UI>Check with the camera</UI> on, Porch also looks for someone in front of
            the tablet about every 30 seconds. It does not record video.
          </li>
        </ul>
        <Setting
          rows={[
            ["Default", "Sharing is on. Touches, key presses and the camera check all count."],
            ["Change it", <><Path key="p" steps={["Privacy", "Show family when someone is at the iPad"]} />, on the tablet or a caregiver’s phone. <UI>Check with the camera</UI> is on the tablet only.</>],
          ]}
        />
      </>
    ),
  },
  {
    id: "history",
    title: "Call history, silence and test sounds",
    body: (
      <>
        <ul>
          <li>
            <Path steps={["Calls", "Call history"]} /> shows the last 90 days of calls: who called,
            how long they talked and which calls were missed or declined. You can see it on the
            tablet or a caregiver’s phone.
          </li>
          <li>
            <Path steps={["Calls", "End calls after silence"]} /> ends a call after a period
            with no one speaking. Set the wait under <UI>After no one talks for</UI>.
          </li>
          <li>
            <Path steps={["Calls", "Test sounds"]} /> plays the ringtone and drop-in announcement
            so you can check the volume. This is on the tablet only.
          </li>
        </ul>
        <Setting
          rows={[
            ["Default", "Ending silent calls is on, after 2 minutes. You can set it to 1–30 minutes, or turn it off."],
            ["Change it", "Tablet only."],
          ]}
        />
      </>
    ),
  },
  {
    id: "desk-phone",
    title: "The big-button phone",
    body: (
      <>
        <p>
          Your loved one uses the big-button phone to start, answer and end calls. They see
          and hear the caller on the tablet and speak into the tablet’s microphone, not the phone receiver.
        </p>
        <ul>
          <li>To answer, lift the receiver and press 0.</li>
          <li>Putting the receiver back hangs up.</li>
          <li>
            <UI>This iPad</UI> says whether the phone is connected. If the phone buttons stop working, test them
            again under <Path steps={["This iPad", "Check the phone"]} />, or <UI>Connect the phone</UI> if it isn’t
            connected. On Android, use <UI>This tablet</UI> instead of <UI>This iPad</UI>.
          </li>
          <li>
            If the phone stays disconnected for 10 minutes, caregivers get a notification and see{" "}
            <UI>Phone not connected</UI> on their Call tab. Tap it to see what to check.
          </li>
        </ul>
        <Setting
          rows={[
            ["Default", <>Putting the receiver back hangs up.</>],
            ["Change it", <><Path key="p" steps={["This iPad", "Hang up when the receiver is put back"]} />, tablet only. Turn it off to keep calls connected when someone puts the receiver back.</>],
            ["Android", <>The same switch is under <UI>This tablet</UI>.</>],
          ]}
        />
      </>
    ),
  },
  {
    id: "people",
    title: "Family, caregivers and invitations",
    body: (
      <>
        <h3>Invite someone</h3>
        <p>
          On the tablet, <Path steps={["People", "Add someone"]} /> invites them as part of{" "}
          <a href="#keypad">putting them on a key</a>. From your phone:
        </p>
        <ol>
          <li>
            Open <Path steps={["Family", "Invite someone"]} />.
          </li>
          <li>
            Enter their name. Choose whether they can drop in with audio or video. Drop-in calls
            connect without your loved one answering, so turn these permissions off if calls should ring first.
            Give them <UI>Caregiver mode</UI> access only if they should be able to change settings.
          </li>
          <li>
            Tap <UI>Create invitation</UI> and send it by text or email. Each link works once
            and expires after 24 hours.
          </li>
        </ol>
        <p>
          To cancel an invitation before it’s used, find it under <UI>Invited</UI> and tap{" "}
          <UI>Cancel</UI>.
        </p>
        <h3>Change what someone can do</h3>
        <p>
          Open <UI>People</UI> on the tablet or <UI>Family</UI> on your phone, then tap their name. Each row
          shows what it’s set to. Tap a row to change it.
        </p>
        <Screenshot
          src="/pilot/screens/ipad-person.png"
          width={1600}
          height={1103}
          device="tablet"
          alt="David Chen’s page in caregiver mode on the iPad: his button as Rose’s screen shows it, a Photo button and six colors, rows for Name, Porch app (Connected), Phone, Key (1) and Drop-in (Audio and video), and a Caregiver mode switch."
          caption="Someone’s page on the iPad. Each row opens its own screen."
        />
        <ul>
          <li>
            Tap <UI>Name</UI> to change the name your loved one sees, and <UI>Photo</UI> to choose their
            photo. To restore the photo they chose, tap <UI>Change photo</UI>, then{" "}
            <UI>Use their own photo</UI>. On the tablet, tap a color to change their button.
          </li>
          <li>
            Tap <UI>Drop-in</UI> to turn <UI>Audio</UI> and <UI>Video</UI> on or off.
          </li>
          <li>
            On the tablet, tap <UI>Porch app</UI> to send a new invite, cancel one, or choose whether calls
            start with voice or video.
          </li>
          <li>
            Turn on <UI>Caregiver mode</UI> if they need to change settings from their phone.
            They’ll also need the caregiver PIN.
          </li>
          <li>
            Tap <UI>Remove [Name]</UI> to remove them from the family. They’ll need
            another invitation to join again.
          </li>
        </ul>
        <p>
          To change the name shown for your loved one’s Porch, tap it at the top of caregiver mode.
        </p>
        <Setting
          rows={[
            ["Default", "Newly invited people can drop in with audio and video. Caregiver access is off for them, but on for the phone you added during setup."],
            ["Change it", "On the tablet or a caregiver’s phone."],
          ]}
        />
      </>
    ),
  },
  {
    id: "pin",
    title: "The caregiver PIN",
    body: (
      <>
        <ul>
          <li>
            To change the PIN, open <Path steps={["Caregivers & PIN", "Change caregiver PIN"]} />{" "}
            on the tablet. Enter your current PIN and the new one twice, then tap <UI>Save new PIN</UI>.
          </li>
          <li>
            You can also give or remove someone’s caregiver access here, or from their profile.
          </li>
          <li>After five incorrect PIN attempts, you’ll need to wait 15 minutes to try again.</li>
          <li>
            Forgot the PIN? <Contact /> and I can help reset it.
          </li>
        </ul>
      </>
    ),
  },
  {
    id: "your-app",
    title: "Settings on your phone",
    body: (
      <>
        <ul>
          <li>
            <strong>Change your name or photo.</strong> Tap <UI>You</UI>, the family, then{" "}
            <UI>Your name and photo</UI>. Each family can have its own.
          </li>
          <li>
            To start video calls with your camera off, tap <UI>You</UI> and turn off{" "}
            <UI>Start video calls with my camera on</UI>.
          </li>
          <li>
            <strong>Do Not Disturb.</strong> Tap <UI>You</UI>, then <UI>Do Not Disturb</UI>. Turn on{" "}
            <UI>Now</UI>, or <UI>Every day</UI> and set <UI>Starting at</UI> and <UI>Until</UI>. Porch calls
            won’t ring your phone, and your loved one can leave a message instead, which arrives quietly.
          </li>
          <li>
            Tap <UI>You</UI>, then <UI>Join another family</UI>, to connect with another loved one. You can join
            up to four family groups on one phone.
          </li>
          <li>
            To leave a family, tap <UI>You</UI>, the family, then <UI>Leave [family]</UI>.
          </li>
          <li>
            Allow notifications so calls can ring when Porch is closed, and microphone access
            so people can hear you. On Android, tap <UI>Ring when Porch is closed</UI> if shown.
          </li>
        </ul>
        <Setting rows={[["Default", "Your camera is on when a video call starts. Do Not Disturb is off."]]} />
      </>
    ),
  },
  {
    id: "tablet",
    title: "Replacing or reusing the tablet",
    body: (
      <ul>
        <li>
          <strong>Move Porch to a new tablet.</strong> <Contact /> for a new setup link.
          Your loved one will keep their Porch number and family members, but you’ll need to
          set up the keypad buttons again.
        </li>
        <li>
          <strong>Use the tablet as a family device instead.</strong> On iPad, open{" "}
          <Path steps={["This iPad", "Use this iPad as a family device"]} />. On Android, open{" "}
          <Path steps={["This tablet", "Use this tablet as a family device"]} />. To switch an iPad
          back to your loved one’s Porch, use <UI>Use this iPad as the bedside Porch</UI> in its settings.
        </li>
      </ul>
    ),
  },
  {
    id: "coming",
    title: "Help during the pilot",
    body: (
      <>
        <p>During the pilot, <Contact /> if you need help with:</p>
        <ul>
          <li>A forgotten caregiver PIN.</li>
          <li>Deleting a Porch and its data, including the phone number.</li>
          <li>Setting up a replacement tablet or its keypad.</li>
        </ul>
        <p>
          <UI>About</UI>, the last page in caregiver mode, shows which version of Porch is installed, with my
          email and phone number under <UI>Contact me</UI>. On a family phone, tap <UI>You</UI>, then{" "}
          <UI>About Porch</UI>.
        </p>
      </>
    ),
  },
];

export default function FeaturesGuide() {
  return (
    <Guide
      eyebrow="Porch pilot guide"
      title={
        <>
          Porch <em>features and settings</em>
        </>
      }
      lede={
        <p>
Find the feature you need, from making calls and sending messages to changing settings on
          your loved one’s tablet or your own phone. You don’t need to follow these sections in order.
        </p>
      }
      aside={
        <>
          New to Porch? Start with the <Link href="/pilot/ios">iPad setup guide</Link> or{" "}
          <Link href="/pilot/android">Android tablet setup guide</Link>. Family members can use the{" "}
          <Link href="/pilot/phone">phone guide</Link>.
        </>
      }
      parts={parts}
    />
  );
}
