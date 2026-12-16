import liveMeal from "./meal-photo-live.json";
import { describe, expect, it } from "vitest";
import {
  assertEstimatedFoodMode,
  normalizeFoodEstimate,
  normalizeObservedMeal,
  parseObservations,
  settleTextEstimate,
  textMealPrompt,
  textMealRetrySchema,
  genericMealEstimate,
  withMealName,
  mealNameFrom,
  fallbackMealName,
} from "../../supabase/functions/_shared/wellness-food";
import { openFoodFactsProduct } from "../../supabase/functions/_shared/food-product";
import { foodFromPrintedLabel } from "../../src/lib/health/product-label";
const nutrients = {
  kcal: 250,
  protein: 10,
  carbs: 30,
  fat: 10,
  fiber: null,
  sugar: null,
  saturatedFat: null,
  sodium: 400,
};
const item = {
  name: "מזון",
  quantity: 2,
  quantityLow: 1,
  quantityHigh: 3,
  basis: "g",
  quantityUnit: "oz",
  per100: nutrients,
  assumption: "rough portion",
};
const raw = (i: unknown = item) => ({
  items: [i],
  needsClarification: false,
  question: "",
});
describe("food identity and unit boundaries", () => {
  it("converts mass units by exact factors without changing per-100 nutrients", () => {
    const result = normalizeFoodEstimate(raw()).items[0];
    expect(result.quantity).toBeCloseTo(56.69904625);
    expect(result.quantityLow).toBeCloseTo(28.349523125);
    expect(result.quantityHigh).toBeCloseTo(85.048569375);
    expect(result.per100.kcal).toBe(250);
    expect(
      normalizeFoodEstimate(
        raw({
          ...item,
          quantityUnit: "kg",
          quantity: 0.15,
          quantityLow: 0.15,
          quantityHigh: 0.15,
        }),
      ).items[0].quantity,
    ).toBe(150);
  });
  it("converts litres only to ml; never guesses density, cup mass or piece size", () => {
    expect(
      normalizeFoodEstimate(
        raw({
          ...item,
          basis: "ml",
          quantityUnit: "l",
          quantity: 0.2,
          quantityLow: 0.2,
          quantityHigh: 0.2,
        }),
      ).items[0].quantity,
    ).toBe(200);
    for (const patch of [
      { quantityUnit: "cups" },
      { quantityUnit: "pieces" },
      { quantityUnit: "ml" },
      { basis: "ml", quantityUnit: "oz" },
    ]) {
      expect(() => normalizeFoodEstimate(raw({ ...item, ...patch }))).toThrow(
        "invalid_output",
      );
    }
  });
  it("locks final names/portions to observed identities, excluding uncertain or duplicated candidates", () => {
    const observed = parseObservations({
      foods: [
        {
          id: "f1",
          nameEn: "tomatoes",
          nameHe: "תפוזים",
          certainty: "likely",
          alternatives: [],
          quantity: 80,
          quantityLow: 40,
          quantityHigh: 120,
          basis: "g",
        },
      ],
      question: "",
    }).foods;
    const ai = {
      ...item,
      name: "תפוזים",
      observationId: "f1",
      quantityUnit: "g",
    };
    const result = normalizeFoodEstimate(raw(ai), observed);
    expect(result.items[0]).toMatchObject({
      name: "עגבניות",
      quantity: 80,
      quantityLow: 40,
      quantityHigh: 120,
    });
    expect(result.needsClarification).toBe(true);
    expect(() =>
      normalizeFoodEstimate(raw(ai), [
        { ...observed[0], certainty: "uncertain" },
      ]),
    ).toThrow();
    expect(() =>
      normalizeFoodEstimate({ ...raw(ai), items: [ai, ai] }, observed),
    ).toThrow();
    expect(() =>
      normalizeFoodEstimate(
        raw({ ...ai, basis: "ml", quantityUnit: "ml" }),
        observed,
      ),
    ).toThrow();
    expect(() =>
      normalizeFoodEstimate(
        raw({ ...ai, observationId: "invented" }),
        observed,
      ),
    ).toThrow();
  });
  it("does not allow label estimation through the AI mode boundary", () => {
    expect(() => assertEstimatedFoodMode("label")).toThrow(
      "label_lookup_required",
    );
    expect(() => assertEstimatedFoodMode("meal")).not.toThrow();
  });
});
describe("printed product data without generative estimates", () => {
  const off = {
    status: 1,
    product: {
      product_name: "Test product",
      nutrition_data_per: "100g",
      product_quantity_unit: "ml",
      nutriments: {
        "energy-kcal_100g": 250,
        proteins_100g: 10,
        carbohydrates_100g: 30,
        fat_100g: 10,
        sodium_100g: 0.4,
      },
    },
  };
  it("keeps the declared nutrient basis despite a different package unit, and converts sodium g to mg", () => {
    const food = openFoodFactsProduct(off, "12345678")!;
    expect(food.basis).toBe("g");
    expect(food.per100.sodium).toBe(400);
    expect(food.per100.fiber).toBeNull();
    expect(food.source).toBe("openfoodfacts");
  });
  it("reads the package as one unit and the serving, only in the nutrition basis unit", () => {
    const drink = (extra: Record<string, unknown>) => ({ status: 1, product: { product_name: "PRO drink", nutrition_data_per: "100ml", nutriments: { "energy-kcal_100g": 60, proteins_100g: 8, carbohydrates_100g: 6, fat_100g: 0.3 }, ...extra } });
    const bottle = openFoodFactsProduct(drink({ product_quantity: "330", product_quantity_unit: "ml", serving_quantity: 330, serving_quantity_unit: "ml" }), "12345678")!;
    expect(bottle.unitWeight).toEqual({ low: 330, high: 330 });
    expect(bottle.servingSize).toBe(330);
    const inGrams = openFoodFactsProduct(drink({ product_quantity: 330, product_quantity_unit: "g" }), "12345678")!;
    expect(inGrams.unitWeight).toBeUndefined();
    const noUnit = openFoodFactsProduct(drink({ product_quantity: 330 }), "12345678")!;
    expect(noUnit.unitWeight).toEqual({ low: 330, high: 330 });
    expect(openFoodFactsProduct(drink({ product_quantity: "abc" }), "12345678")!.unitWeight).toBeUndefined();
    expect(openFoodFactsProduct(drink({ product_quantity: 0 }), "12345678")!.unitWeight).toBeUndefined();
  });
  it("converts energy given only in kJ to kcal (exact unit conversion) and still rejects a product with no energy", () => {
    const rest = { ...(off.product.nutriments as Record<string, number>) };
    delete rest["energy-kcal_100g"];
    const kjOnly = { ...off, product: { ...off.product, nutriments: { ...rest, "energy-kj_100g": 2092 } } };
    expect(openFoodFactsProduct(kjOnly, "12345678")!.per100.kcal).toBe(500);
    const noEnergy = { ...off, product: { ...off.product, nutriments: { ...rest } } };
    expect(openFoodFactsProduct(noEnergy, "12345678")).toBeNull();
  });
  it("accepts a near-zero-calorie drink that omits its zero macros, but not a caloric product missing a macro", () => {
    const zero = { status: 1, product: { product_name: "Sprite zero", nutrition_data_per: "100g", nutriments: { "energy-kcal_100g": 0.9 } } };
    const food = openFoodFactsProduct(zero, "7290013585257")!;
    expect(food.per100).toMatchObject({ kcal: 0.9, protein: 0, carbs: 0, fat: 0 });
    const caloric = { status: 1, product: { product_name: "Snack", nutrition_data_per: "100g", nutriments: { "energy-kcal_100g": 120, proteins_100g: 3 } } };
    expect(openFoodFactsProduct(caloric, "12345678")).toBeNull();
  });
  it("reads an omitted macro as zero only when the listed macros explain the energy", () => {
    const item = (nutriments: Record<string, number>) => ({ status: 1, product: { product_name: "Item", nutrition_data_per: "100g", nutriments } });
    const juice = openFoodFactsProduct(item({ "energy-kcal_100g": 45, carbohydrates_100g: 10.5 }), "12345678")!;
    expect(juice.per100).toMatchObject({ kcal: 45, protein: 0, carbs: 10.5, fat: 0 });
    expect(openFoodFactsProduct(item({ "energy-kcal_100g": 600, proteins_100g: 20, carbohydrates_100g: 15 }), "12345678")).toBeNull();
    expect(openFoodFactsProduct(item({ "energy-kcal_100g": 120 }), "12345678")).toBeNull();
  });
  it("returns no product for missing required values, ambiguous basis or malformed numbers", () => {
    expect(
      openFoodFactsProduct(
        {
          ...off,
          product: {
            ...off.product,
            nutriments: { ...off.product.nutriments, proteins_100g: null },
          },
        },
        "12345678",
      ),
    ).toBeNull();
    expect(
      openFoodFactsProduct(
        { ...off, product: { ...off.product, nutrition_data_per: "serving" } },
        "12345678",
      ),
    ).toBeNull();
    expect(
      openFoodFactsProduct(
        {
          ...off,
          product: {
            ...off.product,
            nutriments: { ...off.product.nutriments, fat_100g: -1 },
          },
        },
        "12345678",
      ),
    ).toBeNull();
  });
  const printed = {
    name: "מוצר מהאריזה",
    basis: "g" as const,
    printedAmount: "40",
    values: { kcal: "100", protein: "4", carbs: "12", fat: "4", sodium: "160" },
    confirmed: true,
  };
  it("normalizes the actual printed serving, requiring explicit confirmation and all four macros", () => {
    const food = foodFromPrintedLabel(printed);
    expect(food.source).toBe("label");
    expect(food.per100).toMatchObject(nutrients);
    expect(() =>
      foodFromPrintedLabel({ ...printed, confirmed: false }),
    ).toThrow("label_confirmation_required");
    expect(() =>
      foodFromPrintedLabel({
        ...printed,
        values: { ...printed.values, protein: "" },
      }),
    ).toThrow("label_values_required");
    expect(
      foodFromPrintedLabel({
        ...printed,
        values: { ...printed.values, protein: "0" },
      }).per100.protein,
    ).toBe(0);
    expect(() =>
      foodFromPrintedLabel({ ...printed, printedAmount: "0" }),
    ).toThrow();
  });
});

