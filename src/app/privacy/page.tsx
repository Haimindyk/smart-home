import type { Metadata } from "next";
import { PublicPage } from "@/components/public/public-page";

export const metadata: Metadata = {
  title: "K&H · מדיניות פרטיות",
  description: "איזה מידע האפליקציה K&H שומרת, למה ומי יכול לראות אותו.",
};

export default function PrivacyPage() {
  return (
    <PublicPage title="מדיניות פרטיות" updated="3 בדצמבר 2026">
      <section>
        <p>
          K&amp;H היא אפליקציה פרטית לניהול הבית של משפחה אחת: משימות, קניות, מטלות, לוח שנה, ומרחב אישי לבריאות (תזונה, אימונים
          ופעילות). אין בה פרסומות, אין מעקב בין אפליקציות ואתרים, ואיננו מוכרים מידע לאף אחד.
        </p>
      </section>
      <section>
        <h2>איזה מידע נשמר</h2>
        <ul>
          <li>מידע הבית שבני הבית מזינים: משימות, רשימות קניות, מטלות, אירועים, הערות, תמונות וקבצים מצורפים.</li>
          <li>מידע בריאות שאתה מזין: ארוחות ותמונות ארוחות, יעדים, משקל, מים ואימונים.</li>
          <li>
            נתונים מ־Apple Health, רק אחרי שאישרת זאת במכשיר: צעדים, קלוריות פעילות, דופק, שינה ואימונים. הם משמשים להצגה באפליקציה
            ולתובנות של המאמן האישי בלבד, ואינם משמשים לפרסום.
          </li>
          <li>אסימון התראות של המכשיר, כדי לשלוח לך התראות שביקשת.</li>
        </ul>
      </section>
      <section>
        <h2>מי רואה את המידע</h2>
        <p>
          מידע הבית משותף לבני הבית בלבד. מידע הבריאות הוא אישי: רק אתה רואה אותו, אלא אם בחרת לשתף את היומן עם המאמן. המידע נשמר בשרת
          מאובטח (Supabase) עם הרשאות לפי משתמש, ומועבר רק בחיבור מוצפן.
        </p>
      </section>
      <section>
        <h2>שירותים חיצוניים</h2>
        <ul>
          <li>
            ניתוח ארוחות, המאמן האישי והעוזר החכם משתמשים ב־Google Gemini, רק אחרי שאישרת זאת באפליקציה. נשלח רק מה שנדרש לבקשה
            (למשל תמונת הארוחה או השאלה).
          </li>
          <li>חיפוש מוצרים לפי ברקוד משתמש במאגרים ציבוריים (Open Food Facts, USDA). לא נשלח מידע אישי.</li>
        </ul>
      </section>
      <section>
        <h2>שליטה ומחיקה</h2>
        <p>
          אפשר למחוק ארוחות, אימונים ופריטים בכל עת מתוך האפליקציה, ולנתק את Apple Health בהגדרות המכשיר. למחיקת כל המידע שלך פנה
          למנהל הבית או דרך עמוד התמיכה.
        </p>
      </section>
      <section lang="en" dir="ltr">
        <h2>In English</h2>
        <p>
          K&amp;H is a private app for one family&apos;s household and personal wellness. It has no ads and no cross-app tracking, and
          no data is sold. Household data is shared only with the members of the household; health data, including Apple Health data
          (steps, active energy, heart rate, sleep, workouts) read only with your permission, is private to you and is used only to show it
          in the app and for the coach&apos;s insights. AI features (meal analysis, coach, assistant) use Google Gemini only after you
          agree in the app. Data is stored on Supabase with per-user access rules and sent only over encrypted connections. You can
          delete entries at any time in the app; to delete all of your data, use the support page.
        </p>
      </section>
    </PublicPage>
  );
}
