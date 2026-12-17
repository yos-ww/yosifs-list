import { rpc } from "./supabase";

/** One line on the user's grocery list. */
export type ListItem = {
  id: string;
  /** What the user typed, minus any quantity (e.g. "milk"). */
  query: string;
  qty: number;
  /** The product we show a photo and name for, or null if nothing matched (yet). */
  product: { id: string; name: string; size: string; image: string } | null;
  /**
   * Only for products picked from the dropdown: their aisle (e.g. "rice"). The results then
   * match that exact product, and offer other products of this kind as alternatives.
   */
  kind?: string;
  /**
   * Alternatives picked on the results page, store id → product id. Saved with the item so a
   * refresh keeps them; if a pick is no longer offered, that store's usual match is shown.
   */
  picks?: Record<string, string>;
};

const MAX_QTY = 99;

/**
 * Pull a quantity out of what the user typed, without AI:
 * "2x milk", "2 x milk", "2× milk" or "milk x2" → { qty: 2, query: "milk" }.
 * Anything else is quantity 1.
 */
export function parseEntry(raw: string): { query: string; qty: number } {
  const text = raw.trim().replace(/\s+/g, " ");
  const front = text.match(/^(\d{1,2})\s*[x×]\s+(.+)$/i);
  const back = text.match(/^(.+?)\s+[x×]\s*(\d{1,2})$/i);
  const [qtyStr, query] = front
    ? [front[1], front[2]]
    : back
      ? [back[2], back[1]]
      : ["1", text];
  const qty = Math.min(MAX_QTY, Math.max(1, parseInt(qtyStr, 10) || 1));
  return { query: query.trim(), qty };
}

/** One row of the search-as-you-type dropdown (the same product across stores, grouped). */
export type Suggestion = {
  name: string;
  size: string | null;
  image_url: string | null;
  min_price: number | string;
  max_price: number | string;
  store_count: number;
  /** The product's aisle, e.g. "rice" (used to find alternatives on the results page). */
  kind?: string | null;
};

export function suggestProducts(q: string, signal?: AbortSignal): Promise<Suggestion[]> {
  return rpc<Suggestion[]>("suggest_products", { q, max_results: 12 }, signal);
}

/** "Abu Kass Rice 5kg" + "5kg" → "Abu Kass Rice 5kg" (don't repeat a size that's already in the name). */
export function withSize(name: string, size?: string | null): string {
  if (!size || name.toLowerCase().includes(size.toLowerCase())) return name;
  return `${name} ${size}`;
}

/**
 * Split off the size so it can be shown on its own line and never gets cut off:
 * "Mazzraty Fresh Whole Chicken 1.2kg" + "1.2kg" → { name: "Mazzraty Fresh Whole Chicken", size: "1.2kg" }.
 * If the size isn't at the end of the name, the name is left as it is.
 */
export function splitSize(name: string, size?: string | null): { name: string; size: string } {
  const s = (size ?? "").trim();
  if (!s) return { name, size: "" };
  const squash = (x: string) => x.toLowerCase().replace(/\s+/g, "");
  if (!squash(name).endsWith(squash(s))) return { name, size: s };
  // Walk back from the end of the name until we've passed the size's characters (spaces may differ).
  let keep = name.length;
  for (let left = squash(s).length; keep > 0 && left > 0; keep--) {
    if (!/\s/.test(name[keep - 1])) left--;
  }
  const rest = name.slice(0, keep).replace(/[\s,–-]+$/, "");
  return rest ? { name: rest, size: s } : { name, size: "" };
}

/**
 * The product a typed word turns into (e.g. "milk" → "Baladna Long Life Milk Full Fat 1L"), chosen by
 * the database's plain rules (pick_product), plus its aisle. The list then shows exactly the product
 * the receipts compare, and every store is compared on that same product.
 */
export async function lookupProduct(
  query: string,
): Promise<{ product: NonNullable<ListItem["product"]>; kind?: string } | null> {
  type Pick = { name: string; size: string | null; image_url: string | null; kind: string | null };
  const ask = () => rpc<Pick[]>("pick_product", { q: query, max_results: 1 });
  // One retry after a short pause: a single slow moment in the database shouldn't leave the
  // item as plain words (which compares random small packs instead of one product).
  const [best] = await ask().catch(() => new Promise((r) => setTimeout(r, 800)).then(ask));
  if (!best) return null;
  return {
    product: { id: best.name, name: best.name, size: best.size ?? "", image: best.image_url ?? "" },
    ...(best.kind ? { kind: best.kind } : {}),
  };
}

/** What to search for on the results page: the chosen product's name if there is one, else the typed words. */
export function searchTerm(item: ListItem): string {
  return item.kind && item.product ? item.product.name : item.query;
}

export function newId(): string {
  // Not crypto.randomUUID(): that's unavailable over plain http (e.g. testing on a phone via LAN IP).
  return `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`;
}