describe("live photo normalization regression", () => {
  it("retains canonical units and known identities, excluding ambiguous protein candidates", () => {
    const result = normalizeObservedMeal(liveMeal.output);
    expect(result.items.map((i) => i.name)).toEqual([
      "חסה",
      "כרוב אדום",
      "בצל ירוק",
      "עגבניות שרי",
      "תירס",
    ]);
    expect(result.items.every((i) => i.basis === "g")).toBe(true);
    expect(result.items.some((i) => /טופו|ביצה/.test(i.name))).toBe(false);
    expect(result.question).toContain("לא נכללו");
    expect(result.question).toContain("טופו");
    expect(result.question).not.toContain("\\u05");
    expect(result.needsClarification).toBe(true);
  });
});

it("converts actual printed kJ, sodium grams and salt grams without model estimates", () => {
  const common = {
    name: "Printed units",
    basis: "g" as const,
    printedAmount: "100",
    confirmed: true,
    values: {
      kcal: "1046",
      protein: "10",
      carbs: "30",
      fat: "10",
      sodium: "1",
    },
  };
  const fromSalt = foodFromPrintedLabel({
    ...common,
    energyUnit: "kJ",
    sodiumUnit: "salt_g",
  });
  expect(fromSalt.per100.kcal).toBeCloseTo(250);
  expect(fromSalt.per100.sodium).toBe(400);
  expect(fromSalt.sourceId).toBe(`label:printed-confirmed:v1:${fromSalt.id}`);
  expect(
    foodFromPrintedLabel({ ...common, sodiumUnit: "g" }).per100.sodium,
  ).toBe(1000);
});

