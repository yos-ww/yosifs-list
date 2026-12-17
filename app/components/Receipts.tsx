"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import Link from "next/link";
import { lookupProduct, searchTerm, splitSize, withSize } from "@/lib/listItems";
import { updateListItem, useHydrated, useListItems } from "@/lib/listStore";
import {
  buildReceipts,
  cheapestComplete,
  cheapestPerItem,
  formatQar,
  sortReceipts,
  type Match,
  type Receipt,
  type ReceiptLine,
  type Store,
} from "@/lib/results";
import { storeColors } from "@/lib/site";
import { rpc, select } from "@/lib/supabase";
import ListControls from "./ListControls";
import ProductThumb from "./ProductThumb";
import ReportDialog from "./ReportDialog";

type Loaded = { key: string; stores: Store[]; matches: Match[] };

export default function Receipts() {
  const items = useListItems();
  const hydrated = useHydrated();
  /** Which item's alternatives menu is open, as `${storeId}:${itemId}`. */
  const [open, setOpen] = useState<string | null>(null);
  const [reportOpen, setReportOpen] = useState(false);
  const closeReport = useCallback(() => setReportOpen(false), []);
  const [data, setData] = useState<Loaded | null>(null);
  const [failed, setFailed] = useState<string | null>(null);
  const [attempt, setAttempt] = useState(0);

  // Items saved as plain words (lists from before Nov 30, or a lookup that failed) are first turned
  // into one product each, like newly typed words, so every store is compared on the same product
  // (and the slower plain-word search is avoided). Each item is tried once per visit.
  const [tried, setTried] = useState<ReadonlySet<string>>(() => new Set());
  /** Lookups already started, so an answer arriving (which changes the list) doesn't start them again. */
  const started = useRef(new Set<string>());
  const upgradeKey = hydrated
    ? JSON.stringify(items.filter((i) => !i.kind && !tried.has(i.id)).map((i) => [i.id, i.query]))
    : "[]";

  useEffect(() => {
    const todo = (JSON.parse(upgradeKey) as [string, string][]).filter(([id]) => !started.current.has(id));
    if (todo.length === 0) return;
    todo.forEach(([id]) => started.current.add(id));
    // A few at a time: 25 lookups at once overload the database and they all time out.
    const queue = [...todo];
    const worker = async () => {
      for (let next = queue.shift(); next; next = queue.shift()) {
        const [id, query] = next;
        await lookupProduct(query)
          .then((found) => found && updateListItem(id, found))
          .catch(() => {}); // no match or offline: it stays as typed words
      }
    };
    Promise.all([worker(), worker(), worker()]).finally(() => setTried((t) => new Set([...t, ...todo.map(([id]) => id)])));
  }, [upgradeKey]);

  // Only search again when the items themselves change (not when a quantity changes).
  const entries = useMemo(
    () => items.map((i) => JSON.stringify([i.id, searchTerm(i), i.kind ?? null])),
    [items],
  );
  const queriesKey = `[${entries.join(",")}]`;

  // Where each item sits in the last search (1-based, like the database's query_idx).
  const loadedPos = useMemo(() => {
    if (!data) return null;
    const loaded = (JSON.parse(data.key) as unknown[]).map((e) => JSON.stringify(e));
    return new Map(loaded.map((e, i) => [e, i + 1]));
  }, [data]);
  // An item removed on this page doesn't need a new search: the prices already loaded still cover
  // the rest of the list. Only a new or changed item does.
  const covered = !!loadedPos && entries.every((e) => loadedPos.has(e));
  const fetchKey = covered && data ? data.key : queriesKey;

  useEffect(() => {
    if (!hydrated || upgradeKey !== "[]") return; // wait until plain words are turned into products
    const parsed = JSON.parse(fetchKey) as [string, string, string | null][];
    if (parsed.length === 0) return;
    const queries = parsed.map(([, q]) => q);
    const kinds = parsed.map(([, , k]) => k);
    const ctrl = new AbortController();
    const load = () =>
      Promise.all([
        select<Store>("stores", "id,name", ctrl.signal),
        rpc<Match[]>("search_list", { queries, per_store: 5, kinds }, ctrl.signal),
      ]);
    // One automatic retry after a short pause, so a single slow moment in the database
    // doesn't show "Couldn't load prices" (people only see it if the retry fails too).
    load()
      .catch((e) => {
        if (ctrl.signal.aborted) throw e;
        return new Promise((r) => setTimeout(r, 1000)).then(load);
      })
      .then(async ([stores, matches]) => {
        // Which of these prices were fixed by a shopper (approved on /admin). A small extra
        // request; if it fails the receipts simply show no "fixed" marks.
        const ids = [...new Set(matches.map((m) => m.product_id))];
        const fixed = ids.length
          ? await select<{ id: number }>(
              "products",
              "id",
              ctrl.signal,
              `id=in.(${ids.join(",")})&price_fixed_at=not.is.null`,
            ).catch(() => [])
          : [];
        const fixedIds = new Set(fixed.map((f) => f.id));
        setData({
          key: fetchKey,
          stores,
          matches: matches.map((m) => (fixedIds.has(m.product_id) ? { ...m, price_fixed: true } : m)),
        });
      })
      .catch(() => {
        if (!ctrl.signal.aborted) setFailed(fetchKey);
      });
    return () => ctrl.abort();
  }, [hydrated, upgradeKey, fetchKey, attempt]);

  /** Alternatives the user picked (saved with each list item), keyed by `${storeId}:${itemId}`. */
  const choices = useMemo(
    () =>
      Object.fromEntries(
        items.flatMap((i) => Object.entries(i.picks ?? {}).map(([store, id]) => [`${store}:${i.id}`, id])),
      ),
    [items],
  );

  const receipts = useMemo(() => {
    if (!data || !loadedPos || !covered) return null;
    // Renumber the loaded matches to the list as it is now (items may have been removed).
    const newPos = new Map(entries.map((e, i) => [loadedPos.get(e)!, i + 1]));
    const matches = data.matches
      .filter((m) => newPos.has(m.query_idx))
      .map((m) => ({ ...m, query_idx: newPos.get(m.query_idx)! }));
    // Leave out stores that matched nothing on this list.
    const withMatches = new Set(matches.map((m) => m.store_id));
    const stores = data.stores.filter((s) => withMatches.has(s.id));
    return sortReceipts(buildReceipts(items, stores, matches, choices));
  }, [data, loadedPos, covered, entries, items, choices]);

  // Close the alternatives menu on Escape or a click outside it.
  useEffect(() => {
    if (!open) return;
    const onDown = (e: PointerEvent) => {
      if (!(e.target as Element).closest("[data-alt-root]")) setOpen(null);
    };
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && setOpen(null);
    document.addEventListener("pointerdown", onDown);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("pointerdown", onDown);
      document.removeEventListener("keydown", onKey);
    };
  }, [open]);

  if (!hydrated) return null; // wait for the saved list to load from the browser

  if (items.length === 0) {
    return (
      <div className="mt-6 text-center">
        <p className="text-sm text-neutral-500">Your list is empty.</p>
        <Link href="/" className="mt-4 inline-block text-sm text-neutral-300 underline-offset-4 hover:underline">
          ← Add some items
        </Link>
      </div>
    );
  }

  if (!receipts) {
    if (failed === fetchKey) {
      return (
        <div className="mt-6 text-center">
          <p className="text-sm text-neutral-500">Couldn&apos;t load prices right now.</p>
          <button
            type="button"
            onClick={() => {
              setFailed(null);
              setAttempt((a) => a + 1);
            }}
            className="mt-4 text-sm text-neutral-300 underline-offset-4 hover:underline"
          >
            Try again
          </button>
        </div>
      );
    }
    return <p className="mt-6 animate-pulse text-sm text-neutral-500">Comparing prices…</p>;
  }

  if (receipts.length === 0) {
    return (
      <div className="mt-6 text-center">
        <p className="text-sm text-neutral-500">No stores matched anything on your list yet.</p>
        <Link href="/" className="mt-4 inline-block text-sm text-neutral-300 underline-offset-4 hover:underline">
          ← Try different words
        </Link>
      </div>
    );
  }

  const multi = receipts.length > 1;
  // Only a store that found EVERY item can be "cheapest"; totals with gaps aren't comparable.
  const winner = cheapestComplete(receipts);
  const priciestComplete = receipts
    .filter((r) => r.missing === 0 && r !== winner)
    .reduce<Receipt | null>((m, r) => (!m || r.total > m.total ? r : m), null);
  const bestPerItem = cheapestPerItem(receipts);
  const isBest = (line: ReceiptLine) => {
    const b = bestPerItem.get(line.itemId);
    return multi && !!b && b.count > 1 && line.lineTotal === b.min;
  };

  return (
    <div className="flex w-full flex-col items-center">
      <ListControls items={items} />
      {multi && (
        <div className="mb-8 max-w-xl text-center text-sm text-neutral-400">
          {winner ? (
            <p>
              <span className="text-neutral-100">{winner.storeName}</span> is cheapest at{" "}
              <span className="font-mono text-neutral-100">QAR {formatQar(winner.total)}</span>
              {priciestComplete && priciestComplete.total > winner.total && (
                <>
                  {" "}
                  — QAR {formatQar(priciestComplete.total - winner.total)} less than{" "}
                  {priciestComplete.storeName}
                </>
              )}
              .
            </p>
          ) : (
            <p>No store has everything on your list yet, so the totals cover different items.</p>
          )}        </div>
      )}

      {/* Phones: swipe between receipts. Desktop: side by side. */}
      <div className="no-scrollbar -mx-4 flex w-screen snap-x snap-mandatory gap-4 overflow-x-auto px-[7.5vw] pb-2 pt-4 sm:mx-0 sm:w-full sm:flex-wrap sm:items-start sm:justify-center sm:gap-6 sm:overflow-visible sm:px-0">
        {receipts.map((r) => (
          <ReceiptCard
            key={r.storeId}
            receipt={r}
            isCheapest={r === winner}
            isBest={isBest}
            open={open}
            onToggle={(key) => setOpen((cur) => (cur === key ? null : key))}
            onChoose={(itemId, productId) => {
              const item = items.find((i) => i.id === itemId);
              updateListItem(itemId, { picks: { ...item?.picks, [r.storeId]: productId } });
              setOpen(null);
            }}
          />
        ))}
      </div>
      {receipts.length > 1 && (
        <p className="mt-3 text-xs text-neutral-600 sm:hidden">Swipe to compare stores →</p>
      )}

      {/* Accuracy warning at the bottom (owner, 2026-12-14), asking people to report problems. */}
      <div
        role="note"
        className="mt-12 w-full max-w-2xl rounded-2xl border border-amber-400/40 bg-amber-400/[0.07] px-5 py-4 text-left"
      >
        <p className="text-sm font-semibold text-amber-200">⚠ Prices may be out of date</p>
        <p className="mt-1 text-sm text-amber-100/75">
          Some items may not be in stock or have outdated prices. If anything looks wrong,{" "}
          <span className="font-semibold text-amber-100">PLEASE</span> report it, even small things. Every
          report makes the list more accurate for everyone.
        </p>
        <button
          type="button"
          onClick={() => setReportOpen(true)}
          className="mt-3 rounded-full bg-amber-300 px-5 py-2 text-sm font-medium text-neutral-950 transition-colors hover:bg-amber-200"
        >
          Report a problem
        </button>
      </div>

      {reportOpen && <ReportDialog receipts={receipts} onClose={closeReport} />}    </div>
  );
}

