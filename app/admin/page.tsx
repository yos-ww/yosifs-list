import type { Metadata } from "next";
import Link from "next/link";
import AdminPanel from "../components/AdminPanel";

// The owner's page for shoppers' reports. Not linked from the site and kept out of search engines;
// the database only lets the owner's account read or decide reports.
export const metadata: Metadata = {
  title: "Reports · Yosif's List",
  robots: { index: false, follow: false },
};

export default function Admin() {
  return (
    <main className="flex flex-1 flex-col items-center px-4 pb-16 pt-14 sm:pt-20">
      <Link href="/" className="font-display text-4xl italic tracking-tight sm:text-5xl">
        Yosif&apos;s List
      </Link>
      <p className="mb-10 mt-4 text-xs uppercase tracking-[0.25em] text-neutral-500">Reports</p>
      <AdminPanel />
    </main>
  );
}