import compactLive from "./meal-photo-compact-live.json";
import {
  normalizeCompactMeal,
  compactMealSchema,
} from "../../supabase/functions/_shared/wellness-food";
describe("compact photo normalization", () => {
  it("keeps all foods, Hebrew names, portions and unknown nutrient values", () => {
    const result = normalizeCompactMeal(compactLive.output, true);
    expect(result.items).toHaveLength(4);
    expect(result.items.every((i) => /[א-ת]/.test(i.name))).toBe(true);
    expect(result.items[0]).toMatchObject({
      name: "חזה עוף מגריל",
      quantity: 150,
      quantityLow: 100,
      quantityHigh: 200,
      per100: { kcal: 165, protein: 31, sodium: null },
    });
    expect(result.needsClarification).toBe(false);
    expect(result.question).toBe("");
  });
  it("does not accept incomplete nutrient vectors or English names", () => {
    const food = compactLive.output.foods[0];
    expect(() =>
      normalizeCompactMeal(
        { foods: [{ ...food, per100: [165, 31, 0] }] },
        true,
      ),
    ).toThrow("invalid_output");
    expect(() =>
      normalizeCompactMeal({ foods: [{ ...food, nameHe: "chicken" }] }, true),
    ).toThrow("invalid_output");
    expect(() =>
      normalizeCompactMeal({ foods: [{ ...food, nameHe: "ח" }] }, true),
    ).toThrow("invalid_output");
    expect(() =>
      normalizeCompactMeal(
        { foods: [{ ...food, portion: [150, 200, 100] }] },
        true,
      ),
    ).toThrow("invalid_output");
  });
  it("uses model Hebrew for prepared foods outside the small canonical dictionary", () => {
    expect(
      normalizeCompactMeal(
        {
          foods: [
            {
              ...compactLive.output.foods[0],
              nameEn: "baked salmon with herbs",
              nameHe: "סלמון אפוי עם עשבי תיבול",
            },
          ],
        },
        true,
      ).items[0].name,
    ).toBe("סלמון אפוי עם עשבי תיבול");
    expect(compactMealSchema().properties.foods.items.required).toContain(
      "nameHe",
    );
  });
});

