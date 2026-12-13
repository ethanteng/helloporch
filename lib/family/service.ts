import { createHash, randomBytes, randomUUID, timingSafeEqual } from "node:crypto";
import { AccessToken, RoomConfiguration, RoomServiceClient, TrackSource } from "livekit-server-sdk";
import { callInput, callJSON, type CallServer } from "../calls/server.ts";
import { familyStore, type FamilyStore } from "./store.ts";
import { activationKey, createActivation, markInvitationSetUp, rememberHousehold, type Activation } from "./activations.ts";
import { checkCaregiverCode, configureCaregiverPIN, initializeCaregiverPIN, caregiverPINKey, CaregiverAuthError } from "./caregiver.ts";

import { activePhoneGuest, activePorchGuest, attendanceShared, awayTarget, bedsideDevice, bedsideLanguage, callIDFor, callKind, callRoom, carriesOn, deliveryUnavailable, finishCall, leaveCall, phoneGuestIdentity, presentMembers, type PorchGuest, config, displayName, displayPhoto, dropInAllowed, everyCallOn, expire, FamilyError, isBedsideLanguage, isCaregiver, mayDropIn, mutate, noCallLimit, noteAttendance, phoneDropIn, publicEveryCall, requireValue, ringLimits, ringSeconds, takesAvailability, type Auth, type Call, type Household, type Invite, type Member, type Permissions } from "./household.ts";
import { callHistory, callLogEntry, phoneCallRecords, recordCallAfter, type PhoneCallRecords } from "./call-log.ts";
import { cleanupInboundCall, reconcileInboundCall, type InboundDependencies } from "./inbound.ts";
import { blobMediaStore, type MediaStore } from "./media.ts";
import { discardMedia, handleMessageAction, heldCount, maintainMessages, messageActions, publicInbox, removeMessagesFrom, removeMessagesTo, unheardCount, waitingCount, type MessageRecord } from "./messages.ts";
import { handleNumberAction, numberActions, porchNumberDue, publicPhoneSetup, retryPorchNumber, type NumberServices, type NumberSettings } from "./numbers.ts";
import { canAddPhoneGuests, endPhoneGuests, handlePhoneGuestAction, inRoom, needsReaping, phoneGuestActions, phoneGuestServices, publicPhoneGuest, reapEndedPhoneGuests, type PhoneGuestServices } from "./phone-guests.ts";
import { guestCall, handlePorchGuestAction, porchGuestActions, publicPorchGuest } from "./porch-guests.ts";
import { groupGuests, groupMembers, groupName, promoteGroupGuest, ringingGroupGuest } from "./group-calls.ts";
import { handleProfileAction, maintainProfiles, profileActions, profileMedia, publicProfile } from "./profiles.ts";
import { forgetRegistration, pushConfigured, sendAlertPush, sendVoIPPush, type MessageAlert, type PushResult, type VoIPRegistration } from "./push.ts";
import { callTitle, noticeAway, noticeEveryCall, noticePhone } from "./notices.ts";
import { applyAwayAction, awayActions, endFinishedAway, forwardedName, publicAway, type AwayChange } from "./away.ts";
import { bedsidePhoneReport, notePhone, publicBedsidePhone, type PhoneNotice } from "./bedside-phone.ts";
import { handleScreeningAction, pruneBlockedCallers, publicCallScreening, screeningActions } from "./screening.ts";
import { handleSpeechAction, publicSpeech, speechActions, speechConfigured, type Synthesize } from "./speech.ts";
import { doNotDisturbCode, inDoNotDisturb, noteDoNotDisturb } from "./do-not-disturb.ts";
import { dropVoice, elevenLabsVoices, handleVoiceAction, maintainVoices, voiceActions, voicesDue, type VoiceService } from "./voices.ts";
import { handleTextAction, heldTextCount, maintainTexts, publicTexts, textActions } from "./texts.ts";
import type { Translate } from "./translate.ts";
import { handleTranslationAction, shouldWakeTranslator, translationActions, translationFeature, translationOffered, translationServices,
  type TranslationServices } from "./translation.ts";

export type FamilyDependencies = InboundDependencies & { media?: MediaStore; sendAlert?: (device: VoIPRegistration, alert: MessageAlert) => Promise<PushResult>;
  synthesize?: Synthesize; translate?: Translate; voices?: VoiceService;
  phoneGuestServices?: (configuration: CallServer) => PhoneGuestServices; numberServices?: (settings: NumberSettings) => NumberServices;
  translationServices?: (configuration: CallServer) => TranslationServices;
  /** How the bedside's calls to phones went, for Call history. */
  phoneCallRecords?: () => PhoneCallRecords | undefined };

const hash = (value: string) => createHash("sha256").update(value).digest("hex");
const uuid = /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/;
const codePattern = /^[a-f0-9]{64}$/;
const phonePattern = /^\+[1-9][0-9]{6,14}$/;
// Family invitations can be claimed for a day after they are created.
const inviteSeconds = 86400;
const equal = (a: string, b: string) => timingSafeEqual(Buffer.from(hash(a), "hex"), Buffer.from(hash(b), "hex"));
function name(value: unknown): string { requireValue(typeof value === "string" && value.trim().length > 0 && value.trim().length <= 80, "Enter a name with 1–80 characters."); return value.trim(); }
function permissions(value: unknown): Permissions {
  requireValue(value !== null && typeof value === "object" && "audio" in value && "video" in value && typeof value.audio === "boolean" && typeof value.video === "boolean", "Choose audio and video permissions.");
  return { audio: value.audio, video: value.video };
}
/** The device's platform, which each app sends when it's set up. Apps from before Android send none: iOS. */
function devicePlatform(value: unknown): { platform?: "android" } {
  requireValue(value === undefined || value === "ios" || value === "android", "Update Porch, then try again.");
  return value === "android" ? { platform: "android" } : {};
}
/** The bedside app's version as its check-ins report it, such as "0.1.0 (78)", the way TestFlight and Google Play show it.
 * Anything else is ignored rather than refused, so a malformed version never stops a check-in. */