function ReceiptCard({
  receipt,
  isCheapest,
  isBest,
  open,
  onToggle,
  onChoose,
}: {
  receipt: Receipt;
  isCheapest: boolean;
  isBest: (line: ReceiptLine) => boolean;
  open: string | null;
  onToggle: (key: string) => void;
  onChoose: (itemId: string, productId: string) => void;
}) {
  const color = storeColors[receipt.storeId];
  return (
    <section
      aria-label={`${receipt.storeName} receipt`}
      // The store's colour along the top edge, so each receipt is easy to spot when they swap places.
      style={color ? { borderTopColor: color } : undefined}
      className={`relative w-[85vw] max-w-80 shrink-0 snap-center rounded-2xl border border-t-2 px-5 pb-4 pt-6 sm:w-72 ${
        isCheapest
          ? "border-neutral-600 bg-neutral-900/80 shadow-[0_0_40px_rgba(255,255,255,0.06)]"
          : "border-neutral-800 bg-neutral-950"
      }`}
    >
      {isCheapest && (
        <span className="absolute -top-3 left-1/2 -translate-x-1/2 rounded-full bg-neutral-400 px-3 py-0.5 text-[11px] font-medium uppercase tracking-wider text-neutral-950">
          Cheapest
        </span>
      )}
      <h2
        style={color ? { color } : undefined}
        className="text-center font-mono text-sm uppercase tracking-[0.25em] text-neutral-100"
      >
        {receipt.storeName}
      </h2>
      <Divider />

      <ul className="flex flex-col">
        {receipt.lines.map((line) => (
          <Line
            key={line.itemId}
            line={line}
            best={isBest(line)}
            menuKey={`${receipt.storeId}:${line.itemId}`}
            open={open}
            onToggle={onToggle}
            onChoose={onChoose}
          />
        ))}
      </ul>

      <Divider />
      <div className="flex items-baseline justify-between font-mono text-sm font-semibold text-neutral-100">
        <span>Total</span>
        <span className="tabular-nums">QAR {formatQar(receipt.total)}</span>
      </div>
      {/* Always takes up a line so totals stay lined up across receipts. */}
      <p className="mt-1 h-4 text-right text-[11px] text-neutral-500">
        {receipt.missing > 0 &&
          `${receipt.missing} item${receipt.missing === 1 ? "" : "s"} not found`}
      </p>
    </section>
  );
}

