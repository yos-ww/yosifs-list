"use client";

import { splitSize, type ListItem } from "@/lib/listItems";
import { setListItems, updateListItem } from "@/lib/listStore";
import ProductThumb from "./ProductThumb";

const MAX_QTY = 99;

/**
 * The list, shown above the receipts so quantities can be changed (− 2 +) and items removed (✕)
 * without going back to the list page. The receipts update straight away, without a new search.
 */
export default function ListControls({ items }: { items: ListItem[] }) {
  const setQty = (item: ListItem, qty: number) =>
    updateListItem(item.id, { qty: Math.min(MAX_QTY, Math.max(1, qty)) });
  const remove = (item: ListItem) => setListItems(items.filter((i) => i.id !== item.id));

  return (
    <section aria-label="Your list" className="mb-8 w-full max-w-4xl">
      <p className="mb-3 text-center text-[10px] uppercase tracking-[0.2em] text-neutral-600">Your list</p>
      <ul className="flex flex-wrap justify-center gap-2">
        {items.map((item) => {
          const label = item.product ? splitSize(item.product.name, item.product.size).name : item.query;
          return (
            <li
              key={item.id}
              className="animate-item-in flex max-w-full items-center gap-2 rounded-lg border border-neutral-800 bg-neutral-950 py-1 pl-1 pr-1.5 text-xs"
            >
              <ProductThumb src={item.product?.image} className="size-6" />
              <span title={label} className="min-w-0 max-w-40 truncate text-neutral-300">
                {label}
              </span>
              <span className="flex shrink-0 items-center rounded-md border border-neutral-800">
                <button
                  type="button"
                  onClick={() => setQty(item, item.qty - 1)}
                  disabled={item.qty <= 1}
                  aria-label={`One less ${label}`}
                  className="px-2.5 py-1.5 text-neutral-400 sm:px-2 sm:py-0.5 transition-colors hover:text-neutral-100 disabled:text-neutral-700"
                >
                  −
                </button>
                <span aria-live="polite" className="min-w-4 text-center font-mono tabular-nums text-neutral-100">
                  {item.qty}
                </span>
                <button
                  type="button"
                  onClick={() => setQty(item, item.qty + 1)}
                  disabled={item.qty >= MAX_QTY}
                  aria-label={`One more ${label}`}
                  className="px-2.5 py-1.5 text-neutral-400 sm:px-2 sm:py-0.5 transition-colors hover:text-neutral-100 disabled:text-neutral-700"
                >
                  +
                </button>
              </span>
              <button
                type="button"
                onClick={() => remove(item)}
                aria-label={`Remove ${label}`}
                title="Remove from list"
                className="shrink-0 px-1.5 py-1 text-neutral-600 sm:px-1 sm:py-0 transition-colors hover:text-neutral-200"
              >
                ✕
              </button>
            </li>
          );
        })}
      </ul>
    </section>
  );
}
