"use client";

import { useCallback, useEffect, useState, type FormEvent } from "react";
import { formatQar } from "@/lib/results";
import { rpc, signIn } from "@/lib/supabase";
import ProductThumb from "./ProductThumb";

/** One report, as the admin_reports database function returns it. */
type Report = {
  id: number;
  created_at: string;
  status: "new" | "approved" | "rejected" | "done";
  problem: "wrong_price" | "not_available" | "wrong_product" | "other";
  store_id: string | null;
  store_name: string | null;
  item_text: string | null;
  product_id: number | null;
  product_name: string | null;
  image_url: string | null;
  source_url: string | null;
  shown_price: number | string | null;
  current_price: number | string | null;
  correct_price: number | string | null;
  note: string | null;
  in_stock: boolean | null;
  price_fixed_at: string | null;
};

const PROBLEM_LABEL: Record<Report["problem"], string> = {
  wrong_price: "Wrong price",
  not_available: "Not in the store",
  wrong_product: "Wrong product matched",
  other: "Something else",
};

const TOKEN_KEY = "yosifs-list:admin-token";

const money = (v: number | string | null) => (v === null || v === "" ? "—" : formatQar(Number(v)));

const when = (iso: string) =>
  new Date(iso).toLocaleString("en-GB", {
    day: "numeric",
    month: "short",
    hour: "2-digit",
    minute: "2-digit",
    timeZone: "Asia/Qatar",
  });

/** The owner's page: sign in, then approve or reject shoppers' reports. */
export default function AdminPanel() {
  const [token, setToken] = useState<string | null>(null);
  const [ready, setReady] = useState(false);
  const [notice, setNotice] = useState("");

  // The sign-in lasts about an hour and is kept only in this browser tab.
  useEffect(() => {
    // Reading sessionStorage must wait until the page is in the browser.
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setToken(sessionStorage.getItem(TOKEN_KEY));
    setReady(true);
  }, []);

  const signOut = useCallback((why = "") => {
    sessionStorage.removeItem(TOKEN_KEY);
    setToken(null);
    setNotice(why);
  }, []);

  if (!ready) return null;
  if (!token) {
    return (
      <SignIn
        notice={notice}
        onSignedIn={(t) => {
          sessionStorage.setItem(TOKEN_KEY, t);
          setNotice("");
          setToken(t);
        }}
      />
    );
  }
  return <ReportList token={token} onSignOut={signOut} />;
}

function SignIn({ notice, onSignedIn }: { notice: string; onSignedIn: (token: string) => void }) {
  const [username, setUsername] = useState("admin");
  const [password, setPassword] = useState("");
  const [state, setState] = useState<"idle" | "busy" | "error">("idle");

  async function submit(e: FormEvent) {
    e.preventDefault();
    setState("busy");
    try {
      onSignedIn(await signIn(username, password));
    } catch {
      setState("error");
    }
  }

  const field =
    "w-full rounded-xl border border-neutral-800 bg-neutral-950 px-3 py-2.5 text-sm text-neutral-100 focus:border-neutral-500 focus:outline-none";

  return (
    <form onSubmit={submit} className="flex w-full max-w-xs flex-col gap-3">
      {notice && <p className="text-center text-xs text-neutral-400">{notice}</p>}
      <label className="text-xs text-neutral-500">
        Username
        <input
          className={`${field} mt-1`}
          value={username}
          onChange={(e) => setUsername(e.target.value)}
          autoComplete="username"
        />
      </label>
      <label className="text-xs text-neutral-500">
        Password
        <input
          className={`${field} mt-1`}
          type="password"
          value={password}
          onChange={(e) => setPassword(e.target.value)}
          autoComplete="current-password"
          autoFocus
        />
      </label>
      {state === "error" && <p className="text-xs text-red-400">Wrong username or password.</p>}
      <button
        type="submit"
        disabled={state === "busy" || !password}
        className="mt-1 rounded-full bg-neutral-400 px-6 py-3 text-sm font-medium text-neutral-950 transition-colors hover:bg-neutral-300 disabled:opacity-50"
      >
        {state === "busy" ? "Signing in…" : "Sign in"}
      </button>
    </form>
  );
}

function ReportList({ token, onSignOut }: { token: string; onSignOut: (why?: string) => void }) {
  const [onlyNew, setOnlyNew] = useState(true);
  const [reports, setReports] = useState<Report[] | null>(null);
  const [error, setError] = useState("");
  const [reload, setReload] = useState(0);

  /** A signed-out or expired sign-in sends the owner back to the sign-in form. */
  const handle = useCallback(
    (err: unknown) => {
      const status = (err as { status?: number }).status;
      if (status === 401 || status === 403) onSignOut("Signed out (sign-ins last an hour). Please sign in again.");
      else setError(err instanceof Error ? err.message : "Something went wrong.");
    },
    [onSignOut],
  );

  useEffect(() => {
    const ctrl = new AbortController();
    rpc<Report[]>("admin_reports", { only_new: onlyNew }, ctrl.signal, token)
      .then((r) => {
        setReports(r);
        setError("");
      })
      .catch((err) => !ctrl.signal.aborted && handle(err));
    return () => ctrl.abort();
  }, [onlyNew, token, reload, handle]);

  const tab = (active: boolean) =>
    `rounded-full px-4 py-1.5 text-xs transition-colors ${
      active ? "bg-neutral-200 text-neutral-950" : "text-neutral-400 hover:text-neutral-100"
    }`;

  return (
    <div className="w-full max-w-2xl">
      <div className="mb-6 flex items-center justify-between">
        <div className="flex gap-1 rounded-full border border-neutral-800 p-1">
          <button type="button" className={tab(onlyNew)} onClick={() => setOnlyNew(true)}>
            New
          </button>
          <button type="button" className={tab(!onlyNew)} onClick={() => setOnlyNew(false)}>
            Decided
          </button>
        </div>
        <button
          type="button"
          onClick={() => onSignOut()}
          className="text-xs text-neutral-500 transition-colors hover:text-neutral-200"
        >
          Sign out
        </button>
      </div>

      {error && <p className="mb-4 text-sm text-red-400">{error}</p>}
      {!reports ? (
        <p className="animate-pulse text-sm text-neutral-500">Loading reports…</p>
      ) : reports.length === 0 ? (
        <p className="text-sm text-neutral-500">{onlyNew ? "No new reports. 🎉" : "Nothing decided yet."}</p>
      ) : (
        <ul className="flex flex-col gap-4">
          {reports.map((r) => (
            <ReportCard
              key={r.id}
              report={r}
              token={token}
              onDone={() => setReload((n) => n + 1)}
              onError={handle}
            />
          ))}
        </ul>
      )}
    </div>
  );
}