it("keeps a visible ambiguous condiment as an estimate in automatic capture", () => {
  const result = normalizeCompactMeal(
    {
      foods: [
        {
          nameEn: "creamy white sauce",
          nameHe: "רוטב לבן",
          certainty: "uncertain",
          alternatives: ["mayonnaise", "yogurt"],
          basis: "g",
          portion: [12, 5, 25],
          per100: [500, 1, 2, 54, null, null, null, null],
        },
      ],
      question: "",
    },
    true,
  );
  expect(result.items).toHaveLength(1);
  expect(result.items[0]).toMatchObject({
    name: "רוטב לבן",
    quantity: 12,
    quantityLow: 5,
    quantityHigh: 25,
  });
  expect(result.items[0].assumption).toContain("הזיהוי אינו ודאי");
});

describe("typed meal descriptions", () => {
  it("does not block on a question once foods were estimated", () => {
    const asked = { ...raw(), needsClarification: true, question: "כמה גרם?" };
    const settled = settleTextEstimate(normalizeFoodEstimate(asked));
    expect(settled.items).toHaveLength(1);
    expect(settled.needsClarification).toBe(false);
    expect(settled.question).toBe("");
  });
  it("keeps the question when nothing was recognised as food", () => {
    const empty = { items: [], needsClarification: true, question: "מה אכלת?" };
    expect(settleTextEstimate(normalizeFoodEstimate(empty)).question).toBe("מה אכלת?");
  });
  it("requires at least one item on the second pass, so it cannot come back empty again", () => {
    const schema = textMealRetrySchema();
    expect(schema.properties.items.minItems).toBe(1);
    expect(schema.properties.items.maxItems).toBe(20);
    expect(schema.required).toContain("items");
  });
  it("falls back to a valid, clearly marked general estimate when nothing else worked", () => {
    const typed = genericMealEstimate("  שתי פרוסות לחם עם נקניק  ", false);
    const parsed = normalizeFoodEstimate({ ...typed, items: typed.items.map((i) => ({ ...i, quantityUnit: "g" })) });
    expect(parsed.items).toHaveLength(1);
    expect(parsed.items[0].name).toBe("ארוחה: שתי פרוסות לחם עם נקניק");
    expect(parsed.items[0].quantity * parsed.items[0].per100.kcal / 100).toBe(600);
    expect(parsed.items[0].assumption).toContain("הערכה כללית");
    expect(typed.needsClarification).toBe(false);
    expect(genericMealEstimate("", true).items[0].name).toBe("ארוחה מהתמונה");
  });
  it("tells the model to assume typical portions instead of asking", () => {
    expect(textMealPrompt).toContain("typical adult portion");
    expect(textMealPrompt).toContain("ONLY when the text names no identifiable food");
    expect(textMealPrompt).toContain("200 g cooked patty");
    expect(textMealPrompt).toContain("Never ask how much oil");
    expect(textMealPrompt).toContain("kept exactly as written");
  });
});
describe("meal name chosen by the AI", () => {
  it("adds a required mealName to the analysis schema", () => {
    const schema = withMealName(textMealRetrySchema());
    expect(schema.required).toContain("mealName");
    expect(schema.properties.mealName).toEqual({ type: "string", maxLength: 60 });
  });
  it("keeps a Hebrew name from the model and rejects an empty or non-Hebrew one", () => {
    expect(mealNameFrom({ mealName: '  "כריך נקניק עם מיונז"\n' })).toBe("כריך נקניק עם מיונז");
    expect(mealNameFrom({ mealName: "Sandwich" })).toBeNull();
    expect(mealNameFrom({})).toBeNull();
  });
  it("falls back to a short description, then to the foods", () => {
    expect(fallbackMealName("טוסט עם גבינה", [])).toBe("טוסט עם גבינה");
    expect(fallbackMealName("x".repeat(80), ["אורז", "עוף", "סלט", "לחם"])).toBe("אורז, עוף וסלט");
    expect(fallbackMealName("", ["ארוחה מהתמונה"])).toBe("ארוחה מהתמונה");
  });
});
