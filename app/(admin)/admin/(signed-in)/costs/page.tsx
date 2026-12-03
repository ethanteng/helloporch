import type { Metadata } from "next";
import Link from "next/link";
import { isUnavailable, porchCosts, type LongCall, type PorchCost } from "../../../../../lib/admin/costs.ts";
import { buildPlan, liveKitMonth, listeningDollarsPerMinute } from "../../../../../lib/admin/livekit.ts";
import { listPorches } from "../../../../../lib/admin/porches.ts";
import { adminRequest, requireAdmin } from "../../../../../lib/admin/request.ts";
import { pacificDay, usagePresets, usageRange } from "../../../../../lib/admin/usage.ts";
import { day, shortDay } from "../../_ui/format";
import Help from "../../_ui/Help";

export const metadata: Metadata = { title: "Costs" };

/** The ElevenLabs bar turns amber here: natural voices stop for every Porch when the plan runs out. */
const planWarning = 0.8;
const hidden = (text: string) => <span className="visually-hidden">{text} </span>;
const zero = (text: string) => <span className="muted">{text}</span>;
const number = (n: number) => n.toLocaleString("en-US");
const minutes = (seconds: number) => !seconds ? zero("0") : seconds < 30 ? "<1 min" : `${number(Math.round(seconds / 60))} min`;
const money = (n: number) => n >= 0.005 ? n.toLocaleString("en-US", { style: "currency", currency: "USD" }) : n > 0 ? "<$0.01" : "$0.00";
const count = (n: number) => n ? number(n) : zero("0");
/** Characters of natural voice, such as "1,204 chars". */
const chars = (n: number) => n ? `${number(n)} chars` : zero("0");
/** How long a call was answered, such as "2 h 48 min". */
function length(seconds: number) {
  const m = Math.round(seconds / 60), h = Math.floor(m / 60);
  return m < 1 ? "<1 min" : h ? `${h} h ${m % 60} min` : `${m} min`;
}
// LiveKit's allowances start again at midnight UTC on the 1st, so that day is named in UTC, not Pacific time.
const utcMonthDay = new Intl.DateTimeFormat("en-US", { timeZone: "UTC", month: "short", day: "numeric" });
const kinds: Record<LongCall["kind"], string> = { voice: "Voice", video: "Video", phone: "Phone" };
const voiceTotal = (p: PorchCost) => p.voices.announcements + p.voices.texts + p.voices.voicemail + p.translation.characters;
const twilioTotal = (p: PorchCost) => p.phone && p.texts ? p.phone.price + p.texts.price : undefined;
const sumOf = (porches: PorchCost[], pick: (p: PorchCost) => number) => porches.reduce((n, p) => n + pick(p), 0);
/** How much of an allowance is used, as a bar that turns amber at `planWarning`. */
function meter(fraction: number, label: string) {
  return (
    <svg className={fraction >= planWarning ? "meter warn" : "meter"} viewBox="0 0 100 8" preserveAspectRatio="none" role="img" aria-label={`${Math.round(fraction * 100)}% of ${label} used`}>
      <rect className="track" width="100" height="8" rx="4" /><rect className="fill" width={Math.min(100, fraction * 100)} height="8" rx="4" />
    </svg>
  );
}
const chevron = <svg className="chev" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M9 6l6 6-6 6" /></svg>;