function ReportCard({
  report: r,
  token,
  onDone,
  onError,
}: {
  report: Report;
  token: string;
  onDone: () => void;
  onError: (err: unknown) => void;
}) {
  const [price, setPrice] = useState(r.correct_price === null ? "" : String(Number(r.correct_price)));
  const [busy, setBusy] = useState(false);
  const [result, setResult] = useState("");
  const canFixPrice = r.problem === "wrong_price" && r.product_id !== null;
  const canHide = r.problem === "not_available" && r.product_id !== null;

  async function decide(decision: "approve" | "reject") {
    setBusy(true);
    try {
      const args: Record<string, unknown> = { report_id: r.id, decision };
      if (decision === "approve" && canFixPrice) args.new_price = Number(price);
      setResult(await rpc<string>("admin_decide_report", args, undefined, token));
      setTimeout(onDone, 1200); // show the result for a moment, then refresh the list
    } catch (err) {
      onError(err);
      setBusy(false);
    }
  }

  const priceOk = !canFixPrice || (Number(price) > 0 && Number(price) < 10000);
  const approveLabel = canFixPrice ? "Set this price" : canHide ? "Hide for 14 days" : "Mark done";

  return (
    <li className="rounded-2xl border border-neutral-800 bg-neutral-950 p-4">
      <div className="flex items-start gap-3">
        <ProductThumb src={r.image_url ?? ""} className="size-12" />
        <div className="min-w-0 flex-1">
          <p className="text-xs text-neutral-500">
            <span className="font-mono uppercase tracking-wider text-neutral-300">{r.store_name ?? "—"}</span>
            {" · "}
            {when(r.created_at)}
            {r.status !== "new" && <span className="ml-2 text-neutral-400">({r.status})</span>}
          </p>
          <p className="mt-1 text-sm text-neutral-100">
            {r.source_url ? (
              <a href={r.source_url} target="_blank" rel="noreferrer" className="underline-offset-4 hover:underline">
                {r.product_name ?? r.item_text}
              </a>
            ) : (
              (r.product_name ?? r.item_text)
            )}
          </p>
          <p className="mt-0.5 text-xs text-neutral-500">List item: “{r.item_text}”</p>
        </div>
      </div>

      <dl className="mt-3 grid grid-cols-2 gap-x-4 gap-y-1 text-xs sm:grid-cols-4">
        <div>
          <dt className="text-neutral-500">Problem</dt>
          <dd className="text-amber-200">{PROBLEM_LABEL[r.problem]}</dd>
        </div>
        <div>
          <dt className="text-neutral-500">Shown</dt>
          <dd className="font-mono text-neutral-300">{money(r.shown_price)}</dd>
        </div>
        <div>
          <dt className="text-neutral-500">Now in the database</dt>
          <dd className="font-mono text-neutral-300">
            {money(r.current_price)}
            {r.in_stock === false && <span className="ml-1 font-sans text-neutral-500">(hidden)</span>}
          </dd>
        </div>
        <div>
          <dt className="text-neutral-500">Shopper says</dt>
          <dd className="font-mono text-neutral-100">{money(r.correct_price)}</dd>
        </div>
      </dl>
      {r.note && <p className="mt-2 text-xs text-neutral-400">“{r.note}”</p>}

      {r.status === "new" &&
        (result ? (
          <p className="mt-3 text-xs text-emerald-300">{result}</p>
        ) : (
          <div className="mt-3 flex flex-wrap items-center gap-2">
            {canFixPrice && (
              <label className="flex items-center gap-1.5 text-xs text-neutral-500">
                QAR
                <input
                  value={price}
                  onChange={(e) => setPrice(e.target.value)}
                  inputMode="decimal"
                  aria-label="Correct price in QAR"
                  className="w-20 rounded-lg border border-neutral-800 bg-neutral-900 px-2 py-1.5 font-mono text-sm text-neutral-100 focus:border-neutral-500 focus:outline-none"
                />
              </label>
            )}
            <button
              type="button"
              disabled={busy || !priceOk}
              onClick={() => decide("approve")}
              className="rounded-full bg-neutral-200 px-4 py-1.5 text-xs font-medium text-neutral-950 transition-colors hover:bg-white disabled:opacity-40"
            >
              {approveLabel}
            </button>
            <button
              type="button"
              disabled={busy}
              onClick={() => decide("reject")}
              className="rounded-full border border-neutral-700 px-4 py-1.5 text-xs text-neutral-300 transition-colors hover:border-neutral-500 disabled:opacity-40"
            >
              Reject
            </button>
          </div>
        ))}
    </li>
  );
}
