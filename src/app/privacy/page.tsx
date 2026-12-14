import type { Metadata } from "next";
import { PublicPage } from "@/components/public/public-page";

export const metadata: Metadata = {
  title: "K&H · מדיניות פרטיות",
  description: "איזה מידע האפליקציה K&H שומרת, למה ומי יכול לראות אותו.",
};

export default function PrivacyPage() {
  return (
    <PublicPage title="מדיניות פרטיות" updated="8 בדצמבר 2026">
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
        <h2>איך המידע נאסף ולמה הוא משמש</h2>
        <ul>
          <li>מידע שאתה מזין או מצלם באפליקציה, כדי להציג אותו לך (ולבני הבית, במידע משותף) ולסנכרן אותו בין המכשירים.</li>
          <li>נתוני Apple Health נקראים מהמכשיר רק אחרי אישורך, כדי להציג פעילות ולחשב תובנות.</li>
          <li>אסימון ההתראות נאסף מהמכשיר כדי לשלוח תזכורות והודעות שביקשת.</li>
          <li>דיווחים על תוכן וחסימות נשמרים כדי לטפל בתוכן פוגעני.</li>
        </ul>
      </section>
      <section>
        <h2>שיתוף עם שירותי AI חיצוניים</h2>
        <p>
          חלק מהתכונות שולחות מידע אישי לשירות AI של חברה חיצונית. באפליקציית האייפון, בפתיחה הראשונה אחרי ההתקנה (וגם אחרי התקנה
          מחדש), ובאתר לפני השימוש הראשון, מוצג מה נשלח ולמי, ושום דבר לא נשלח בלי שאישרת. אפשר לשנות את הבחירה בכל עת בהגדרות, וכשהאישור
          כבוי לא נשלח דבר.
        </p>
        <ul>
          <li>
            <strong>ניתוח ארוחות והמאמן האישי: Cloudflare, Inc. (שירות Cloudflare Workers AI).</strong> נשלחים תמונה או תיאור של
            ארוחה שבחרת לנתח, ההודעות שלך למאמן, ולשאלות המאמן ובניית תוכנית האימונים גם נתוני היומן הרלוונטיים: ארוחות, יעדים, אימונים,
            משקל, גיל ונתוני פעילות מ־Apple Health (צעדים, קלוריות, דופק, שינה). המידע משמש רק להפקת התשובה, ו־Cloudflare אינה
            משתמשת בו לאימון מודלים.
          </li>
          <li>
            <strong>ניתוח ארוחות: Google LLC (שירות Gemini API).</strong> רק אם אישרת זאת, נשלחים ל־Google תמונת הארוחה או התיאור
            שכתבת לה, בלי נתוני יומן או פעילות. Google מנתחת את הארוחה קודם, ו־Cloudflare משמשת כגיבוי. Google מעבדת אותם לפי תנאי Gemini API, ובשירות
            החינמי עשויה להשתמש בהם גם לשיפור המוצרים שלה. אפשר לכבות זאת בהגדרות.
          </li>
          <li>
            <strong>העוזר של הבית: Google LLC (שירות Gemini API).</strong> נשלחים ההודעה שכתבת לעוזר ותמונה אם צירפת, יחד עם מידע
            הבית שהעוזר צריך כדי לענות: שמות בני הבית, משימות, רשימות קניות, מטלות, אירועים בלוח השנה והערות משפחתיות. Google מעבדת את
            המידע לפי תנאי Gemini API, ובשירות החינמי עשויה להשתמש בו גם לשיפור המוצרים שלה.
          </li>
          <li>לא נשלחים לשירותי AI קוד PIN, סיסמאות או פרטי חשבון, והמידע לא משמש לפרסום.</li>
          <li>
            שיתוף תמונות ארוחות לשיפור זיהוי המזון הוא אפשרות נפרדת, כבויה כברירת מחדל, ונשמר רק בשרת שלנו.
          </li>
        </ul>
      </section>
      <section>
        <h2>שירותים חיצוניים נוספים</h2>
        <ul>
          <li>המידע נשמר אצל Supabase (אחסון ושרת), עם הרשאות לפי משתמש.</li>
          <li>חיפוש מוצרים לפי ברקוד שולח רק את מספר הברקוד או שם המוצר למאגר הציבורי Open Food Facts. לא נשלח מידע אישי.</li>
          <li>התראות נשלחות דרך שירות ההתראות של Apple.</li>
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
          in the app and for the coach&apos;s insights. Data is collected when you enter or photograph it in the app, from Apple Health with your
          permission, and from your device for notifications; it is used to run the app&apos;s features for you and your household.
          Some features share personal data with third-party AI services, only after the app shows you what is sent and to whom and
          you agree: meal analysis and the coach send meal photos or descriptions, your coach messages and the relevant diary and
          activity data (meals, goals, workouts, weight, age, steps, heart rate, sleep) to Cloudflare, Inc. (Cloudflare Workers AI),
          which does not use it to train models; if you allow it, a meal&apos;s photo or description, and nothing else, is sent to
          Google LLC (Gemini API), which analyses it first, with Cloudflare as the backup; the household assistant sends your message, any attached photo and the household
          context it needs (member names, tasks, lists, chores, events, family notes) to Google LLC (Gemini API), which processes it
          under the Gemini API terms and, on the free tier, may use it to improve its products. PINs, passwords and account details
          are never sent, and nothing is used for ads. You can withdraw either consent at any time in Settings. Barcode lookups send
          only the barcode or product name to Open Food Facts. Data is stored on Supabase with per-user access rules and sent only over encrypted connections. You can
          delete entries at any time in the app; to delete all of your data, use the support page.
        </p>
      </section>
    </PublicPage>
  );
}
