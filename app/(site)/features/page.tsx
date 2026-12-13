import type { Metadata } from "next";
import Image from "next/image";
import Link from "next/link";
import SiteNav from "@/components/SiteNav";
import SiteFooter from "@/components/SiteFooter";
import StoryVideo from "@/components/StoryVideo";
import { JoinSection, PilotButton } from "@/components/PilotJoin";
import { WaitlistProvider } from "@/components/Waitlist";
import { pageMetadata } from "@/lib/site-metadata";
import FeatureTabs from "./FeatureTabs";
import { accessibility, calling, clip, safety, translation, type Clip, type Screenshot } from "./clips";
import styles from "./features.module.css";
import Story from "./Story";
import story from "./story.module.css";
import WatchClip from "./WatchClip";

export const metadata: Metadata = pageMetadata({
  path: "/features",
  title: "How one-button video calling works for seniors | HelloPorch",
  description:
    "See how HelloPorch helps people with dementia or Parkinson’s video call family with one photo button. Check which tablets and hardware work in the pilot.",
  shareTitle: "Video calls, at the press of a button.",
  image: { url: "/og/features.jpg", alt: "HelloPorch: Video calls, at the press of a button. Beside the Porch prototype, a tablet and a big-button phone." },
});

export default function FeaturesPage() {
  return (
    <WaitlistProvider>
      <div className="page">
        <SiteNav current="features" />

        <main>
          <header className={story.hero}>
            <div className={story.heroCopy}>
              <h1 className={story.title}>
                One-button video calling <em>for seniors.</em>
              </h1>
              <div className={story.lede}>
                <p>
                  HelloPorch runs on your compatible iPad or Android tablet, paired with a big-button corded phone.
                  Your loved one <strong>presses a photo button to start a video call.</strong>
                </p>
                <p>
                  Family members call from the Porch app on iPhone or Android. With drop-ins enabled, Porch can answer
                  approved calls automatically while the tablet shows its clock.
                </p>
              </div>
              <ul className={story.forList} aria-label="Who Porch is for">
                <li>Parkinson’s &amp; limited dexterity</li>
                <li>Dementia &amp; memory loss</li>
                <li>Anyone who struggles with phones</li>
              </ul>
              <div className={story.heroActions}>
                <PilotButton size="lg" />
              </div>
            </div>
            <div className={story.heroMedia}>
              <figure className={story.heroPhoto}>
                <Image
                  src="/pilot/setup.jpg"
                  alt="Porch on a wooden table: a tablet on a stand showing a large clock and a Call someone button, beside a white corded phone whose big buttons each carry a family photo."
                  fill
                  preload
                  sizes="(max-width: 900px) min(100vw, 480px), 520px"
                />
                <figcaption className={story.callouts}>
                  <span className={story.callout} style={{ right: "4%", top: "16%" }}>
                    Your tablet, running Porch
                  </span>
                  <span className={story.callout} style={{ left: "6%", top: "86%" }}>
                    Big-button phone with family photos
                  </span>
                </figcaption>
              </figure>
              <WatchClip clip={clip("first-real-call")} label="Watch Mom’s first real call" />
            </div>
          </header>

          <section className={styles.pilotSetup} aria-labelledby="pilot-setup-title">
            <h2 id="pilot-setup-title">What you’ll need for the pilot</h2>
            <p>
              Use an iPad with USB-C and iPadOS 15 or later. If you use Android, the tablet needs Android 15 or later and
              must be able to charge while connected to the phone. Check the{" "}
              <Link href="/pilot/android/tablets">Android tablet compatibility guide</Link> for models and a quick test.
            </p>
            <p>
              You’ll also need a big-button corded phone, a Cell2Jack, a USB-C hub, and a USB-C charger and cables.
              HelloPorch provides an extra adapter for iPads. See the <Link href="/pilot">full pilot hardware checklist</Link>.
            </p>
            <p><Link href="/video-calling-for-dementia">Compare video calling options for a parent with dementia</Link>.</p>
          </section>

          <Story />

          <section id="clips" className={styles.library} aria-labelledby="clips-title">
            <div className={styles.libraryHead}>
              <h2 id="clips-title" className={styles.libraryTitle}>
                See it for <em>yourself.</em>
              </h2>
              <p className={styles.lede}>
                These are real clips from the Porch prototype, including my mom’s first call and some of the key features we’ve
                built since.
              </p>
            </div>

            <FeatureTabs
              tabs={[
                {
                  id: "calling",
                  label: "Calling",
                  content: <Clips clips={calling} />,
                },
                { id: "translation", label: "Translation", content: <Clips clips={translation} /> },
                { id: "accessibility", label: "Accessibility", content: <Clips clips={accessibility} /> },
                { id: "safety", label: "Safety", content: <Screenshots shots={safety} /> },
              ]}
            />
          </section>

          <JoinSection />
        </main>

        <SiteFooter />
      </div>
    </WaitlistProvider>
  );
}

// A widescreen film is much shorter than the portrait clips, so beside them its card would stretch to their height.
// It gets a row of its own after them instead, where the card is only as tall as what's in it.
function Clips({ clips }: { clips: Clip[] }) {
  const portrait = clips.filter((clip) => !clip.landscape);
  const landscape = clips.filter((clip) => clip.landscape);
  return (
    <div className={styles.clipRows}>
      <ClipRow clips={portrait} />
      {landscape.length > 0 ? <ClipRow clips={landscape} /> : null}
    </div>
  );
}

function ClipRow({ clips }: { clips: Clip[] }) {
  return (
    <div className={styles.clips}>
      {clips.map((clip) => (
        <article key={clip.id} id={clip.id} className={styles.clip} aria-labelledby={`${clip.id}-title`}>
          <StoryVideo
            src={clip.src}
            poster={clip.poster}
            title={clip.title}
            width={clip.landscape ? 1920 : 1080}
            height={clip.landscape ? 1080 : 1920}
            className={clip.landscape ? `${styles.player} ${styles.landscape}` : styles.player}
          />
          <div className={styles.clipCopy}>
            <p className={styles.duration}>{clip.duration}</p>
            <h2 id={`${clip.id}-title`}>{clip.title}</h2>
            <p>{clip.description}</p>
          </div>
        </article>
      ))}
    </div>
  );
}

function Screenshots({ shots }: { shots: Screenshot[] }) {
  return (
    <div className={styles.clips}>
      {shots.map((shot) => (
        <article key={shot.id} id={shot.id} className={`${styles.clip} ${styles.textFirst}`} aria-labelledby={`${shot.id}-title`}>
          <div className={styles.clipCopy}>
            <p className={styles.duration}>{shot.label}</p>
            <h2 id={`${shot.id}-title`}>{shot.title}</h2>
            <p>{shot.description}</p>
          </div>
          <Image
            src={shot.image}
            alt={shot.alt}
            width={1080}
            height={1200}
            sizes="(max-width: 900px) min(100vw, 440px), 400px"
            className={styles.screenshot}
          />
        </article>
      ))}
    </div>
  );
}
