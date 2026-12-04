import { awayTarget, displayName, FamilyError, isCaregiver, requireValue, type Away, type Call, type Household, type Member } from "./household.ts";

// Away: while Mom is in hospital or on a trip, a caregiver sends calls to the bedside to a family member's phone until a
// time they choose, or until someone ends it. Phone calls to the household's Porch number and Porch calls from the rest
// of the family ring that person instead of the bedside, as ordinary calls, so the bedside's microphone never opens:
// drop-ins are off. Nobody answering, or that person on Do Not Disturb, goes to voicemail or a message as before. Calls
// the bedside makes, and that person's own calls to it, are unchanged. Everyone in the family sees where calls go.
export const awayActions = new Set(["setAway", "endAway"]);
/** Away ends within this long of being set; "until you turn it off" has no end. */
export const awayLimits = { maximumSeconds: 90 * 86400 };

/** Where calls go while the bedside is away, as every app shows it: who they ring (`toID`, `to`), until when, and who set
 * it, and when. At the bedside, `by` is the bedside's name. */
export function publicAway(house: Household, now: number) {
  const target = awayTarget(house, now);
  if (!target) return undefined;
  const away = house.away!, by = house.members.find(m => m.id === away.by);
  return { toID: target.id, to: displayName(target), ...(away.until !== undefined ? { until: away.until } : {}),
    by: by ? displayName(by) : "A caregiver", at: away.at, ...(by?.role === "bedside" ? { atBedside: true } : {}) };
}

/** Forgets an away that is over: its time came, or the person calls went to left the family. Returns it, so the people
 * who knew can be told that calls ring the bedside again. */
export function endFinishedAway(house: Household, now: number): Away | undefined {
  const away = house.away;
  if (!away || awayTarget(house, now)) return undefined;
  delete house.away;
  return away;
}

export type AwayChange = { before?: Away; after?: Away; by?: Member };

/** `setAway` (a caregiver, with the PIN): calls ring `memberID` until `until`, seconds since 1970, or `null` until someone
 * ends it. Setting it again changes who or until when. `endAway`: any caregiver, or the person calls go to, without the
 * PIN, since it only gives the bedside its calls back. */
export function applyAwayAction(action: string, house: Household, me: Member, input: Record<string, unknown>, now: number): AwayChange {
  const before = awayTarget(house, now) ? house.away : undefined;
  if (action === "endAway") {
    requireValue(isCaregiver(me) || (before && before.to === me.id), "Only an approved caregiver can end Away.", 403);
    delete house.away;
    return { before, by: me };
  }
  requireValue(isCaregiver(me), "Only an approved caregiver can change access.", 403);
  const target = house.members.find(m => m.id === input.memberID && m.role === "family" && !m.revoked);
  requireValue(target, "Choose someone in the family to take the calls.");
  const until = input.until;
  if (until !== null) {
    requireValue(typeof until === "number" && Number.isSafeInteger(until), "Choose when Away ends.");
    if (until <= now) throw new FamilyError("Choose a time that hasn’t passed yet.");
    requireValue(until <= now + awayLimits.maximumSeconds, `Away can last up to ${awayLimits.maximumSeconds / 86400} days, or until you end it.`);
  }
  // Changing only when it ends keeps who set it, and when.
  const same = before?.to === target.id;
  house.away = { to: target.id, by: same ? before!.by : me.id, at: same ? before!.at : now, ...(until !== null ? { until: until as number } : {}) };
  return { before, after: house.away, by: me };
}

/** What the phone ringing for the bedside while it's away calls the caller, "Tom for Mom", since its call screen and the
 * system's show only one name. Any other call keeps the caller's own name. */
export function forwardedName(house: Household, call: Call, caller: string) {
  if (call.forwarded === undefined) return caller;
  const bedside = house.members.find(m => m.role === "bedside" && !m.revoked);
  return `${caller} for ${bedside ? displayName(bedside) : house.name}`;
}
