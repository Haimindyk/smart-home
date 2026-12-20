// Generated from ios/Core/Sources/WellnessCore/ShoppingAisles.swift (the same departments and words), so the web
// list groups items exactly like the iPhone's supermarket mode. Edit the Swift file and regenerate together.

export type Aisle = { id: string; name: string; emoji: string };
export const AISLES: Aisle[] = [{"id": "produce", "name": "ירקות ופירות", "emoji": "🥬"}, {"id": "bakery", "name": "לחם ומאפים", "emoji": "🍞"}, {"id": "dairy", "name": "חלב וביצים", "emoji": "🥛"}, {"id": "meat", "name": "בשר ודגים", "emoji": "🍗"}, {"id": "pantry", "name": "מזווה", "emoji": "🥫"}, {"id": "drinks", "name": "שתייה", "emoji": "🥤"}, {"id": "frozen", "name": "קפואים", "emoji": "🧊"}, {"id": "cleaning", "name": "ניקיון ובית", "emoji": "🧽"}, {"id": "care", "name": "טיפוח ופארם", "emoji": "🧴"}, {"id": "other", "name": "שונות", "emoji": "🛒"}];
const OTHER = AISLES[AISLES.length - 1];
const PHRASES: [string, string][] = [["סבון כלים", "cleaning"], ["נוזל כלים", "cleaning"], ["אבקת כביסה", "cleaning"], ["ג׳ל כביסה", "cleaning"], ["נייר טואלט", "cleaning"], ["מגבות נייר", "cleaning"], ["נייר כסף", "cleaning"], ["נייר אפייה", "cleaning"], ["שקיות זבל", "cleaning"], ["נוזל רצפות", "cleaning"], ["מרכך שיער", "care"], ["משחת שיניים", "care"], ["מברשת שיניים", "care"], ["צמר גפן", "care"], ["קרם הגנה", "care"], ["חמאת בוטנים", "pantry"], ["סודה לשתייה", "pantry"], ["רוטב עגבניות", "pantry"], ["רסק עגבניות", "pantry"], ["שמן זית", "pantry"], ["תירס שימורים", "pantry"], ["שיבולת שועל", "pantry"], ["אבקת אפייה", "pantry"], ["פירורי לחם", "pantry"], ["ירקות קפואים", "frozen"], ["תפוחי אדמה", "produce"], ["חזה עוף", "meat"], ["בשר טחון", "meat"], ["toilet paper", "cleaning"], ["paper towels", "cleaning"], ["dish soap", "cleaning"], ["ice cream", "frozen"]];
const WORDS: [string, string[]][] = [["care", ["שמפו", "סבון", "דאודורנט", "קרם", "תחבושות", "טמפונים", "חיתולים", "מגבונים", "גילוח", "סכיני", "אקמול", "נורופן", "ויטמין", "פלסטר", "מסיר", "בושם", "מטרנה", "סימילאק", "shampoo", "soap", "deodorant", "diapers", "toothpaste", "razor", "vitamins"]], ["cleaning", ["אקונומיקה", "מרכך", "ספוג", "ספוגים", "שקיות", "שקית", "אלומיניום", "ניילון", "מטליות", "מטלית", "מטהר", "כביסה", "טבליות", "סנו", "נרות", "סוללות", "מנקה", "אשפה", "מפיות", "צלחות", "כוסות", "חד-פעמי", "bleach", "detergent", "sponge", "trash", "batteries", "napkins", "foil"]], ["frozen", ["קפוא", "קפואה", "קפואים", "קפואות", "גלידה", "שלגון", "שלגונים", "בורקס", "מלאווח", "ג׳חנון", "פיצה", "אדממה", "frozen", "popsicle"]], ["drinks", ["מים", "סודה", "קולה", "מיץ", "בירה", "יין", "משקה", "משקאות", "תירוש", "ספרייט", "פאנטה", "לימונדה", "פטל", "וודקה", "ערק", "water", "soda", "cola", "juice", "beer", "wine"]], ["pantry", ["אורז", "פסטה", "ספגטי", "קמח", "סוכר", "מלח", "שמן", "קטשופ", "מיונז", "חרדל", "חומוס", "טחינה", "שימורים", "טונה", "תירס", "פתיתים", "קוסקוס", "עדשים", "שעועית", "ריבה", "דבש", "ממרח", "שוקולד", "קפה", "תה", "דגני", "קורנפלקס", "גרנולה", "תבלין", "תבלינים", "פפריקה", "כמון", "כורכום", "פלפל שחור", "רוטב", "חומץ", "שמרים", "אגוזים", "אגוזי", "שקדים", "צימוקים", "קרקרים", "ביסלי", "במבה", "חטיף", "חטיפים", "עוגיות", "פריכיות", "ופלים", "בייגלה", "זיתים", "מלפפון חמוץ", "חמוצים", "נס", "rice", "pasta", "flour", "sugar", "salt", "oil", "ketchup", "tuna", "coffee", "tea", "cereal", "chocolate", "snacks", "cookies", "spices", "beans"]], ["dairy", ["חלב", "גבינה", "גבינות", "גבינת", "יוגורט", "יוגורטים", "לבן", "שמנת", "חמאה", "ביצים", "ביצה", "קוטג׳", "קוטג", "מעדן", "מעדנים", "לאבנה", "מוצרלה", "בולגרית", "פטה", "צפתית", "שוקו", "אשל", "גיל", "פודינג", "מילקי", "ריקוטה", "פרמזן", "צהובה", "milk", "cheese", "yogurt", "butter", "eggs", "cream"]], ["meat", ["עוף", "בשר", "שניצל", "שניצלים", "כרעיים", "פרגית", "פרגיות", "טחון", "סטייק", "נקניק", "נקניקיות", "קבב", "המבורגר", "דג", "דגים", "סלמון", "אמנון", "דניס", "הודו", "כבד", "שוקיים", "כנפיים", "אנטריקוט", "פסטרמה", "chicken", "beef", "meat", "steak", "fish", "salmon", "sausages", "turkey"]], ["bakery", ["לחם", "לחמניות", "לחמנייה", "פיתה", "פיתות", "חלה", "חלות", "בגט", "באגט", "טורטיה", "טורטיות", "עוגה", "מאפה", "מאפים", "קרואסון", "קרואסונים", "רוגלך", "בייגל", "לאפה", "bread", "buns", "pita", "bagel", "cake", "croissant"]], ["produce", ["עגבניה", "עגבנייה", "עגבניות", "עגבניות שרי", "מלפפון", "מלפפונים", "חסה", "בצל", "שום", "תפוח", "תפוחים", "בננה", "בננות", "אבוקדו", "לימון", "לימונים", "גזר", "פלפל", "פלפלים", "תפוז", "תפוזים", "ענבים", "אבטיח", "מלון", "תות", "תותים", "פטרוזיליה", "כוסברה", "שמיר", "נענע", "קישוא", "קישואים", "חציל", "חצילים", "ברוקולי", "כרובית", "כרוב", "פטריות", "בטטה", "בטטות", "אפרסק", "אפרסקים", "אגס", "אגסים", "מנגו", "קיווי", "רימון", "סלק", "צנון", "ירקות", "פירות", "תמרים", "שזיפים", "קלמנטינות", "אפרסמון", "ג׳ינג׳ר", "בצלים", "סלרי", "tomatoes", "cucumbers", "lettuce", "onions", "garlic", "apples", "bananas", "avocado", "lemons", "carrots", "peppers", "fruit", "vegetables", "potatoes", "herbs"]]];

