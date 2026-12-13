import type { Metadata } from "next";
import Image from "next/image";
import Link from "next/link";
import PorchFace from "@/components/PorchFace";
import SiteFooter from "@/components/SiteFooter";
import SiteNav from "@/components/SiteNav";
import { WaitlistProvider } from "@/components/Waitlist";
import { Arrow, JoinSection, PilotButton } from "@/components/PilotJoin";
import { CallLog, Compare, DeviceIllustration, FounderNote, KeysCloseUp, SafetySection } from "./_home/parts";
import styles from "./_home/home.module.css";
import { clip } from "./features/clips";
import { AddPersonIcon, PhoneIcon, SmartphoneIcon, TabletIcon, TextIcon } from "./features/icons";
import WatchClip from "./features/WatchClip";
import { pageMetadata } from "@/lib/site-metadata";

export const metadata: Metadata = pageMetadata({
  path: "/",
  title: "One-button video calling for dementia and Parkinson’s | HelloPorch",
  description:
    "Use a compatible iPad or Android tablet and a big-button corded phone for one-button video calls and optional auto-answer for approved family calls.",
  shareTitle: "Video calling for people who struggle with phones",
  image: { url: "/og/home.jpg", alt: "HelloPorch: video calling for people who struggle with phones, beside Ethan’s mom on her first Porch call." },
});