function appVersion(value: unknown): string | undefined {
  return typeof value === "string" && /^[0-9A-Za-z][0-9A-Za-z.() _+-]{0,39}$/.test(value) ? value : undefined;
}
function registration(input: Record<string, unknown>) {
  requireValue(typeof input.deviceID === "string" && uuid.test(input.deviceID) && typeof input.deviceSecret === "string" && codePattern.test(input.deviceSecret), "Retry pairing from your Porch app.");
  return { deviceID: input.deviceID, secret: input.deviceSecret };
}
async function reserveDevice(store: FamilyStore, deviceID: string, secret: string, householdID: string, invitation: string) {
  const key = `device:${deviceID}`;
  const reference = JSON.stringify({ householdID, secretHash: hash(secret), invitation });
  if (!await store.create(key, reference)) {
    requireValue(await store.get(key) === reference, "This device identity is already in use. Request a new invitation.", 409);
  }
}
async function authenticate(request: Request, store: FamilyStore): Promise<Auth> {
  const bearer = request.headers.get("authorization")?.replace(/^Bearer /, "") ?? "";
  const [deviceID, secret, extra] = bearer.split(".");
  requireValue(uuid.test(deviceID ?? "") && codePattern.test(secret ?? "") && extra === undefined, "Pair this device with Porch first.", 401);
  const raw = await store.get(`device:${deviceID}`);
  requireValue(raw, "This device is no longer paired.", 401);
  return { householdID: JSON.parse(raw).householdID, deviceID, hash: hash(secret) };
}
function memberFor(house: Household, auth: Auth): Member {
  const member = house.members.find(m => m.id === auth.deviceID && !m.revoked && equal(m.secretHash, auth.hash));
  requireValue(member, "This device's access was removed. Ask for a new invitation.", 401);
  return member;
}
function online(member: Member, now: number) { return !member.revoked && member.available && member.seenAt > now - 30; }
/** Whether a device can be woken for a call: it registered for push, and this server can push to its platform. */
type Pushable = (device?: VoIPRegistration) => device is VoIPRegistration;
const caregiverActions = ["createInvite", "setPermissions", "setDropIn", "setDropInMode", "revoke", "cancelInvites", "cancelInvite", "verifyPIN", "setHouseholdName", "setCaregiver", "setMessages", "caregiverMessageMedia", "removeMessage", "releaseMessage", "releaseText", "removeText", "caregiverTexts", "setPhoneDropIn", "setRingSeconds", "setShareAttendance", "setBedsideLanguage", "setSpeechVoice", "previewSpeech", "voiceUpload", "createVoice", "removeVoice", "setMemberOverride", "overridePhotoUpload", "caregiverProfilePhoto", "callHistory", "setAway", ...screeningActions, ...numberActions];
// Phone guests' numbers stay with whoever added them; the bedside sees only the name they gave.
function publicCall(call: Call, me: Member, house: Household) {
  // `peerName` is for call history, and can be an approved number's name, which only caregivers see.
  // `everyCall` is the server's own note of how a phone call came in; caregivers see it as `bedsideCall`.
  // `toCallID` is only the person called's own ID for the call, which their view of it uses (see snapshot).
  // `forwarded` becomes who the call is for and who it rang, which both ends see.
  const { phone: _phone, guests: _guests, porchGuests: _porchGuests, left, peerName: _peerName, everyCall: _everyCall, toCallID: _toCallID, forwarded, ...result } = call;
  const phoneGuest = publicPhoneGuest(call, me), porchGuest = publicPorchGuest(house, call);
  const bedside = house.members.find(m => m.role === "bedside" && [call.from, call.to].includes(m.id));
  const awayBedside = forwarded !== undefined ? house.members.find(m => m.role === "bedside" && !m.revoked) : undefined;
  const target = forwarded !== undefined ? house.members.find(m => m.id === call.to) : undefined;
  return { ...result, ...(phoneGuest ? { phoneGuest } : {}), ...(porchGuest ? { porchGuest } : {}),
    // A call to the bedside that rang a family member instead while it was away (away.ts).
    ...(forwarded !== undefined ? { forwarded: { for: awayBedside ? displayName(awayBedside) : house.name, to: target ? displayName(target) : forwarded } } : {}),
    ...(bedside && left?.[bedside.id] !== undefined ? { bedsideLeft: true } : {}),
    // The family member on the call gets a Translate button once the bedside's app can show translation.
    ...(translationOffered(house, call, me) ? { translationAvailable: true } : {}) };
}
// `name` and `photoID` are what Porch shows. Caregiver screens and the member themselves also get the
// parts they edit: the invitation's name, the member's own choice and a caregiver's.
function publicPerson(m: Member, now: number, pushable: Pushable, profiles = false) {
  const photo = displayPhoto(m);
  // `platform` lets each app name the other devices, such as "Mom's iPad" or "Mom's tablet".
  return { id: m.id, name: displayName(m), ...(photo ? { photoID: photo.id } : {}), role: m.role, platform: m.platform ?? "ios", permissions: m.permissions, online: online(m, now), canReceiveCalls: online(m, now) || pushable(m.voip),
    ...(m.role === "family" ? { caregiver: !!m.caregiver } : {}),
    // Porch calls don't ring them now, which caregiver screens show in place of whether their app is open.
    ...(inDoNotDisturb(m, now) ? { doNotDisturb: true } : {}),
    ...(profiles && m.role === "family" ? { invitedName: m.name, profile: publicProfile(m.profile), override: publicProfile(m.override) } : {}) };
}
// Unclaimed, unexpired invitations with the name the caregiver gave them, never their secret.
function pendingInvites(house: Household, now: number) {
  return house.invites.filter(i => !i.claimedBy && i.expiresAt > now).map(i => ({ id: i.id, name: i.name, expiresAt: i.expiresAt }));
}
// Family devices only see the bedside in their snapshot, so caregiver screens get every
// family device here. It is returned only after a PIN check.
function adminState(house: Household, now: number, pushable: Pushable) {
  const everyCall = publicEveryCall(house);
  const away = publicAway(house, now);
  return { householdName: house.name, dropInEnabled: house.dropInEnabled, ...(everyCall ? { everyCall } : {}), ...(away ? { away } : {}), messagesEnabled: house.messagesEnabled !== false, messages: publicInbox(house, now), texts: publicTexts(house, now), phoneDropIns: house.phoneDropIns ?? [], callScreening: publicCallScreening(house),
    shareAttendance: attendanceShared(house),
    // Voices for the bedside's language, including caregivers' own, which their phones can record and choose.
    ...(speechConfigured() ? { speech: publicSpeech(house), bedsideLanguage: bedsideLanguage(house) } : {}),
    people: house.members.filter(m => !m.revoked && m.role === "family").map(m => publicPerson(m, now, pushable, true)), invitations: pendingInvites(house, now) };
}
function snapshot(house: Household, me: Member, now: number, pushable: Pushable = pushConfigured) {
  // The bedside is a caregiver device; a family member edits their own profile. The bedside's keys follow invitations,
  // so it learns which one each member accepted, and when: a key can take up an invitation accepted in the last day.
  const publicMember = (m: Member) => ({ ...publicPerson(m, now, pushable, me.role === "bedside" || m.id === me.id),
    ...(me.role === "bedside" && m.invitationID ? { invitationID: m.invitationID, ...(m.joinedAt !== undefined ? { joinedAt: m.joinedAt } : {}) } : {}) });
  const call = house.call;
  const bedside = house.members.find(m => m.role === "bedside");
  const invited = call && ![call.from, call.to].includes(me.id) ? call.porchGuests?.filter(g => g.memberID === me.id).at(-1) : undefined;
  // A telephone drop-in is announced with the caregiver's name for that approved number.
  const callerName = (call: Call) => {
    if (call.phone) return (call.kind === "dropIn" ? phoneDropIn(house, call.phone.callerNumber)?.name : undefined) ?? call.phone.callerNumber ?? "Phone caller";
    const caller = house.members.find(m => m.id === call.from);
    return caller ? displayName(caller) : "Family";
  };
  // Approved numbers are caregiver data: only the bedside and PIN-checked admin state carry them.
  const phoneSetup = me.role === "bedside" || me.caregiver ? publicPhoneSetup(house) : undefined;
  // Every call drops in: everyone's calls do, so every app knows, and caregivers' phones show who turned it on.
  const everyCall = publicEveryCall(house);
  // Where calls to the bedside go while it's away, which everyone sees: the family on its card, the bedside on its clock.
  const away = publicAway(house, now);
  // A phone call that came in meanwhile, which caregivers' phones show live and can end.
  const bedsideCall = me.role === "family" && me.caregiver && call?.everyCall && call.phone && call.state !== "ended"
    ? { id: call.id, title: callTitle(house, call), kind: call.kind, state: call.state, ...(call.acceptedAt !== undefined ? { acceptedAt: call.acceptedAt } : {}) } : undefined;
  // The bedside's desk phone, once it's been out long enough that caregivers were told, until it's back.
  const bedsidePhone = me.role === "family" && me.caregiver ? publicBedsidePhone(house) : undefined;
  // Whether the bedside itself is on the household's call, ringing or answered, which family cards say. Answering takes
  // it off ringing, so it isn't online meanwhile. A call forwarded while it's away, or one it left that goes on, keeps
  // the household busy without it. Always sent to family devices, so they can tell false from an older server.
  const bedsideOnCall = !!call && call.state !== "ended" && !!bedside && presentMembers(call).includes(bedside.id);
  // Drop-ins are off while the bedside is away, so family apps don't offer them. Caregiver screens keep the setting itself,
  // which comes back when Away ends: phones get it in adminState, and the bedside builds its own from this snapshot.
  const paused = !!away && me.role === "family";
  return { householdID: house.id, householdName: house.name, dropInEnabled: house.dropInEnabled && !paused, ...(everyCall && !paused ? { everyCall } : {}), ...(away ? { away } : {}), messagesEnabled: house.messagesEnabled !== false,
    // Family phones ring the bedside this long before offering voicemail.
    ringSeconds: ringSeconds(house),
    // The number regular phones call to reach this Porch, which everyone in the family can save. While it's still being
    // set up, the bedside and caregivers see how that's going.
    ...(house.porchNumber ? { porchNumber: house.porchNumber.number } : {}), ...(phoneSetup ? { phoneSetup } : {}),
    // The bedside language as the server knows it, so the iPad can tell when to report a change.
    ...(me.role === "bedside" ? { messages: publicInbox(house, now), texts: publicTexts(house, now), phoneDropIns: house.phoneDropIns ?? [], bedsideLanguage: bedsideLanguage(house) } : {}),
    // Who can ring by phone, and the keypad numbers as the server knows them, so the iPad can tell when to report a change.
    ...(me.role === "bedside" ? { callScreening: publicCallScreening(house) } : {}),
    // Whether the iPad tells family when someone is there. While it's off, the iPad doesn't report it at all.
    ...(me.role === "bedside" ? { shareAttendance: attendanceShared(house) } : {}),
    // The bedside's natural announcement voices, when this server can make them.
    ...(me.role === "bedside" && speechConfigured() ? { speech: publicSpeech(house) } : {}),
    // Approved caregivers learn that phone voicemail or texts are waiting; reading them needs the PIN.
    ...(me.role === "family" && me.caregiver ? { heldMessages: heldCount(house, now), heldTexts: heldTextCount(house, now) } : {}),
    // Messages the bedside left for this family member when they missed its call.
    ...(me.role === "family" ? { newMessages: unheardCount(house, me.id, now) } : {}), me: publicMember(me),
    // This family member's own messages the bedside hasn't played yet, and when it last played one.
    ...(me.role === "family" ? { waitingMessages: waitingCount(house, me.id, now), ...(me.messagePlayedAt !== undefined ? { messagePlayedAt: me.messagePlayedAt } : {}) } : {}),
    // When someone was last noticed at the bedside iPad, so family can tell whether a call now is likely to be answered.
    ...(me.role === "family" && attendanceShared(house) && bedside?.attendedAt !== undefined ? { bedsideAttendedAt: bedside.attendedAt } : {}),
    ...(bedsideCall ? { bedsideCall } : {}),
    ...(bedsidePhone ? { bedsidePhone } : {}),
    ...(me.role === "family" ? { bedsideOnCall } : {}),
    // Caregivers on a family phone can add a regular phone number to their call with the bedside.
    ...(canAddPhoneGuests(me) ? { canAddPhoneGuests: true } : {}),
    // The rest of the family on Porch, so someone on a call with the bedside can ring them in. Names only. Someone on Do
    // Not Disturb can't be rung in, so they aren't offered.
    ...(me.role === "family" ? { family: house.members.filter(m => !m.revoked && m.role === "family" && m.id !== me.id)
      .map(m => ({ id: m.id, name: displayName(m), canReceiveCalls: !inDoNotDisturb(m, now) && (online(m, now) || pushable(m.voip)) })) } : {}),
    invitations: me.role === "bedside" ? pendingInvites(house, now) : [],
    people: house.members.filter(m => !m.revoked && m.role !== me.role).map(publicMember),
    // A family member rung into the call sees an incoming call of their own. Someone who left a call that went on
    // can't rejoin it; the household stays busy until it ends.
    call: call && invited ? guestCall(house, call, invited)
      : call && [call.from, call.to].includes(me.id) && call.left?.[me.id] === undefined ? { ...publicCall(call, me, house), id: callIDFor(call, me.id), source: call.phone ? "phone" : "porch", callerName: callerName(call),
      ...(call.phone?.callerNumber ? { callerNumber: call.phone.callerNumber } : {}) } : null,
    busy: !!call && call.state !== "ended", serverTime: now };
}
// Tells a family member that the bedside left them a message, with their unplayed count as the badge.
async function alertRecipient(store: FamilyStore, householdID: string, recipientID: string, message: MessageRecord, now: number, dependencies: FamilyDependencies) {
  const raw = await store.get(`house:${householdID}`);
  if (!raw) return;
  const house: Household = JSON.parse(raw);
  const recipient = house.members.find(m => m.id === recipientID && !m.revoked);
  const registration = recipient?.alerts;
  if (!recipient || !registration) return;
  const from = house.members.find(m => m.role === "bedside")?.name ?? house.name;
  const length = `${Math.floor(message.durationSeconds / 60)}:${String(message.durationSeconds % 60).padStart(2, "0")}`;
  // On Do Not Disturb, the notice comes without a sound and, on an iPhone, without lighting the screen.
  const result = await (dependencies.sendAlert ?? sendAlertPush)(registration, { messageID: message.id, recipientID, title: `${from} left you a message`,
    body: `${message.mode === "video" ? "Video" : "Audio"} message · ${length}`, badge: unheardCount(house, recipientID, now),
    ...(inDoNotDisturb(recipient, now) ? { quiet: true } : {}) });
  if (result.invalidToken) await mutate(store, householdID, current => {
    const member = current.members.find(m => m.id === recipientID);
    if (member) forgetRegistration(member, registration);
  });
}
async function endRoom(room: string, dependencies: FamilyDependencies) {
  const configuration = config();
  if (dependencies.endRoom) { await dependencies.endRoom(room, configuration); return; }
  try { await new RoomServiceClient(configuration.serverUrl.replace(/^wss:/, "https:"), configuration.apiKey, configuration.apiSecret, { requestTimeout: 8 }).deleteRoom(room); }
  catch (error) { if (!(error && typeof error === "object" && "code" in error && error.code === "not_found")) throw error; }
}