/** Lowercased, without niqqud, quotes or punctuation, words split by single spaces. */
export function foldName(text: string): string {
  return text
    .normalize("NFKD")
    .toLowerCase()
    .replace(/\p{Mn}/gu, "")
    .replace(/[׳'"״`’]/g, "")
    .replace(/[^\p{L}\p{N}]+/gu, " ")
    .trim();
}

function matches(word: string, stem: string): boolean {
  const candidates = [word];
  if (word.length > 3 && (word.startsWith("ה") || word.startsWith("ו"))) candidates.push(word.slice(1));
  return candidates.some((c) => c === stem || (stem.length >= 4 && c.startsWith(stem)));
}

function department(token: string): string | null {
  for (const [id, stems] of WORDS) {
    if (stems.some((s) => { const f = foldName(s); return !f.includes(" ") && matches(token, f); })) return id;
  }
  return null;
}

const byId = (id: string) => AISLES.find((a) => a.id === id) ?? OTHER;

/** The department a shopping item belongs in, from its name alone. */
export function guessAisle(title: string): Aisle {
  const folded = foldName(title);
  if (!folded) return OTHER;
  const padded = ` ${folded} `;
  for (const [phrase, id] of PHRASES) if (padded.includes(` ${foldName(phrase)}`)) return byId(id);
  for (const [id, stems] of WORDS) for (const s of stems.map(foldName)) if (s.includes(" ") && padded.includes(` ${s} `)) return byId(id);
  const tokens = folded.split(" ");
  if (tokens.some((t) => department(t) === "frozen")) return byId("frozen");
  for (const t of tokens) { const id = department(t); if (id) return byId(id); }
  return OTHER;
}

/** What the household taught supermarket mode for one list (shopping_aisles.data). */
export type AisleMemory = { overrides?: Record<string, string>; ranks?: Record<string, number>; trips?: Record<string, number> };

export function aisleFor(title: string, memory?: AisleMemory | null): Aisle {
  const chosen = memory?.overrides?.[foldName(title)];
  return chosen ? byId(chosen) : guessAisle(title);
}

/** Departments in walking order (learned ranks first, then the default order); "שונות" last. */
export function orderedAisles(memory?: AisleMemory | null): Aisle[] {
  const defaults = AISLES.filter((a) => a.id !== OTHER.id);
  const n = Math.max(defaults.length - 1, 1);
  const rank = (a: Aisle, i: number) => memory?.ranks?.[a.id] ?? i / n;
  return defaults
    .map((a, i) => ({ a, i, r: rank(a, i) }))
    .sort((x, y) => (x.r === y.r ? x.i - y.i : x.r - y.r))
    .map((x) => x.a)
    .concat(OTHER);
}

export function groupByAisle<T extends { title: string }>(items: T[], memory?: AisleMemory | null): { aisle: Aisle; items: T[] }[] {
  const buckets = new Map<string, T[]>();
  for (const item of items) {
    const id = aisleFor(item.title, memory).id;
    buckets.set(id, [...(buckets.get(id) ?? []), item]);
  }
  return orderedAisles(memory).flatMap((aisle) => (buckets.has(aisle.id) ? [{ aisle, items: buckets.get(aisle.id)! }] : []));
}