// Who Porch is for and what it is, beside Mom's first real call; what's hard for them; who can call; and the pilot as
// the way to try it now, with the keypad we're designing and its waitlist after.
export default function Home() {
  return (
    <WaitlistProvider>
      <div className="page">
        <SiteNav />

        <header className={styles.splitHero}>
          <div className={styles.splitCopy}>
            <h1 className={`${styles.splitTitle} ${styles.splitTitleLong}`}>
              One button to <em>video call family.</em>
            </h1>
            <div className={styles.ledeGroup}>
              <p className={styles.splitLede}>
                The HelloPorch app pairs a compatible iPad or Android tablet with a big-button corded phone.
                Your loved one <strong>presses a photo button to start a video call.</strong>
              </p>
              <p className={styles.splitLede}>
                It’s made for people with dementia, Parkinson’s, or shaky hands. Porch can also answer calls from approved
                family members automatically while the tablet shows its clock.
              </p>
            </div>
            <div className={styles.heroActions}>
              <PilotButton size="lg" />
              <Link href="/features" className={styles.textLink}>
                See how one-button calling works <Arrow />
              </Link>
            </div>
          </div>
          <div className={styles.heroMedia}>
            <figure className={styles.momPhoto}>
              <Image
                src="/features/first-real-call.jpg"
                alt="Ethan's mom at her desk, holding the handset of a big-button phone, talking to her son on the tablet beside it."
                fill
                preload
                sizes="(max-width: 900px) 100vw, 460px"
              />
            </figure>
            <WatchClip clip={clip("first-real-call")} label="Watch my mom’s first real Porch call" />
          </div>
        </header>

        <section className={styles.devices} aria-labelledby="devices-title">
          <h2 id="devices-title" className={styles.centerTitle}>
            What you’ll need <em>for the pilot.</em>
          </h2>
          <p className={styles.centerBody}>You can use a compatible tablet your family already owns.</p>
          <div className={styles.devicesGrid}>
            <article>
              <span className={styles.moreIcon}>
                <TabletIcon />
              </span>
              <h3>Your tablet</h3>
              <p>
                Use a USB-C iPad with iPadOS 15 or later, or a compatible tablet with Android 15 or later.
                Check the <Link href="/pilot/android/tablets">Android tablet compatibility guide</Link>.
              </p>
            </article>
            <article>
              <span className={styles.moreIcon}>
                <PhoneIcon />
              </span>
              <h3>A big-button corded phone</h3>
              <p>
                Connect it with a Cell2Jack, a USB-C hub, and a USB-C charger and cables. HelloPorch provides an extra
                adapter for iPads.
              </p>
            </article>
            <article>
              <span className={styles.moreIcon}>
                <SmartphoneIcon />
              </span>
              <h3>Family phones</h3>
              <p>Family and friends use Porch on their iPhones or Android phones.</p>
            </article>
          </div>
          <Link href="/pilot" className={styles.textLink}>
            See the full pilot hardware checklist <Arrow />
          </Link>
        </section>

        <section className={styles.needs} aria-labelledby="needs-title">
          <h2 id="needs-title" className={styles.centerTitle}>
            What’s hard <em>for them?</em>
          </h2>
          <div className={styles.needsGrid}>
            <article className={styles.need}>
              <div className={styles.needArt}>
                <div style={{ zoom: 0.62 }}>
                  <KeysCloseUp />
                </div>
              </div>
              <p className={styles.needIf}>If their hands shake</p>
              <h3>Big buttons. No tiny screens.</h3>
              <p>A light tap or a firm press works just as well. No more trying to hit tiny buttons on a touchscreen.</p>
            </article>
            <article className={styles.need}>
              <div className={styles.needArt}>
                <div className="incoming" style={{ zoom: 0.8 }}>
                  <div className="incoming__screen">
                    <div className="incoming__face">
                      <PorchFace who="mike" size={58} />
                    </div>
                    <div className="incoming__title">Mike is calling</div>
                    <div className="incoming__pill">Answering automatically</div>
                  </div>
                </div>
              </div>
              <p className={styles.needIf}>If they have memory loss</p>
              <h3>Always in the same place.</h3>
              <p>
                Porch stays plugged in and ready to use. No lost phones, dead batteries, or remembering how to answer.
                Porch can do that for them.
              </p>
            </article>
            <article className={styles.need}>
              <div className={styles.needArt}>
                <div className={styles.langPills} aria-hidden="true">
                  <span lang="zh-Hans">普通话</span>
                  <span lang="zh-Hant-HK">廣東話</span>
                  <span lang="es">Español</span>
                  <span lang="tl">Tagalog</span>
                  <span lang="ko">한국어</span>
                  <span lang="he" dir="rtl">
                    עברית
                  </span>
                  <span lang="en">English</span>
                  <span data-soon>More soon</span>
                </div>
              </div>
              <p className={styles.needIf}>If English isn’t their first language</p>
              <h3>Speak their language.</h3>
              <p>
                Porch supports Mandarin, Cantonese, Spanish, Tagalog, Korean, and Hebrew, and can translate and read your text messages aloud in their
                language. More languages coming soon.
              </p>
            </article>
            <article className={styles.need}>
              <div className={styles.needArt}>
                <div style={{ zoom: 0.46 }}>
                  <CallLog compact />
                </div>
              </div>
              <p className={styles.needIf}>If you worry about scams</p>
              <h3>Only people you trust.</h3>
              <p>You decide who can reach your loved one. Unknown callers are blocked by default.</p>
            </article>
          </div>
        </section>

        <Compare />

        <SafetySection
          title={
            <>
              You choose <em>who gets through.</em>
            </>
          }
        >
          When the tablet shows its clock, Porch can answer calls automatically from people you’ve approved for drop-ins.
          It says who’s calling and counts down, giving your loved one time to stop the call before it connects.
        </SafetySection>

        <section className={styles.more} aria-labelledby="more-title">
          <h2 id="more-title" className={styles.centerTitle}>
            A few more things <em>it does.</em>
          </h2>
          <div className={styles.moreGrid}>
            <article>
              <span className={styles.moreIcon}>
                <TextIcon />
              </span>
              <h3>Messages that play themselves</h3>
              <p>
                Send your loved one a video or text message. When they sit down in front of Porch, it plays the video or
                reads the message aloud. No tapping or navigating required.
              </p>
            </article>
            <article>
              <span className={styles.moreIcon}>
                <AddPersonIcon />
              </span>
              <h3>Bring others into the call</h3>
              <p>
                Add a friend or family member to the conversation. You can even bring in a bank representative when they
                need to speak with your loved one directly.
              </p>
            </article>
            <article>
              <span className={styles.moreIcon}>
                <PhoneIcon />
              </span>
              <h3>Video first. Regular phone if needed.</h3>
              <p>Porch calls you on video first. If you don’t pick up, it automatically tries your regular phone instead.</p>
            </article>
          </div>
          <Link href="/features" className={styles.textLink}>
            Watch each one in action <Arrow />
          </Link>
        </section>

        <FounderNote />

        <section className={styles.next} aria-labelledby="next-title">
          <p className={styles.kicker}>What we’re building next</p>
          <h2 id="next-title" className={styles.centerTitle}>
            Our own <em>keypad.</em>
          </h2>
          <p className={styles.centerBody}>
            Photo buttons for the people they call most, and a red button that calls everyone on their list until
            someone picks up.
          </p>
        </section>
        <DeviceIllustration tag="In design" />

        <JoinSection />

        <SiteFooter />
      </div>
    </WaitlistProvider>
  );
}