export async function handleFamily(request: Request, dependencies: FamilyDependencies = {}) {
  try {
    const origin = request.headers.get("origin");
    requireValue(!origin || origin === new URL(request.url).origin, "Use your Porch app to manage family calls.", 403);
    const input = await callInput(request);
    if (input instanceof Response) return input;
    const store = dependencies.store ?? familyStore();
    const now = dependencies.now?.() ?? Math.floor(Date.now() / 1000);
    let mediaStore = dependencies.media;
    const media = () => mediaStore ??= blobMediaStore();
    const voiceService = () => dependencies.voices ?? elevenLabsVoices();
    // Deleting voices from ElevenLabs can be slow, so it runs after the answer where it can, and never fails a request.
    // Devices wait only seconds for an answer, a bedside poll included; the bedside's next poll retries a failure.
    const cleanUpVoicesLater = async (house: Household) => {
      const task = async () => { try { await maintainVoices(store, media, house, now, voiceService); } catch { /* the next poll */ } };
      if (dependencies.afterResponse) dependencies.afterResponse(task); else await task();
    };
    const action = input.action;
    // Tests that fake the sender can push to any registered device.
    const pushable = (device?: VoIPRegistration): device is VoIPRegistration => dependencies.sendPush ? !!device : pushConfigured(device);
    if (action === "createBedsideInvite") {
      requireValue((request.headers.get("X-Porch-Setup-Code") ?? "").length >= 16, "A server operator must authorize a new bedside device.", 403);
      await checkCaregiverCode(request, store, now);
      // Review may start weeks after submission. These still authorize just one fresh
      // household, never access to an existing family or the operator's recovery secret.
      requireValue(input.purpose === undefined || input.purpose === "appReview", "Choose a valid activation purpose.");
      const { code, expiresAt } = await createActivation(store, now, input.purpose === "appReview" ? 90 * 86400 : 86400);
      return callJSON({ code, expiresAt });
    }
    if (action === "setCaregiverPIN") {
      let householdID: string | undefined;
      if (request.headers.has("authorization") || (request.headers.get("X-Porch-Setup-Code") ?? "").length < 16) {
        const auth = await authenticate(request, store);
        const raw = await store.get(`house:${auth.householdID}`);
        requireValue(raw && memberFor(JSON.parse(raw), auth).role === "bedside", "Only a bedside caregiver can change the PIN.", 403);
        householdID = auth.householdID;
      }
      await configureCaregiverPIN(request, input.pin, store, now, householdID);
      return callJSON({ saved: true });
    }
    if (action === "createHousehold" || action === "enrollBedside") {
      config();
      const enrolling = action === "enrollBedside";
      if (enrolling) requireValue(typeof input.pin === "string" && /^\d{6}$/.test(input.pin), "Choose a six-digit caregiver PIN.");
      const { deviceID, secret } = registration(input);
      const platform = devicePlatform(input.platform);
      const id = deviceID;
      const bedsideName = name(input.name ?? "Your loved one");
      // The admin page's invitation this bedside was set up from, which then shows the household.
      let invitationID: string | undefined;
      if (enrolling && input.activation !== undefined) {
        requireValue(typeof input.activation === "string" && codePattern.test(input.activation), "Open a valid bedside activation link.");
        const key = activationKey(input.activation);
        let claimed = false;
        for (let n = 0; n < 12; n++) {
          const raw = await store.get(key);
          requireValue(raw, "This activation link expired. Request a new one.", 410);
          const activation: Activation = JSON.parse(raw);
          requireValue(!activation.cancelled, "This setup link was cancelled. Ask for a new one.", 410);
          requireValue(activation.expiresAt > now, "This activation link expired. Request a new one.", 410);
          invitationID = activation.invitationID;
          if (activation.claimedBy) {
            requireValue(activation.claimedBy === deviceID && activation.claimHash === hash(secret), "This activation link was already used.", 410);
            claimed = true; break;
          }
          if (await store.compareAndSet(key, raw, JSON.stringify({ ...activation, claimedBy: deviceID, claimHash: hash(secret), claimedAt: now }))) { claimed = true; break; }
        }
        requireValue(claimed, "Activation is busy. Try again.", 409);
      } else await checkCaregiverCode(request, store, now);
      // Also on a retry, in case a lost response came after the household was made but before these.
      const listed = async () => { await rememberHousehold(store, id); if (invitationID) await markInvitationSetUp(store, invitationID, id, now); };
      await reserveDevice(store, deviceID, secret, id, "bedside");
      const me: Member = { id: deviceID, name: bedsideName, role: "bedside", ...platform, secretHash: hash(secret), permissions: { audio: false, video: false }, revoked: false, seenAt: now, available: false };
      // A bedside set up from the app starts with drop-in on, so family can look in without anyone answering; each
      // person's drop-in is still approved on their invitation. It gets its number in setup, and turns away unknown
      // callers from the start: its new number may have belonged to someone else, whose callers and robocalls still dial
      // it. Its keypad is known to be empty, so blocking can be on before the iPad first reports it. Households made by
      // older setups keep their own number and choices.
      const house: Household = { id, name: me.name, createdAt: now, dropInEnabled: enrolling, members: [me], invites: [],
        ...(enrolling ? { numberFromSetup: true, blockUnknownCallers: true, keypadNumbers: [] } : {}) };
      if (!await store.create(`house:${id}`, JSON.stringify(house))) {
        const existing: Household = JSON.parse((await store.get(`house:${id}`))!);
        const owner = memberFor(existing, { householdID: id, deviceID, hash: hash(secret) });
        if (enrolling) {
          if (!await initializeCaregiverPIN(input.pin, store, id)) {
            const headers = new Headers(request.headers); headers.set("X-Porch-Setup-Code", String(input.pin));
            await checkCaregiverCode(new Request(request.url, { headers }), store, now, id);
          }
        }
        await store.create(`device:${deviceID}`, JSON.stringify({ householdID: id }));
        await listed();
        return callJSON({ credential: `${deviceID}.${secret}`, role: "bedside", state: snapshot(existing, owner, now, pushable) });
      }
      if (enrolling) await initializeCaregiverPIN(input.pin, store, id);
      await store.create(`device:${deviceID}`, JSON.stringify({ householdID: id }));
      await listed();
      return callJSON({ credential: `${deviceID}.${secret}`, role: "bedside", state: snapshot(house, me, now, pushable) });
    }
    if (action === "claimInvite") {
      requireValue(typeof input.code === "string" && codePattern.test(input.code), "Paste a valid invitation.");
      const inviteHash = hash(input.code);
      const reference = await store.get(`invite:${inviteHash}`);
      requireValue(reference, "This invitation expired or was cancelled. Ask for a new one.", 410);
      const { householdID, inviteID } = JSON.parse(reference);
      const { deviceID, secret } = registration(input);
      const platform = devicePlatform(input.platform);
      await reserveDevice(store, deviceID, secret, householdID, inviteID);
      const { house } = await mutate(store, householdID, house => {
        const invite = house.invites.find(i => i.id === inviteID && i.secretHash === inviteHash && i.expiresAt > now);
        requireValue(invite, "This invitation was already used, expired, or was cancelled.", 410);
        if (invite.claimedBy) {
          requireValue(invite.claimedBy === deviceID && house.members.some(m => m.id === deviceID && !m.revoked && equal(m.secretHash, hash(secret))), "This invitation was already used.", 410);
          return;
        }
        requireValue(!house.members.some(m => m.id === deviceID), "This device identity is already in use.", 409);
        requireValue(house.members.filter(m => !m.revoked).length < 20, "This household has reached its device limit.");
        const me: Member = { invitationID: invite.id, joinedAt: now, id: deviceID, name: invite.name, role: "family", ...platform, secretHash: hash(secret), permissions: invite.permissions, ...(invite.caregiver ? { caregiver: true } : {}), revoked: false, seenAt: now, available: false };
        house.members.push(me); invite.claimedBy = deviceID;
      });
      await store.create(`device:${deviceID}`, JSON.stringify({ householdID }));
      return callJSON({ credential: `${deviceID}.${secret}`, role: "family", state: snapshot(house, house.members.find(m => m.id === deviceID)!, now, pushable) });
    }
    const auth = await authenticate(request, store);
    if (action === "caregiverStatus" || action === "initializeCaregiverPIN") {
      const raw = await store.get(`house:${auth.householdID}`);
      requireValue(raw && memberFor(JSON.parse(raw), auth).role === "bedside", "Only the bedside caregiver can set a PIN.", 403);
      if (action === "caregiverStatus") return callJSON({ pinConfigured: !!await store.get(caregiverPINKey(auth.householdID)) });
      requireValue(await initializeCaregiverPIN(input.pin, store, auth.householdID), "A PIN is already set. Enter your current PIN to change it.", 409);
      return callJSON({ saved: true });
    }
    const caregiverAction = caregiverActions.includes(String(action));
    if (caregiverAction) {
      const raw = await store.get(`house:${auth.householdID}`);
      const member = raw ? memberFor(JSON.parse(raw), auth) : undefined;
      requireValue(member && isCaregiver(member), "Only an approved caregiver can change access.", 403);
      await checkCaregiverCode(request, store, now, auth.householdID, member.role === "bedside" ? undefined : member.id);
    }
    if (action === "callHistory") {
      const raw = await store.get(`house:${auth.householdID}`);
      requireValue(raw, "This household was not found.", 404);
      // A call that has run out shows as it ended, though no device has checked in since to save that.
      const house: Household = JSON.parse(raw);
      expire(house, now);
      return callJSON({ calls: await callHistory(store, house, now, (dependencies.phoneCallRecords ?? phoneCallRecords)()) });
    }
    if (messageActions.has(String(action))) {
      const raw = await store.get(`house:${auth.householdID}`);
      requireValue(raw, "This household was not found.", 404);
      const house: Household = JSON.parse(raw);
      const result = await handleMessageAction(String(action), { store, media, now, house, me: memberFor(house, auth), input,
        alert: (recipientID, message) => alertRecipient(store, house.id, recipientID, message, now, dependencies) });
      if (!caregiverAction) return callJSON(result);
      const current: Household = JSON.parse((await store.get(`house:${auth.householdID}`)) ?? raw);
      return callJSON({ ...result, admin: adminState(current, now, pushable) });
    }
    if (textActions.has(String(action))) {
      const raw = await store.get(`house:${auth.householdID}`);
      requireValue(raw, "This household was not found.", 404);
      const house: Household = JSON.parse(raw);
      const result = await handleTextAction(String(action), { store, media, now, house, me: memberFor(house, auth), input, translate: dependencies.translate });
      if (!caregiverAction) return callJSON(result);
      const current: Household = JSON.parse((await store.get(`house:${auth.householdID}`)) ?? raw);
      return callJSON({ ...result, admin: adminState(current, now, pushable) });
    }
    if (profileActions.has(String(action))) {
      const raw = await store.get(`house:${auth.householdID}`);
      requireValue(raw, "This household was not found.", 404);
      const house: Household = JSON.parse(raw);
      const result = await handleProfileAction(String(action), { store, media, now, house, me: memberFor(house, auth), input });
      const current: Household = JSON.parse((await store.get(`house:${auth.householdID}`)) ?? raw);
      return callJSON({ ...result, state: snapshot(current, memberFor(current, auth), now, pushable), ...(caregiverAction ? { admin: adminState(current, now, pushable) } : {}) });
    }
    if (speechActions.has(String(action))) {
      const raw = await store.get(`house:${auth.householdID}`);
      requireValue(raw, "This household was not found.", 404);
      const house: Household = JSON.parse(raw);
      const result = await handleSpeechAction(String(action), { store, media, now, house, me: memberFor(house, auth), input, synthesize: dependencies.synthesize });
      if (!caregiverAction) return callJSON(result);
      const current: Household = JSON.parse((await store.get(`house:${auth.householdID}`)) ?? raw);
      return callJSON({ ...result, state: snapshot(current, memberFor(current, auth), now, pushable), admin: adminState(current, now, pushable) });
    }
    if (voiceActions.has(String(action))) {
      const raw = await store.get(`house:${auth.householdID}`);
      requireValue(raw, "This household was not found.", 404);
      const house: Household = JSON.parse(raw);
      const result = await handleVoiceAction(String(action), { store, media, now, house, me: memberFor(house, auth), input, voices: dependencies.voices, afterResponse: dependencies.afterResponse });
      const current: Household = JSON.parse((await store.get(`house:${auth.householdID}`)) ?? raw);
      return callJSON({ ...result, state: snapshot(current, memberFor(current, auth), now, pushable), admin: adminState(current, now, pushable) });
    }
    if (screeningActions.has(String(action))) {
      const raw = await store.get(`house:${auth.householdID}`);
      requireValue(raw, "This household was not found.", 404);
      const house: Household = JSON.parse(raw);
      const result = await handleScreeningAction(String(action), { store, now, house, me: memberFor(house, auth), input });
      const current: Household = JSON.parse((await store.get(`house:${auth.householdID}`)) ?? raw);
      return callJSON({ ...result, state: snapshot(current, memberFor(current, auth), now, pushable), admin: adminState(current, now, pushable) });
    }
    if (numberActions.has(String(action))) {
      const raw = await store.get(`house:${auth.householdID}`);
      requireValue(raw, "This household was not found.", 404);
      const house: Household = JSON.parse(raw);
      const result = await handleNumberAction(String(action), { store, now, house, me: memberFor(house, auth), input, headers: request.headers, services: dependencies.numberServices });
      const current: Household = JSON.parse((await store.get(`house:${auth.householdID}`)) ?? raw);
      return callJSON({ ...result, state: snapshot(current, memberFor(current, auth), now, pushable), admin: adminState(current, now, pushable) });
    }
    if (phoneGuestActions.has(String(action))) {
      const raw = await store.get(`house:${auth.householdID}`);
      requireValue(raw, "This household was not found.", 404);
      const house: Household = JSON.parse(raw);
      const result = await handlePhoneGuestAction(String(action), { store, now, house, me: memberFor(house, auth), input,
        services: (dependencies.phoneGuestServices ?? phoneGuestServices)(config()), endRoom: room => endRoom(room, dependencies) });
      const current: Household = JSON.parse((await store.get(`house:${auth.householdID}`)) ?? raw);
      return callJSON({ ...result, state: snapshot(current, memberFor(current, auth), now, pushable) });
    }
    if (porchGuestActions.has(String(action))) {
      const raw = await store.get(`house:${auth.householdID}`);
      requireValue(raw, "This household was not found.", 404);
      const house: Household = JSON.parse(raw);
      const result = await handlePorchGuestAction(String(action), { store, now, house, me: memberFor(house, auth), input,
        rooms: (dependencies.phoneGuestServices ?? phoneGuestServices)(config()).rooms,
        reachable: member => online(member, now) || pushable(member.voip),
        ring: async (guest, member, callerName) => {
          const registration = member.voip;
          if (pushable(registration)) {
            let delivery: PushResult;
            try { delivery = await (dependencies.sendPush ?? sendVoIPPush)(registration, { callID: guest.id, recipientID: member.id, callerName, mode: house.call!.mode, expiresAt: guest.ringUntil }); }
            catch { delivery = { delivered: false }; }
            if (delivery.invalidToken) await mutate(store, house.id, current => {
              const recipient = current.members.find(m => m.id === member.id);
              if (recipient) forgetRegistration(recipient, registration);
            });
            if (delivery.delivered) return true;
          }
          // An open app finds the call on its next check-in.
          return online(member, now);
        } });
      const current: Household = JSON.parse((await store.get(`house:${auth.householdID}`)) ?? raw);
      return callJSON({ ...result, state: snapshot(current, memberFor(current, auth), now, pushable) });
    }
    if (translationActions.has(String(action))) {
      const raw = await store.get(`house:${auth.householdID}`);
      requireValue(raw, "This household was not found.", 404);
      const house: Household = JSON.parse(raw);
      expire(house, now);
      const result = await handleTranslationAction(String(action), { store, now, house, me: memberFor(house, auth), input,
        services: (dependencies.translationServices ?? translationServices)(config()) });
      const current: Household = JSON.parse((await store.get(`house:${auth.householdID}`)) ?? raw);
      return callJSON({ ...result, state: snapshot(current, memberFor(current, auth), now, pushable) });
    }
    // Hanging up leaves only you while the call can go on without you: two people still connected, counting a phone
    // guest only while whoever added it stays. So the bedside is never left alone with a phone, and a family guest
    // and the bedside keep talking when the person who rang them in leaves. Otherwise it ends the call for everyone.
    let mayLeave = false;
    if (action === "endCall") {
      const raw = await store.get(`house:${auth.householdID}`);
      const house: Household | undefined = raw ? JSON.parse(raw) : undefined;
      const call = house?.call;
      if (house && call?.state === "accepted" && !call.phone) {
        const me = memberFor(house, auth);
        const leaving = ([call.from, call.to].includes(me.id) && callIDFor(call, me.id) === input.callID) ||
          call.porchGuests?.some(g => g.id === input.callID && g.memberID === me.id && g.state === "joined");
        const remaining = presentMembers(call).filter(id => id !== me.id);
        if (leaving && presentMembers(call).includes(me.id) && carriesOn(call, remaining)) {
          // Stored state can lag a device or phone that already hung up, so count only who LiveKit still has.
          try {
            const rooms = (dependencies.phoneGuestServices ?? phoneGuestServices)(config()).rooms, room = callRoom(call);
            const connected: string[] = [];
            for (const id of remaining) if (await inRoom(rooms, room, id)) connected.push(id);
            const phone = activePhoneGuest(call);
            const phoneOn = !!phone && connected.includes(phone.addedBy) && await inRoom(rooms, room, phoneGuestIdentity(phone));
            mayLeave = connected.length + (phoneOn ? 1 : 0) >= 2;
          } catch { /* ending the whole call is the safe choice */ }
        }
      }
    }
    if (["poll", "acceptCall", "joinCall", "startCall"].includes(String(action))) {
      const raw = await store.get(`house:${auth.householdID}`);
      requireValue(raw, "This household was not found.", 404);
      memberFor(JSON.parse(raw), auth);
      await reconcileInboundCall(store, auth.householdID, now, dependencies, action === "acceptCall" || action === "joinCall");
    }
    let cleanupRoom: string | undefined;
    // A family guest taken off a call that goes on, removed from its room once the change is saved.
    let removeFromRoom: { room: string; identity: string } | undefined;
    // Photos of someone who lost access, deleted once the change is saved.
    let removedMedia: string[] = [];
    let issuedCode: string | undefined;
    if (action === "createInvite") issuedCode = randomBytes(32).toString("hex");
    // The finished call a new one takes the place of, saved to call history once this change is.
    let replaced: Call | undefined;
    // Whether every call drops in before this change, to tell the other caregivers when it's turned on or off.
    let everyCallBefore = false;
    // The bedside's phone has been out long enough to tell caregivers, or is back after they were told.
    let phoneNotice: PhoneNotice | undefined;
    // Away set, changed or ended by someone, or over by itself, to tell the people it concerns.
    let awayChange: AwayChange | undefined;
    const { house, result } = await mutate(store, auth.householdID, house => {
      // A failed save retries this update from scratch. Room teardown from the attempt that lost must not survive
      // into one that keeps the call going, or Mom and a guest are disconnected after all.
      removedMedia = []; removeFromRoom = undefined; cleanupRoom = undefined; replaced = undefined; phoneNotice = undefined; awayChange = undefined;
      everyCallBefore = everyCallOn(house);
      const me = memberFor(house, auth);
      expire(house, now);
      const over = endFinishedAway(house, now);
      if (over) awayChange = { before: over };
      // A family guest who loses access or leaves the family: a ringing invitation is cancelled, and someone who
      // joined leaves a call that can go on without them. Only a call that can't ends for everyone.
      const dropGuest = (call: Call, guest: PorchGuest) => {
        if (guest.state === "ringing") { guest.state = "cancelled"; guest.endedAt = now; return; }
        if (call.state === "accepted" && carriesOn(call, presentMembers(call).filter(id => id !== guest.memberID))) {
          leaveCall(call, guest.memberID, now);
          removeFromRoom = { room: callRoom(call), identity: guest.memberID };
        } else { finishCall(call, "Call ended.", now); cleanupRoom = callRoom(call); }
      };
      if (house.call?.phone && house.call.state === "ended" && !house.call.phone.cleanedUp) cleanupRoom = callRoom(house.call);
      // A telephone leg keeps its room open, so an ended call with a phone guest has its room deleted, retried until it is.
      if (house.call?.state === "ended" && activePhoneGuest(house.call)) cleanupRoom = callRoom(house.call);
      // Rechecked inside the update: approval may have been withdrawn since the PIN check.
      if (caregiverAction) requireValue(isCaregiver(me), "Only an approved caregiver can change access.", 403);
      if (action === "verifyPIN") return undefined;
      if (action === "setHouseholdName") {
        house.name = name(input.name);
        const bedside = house.members.find(m => m.role === "bedside");
        if (bedside) bedside.name = house.name;
        return undefined;
      }
      if (action === "setRingSeconds") {
        const seconds = input.seconds;
        requireValue(typeof seconds === "number" && Number.isInteger(seconds) && seconds >= ringLimits.minimum && seconds <= ringLimits.maximum,
          `Choose a ringing time from ${ringLimits.minimum} to ${ringLimits.maximum} seconds.`);
        // A call that's already ringing keeps its deadline.
        house.ringSeconds = seconds;
        return undefined;
      }
      if (action === "setShareAttendance") {
        requireValue(typeof input.enabled === "boolean", `Choose whether family see when someone is at the ${bedsideDevice(house)}.`);
        // Turning it back on starts afresh, and turning it off forgets the last time, too.
        if (input.enabled && !attendanceShared(house)) house.attendanceSince = now;
        house.shareAttendance = input.enabled;
        if (!input.enabled) for (const member of house.members) delete member.attendedAt;
        return undefined;
      }
      if (action === "setBedsideLanguage") {
        // Chosen on the iPad itself; the server keeps a copy so phone voicemail greets callers in it.
        requireValue(me.role === "bedside", "Only the bedside can change its language.", 403);
        requireValue(isBedsideLanguage(input.language), "Choose a bedside language.");
        house.bedsideLanguage = input.language;
        return undefined;
      }
      if (action === "endBedsideCall") {
        // A caregiver ends a phone call that came in while every call dropped in, from its notice or their Call tab, without
        // the PIN: it only takes access away. A call that's already over, or another one, is left alone.
        requireValue(me.role === "family" && me.caregiver, "Only an approved caregiver can end this call.", 403);
        requireValue(typeof input.callID === "string", "Choose the call to end.");
        const call = house.call;
        if (call?.id === input.callID && call.phone && call.everyCall && call.state !== "ended") {
          finishCall(call, "A caregiver ended the call.", now); cleanupRoom = callRoom(call);
        }
        return undefined;
      }
      if (action === "turnOffEveryCall") {
        // Any caregiver can turn it off from their phone without the PIN: that only takes access away. Approved
        // people can still drop in. A drop-in that only every call let in ends.
        requireValue(isCaregiver(me), "Only an approved caregiver can turn this off.", 403);
        delete house.everyCall;
        const call = house.call;
        if (call && call.state !== "ended" && call.kind === "dropIn" && !dropInAllowed(house, call)) {
          finishCall(call, "Drop-in access was changed.", now); cleanupRoom = callRoom(call);
        }
        return undefined;
      }
      if (awayActions.has(String(action))) {
        // Already over this request: its time came, or the person taking the calls left. Ending it now must not
        // replace that notice with nothing, and must not refuse the person the banner still offers End to. Anyone
        // else still has to be a caregiver, and a refusal leaves the stored away for the next check-in to finish.
        const finished = action === "endAway" && over && (isCaregiver(me) || over.to === me.id);
        if (!finished) {
          const change = applyAwayAction(String(action), house, me, input, now);
          // Setting it again after it finished still has to tell whoever the calls just left.
          awayChange = change.after ? { ...change, before: change.before ?? over } : change.before ? change : awayChange;
          // Drop-ins are off while away, so one going on ends; a call answered at the bedside goes on.
          const call = house.call;
          if (awayTarget(house, now) && call && call.state !== "ended" && call.kind === "dropIn") {
            finishCall(call, "Drop-in access was changed.", now); cleanupRoom = callRoom(call);
          }
        }
        return undefined;
      }
      if (action === "leaveHousehold") {
        requireValue(me.role === "family", "A bedside device can't leave its household.", 403);
        removedMedia = [...profileMedia(me), ...dropVoice(house, me)];
        me.revoked = true; delete me.voip; delete me.alerts; delete me.caregiver; delete me.profile; delete me.override; delete me.pendingPhotos;
        const call = house.call;
        const invite = activePorchGuest(call);
        if (call && call.state !== "ended" && invite?.memberID === me.id) dropGuest(call, invite);
        else if (call && call.state !== "ended" && [call.from, call.to].includes(me.id)) { finishCall(call, "Call ended.", now); cleanupRoom = callRoom(call); }
        return undefined;
      }
      if (action === "registerVoIP" || action === "registerAlerts") {
        // Alerts are ordinary notifications, for messages the bedside leaves; VoIP pushes only ring calls.
        const key = action === "registerVoIP" ? "voip" : "alerts";
        if (input.token === null) { delete me[key]; return undefined; }
        // An Android device sends its one FCM token for both, which isn't hex and has no environment.
        if (input.platform === "android") {
          requireValue(typeof input.token === "string" && /^[A-Za-z0-9_:-]{20,1024}$/.test(input.token), "Invalid push token.");
          me[key] = { token: input.token, platform: "android" };
          return undefined;
        }
        requireValue(input.platform === undefined || input.platform === "ios", "Invalid push platform.");
        requireValue(typeof input.token === "string" && /^[a-f0-9]{32,512}$/.test(input.token) && input.token.length % 2 === 0, "Invalid push token.");
        requireValue(input.environment === "sandbox" || input.environment === "production", "Invalid push environment.");
        me[key] = { token: input.token, environment: input.environment };
        return undefined;
      }
      if (action === "poll") {
        requireValue(typeof input.available === "boolean", "Send this device's availability.");
        me.seenAt = now;
        // A poll that left earlier can arrive after a newer one, the same as availability. The bedside's language
        // and what its app can show follow the newest check-in only: an older one must not put the language back,
        // or take the Translate button away, after Porch has gone to the background and stopped saying them.
        // A check-in that doesn't say, and older apps, change nothing.
        const newest = takesAvailability(me, input.launch, input.sequence);
        if (newest && me.role === "bedside" && Array.isArray(input.features)) {
          const features = input.features.filter(f => f === translationFeature);
          if (features.length) me.features = features; else delete me.features;
        }
        // The language the bedside is set to (chosen behind its caregiver PIN), so translation and phone voicemail
        // follow it even when no one has saved Display & voice since the server started keeping a copy.
        if (newest && me.role === "bedside" && isBedsideLanguage(input.language)) house.bedsideLanguage = input.language;
        // Which version of Porch the bedside runs, for the admin Porches list. Apps from before it was sent say nothing.
        const version = appVersion(input.appVersion);
        if (newest && me.role === "bedside" && version) me.appVersion = version;
        // Its desk phone, connected or not, or null with none set up. Apps from before it was sent say nothing, and an
        // app in the background, which can't tell, leaves it out.
        const phone = bedsidePhoneReport(input.phone);
        if (newest && me.role === "bedside" && phone !== undefined) phoneNotice = notePhone(house, phone, now);
        if (newest) {
          me.available = input.available;
          noteAttendance(house, me, input.attendedSeconds, now);
          // A family phone says its Do Not Disturb with every check-in. One that doesn't say leaves it as it was.
          noteDoNotDisturb(me, input.doNotDisturb);
        }
        const call = house.call;
        // Receipt is scoped to the authenticated recipient and exact pending
        // ordinary call; it never grants foreground readiness or drop-in consent.
        if (call?.to === me.id && call.kind === "call" && call.state === "pending" && input.receivedCallID === callIDFor(call, me.id)) call.receivedAt ??= now;
        const ringing = call?.porchGuests?.find(g => g.id === input.receivedCallID && g.memberID === me.id && g.state === "ringing");
        if (ringing) ringing.receivedAt ??= now;
        if (me.available && house.call?.to === me.id && house.call.state === "pending" && !house.call.announcedAt) house.call.announcedAt = now;
        return undefined;
      }
      if (action === "createInvite" || action === "setPermissions" || action === "setDropIn" || action === "setDropInMode" || action === "revoke" || action === "cancelInvites" || action === "cancelInvite" || action === "setCaregiver" || action === "setMessages" || action === "setPhoneDropIn") {
        if (action === "createInvite") {
          house.invites = house.invites.filter(i => !i.claimedBy && i.expiresAt > now);
          requireValue(house.invites.length < 10, "Cancel an unused invitation before creating another.");
          requireValue(input.caregiver === undefined || typeof input.caregiver === "boolean", "Choose whether they can use caregiver mode.");
          const invite: Invite = { id: randomUUID(), secretHash: hash(issuedCode!), name: name(input.name), permissions: permissions(input.permissions), ...(input.caregiver ? { caregiver: true } : {}), expiresAt: now + inviteSeconds };
          house.invites.push(invite);
          return { inviteID: invite.id, expiresAt: invite.expiresAt };
        }
        if (action === "cancelInvites") { house.invites = []; return undefined; }
        if (action === "cancelInvite") {
          requireValue(typeof input.inviteID === "string", "Choose the invitation to cancel.");
          // Already claimed or expired invitations are gone either way, so cancelling one is idempotent.
          house.invites = house.invites.filter(i => i.id !== input.inviteID);
          return undefined;
        }
        if (action === "setMessages") {
          requireValue(typeof input.enabled === "boolean", "Choose whether messages are on.");
          house.messagesEnabled = input.enabled;
          return undefined;
        }
        if (action === "setDropIn") {
          requireValue(typeof input.enabled === "boolean", "Choose whether drop-in is enabled.");
          house.dropInEnabled = input.enabled;
          if (!input.enabled) delete house.everyCall;
        } else if (action === "setDropInMode") {
          // No one, People you approve, or Every call. Every call is turned on with the PIN the caregiver just typed:
          // the app never sends its saved one for it. Approvals are kept whichever is chosen.
          requireValue(input.mode === "off" || input.mode === "approved" || input.mode === "everyCall", "Choose who can drop in.");
          house.dropInEnabled = input.mode !== "off";
          if (input.mode === "everyCall") house.everyCall ??= { by: me.id, at: now };
          else delete house.everyCall;
        } else if (action === "setPhoneDropIn") {
          requireValue(typeof input.number === "string" && phonePattern.test(input.number), "Enter the phone number with + and the country code, such as +14155550123.");
          requireValue(typeof input.enabled === "boolean", "Choose whether this number can drop in.");
          // A changed number is swapped in this one update, so a failed request can't leave both approved.
          requireValue(input.replacing === undefined || (input.enabled && typeof input.replacing === "string" && phonePattern.test(input.replacing)), "Choose the approved number this replaces.");
          const number = input.number, replaced = input.replacing;
          const others = (house.phoneDropIns ?? []).filter(p => p.number !== number && p.number !== replaced);
          if (input.enabled) {
            requireValue(others.length < 20, "Remove an approved phone number before adding another.");
            others.push({ number, name: name(input.name) });
          }
          house.phoneDropIns = others;
          pruneBlockedCallers(house);
        } else {
          const target = house.members.find(m => m.id === input.memberID && m.role === "family" && !m.revoked);
          requireValue(target, "This family member was not found.", 404);
          if (action === "revoke") {
            requireValue(target.id !== me.id, "To remove this device, choose Join a different family.", 403);
            removedMedia = [...profileMedia(target), ...dropVoice(house, target)];
            target.revoked = true; delete target.voip; delete target.alerts; delete target.caregiver; delete target.profile; delete target.override; delete target.pendingPhotos;
          } else if (action === "setCaregiver") {
            requireValue(target.id !== me.id, "Another caregiver must change your caregiver access.", 403);
            requireValue(typeof input.enabled === "boolean", "Choose whether they can use caregiver mode.");
            // Only caregivers have a voice of their own on Porch.
            if (input.enabled) target.caregiver = true; else { delete target.caregiver; removedMedia = dropVoice(house, target); }
          } else target.permissions = permissions(input.permissions);
        }
        const call = house.call, invite = activePorchGuest(call);
        if (call && call.state !== "ended" && invite && house.members.find(m => m.id === invite.memberID)?.revoked) dropGuest(call, invite);
        if (call && call.state !== "ended" && (house.members.some(m => m.revoked && [call.from, call.to].includes(m.id)) || (call.kind === "dropIn" && !dropInAllowed(house, call)))) {
          finishCall(call, "Drop-in access was changed.", now); cleanupRoom = callRoom(call);
        }
        return undefined;
      }
      if (action === "startCall") {
        requireValue(input.mode === "voice" || input.mode === "video", "Choose audio or video.");
        requireValue(input.kind === "call" || input.kind === "dropIn", "Choose a call type.");
        if (me.role === "bedside" && input.unlinked === true && input.kind === "call") {
          requireValue(!house.call || house.call.state === "ended", "Another call is already in progress.", 409);
          throw new FamilyError("This person hasn't paired a Porch app yet.", 409, "offline");
        }
        // A bedside key can ring two people at once (group-calls.ts): the first who can ring is the person called. The
        // bedside never rings someone on Do Not Disturb, so a group rings the other one.
        const group = input.targetIDs !== undefined ? groupMembers(house, me, input.targetIDs, input.kind) : undefined;
        const quiet = (m: Member) => me.role === "bedside" && inDoNotDisturb(m, now);
        const ringable = (m: Member) => !quiet(m) && (online(m, now) || (input.kind === "call" && pushable(m.voip)));
        const target = group ? group.find(ringable) ?? group.find(m => !quiet(m)) ?? group[0] : house.members.find(m => m.id === input.targetID && !m.revoked && m.role !== me.role);
        requireValue(target, "This person is not paired with your device.", 403);
        requireValue(!house.call || house.call.state === "ended", "Another call is already in progress.", 409);
        // While the bedside is away, family calls to it ring the person taking its calls instead, as an ordinary call:
        // drop-ins are off. That person's own calls still ring the bedside.
        const away = me.role === "family" && target.role === "bedside" ? awayTarget(house, now) : undefined;
        if (away && input.kind === "dropIn") throw new FamilyError(`${displayName(target)} is away. Drop-ins are off. Calls go to ${displayName(away)}.`, 409, "away");
        if (away && away.id !== me.id) {
          const why = `${displayName(target)} is away.`;
          if (inDoNotDisturb(away, now)) throw new FamilyError(`${why} ${displayName(away)} isn't taking calls right now.`, 409, doNotDisturbCode);
          if (!online(away, now) && !pushable(away.voip)) throw new FamilyError(`${why} ${displayName(away)}'s Porch app isn't ready.`, 409, "offline");
          me.seenAt = now;
          replaced = house.call;
          house.call = { id: randomUUID(), from: me.id, to: away.id, mode: input.mode, kind: "call", state: "pending", createdAt: now,
            expiresAt: now + ringSeconds(house) + 30, peerName: displayName(me), forwarded: displayName(away) };
          return undefined;
        }
        if (!ringable(target)) {
          // Do Not Disturb comes before whether an app can ring: the bedside offers a message for it, and never tries a
          // regular phone. A group with someone on it and no one else who can ring says so too.
          const resting = group ? group.filter(quiet) : quiet(target) ? [target] : [];
          if (resting.length) throw new FamilyError(`${resting.map(displayName).join(" and ")} ${resting.length > 1 ? "aren't" : "isn't"} taking calls right now.`, 409, doNotDisturbCode);
          throw new FamilyError(group && group.length > 1 ? "Their Porch apps are not ready." : "Their Porch app is not ready. Ask them to open it and keep it unlocked.", 409, "offline");
        }
        if (input.kind === "dropIn") requireValue(target.role === "bedside" && mayDropIn(house, me, input.mode), "You are not approved for this type of drop-in.", 403);
        // The person taking the bedside's calls still rings it themselves, but never drops in while it's away.
        const kind = away ? "call" : callKind(house, me, target, input.mode, input.kind, online(target, now));
        // Family phones call only the bedside, which rings for the caregiver's chosen time.
        const wait = me.role === "family" ? ringSeconds(house, kind) : input.waitSeconds !== undefined ? input.waitSeconds : 45;
        requireValue(typeof wait === "number" && Number.isInteger(wait) && wait >= 5 && wait <= 120, "Choose a waiting time from 5 to 120 seconds.");
        me.seenAt = now;
        replaced = house.call;
        // The rest of a group rings with it, those who can, for as long as the person called does.
        const others = group?.filter(m => m.id !== target.id && ringable(m)) ?? [];
        house.call = { id: randomUUID(), from: me.id, to: target.id, mode: input.mode, kind, state: "pending", createdAt: now, expiresAt: now + wait + 30,
          ...(others.length ? { porchGuests: groupGuests(me, others, now, now + wait + 30) } : {}),
          peerName: group ? groupName(input.groupName, group) : displayName(me.role === "bedside" ? target : me) };
        return undefined;
      }
      if (action === "acceptCall" || action === "endCall" || action === "joinCall" || action === "fallback") {
        const call = house.call;
        // A family member rung into the call answers, joins and hangs up their own invitation.
        const invite = call?.porchGuests?.find(g => g.id === input.callID && g.memberID === me.id);
        if (call && invite) {
          requireValue(action !== "fallback", "Phone fallback is only available to the bedside caller.", 403);
          if (action === "endCall") {
            if (invite.state === "ringing") { invite.state = "declined"; invite.endedAt = now; }
            else if (invite.state === "joined" && call.state === "accepted") {
              if (mayLeave) leaveCall(call, me.id, now);
              else { finishCall(call, "Call ended.", now); cleanupRoom = callRoom(call); }
            }
            return undefined;
          }
          // Answering a group call before anyone else makes them the person called (group-calls.ts).
          if (invite.group && call.state === "pending") {
            requireValue(action === "acceptCall", "Answer this call before joining.", 403);
            requireValue(input.available === true, "Open Porch to answer this call.", 409);
            requireValue(invite.state === "ringing" && invite.ringUntil > now && call.expiresAt > now, "This call ended or expired.", 410);
            promoteGroupGuest(call, invite, now, "ringing");
            call.state = "accepted"; call.acceptedAt = now; call.expiresAt = noCallLimit;
            me.available = false; me.seenAt = now;
            return undefined;
          }
          requireValue(call.state === "accepted" && call.left?.[me.id] === undefined, "This call ended or expired.", 410);
          if (action === "acceptCall") {
            requireValue(input.available === true, "Open Porch to answer this call.", 409);
            requireValue(invite.state === "ringing" && invite.ringUntil > now, invite.state === "joined" ? "This call was already answered." : "This call ended or expired.", invite.state === "joined" ? 409 : 410);
            invite.state = "joined"; invite.joinedAt = now;
            me.available = false; me.seenAt = now;
          } else { requireValue(invite.state === "joined", "Answer this call before joining.", 403); me.seenAt = now; }
          return undefined;
        }
        requireValue(call && [call.from, call.to].includes(me.id) && callIDFor(call, me.id) === input.callID, "This call is no longer available.", 404);
        if (action === "fallback") {
          requireValue(me.role === "bedside" && call.from === me.id && call.kind === "call", "Phone fallback is only available to the bedside caller.", 403);
          // A group key has no phone to try, and trying one would hang up the other person still ringing.
          requireValue(!call.porchGuests?.some(g => g.group), "A group call has no phone to try.", 409);
          if (call.state === "accepted") throw new FamilyError("They answered on Porch. Phone fallback was cancelled.", 409, "answered");
          requireValue(call.state === "pending", "This call already ended.", 410);
          finishCall(call, "Trying their regular phone.", now); cleanupRoom = callRoom(call);
        } else if (action === "endCall") {
          if (call.left?.[me.id] !== undefined) return undefined; // Already off a call that went on.
          if (mayLeave && call.state === "accepted" && carriesOn(call, presentMembers(call).filter(id => id !== me.id))) leaveCall(call, me.id, now);
          else if (call.state === "pending" && call.to === me.id && ringingGroupGuest(call)) {
            // Declining a group call leaves it ringing the other person, who becomes the person called.
            promoteGroupGuest(call, ringingGroupGuest(call)!, now, "declined");
          } else {
            // Someone tapping Decline while it is still ringing. The bedside sends this same
            // request when the ring runs out, iOS stops it, or it fails first, and marks that
            // `unanswered`, so call history can show a missed call instead of a decline.
            if (call.state === "pending" && input.unanswered !== true) call.endedBy = me.id;
            finishCall(call, "Call ended.", now); cleanupRoom = callRoom(call);
          }
        } else {
          requireValue(call.left?.[me.id] === undefined, "You left this call.", 410);
          requireValue(call.state === "accepted" || (call.state === "pending" && call.expiresAt > now), "This call ended or expired.", 410);
          if (call.kind === "dropIn") requireValue(dropInAllowed(house, call), "Drop-in access was removed.", 403);
          if (action === "acceptCall") {
            requireValue(call.to === me.id && input.available === true, "Open Porch to answer this call.", 409);
            requireValue(call.state === "pending", "This call was already answered.", 409);
            if (call.kind === "dropIn") requireValue(call.announcedAt && now >= call.announcedAt + 5, "Wait for the drop-in announcement to finish.", 409);
            call.state = "accepted"; call.acceptedAt = now; call.expiresAt = noCallLimit;
            me.available = false; me.seenAt = now;
          } else { requireValue(call.from === me.id || call.state === "accepted", "Answer this call before joining.", 403); me.seenAt = now; }
        }
        return undefined;
      }
      throw new FamilyError("Unknown family action.");
    });
    const removeMember = async ({ room, identity }: { room: string; identity: string }) => {
      try { await (dependencies.phoneGuestServices ?? phoneGuestServices)(config()).rooms.removeParticipant(room, identity); }
      catch (error) { if (!(error && typeof error === "object" && "code" in error && error.code === "not_found")) throw error; }
    };
    const releaseRoom = async (room: string) => {
      if (house.call?.phone && callRoom(house.call) === room) await cleanupInboundCall(store, house.id, house.call, dependencies);
      else await endRoom(room, dependencies);
    };
    if (action === "leaveHousehold") {
      // The call already ended in storage; LiveKit's empty-room timeout covers a failed delete.
      if (cleanupRoom) { try { await releaseRoom(cleanupRoom); } catch { /* see above */ } }
      // Their credential is gone, so the token they joined with can't reconnect them.
      if (removeFromRoom) { try { await removeMember(removeFromRoom); } catch { /* see above */ } }
      // No one else can play the bedside's messages for this device.
      try { await removeMessagesTo(store, media, house, auth.deviceID, now); } catch { /* purged after 90 days */ }
      try { await discardMedia(store, media, house.id, removedMedia, now); } catch { /* an unused photo is harmless */ }
      if (house.retiredVoices?.length) await cleanUpVoicesLater(house);
      return callJSON({ left: true });
    }
    const me = memberFor(house, auth);
    if (phoneNotice) {
      const notice = phoneNotice;
      const notify = () => noticePhone(store, house, notice, dependencies).catch(() => undefined);
      if (dependencies.afterResponse) dependencies.afterResponse(notify); else await notify();
    }
    if (awayChange) {
      const change = awayChange;
      const notify = () => noticeAway(store, house, change, dependencies).catch(() => undefined);
      if (dependencies.afterResponse) dependencies.afterResponse(notify); else await notify();
    }
    if (everyCallBefore !== everyCallOn(house) && ["setDropIn", "setDropInMode", "turnOffEveryCall"].includes(String(action))) {
      const notify = () => noticeEveryCall(store, house, me, everyCallOn(house), dependencies).catch(() => undefined);
      if (dependencies.afterResponse) dependencies.afterResponse(notify); else await notify();
    }
    const entry = replaced && callLogEntry(house, replaced);
    if (entry) await recordCallAfter(store, house.id, entry, now, dependencies.afterResponse);
    if (action === "startCall" && house.call?.kind === "call") {
      const call = house.call;
      // The person called, and on a group call the other person too, ringing at once (group-calls.ts).
      const rings = [{ id: call.id, memberID: call.to, expiresAt: call.expiresAt },
        ...(call.porchGuests ?? []).filter(g => g.group).map(g => ({ id: g.id, memberID: g.memberID, expiresAt: g.ringUntil }))];
      const failed = (await Promise.all(rings.map(async ring => {
        const registration = house.members.find(m => m.id === ring.memberID)?.voip;
        if (!pushable(registration)) return undefined;
        // Outside the CAS mutation: concurrent callers/retries cannot send pushes
        // for a call that never won the household reservation.
        let delivery: PushResult;
        try { delivery = await (dependencies.sendPush ?? sendVoIPPush)(registration, {
          callID: ring.id, recipientID: ring.memberID, callerName: forwardedName(house, call, displayName(me)), mode: call.mode, expiresAt: ring.expiresAt,
        }); } catch { delivery = { delivered: false }; }
        return delivery.delivered ? undefined : { ring, registration, delivery };
      }))).filter((f): f is NonNullable<typeof f> => !!f);
      if (failed.length) {
        const updated = await mutate(store, house.id, current => {
          const active = current.call;
          // Each phone that couldn't be reached first forgets a token APNs refused. A call-specific recipient receipt
          // or answer outweighs a missing APNs acknowledgment, even while the recipient is backgrounded.
          const unreached = failed.filter(({ ring, registration, delivery }) => {
            const recipient = current.members.find(m => m.id === ring.memberID);
            if (delivery.invalidToken && recipient) forgetRegistration(recipient, registration);
            // An answer can land while these pushes are still going out. A group guest whose phone never got the
            // call still has to stop ringing; ending or swapping the call only applies while nobody has answered.
            return recipient && !online(recipient, now) && active?.id === call.id && (active.state === "pending" || active.state === "accepted");
          }).map(f => f.ring);
          if (!active || active.id !== call.id) return false;
          for (const ring of unreached) {
            const guest = active.porchGuests?.find(g => g.id === ring.id && g.memberID === ring.memberID && g.state === "ringing" && g.receivedAt === undefined);
            if (guest) { guest.state = "missed"; guest.endedAt = now; }
          }
          if (active.state !== "pending") return false;
          const called = unreached.find(ring => ring.memberID === active.to && ring.id === callIDFor(active, active.to));
          if (!called || active.receivedAt !== undefined) return false;
          // A group call goes on ringing the other person, who becomes the person called.
          const other = ringingGroupGuest(active);
          if (other) { promoteGroupGuest(active, other, now, "missed"); return false; }
          finishCall(active, deliveryUnavailable, now);
          return true;
        });
        Object.assign(house, updated.house);
        if (updated.result) {
          try { await endRoom(callRoom(call), dependencies); } catch { /* no recipient joined */ }
          throw new FamilyError(rings.length > 1 ? "Couldn't reach their Porch apps." : "Couldn't reach their Porch app. Try their phone.", 409, "offline");
        }
      }
    }
    if (issuedCode && result) await store.create(`invite:${hash(issuedCode)}`, JSON.stringify({ householdID: house.id, inviteID: result.inviteID }), inviteSeconds);
    // Message housekeeping never fails the request it rides on; the next poll retries it.
    if (action === "revoke" && typeof input.memberID === "string") { try { await removeMessagesFrom(store, media, house, input.memberID, now); } catch { /* retried by caregivers */ } }
    try { await discardMedia(store, media, house.id, removedMedia, now); } catch { /* an unused photo is harmless */ }
    if ((action === "revoke" || action === "setCaregiver") && house.retiredVoices?.length) await cleanUpVoicesLater(house);
    if (action === "poll" && me.role === "bedside") {
      try { await maintainMessages(store, media, house, now); } catch { /* next poll */ }
      try { await maintainTexts(store, media, house, now); } catch { /* next poll */ }
      try { await maintainProfiles(store, media, house, now); } catch { /* next poll */ }
      if (voicesDue(house, now)) await cleanUpVoicesLater(house);
      // A number that couldn't be set up yet. Twilio and LiveKit can take longer than the iPad waits for a poll, so
      // the try runs after this one is answered, and a later poll shows the number.
      if (porchNumberDue(house, now)) {
        const retry = () => retryPorchNumber(store, house, now, dependencies.numberServices);
        if (dependencies.afterResponse) dependencies.afterResponse(retry);
        else { const numbered = await retry(); if (numbered) Object.assign(house, numbered); }
      }
    }
    if (removeFromRoom) {
      try { await removeMember(removeFromRoom); }
      catch { return callJSON({ error: "Access is updated. Couldn't confirm media disconnected; keep this device offline until the call ends.", state: snapshot(house, me, now, pushable) }, 502); }
    }
    if (cleanupRoom) {
      try { await releaseRoom(cleanupRoom); }
      catch { return callJSON({ error: "Access is updated. Couldn't confirm media disconnected; keep this device offline until the call ends.", state: snapshot(house, me, now, pushable) }, 502); }
      // The deleted room took any phone guest's telephone leg with it.
      const ended = house.call;
      if (ended?.state === "ended" && activePhoneGuest(ended) && callRoom(ended) === cleanupRoom) {
        try { await endPhoneGuests(store, house.id, ended.id, now); } catch { /* deleting the room again is harmless */ }
      }
    }
    // A dial that timed out can connect after its guest was replaced or hung up, and a hang-up LiveKit failed leaves
    // the leg on. Drop it while the call is still up.
    if (house.call?.state !== "ended" && house.call?.guests?.some(guest => needsReaping(guest, now))) {
      try {
        const raw = await store.get(`house:${house.id}`);
        const live = raw ? (JSON.parse(raw) as Household).call : undefined;
        if (live) await reapEndedPhoneGuests(store, house.id, (dependencies.phoneGuestServices ?? phoneGuestServices)(config()).rooms, live, now);
      } catch { /* the next poll tries again */ }
    }
    if (action === "joinCall") {
      const call = house.call!;
      const configuration = config();
      const roomName = callRoom(call);
      const token = new AccessToken(configuration.apiKey, configuration.apiSecret, { identity: me.id, name: displayName(me), ttl: "1m" });
      // Room for a family member rung in, a phone a caregiver adds (porch-guests.ts, phone-guests.ts) and the
      // translator (translation.ts). Only the server lets any of them in.
      token.roomConfig = new RoomConfiguration({ maxParticipants: 5, emptyTimeout: 60, departureTimeout: 5 });
      // Caregivers who can add a phone guest send its keypad tones, such as a bank's menu choices, as data.
      token.addGrant({ roomJoin: true, room: roomName, canPublish: true, canSubscribe: true,
        canPublishData: !call.phone && canAddPhoneGuests(me) && [call.from, call.to].includes(me.id), canUpdateOwnMetadata: false,
        canPublishSources: call.mode === "voice" ? [TrackSource.MICROPHONE] : [TrackSource.MICROPHONE, TrackSource.CAMERA] });
      if (shouldWakeTranslator(house, call, me)) {
        // Translation still starts without it, only more slowly, so a failure here doesn't hold up the call.
        const wake = async () => { try { await (dependencies.translationServices ?? translationServices)(configuration).wake(call.id); } catch { /* see above */ } };
        if (dependencies.afterResponse) dependencies.afterResponse(wake); else await wake();
      }
      return callJSON({ token: await token.toJwt(), serverUrl: configuration.serverUrl, room: roomName });
    }
    return callJSON({ state: snapshot(house, me, now, pushable), ...(caregiverAction ? { admin: adminState(house, now, pushable) } : {}), ...(action === "registerVoIP" ? { pushReady: pushable(me.voip) } : {}), ...(action === "registerAlerts" ? { alertsReady: pushable(me.alerts) } : {}), ...(issuedCode && result ? { code: issuedCode, invitationID: result.inviteID, expiresAt: result.expiresAt } : {}) });
  } catch (error) {
    if (error instanceof FamilyError || error instanceof CaregiverAuthError) return callJSON({ error: error.message, ...(error instanceof FamilyError && error.code ? { errorCode: error.code } : {}) }, error.status);
    return callJSON({ error: "Family calling is unavailable. Check the connection and shared storage setup." }, 503);
  }
}

// Device credentials are sufficient for a paired bedside iPad's phone fallback.
// Family devices cannot authorize destinations or use the SIP trunk.
// The household's own number is the caller ID, so calling back rings this bedside.
export async function authorizeBedsideCalling(request: Request, store?: FamilyStore): Promise<CallServer | Response> {
  try {
    const origin = request.headers.get("origin");
    requireValue(!origin || origin === new URL(request.url).origin, "Use your Porch app to place calls.", 403);
    store ??= familyStore();
    const auth = await authenticate(request, store);
    const raw = await store.get(`house:${auth.householdID}`);
    requireValue(raw, "This household was not found.", 401);
    const house: Household = JSON.parse(raw);
    const member = memberFor(house, auth);
    requireValue(member.role === "bedside", "Only a bedside device can use phone fallback.", 403);
    return { ...config(), householdID: auth.householdID, ...(house.porchNumber ? { fromNumber: house.porchNumber.number } : {}) };
  } catch (error) {
    return callJSON({ error: error instanceof FamilyError ? error.message : "Couldn't verify this device." }, error instanceof FamilyError ? error.status : 503);
  }
}
