import {
  body,
  cors,
  failure,
  json,
  requireUser,
} from "../_shared/health-http.ts";
import { openFoodFactsProduct } from "../_shared/food-product.ts";
import { searchFoodNames } from "../_shared/food-search.ts";
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  try {
    const { admin, user } = await requireUser(req);
    const input = await body(req);
    const barcode = typeof input.barcode === "string" ? input.barcode : "";
    if (barcode && !/^\d{8,14}$/.test(barcode)) {
      throw new Error("invalid_input");
    }
    if (!barcode) {
      const q = typeof input.query === "string"
        ? input.query.trim().slice(0, 100)
        : "";
      if (q.length < 2) return json({ foods: [] });
      // Escape LIKE wildcards. The client submits external name searches explicitly.
      const safe = q.replace(/[\\%_]/g, "\\$&");
      const results = await Promise.all(
        ["name", "nameEn"].map((key) =>
          admin
            .from("food_catalog")
            .select("data")
            .ilike(`data->>${key}`, `%${safe}%`)
            .limit(30)
        ),
      );
      if (results.some((r) => r.error)) throw new Error("failed");
      const cached = Array.from(
        new Map(
          results
            .flatMap((r) => r.data ?? [])
            .map((r) => [r.data.id, r.data]),
        ).values(),
      ).slice(0, 30);
      const found = await searchFoodNames(q, cached);
      if (found.fetched && found.foods.length) {
        // Shared public product data only; no query/user information is cached.
        await admin.from("food_catalog").upsert(found.foods.map((data) => ({
          source_key: `off:v3:${data.barcode}`,
          source: "openfoodfacts",
          data,
          attribution: "Open Food Facts — ODbL",
          updated_at: new Date().toISOString(),
        })));
      }
      return json({ foods: found.foods });
    }
    const labelOnly = input.labelOnly === true;
    let personalQuery = admin
      .from("personal_foods")
      .select("data")
      .eq("owner_user_id", user.id)
      .eq("data->>barcode", barcode)
      .is("deleted_at", null)
      .limit(1);
    if (labelOnly) {
      personalQuery = personalQuery
        .eq("data->>source", "label")
        .like("data->>sourceId", "label:printed-confirmed:v1:%");
    }
    const { data: personal, error: personalError } = await personalQuery;
    if (personalError) throw new Error("failed");
    if (personal?.length) return json({ foods: personal.map((r) => r.data) });
    const key = `off:v3:${barcode}`;
    const { data: cached } = await admin
      .from("food_catalog")
      .select("data,updated_at")
      .eq("source_key", key)
      .maybeSingle();
    const validCached = cached?.data?.source === "openfoodfacts" &&
        ["g", "ml"].includes(cached?.data?.basis)
      ? cached
      : null;
    if (
      validCached &&
      Date.parse(validCached.updated_at) > Date.now() - 30 * 86400000
    ) {
      return json({ foods: [validCached.data] });
    }
    // Open Food Facts is sometimes very slow (9-25 s per product was measured): a short timeout turned slow answers into
    // "not found". Allow a long wait, and one retry after a timeout or a transient server error.
    const offUrl =
      `https://world.openfoodfacts.org/api/v2/product/${barcode}.json?fields=product_name,product_name_he,nutriments,nutrition_data_per,product_quantity,product_quantity_unit,serving_quantity,serving_quantity_unit`;
    let res: Response | null = null;
    for (let attempt = 0; attempt < 2 && !res; attempt++) {
      try {
        const attemptRes = await fetch(offUrl, {
          headers: {
            "User-Agent":
              "KH-SmartHome/1.0 (personal nutrition; github.com/Haimindyk/smart-home)",
          },
          signal: AbortSignal.timeout(25000),
        });
        if (attemptRes.ok || attemptRes.status < 500) res = attemptRes;
        else console.error("food-lookup: open food facts status", attemptRes.status);
      } catch (error) {
        console.error("food-lookup: open food facts request failed", String(error));
      }
    }
    if (!res) {
      if (validCached) return json({ foods: [validCached.data], stale: true });
      throw new Error("provider_failed");
    }
    if (!res.ok) {
      if (validCached) return json({ foods: [validCached.data], stale: true });
      throw new Error(res.status === 429 ? "rate_limited" : "provider_failed");
    }
    const result = await res.json();
    const p = result.product;
    const data = openFoodFactsProduct(result, barcode);
    if (!data) {
      const { data: known } = await admin
        .from("barcode_products")
        .select("product_name")
        .eq("barcode", barcode)
        .maybeSingle();
      return json({
        foods: [],
        name: p?.product_name_he ?? p?.product_name ?? known?.product_name ??
          null,
        needsLabel: true,
      });
    }
    // OFF data stays a separately attributed source; user corrections never overwrite it.
    await admin.from("food_catalog").upsert({
      source_key: key,
      source: "openfoodfacts",
      data,
      attribution: "Open Food Facts — ODbL",
      updated_at: new Date().toISOString(),
    });
    return json({ foods: [data] });
  } catch (e) {
    return failure(e);
  }
});
