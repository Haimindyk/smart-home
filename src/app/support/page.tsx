import type { Metadata } from "next";
import Link from "next/link";
import { PublicPage } from "@/components/public/public-page";

export const metadata: Metadata = {
  title: "K&H · תמיכה",
  description: "עזרה באפליקציה K&H: התחברות, Apple Health, התראות ומשוב.",
};

export default function SupportPage() {
  return (
    <PublicPage title="תמיכה">
      <section>
        <h2>התחברות</h2>
        <p>כל בן בית נכנס עם קוד אישי בן 4 ספרות. שכחת את הקוד? בקש ממנהל הבית להגדיר לך קוד חדש.</p>
      </section>
      <section>
        <h2>Apple Health</h2>
        <p>
          במסך הפעילות לוחצים &quot;חיבור ל־Apple Health&quot; ומאשרים. מאז הנתונים נקראים אוטומטית. כדי לשנות הרשאות: הגדרות ← בריאות ←
          גישה לנתונים ← K&amp;H.
        </p>
      </section>
      <section>
        <h2>התראות</h2>
        <p>בהגדרות האפליקציה בוחרים על מה לקבל התראות. אם לא מגיעות התראות, בדוק בהגדרות ← עדכונים ← K&amp;H שההתראות מופעלות.</p>
      </section>
      <section>
        <h2>משוב ודיווח על תקלה</h2>
        <p>
          בגרסת TestFlight: מצלמים מסך באפליקציה ובוחרים &quot;שיתוף משוב בגרסת בטא&quot;, או פותחים את TestFlight ← K&amp;H ← שליחת משוב.
          ההודעה מגיעה ישירות אלינו.
        </p>
      </section>
      <section>
        <p>
          <Link href="/privacy" className="underline">
            מדיניות הפרטיות
          </Link>
        </p>
      </section>
      <section lang="en" dir="ltr">
        <h2>In English</h2>
        <p>
          Each household member signs in with a personal 4-digit code (ask the household admin for a new one). Connect Apple Health from
          the Activity screen; permissions can be changed in Settings › Health › Data Access › K&amp;H. To report a problem, take a
          screenshot in the app and choose &quot;Share Beta Feedback&quot;, or send feedback from the TestFlight app.
        </p>
      </section>
    </PublicPage>
  );
}
