import type { Metadata } from "next";
import SiteNav from "@/components/SiteNav";
import SiteFooter from "@/components/SiteFooter";
import { JoinSection } from "@/components/PilotJoin";
import { WaitlistProvider } from "@/components/Waitlist";
import { pageMetadata } from "@/lib/site-metadata";
import { testimonials } from "./testimonials";
import styles from "./testimonials.module.css";

export const metadata: Metadata = pageMetadata({
  path: "/testimonials",
  title: "Testimonials | HelloPorch",
  description: "Families using HelloPorch describe what one-button video calling has changed for their loved ones.",
  shareTitle: "What families say about HelloPorch",
  image: { url: "/og/home.jpg", alt: "HelloPorch: video calling for people who struggle with phones, beside Ethan’s mom on her first Porch call." },
});

export default function TestimonialsPage() {
  return (
    <WaitlistProvider>
      <div className="page">
        <SiteNav current="testimonials" />

        <main>
          <header className={styles.hero}>
            <h1 className={styles.title}>
              In their own <em>words.</em>
            </h1>
          </header>

          <section className={styles.list} aria-label="Testimonials">
            {testimonials.map((t) => (
              <figure key={t.id} id={t.id} className={styles.card}>
                <span className={styles.mark} aria-hidden="true">
                  “
                </span>
                <blockquote>
                  {t.paragraphs.map((p) => (
                    <p key={p}>{p}</p>
                  ))}
                </blockquote>
                <figcaption>
                  {t.name} · {t.place}
                </figcaption>
              </figure>
            ))}
          </section>

          <JoinSection />
        </main>

        <SiteFooter />
      </div>
    </WaitlistProvider>
  );
}
