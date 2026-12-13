import type { Metadata } from "next";
import Link from "next/link";
import { Arrow, PilotButton } from "@/components/PilotJoin";
import SiteFooter from "@/components/SiteFooter";
import SiteNav from "@/components/SiteNav";
import StoryVideo from "@/components/StoryVideo";
import { pageMetadata } from "@/lib/site-metadata";
import { clip } from "../features/clips";
import styles from "./comparison.module.css";

export const metadata: Metadata = pageMetadata({
  path: "/video-calling-for-dementia",
  title: "How to video call a parent with dementia | HelloPorch",
  description:
    "Compare HelloPorch, FaceTime, GrandPad, ViewClix, and One Button Call by what your parent needs to do to make and answer a video call.",
  image: { url: "/og/features.jpg", alt: "A HelloPorch tablet beside a big-button corded phone with photos on its keys." },
});

const options = [
  {
    name: "HelloPorch",
    source: "/pilot",
    setup: "A compatible iPad or Android tablet, a big-button corded phone, and adapters.",
    cost: "Invite-only pilot. Families provide most of the hardware.",
    start: "Press the photo button you set up for a video call to that person.",
    answer: "Yes, for approved video drop-ins while the tablet shows its clock.",
  },
  {
    name: "FaceTime on iPad",
    source: "https://support.apple.com/en-us/guide/ipad/ipad3287d76b/ipados",
    setup: "An iPad, an Apple Account, and an internet connection.",
    cost: "No separate FaceTime subscription.",
    start: "Open FaceTime and choose a contact, or ask Siri to call them.",
    answer: "Yes, through the iPad’s Auto-Answer Calls accessibility setting.",
  },
  {
    name: "GrandPad",
    source: "https://www.grandpad.net/tablet-features/call",
    setup: "A dedicated GrandPad tablet. The Basic plan uses Wi-Fi. Higher plans include cellular data.",
    cost: "The tablet is $349 before taxes and fees. Plans start at $25/month.",
    priceSource: "https://www.grandpad.net/shop/grandpad-tablet",
    start: "Tap Call, find the person, then choose Video Call.",
    answer: "Auto-answer is unconfirmed in GrandPad’s published calling guide.",
  },
  {
    name: "ViewClix",
    source: "https://viewclix.com/faq/",
    setup: "A dedicated ViewClix frame, an internet connection, and a Premier membership for video calls.",
    cost: "Frames start at $199. Premier is $9.95/month.",
    start: "Family starts the call. Your parent can request a callback with Call-Me.",
    answer: "Yes, for incoming video calls when the frame’s auto-answer is enabled.",
  },
  {
    name: "One Button Call",
    source: "https://onebuttoncall.com/features/video-calling",
    setup: "A compatible iPad, Android tablet, or Windows tablet you already own.",
    cost: "$25/month or $225/year after the trial.",
    priceSource: "https://onebuttoncall.com/pricing",
    start: "Tap Call on the screen and choose a person.",
    answer: "Yes, for approved family members.",
  },
] as const;

const firstCall = clip("first-real-call");

export default function CaregiverComparisonPage() {
  return (
    <div className="page">
      <SiteNav />
      <main className={styles.main}>
        <header className={styles.hero}>
          <div className={styles.heroCopy}>
            <h1>How to video call a parent <em>with dementia.</em></h1>
            <p>
              Start with what your parent can comfortably do. If they already use FaceTime, try their familiar iPad.
              If a real button is easier than a touchscreen, HelloPorch lets them press a photo to call you. If
              family usually starts the call, a frame like ViewClix can answer automatically.
            </p>
            <a className={styles.actionLink} href="#compare">Compare five options <Arrow /></a>
          </div>
          <figure className={styles.demo}>
            <StoryVideo
              src={firstCall.src}
              poster={firstCall.poster}
              title={firstCall.title}
              width={1080}
              height={1920}
              className={styles.video}
            />
            <figcaption>
              <strong>Mom’s first real Porch call</strong>
              <p>She pressed my brother’s photo on the corded phone. When he picked up, she could see him on the tablet.</p>
              <details className={styles.walkthrough}>
                <summary>Read the visual walkthrough</summary>
                <ul>
                  <li><strong>0:00</strong> Mom sits at her desk holding the corded handset.</li>
                  <li><strong>0:05</strong> She reaches for my brother’s photo and presses the button.</li>
                  <li><strong>0:12</strong> His picture appears on the tablet while she waits.</li>
                  <li><strong>0:20</strong> The tablet switches to his live video when he picks up.</li>
                </ul>
              </details>
            </figcaption>
          </figure>
        </header>

        <section id="compare" className={styles.section} aria-labelledby="compare-title">
          <div className={styles.sectionIntro}>
            <h2 id="compare-title">What does your parent need to do?</h2>
            <p>
              We make HelloPorch. We checked the other products against their published instructions and U.S. pricing
              on <time dateTime="2026-12-13">December 13, 2026</time>.
            </p>
          </div>
          <p className={styles.scrollHint}>Scroll the table to compare how calls start and answer.</p>
          <div className={styles.tableScroll} role="region" aria-labelledby="compare-title" tabIndex={0}>
            <table className={styles.table}>
              <thead>
                <tr>
                  <th scope="col">Option</th>
                  <th scope="col">Setup and cost</th>
                  <th scope="col">How your parent calls you</th>
                  <th scope="col">Can it answer automatically?</th>
                </tr>
              </thead>
              <tbody>
                {options.map((option) => (
                  <tr key={option.name}>
                    <th scope="row">
                      <Link href={option.source}>{option.name}</Link>
                    </th>
                    <td>
                      <p>{option.setup}</p>
                      <p className={styles.cost}>
                        {"priceSource" in option ? <a href={option.priceSource}>{option.cost}</a> : option.cost}
                      </p>
                    </td>
                    <td>{option.start}</td>
                    <td>{option.answer}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>

        <section className={`${styles.section} ${styles.trySection}`} aria-labelledby="try-title">
          <div className={styles.sectionIntro}>
            <h2 id="try-title">Try one outgoing call and one incoming call.</h2>
            <p>Set up the device where your parent usually sits. Then try both directions together.</p>
          </div>
          <ol className={styles.steps}>
            <li>Ask your parent to call you without pointing at the controls. See whether they can find and press the right button.</li>
            <li>Call them from another room. Check that they can recognize who’s calling, hear you, and end the call.</li>
            <li>If you’ll use auto-answer, agree on who can call and when. Show your parent how to stop a call.</li>
          </ol>
        </section>

        <section className={styles.pilot} aria-labelledby="pilot-title">
          <div className={styles.sectionIntro}>
            <h2 id="pilot-title">Try Porch with a tablet you have.</h2>
            <p>
              The pilot uses a compatible iPad or Android tablet and a big-button corded phone. The{" "}
              <Link href="/pilot">pilot hardware checklist</Link> covers the adapters, and the{" "}
              <Link href="/pilot/android/tablets">Android tablet compatibility guide</Link> explains which models work.
            </p>
          </div>
          <PilotButton />
        </section>
      </main>
      <SiteFooter />
    </div>
  );
}
