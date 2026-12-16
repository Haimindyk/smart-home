import { describe, expect, it } from "vitest";
import { foodSchema, payloadSchemas } from "@/lib/health/model";

describe("favorite foods", () => {
  const food = { id: "f1", name: "משקה פרו", barcode: "7290000000001", basis: "ml", source: "openfoodfacts", per100: { kcal: 60, protein: 6, carbs: 7, fat: 0 }, imagePath: "owner/photo.jpg" };
  it("keeps the star and the product photo on a saved product", () => {
    const saved = payloadSchemas.personal_foods.parse({ ...food, favorite: true });
    expect(saved.favorite).toBe(true);
    expect(saved.imagePath).toBe("owner/photo.jpg");
  });
  it("treats a product without a star as not favorite", () => {
    expect(foodSchema.parse(food).favorite).toBeUndefined();
  });
});