function Line({
  line,
  best,
  menuKey,
  open,
  onToggle,
  onChoose,
}: {
  line: ReceiptLine;
  best: boolean;
  menuKey: string;
  open: string | null;
  onToggle: (key: string) => void;
  onChoose: (itemId: string, productId: string) => void;
}) {
  const isOpen = open === menuKey;
  const label = line.product ? withSize(line.product.name, line.product.size) : line.query;
  const { name, size } = line.product
    ? splitSize(line.product.name, line.product.size)
    : { name: line.query, size: "" };

  return (
    <li data-alt-root className="group relative">
      {/* Every row is the same height (2 lines of name + a size line) so totals line up across receipts. */}
      <div className="flex h-16 items-start gap-2 pt-1 text-[13px]">
        <div className="min-w-0 flex-1">
          <span
            title={label}
            className={`line-clamp-2 leading-[1.3] ${line.product ? "text-neutral-300" : "text-neutral-600"}`}
          >
            {line.qty > 1 && <span className="mr-1 text-neutral-500">{line.qty}×</span>}
            {name}
          </span>
          {/* Size on its own line so it never gets cut off, next to the "N more" button. */}
          <div className="mt-0.5 flex items-center gap-1.5 text-[11px] text-neutral-500">
            {/* Loose produce priced per kg shows how the price was worked out, e.g. "≈1kg (2 × 500g)". */}
            {line.product?.note ? (
              <span className="shrink-0" title="Sold by weight: priced for the amount on your list">
                {line.product.note}
              </span>
            ) : (
              size && <span className="shrink-0">{size}</span>
            )}
            {line.alternatives.length > 0 && (
              // Always visible so people know they can pick another option.
              <button
                type="button"
                onClick={() => onToggle(menuKey)}
                aria-expanded={isOpen}
                aria-label={`See ${line.alternatives.length} other option${line.alternatives.length === 1 ? "" : "s"} for ${line.query}`}
                title="See other options"
                className={`flex shrink-0 items-center gap-0.5 rounded-full border px-1.5 py-px text-[10px] transition-colors ${
                  isOpen
                    ? "border-neutral-500 text-neutral-100"
                    : "border-neutral-800 text-neutral-500 hover:border-neutral-600 hover:text-neutral-200"
                }`}
              >
                {line.alternatives.length} more
                <span aria-hidden className={`inline-block transition-transform ${isOpen ? "rotate-180" : ""}`}>
                  ⌄
                </span>
              </button>
            )}
          </div>
        </div>
        <span
          className={`shrink-0 text-right font-mono tabular-nums ${
            !line.product
              ? "text-[11px] text-neutral-600"
              : best
                ? "font-semibold text-white"
                : "text-neutral-400"
          }`}
          title={best ? "Cheapest price for this item" : undefined}
        >
          {best && <span className="mr-1 text-neutral-300">•</span>}
          {line.lineTotal !== null ? formatQar(line.lineTotal) : "not found"}
          {line.product?.fixed && (
            <span
              className="mt-0.5 block font-sans text-[10px] font-normal text-neutral-500"
              title="A shopper reported the right price and it was checked"
            >
              ✓ fixed by a shopper
            </span>
          )}
        </span>
      </div>

      {isOpen && (
        // Phones: opens inline. Desktop: floats over the receipt so totals don't move.
        <div className="animate-item-in z-20 mb-2 overflow-hidden rounded-xl border border-neutral-800 bg-neutral-900 py-1 shadow-[0_8px_30px_rgba(0,0,0,0.8)] sm:absolute sm:-left-2 sm:-right-2 sm:top-full">
          <p className="px-3 pb-1 pt-1.5 text-[10px] uppercase tracking-wider text-neutral-500">
            {line.product ? "Alternatives" : "Similar items"}
          </p>
          {line.alternatives.map((alt) => (
            <button
              key={alt.id}
              type="button"
              onClick={() => onChoose(line.itemId, alt.id)}
              className="flex w-full items-center gap-2.5 px-3 py-1.5 text-left text-xs transition-colors hover:bg-neutral-800"
            >
              <ProductThumb src={alt.image} className="size-7" />
              <span className="min-w-0 flex-1 leading-snug text-neutral-300">
                {withSize(alt.name, alt.size)}
                {alt.note && <span className="text-neutral-500"> · {alt.note}</span>}
              </span>
              <span className="shrink-0 font-mono tabular-nums text-neutral-400">{formatQar(alt.price)}</span>
            </button>
          ))}
        </div>
      )}
    </li>
  );
}

function Divider() {
  return <div aria-hidden className="my-3 border-t border-dashed border-neutral-700" />;
}