export default async function CostsPage({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const session = await requireAdmin();
  const { store, now } = await adminRequest();
  const params = await searchParams, range = usageRange(params, now);
  const typed = (value: string | string[] | undefined) => typeof value === "string" ? value.slice(0, 10) : undefined;
  const fields = "custom" in range ? range.custom : range.error ? { from: typed(params.from) ?? "", to: typed(params.to) ?? "" } : { from: pacificDay(range.from), to: pacificDay(now) };
  const [rows, report, liveKit] = await Promise.all([listPorches(session, store), porchCosts(session, store, range, now), liveKitMonth(session, store, now)]);
  const costByID = new Map(report.porches.map(p => [p.id, p]));
  const listed = rows.flatMap(row => { const cost = costByID.get(row.id); return cost ? [{ row, cost }] : []; });
  const porches = listed.map(({ cost }) => cost);
  const preset = "preset" in range ? usagePresets.find(p => p.key === range.preset) : undefined;
  const today = pacificDay(now), dates = `${day(range.from)} – ${range.to >= now ? "now" : day(range.to - 1)}`;
  const opened = typeof params.open === "string" ? params.open : undefined;

  const { twilio, plan, twilioByPorch } = report;
  const byPorch = twilioByPorch && !isUnavailable(twilioByPorch) ? twilioByPorch : undefined;
  const unmatched = byPorch && (byPorch.unmatched.price >= 0.005 || byPorch.unmatched.seconds >= 30) ? byPorch.unmatched : undefined;
  const phoneSeconds = byPorch ? sumOf(porches, p => p.phone?.seconds ?? 0) + byPorch.unmatched.seconds : undefined;
  const appVoice = sumOf(porches, p => p.app.voice), appVideo = sumOf(porches, p => p.app.video);
  const translated = { seconds: sumOf(porches, p => p.translation.seconds), sentences: sumOf(porches, p => p.translation.sentences), calls: sumOf(porches, p => p.translation.calls) };
  const used = plan && !isUnavailable(plan) && plan.limit > 0 ? plan.used / plan.limit : undefined;
  // LiveKit's Build plan allowances this calendar month: hard caps, so each shows how close it is.
  const month = liveKit && "totals" in liveKit ? liveKit : undefined, plus = month?.pending ? "+" : "";
  const caps = month ? [
    { label: "App minutes", used: month.totals.webrtc / 60, limit: buildPlan.webrtcMinutes, show: (n: number) => number(Math.round(n)) },
    { label: "Translator minutes", used: month.totals.agent / 60, limit: buildPlan.agentMinutes, show: (n: number) => number(Math.round(n)) },
    { label: "Phone minutes", used: month.totals.sip / 60, limit: buildPlan.sipMinutes, show: (n: number) => number(Math.round(n)) },
    { label: "Speech recognition", used: month.totals.listened / 60 * listeningDollarsPerMinute, limit: buildPlan.inferenceDollars, show: money },
    { label: "Data sent, GB", used: month.totals.bytesOut / 1e9, limit: buildPlan.downstreamGB, show: (n: number) => n < 10 ? n.toFixed(1) : number(Math.round(n)) },
  ] : [];

  return (
    <>
      <div className="titlerow">
        <div className="hgroup">
          <h1>Costs</h1>
          <Help id="costs-help" label="About costs">
            <ul>
              <li><b>Twilio</b>: its own charges. By Porch, only calls and texts on the Porch&rsquo;s number; numbers, voicemail and the rest are in the total. Twilio prices a call shortly after it ends, and counts by UTC day.</li>
              <li><b>ElevenLabs</b>: the plan&rsquo;s characters this billing month, every Porch&rsquo;s voices together. Natural voices stop when it runs out.</li>
              <li><b>Voices</b> by Porch: characters read aloud in announcements, texts, voicemail greetings and translation, counted by day.</li>
              <li><b>Translation</b>: minutes, sentences and voice the translator reports when it leaves a call.</li>
              <li><b>App calls</b>: answered time between Porch apps, from call history (the newest 100 calls, up to 90 days).</li>
              <li><b>LiveKit</b>: this calendar month against the free Build plan, whose allowances are hard caps: past one, LiveKit turns away new calls or translation until the 1st. Speech recognition is the translator&rsquo;s time with each person, at Gemini&rsquo;s rate. Read with a person&rsquo;s LiveKit sign-in, which lasts about 30 days.</li>
              <li>Voices and translation are counted from when this page was added. Anthropic bills separately.</li>
            </ul>
          </Help>
        </div>
        <div className="controls">
          <div className="seg" role="group" aria-label="Time range">
            {usagePresets.map(p => <Link key={p.key} href={`/costs?range=${p.key}`} scroll={false} aria-current={preset?.key === p.key ? "true" : undefined}>{p.short}</Link>)}
            <details className="custom" open={"error" in range && !!range.error}>
              <summary aria-current={"custom" in range ? "true" : undefined}>Custom</summary>
              <form key={`${fields.from} ${fields.to}`} className="custom-form" action="/costs" method="get" aria-label="Custom range">
                {"preset" in range && <input type="hidden" name="range" value={range.preset} />}
                <label className="field"><span>From</span><input type="date" name="from" required max={today} defaultValue={fields.from} /></label>
                <label className="field"><span>To</span><input type="date" name="to" required max={today} defaultValue={fields.to} /></label>
                <button type="submit" className="small">Show</button>
              </form>
            </details>
          </div>
          <span className="muted">{dates}</span>
        </div>
      </div>
      {"error" in range && range.error && <p className="error" role="alert">{range.error} Showing {preset?.label.toLowerCase()} instead.</p>}

      <div className="tiles">
        <section className="tile" aria-labelledby="tile-twilio">
          <h2 id="tile-twilio">Twilio</h2>
          {!twilio ? <p className="muted">Not set up</p> : isUnavailable(twilio) ? <p className="muted">{twilio.error}</p> : <>
            <p className="big">{money(twilio.total)}</p>
            <ul className="split">
              <li><span>Numbers</span><b>{money(twilio.numbers)}</b></li>
              <li><span>Calls</span><b>{money(twilio.calls)}</b></li>
              <li><span>Texts</span><b>{money(twilio.texts)}</b></li>
              <li><span>Voicemail</span><b>{money(twilio.voicemail)}</b></li>
              {twilio.other >= 0.005 && <li><span>Other</span><b>{money(twilio.other)}</b></li>}
            </ul>
          </>}
        </section>
        <section className="tile" aria-labelledby="tile-voices">
          <h2 id="tile-voices">ElevenLabs</h2>
          {!plan ? <p className="muted">Not set up</p> : isUnavailable(plan) ? <p className="muted">{plan.error}</p> : <>
            <p className="big">{number(plan.used)} <span className="of">of {number(plan.limit)}</span></p>
            {used !== undefined && meter(used, "the plan")}
            <p className="small muted">{plan.resetsAt ? `Characters · resets ${shortDay(plan.resetsAt)}` : "Characters this month"}</p>
          </>}
        </section>
        <section className="tile" aria-labelledby="tile-translation">
          <h2 id="tile-translation">Translation</h2>
          <p className="big">{minutes(translated.seconds)}</p>
          <ul className="split">
            <li><span>Sentences</span><b>{count(translated.sentences)}</b></li>
            <li><span>Calls</span><b>{count(translated.calls)}</b></li>
          </ul>
        </section>
        <section className="tile" aria-labelledby="tile-minutes">
          <h2 id="tile-minutes">Call minutes</h2>
          <p className="big">{minutes(appVoice + appVideo + (phoneSeconds ?? 0))}</p>
          <ul className="split">
            <li><span>App voice</span><b>{minutes(appVoice)}</b></li>
            <li><span>App video</span><b>{minutes(appVideo)}</b></li>
            <li><span>Phone</span><b>{phoneSeconds === undefined ? zero("—") : minutes(phoneSeconds)}</b></li>
          </ul>
        </section>
        <section className="tile wide" aria-labelledby="tile-livekit">
          <div className="widehead">
            <h2 id="tile-livekit">LiveKit · this month</h2>
            {month && <span className="small muted">Build plan · resets {utcMonthDay.format(new Date(month.resetsAt * 1000))}{month.pending ? ` · ${number(month.pending)} ${month.pending === 1 ? "session" : "sessions"} still to read` : ""}</span>}
            <a className="small" href="https://cloud.livekit.io/" target="_blank" rel="noreferrer">Dashboard ↗</a>
          </div>
          {!liveKit ? <p className="muted">Add LIVEKIT_SESSION_TOKEN to read LiveKit.</p>
            : "error" in liveKit ? <p className="muted">{liveKit.error}{liveKit.signIn && <> Run <code>lk cloud auth --user-auth</code> and update LIVEKIT_SESSION_TOKEN.</>}</p>
            : (
              <ul className="caps">
                {caps.map(c => (
                  <li key={c.label}>
                    <span className="k">{c.label}</span>
                    <span className="capnum"><b>{c.show(c.used)}{plus}</b> <span className="of">of {c.show(c.limit)}</span></span>
                    {meter(c.used / c.limit, c.label.toLowerCase())}
                  </li>
                ))}
              </ul>
            )}
        </section>
      </div>
      <p className="elsewhere muted">Billed elsewhere: <a href="https://console.anthropic.com/" target="_blank" rel="noreferrer">Anthropic ↗</a></p>

      <h2>By Porch</h2>
      {twilioByPorch && isUnavailable(twilioByPorch) && <p className="muted">{twilioByPorch.error}</p>}
      {byPorch?.partial && <p className="muted">Twilio has more calls or texts than Porch reads at once, so Twilio by Porch is a minimum.</p>}
      {byPorch?.numbersUnlisted && <p className="muted">Couldn&rsquo;t list Twilio&rsquo;s numbers, so a Porch set up by hand may show under Not on a Porch number.</p>}
      {listed.length ? (
        <div className="porch-list costs">
          <div className="porch-rows">
            <div className="cols porch-head" aria-hidden="true">
              <span>Porch for</span><span className="n">App calls</span><span className="n">Phone</span><span className="n">Translated</span><span className="n">Voices</span><span className="n">Twilio</span><span />
            </div>
            {listed.map(({ row, cost }) => {
              const twilioCost = twilioTotal(cost);
              return (
                <details key={row.id} id={`porch-${row.id}`} className="porch" open={opened === row.id}>
                  <summary className="cols">
                    <span title={row.id}><span className="name">{row.bedsideName}</span>
                      {row.invitationLabel && row.invitationLabel !== row.bedsideName && <span className="sub">{row.invitationLabel}</span>}</span>
                    <span className="n">{hidden("App calls")}{minutes(cost.app.voice + cost.app.video)}</span>
                    <span className="n">{hidden("Phone")}{cost.phone ? minutes(cost.phone.seconds) : zero("—")}</span>
                    <span className="n">{hidden("Translated")}{minutes(cost.translation.seconds)}</span>
                    <span className="n">{hidden("Voices")}{chars(voiceTotal(cost))}</span>
                    <span className="n">{hidden("Twilio")}{twilioCost === undefined ? zero("—") : twilioCost ? money(twilioCost) : zero("$0.00")}</span>
                    {chevron}
                  </summary>
                  <div className="panel">
                    <section>
                      <div className="block">
                        <h3>Twilio</h3>
                        {cost.phone && cost.texts ? (
                          <ul className="rows">
                            <li><span className="k">Calls</span><span className="muted">{minutes(cost.phone.seconds)}</span><span className="v">{money(cost.phone.price)}</span></li>
                            <li><span className="k">Texts</span><span className="muted">{count(cost.texts.count)}</span><span className="v">{money(cost.texts.price)}</span></li>
                          </ul>
                        ) : <p className="quiet">{byPorch ? "No Porch number on record." : "Not read."}</p>}
                      </div>
                      <div className="block">
                        <h3>Voice characters</h3>
                        <ul className="rows">
                          <li><span className="k">Translation</span><span /><span className="v">{count(cost.translation.characters)}</span></li>
                          <li><span className="k">Announcements</span><span /><span className="v">{count(cost.voices.announcements)}</span></li>
                          <li><span className="k">Texts</span><span /><span className="v">{count(cost.voices.texts)}</span></li>
                          <li><span className="k">Voicemail</span><span /><span className="v">{count(cost.voices.voicemail)}</span></li>
                        </ul>
                      </div>
                    </section>
                    <section>
                      <div className="block">
                        <h3>Translation</h3>
                        <ul className="rows">
                          <li><span className="k">Minutes</span><span /><span className="v">{count(Math.round(cost.translation.seconds / 60))}</span></li>
                          <li><span className="k">Sentences</span><span /><span className="v">{count(cost.translation.sentences)}</span></li>
                          <li><span className="k">Calls</span><span /><span className="v">{count(cost.translation.calls)}</span></li>
                        </ul>
                      </div>
                      <div className="block">
                        <h3>Longest calls</h3>
                        {cost.longest.length ? (
                          <ul className="rows">
                            {cost.longest.map(call => (
                              <li key={`${call.at}-${call.kind}`}><span className="k">{shortDay(call.at)}</span><span>{kinds[call.kind]}{call.translated ? ", translated" : ""}</span><span className="v">{length(call.seconds)}</span></li>
                            ))}
                          </ul>
                        ) : <p className="quiet">No answered calls in this range.</p>}
                      </div>
                    </section>
                  </div>
                </details>
              );
            })}
            {unmatched && (
              <div className="cols porch-other">
                <span className="muted">Not on a Porch number</span><span /><span className="n">{minutes(unmatched.seconds)}</span><span /><span /><span className="n">{money(unmatched.price)}</span><span />
              </div>
            )}
            {listed.length > 1 && (
              <div className="cols porch-total">
                <span>All Porches</span>
                <span className="n">{hidden("App calls")}{minutes(appVoice + appVideo)}</span>
                <span className="n">{hidden("Phone")}{phoneSeconds === undefined ? zero("—") : minutes(phoneSeconds)}</span>
                <span className="n">{hidden("Translated")}{minutes(translated.seconds)}</span>
                <span className="n">{hidden("Voices")}{chars(sumOf(porches, voiceTotal))}</span>
                <span className="n">{hidden("Twilio")}{byPorch ? money(sumOf(porches, p => twilioTotal(p) ?? 0) + byPorch.unmatched.price) : zero("—")}</span>
                <span />
              </div>
            )}
          </div>
        </div>
      ) : <p className="empty">No Porches yet.</p>}
    </>
  );
}
